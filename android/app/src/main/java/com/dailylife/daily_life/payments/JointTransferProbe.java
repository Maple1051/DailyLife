package com.dailylife.daily_life.payments;

import android.os.Handler;
import android.os.SystemClock;
import android.util.Log;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;
import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.regex.Pattern;

/** Opt-in transfer observation. Observations never enter the ledger. */
final class JointTransferProbe {
    private static final String TAG = "ProbeJointTransfer";
    private static final long[] RETRIES = {180, 550, 1100, 1900, 3000, 4500, 6200, 8000};
    private static final long CONTENT_INTERVAL = 140;
    private static final long MAX_RESULT_AGE = 8200;
    private static final long MAX_EVENT_DELAY = 2000;
    private static final long CONFIRM_TIMEOUT = 45_000;
    private static final long FIXTURE_CONFIRM_TIMEOUT = 2_500;
    private static final long CONFIRM_READ_WINDOW = 8_000;
    private static final List<String> CONFIRM_TITLES = List.of(
        "确认付款", "确认支付", "付款详情", "立即付款", "请输入支付密码",
        "付款方式", "支付方式", "更换付款方式", "选择付款方式", "验证指纹");
    private static final List<String> CONFIRM_AMOUNT_LABELS = List.of("应付金额", "付款金额", "支付金额");
    private static final Pattern MONEY = Pattern.compile("[¥￥]\\s*([0-9]{1,9}\\.[0-9]{2})|([0-9]{1,9}\\.[0-9]{2})\\s*元");
    private static final Pattern ACTUAL = Pattern.compile("实付金额\\s*[:：]?\\s*[¥￥]\\s*([0-9]{1,9}\\.[0-9]{2})");
    private static final Pattern NUMBER = Pattern.compile("([0-9]{1,9}\\.[0-9]{2})");
    private static final Pattern CONFIRM_AMOUNT = Pattern.compile(
        "(?:应付金额|付款金额|支付金额)\\s*[:：]?\\s*[¥￥]?\\s*([0-9]{1,9}\\.[0-9]{2})\\s*元?");
    private static final Pattern DETAIL_AMOUNT = Pattern.compile(
        "(?:转账金额|付款金额|实付金额)\\s*[:：]?\\s*[-−]?\\s*[¥￥]?\\s*([0-9]{1,9}\\.[0-9]{2})\\s*元?");

    private final TransferAccessibilityService service;
    private final Handler handler;
    private Session session;
    private String report;
    private int recoveredWindow = -1;
    private int sampledDetailWindow = -1;
    private int sampledConfirmationWindow = -1;

    private static final class Session {
        final String packageName;
        long started = SystemClock.uptimeMillis();
        final boolean fixture;
        boolean dailyTrial;
        final String trialKey = java.util.UUID.randomUUID().toString();
        final HashSet<Integer> resultWindows = new HashSet<>();
        int input = -1;
        int confirmation = -1;
        int result = -1;
        long inputEventAt;
        long confirmationEventAt;
        long confirmedAt;
        long resultAt;
        long resultEventAt;
        long lastContentRead;
        long attempt;
        long lastConfirmRead;
        Long confirmedAmount;
        boolean confirmQueued;
        boolean confirmScopeLogged;
        int candidateCount;
        int samples;
        int retries;
        int lateEvents;
        long lastMissingSuccessAt = -1;
        int ignoredResultWindow = -1;
        boolean queued;
        boolean finished;
        boolean amountSeen;
        boolean resultAmountAmbiguous;
        boolean resultLocateMissLogged;
        boolean successSeen;
        boolean candidate;
        boolean recovery;

        Session(String packageName) {
            this.packageName = packageName;
            fixture = TransferAccessibilityService.FIXTURE.equals(packageName);
        }
    }

    JointTransferProbe(TransferAccessibilityService service, Handler handler) {
        this.service = service;
        this.handler = handler;
    }

    void start(String packageName) {
        stop();
        session = new Session(packageName);
        report = "联合识别实验进行中";
        log(session, "START target=" + (session.fixture ? "fixture" : "wechat"));
        Session current = session;
        handler.postDelayed(() -> finish(current, "session_timeout"), 120_000);
    }

    void stop() {
        if (session != null) finish(session, "stopped");
        session = null;
    }

    String report() { return report; }

    boolean capture(AccessibilityEvent event) {
        if (session != null && session.dailyTrial && session.input < 0 && session.resultWindows.size() >= 512) stop();
        if (session != null && session.dailyTrial && !TransactionIntake.accessibilityEnabled(service)) stop();
        if (session == null && TransactionIntake.accessibilityEnabled(service) && TransferAccessibilityService.WECHAT.equals(event.getPackageName())) {
            session = new Session(TransferAccessibilityService.WECHAT);
            session.dailyTrial = true;
            session.started = Math.min(session.started, event.getEventTime());
        }
        Session current = session;
        if (current == null) return false;
        if (current.finished) return true;
        long now = SystemClock.uptimeMillis();
        CharSequence owner = event.getPackageName();
        int eventType = event.getEventType();
        if (current.input >= 0 && eventType == AccessibilityEvent.TYPE_WINDOWS_CHANGED) {
            var root = service.getRootInActiveWindow();
            if (root != null && root.getPackageName() != null && !current.packageName.contentEquals(root.getPackageName()))
                resetAttempt(current, "left_target");
        }
        if (owner == null || !current.packageName.contentEquals(owner) || event.getEventTime() < current.started) return true;
        if (now - event.getEventTime() > MAX_EVENT_DELAY) {
            if (current.lateEvents++ == 0) log(current, "LATE_EVENT deliveryMs=" + (now - event.getEventTime()));
            return true;
        }
        int window = event.getWindowId();
        if (window < 0) return true;
        if (current.dailyTrial && current.input >= 0 && current.confirmation < 0 && current.result < 0
                && now - current.inputEventAt > 120_000) resetAttempt(current, "trial_input_expired");
        if (eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            String kind = page(current, String.valueOf(event.getClassName()));
            if ("input".equals(kind)) {
                if (current.input != window || current.confirmation >= 0 || current.result >= 0) {
                    checkBeforeExit(current, now);
                    resetAttempt(current, "new_input");
                    current.input = window;
                    current.inputEventAt = event.getEventTime();
                    log(current, "INPUT attempt=" + current.attempt + " window=" + window);
                }
            } else if ("confirm".equals(kind) && current.input >= 0 && window != current.input
                    && current.result < 0) {
                if (current.confirmation != window && event.getEventTime() >= current.inputEventAt) {
                    openConfirmation(current, window, event.getEventTime(), now);
                }
            } else if ("result".equals(kind)) {
                if (current.result == window || current.resultWindows.contains(window)) return true;
                if (current.result < 0 && current.confirmation >= 0 && window != current.input
                        && window != current.confirmation && event.getEventTime() >= current.confirmationEventAt
                        && now - current.confirmedAt <= confirmTimeout(current)) {
                    openResult(current, window, event.getEventTime(), now);
                } else {
                    if (current.ignoredResultWindow != window) {
                        current.ignoredResultWindow = window;
                        log(current, "IGNORED_RESULT window=" + window + " reason=result_without_fresh_confirmation");
                    }
                    resetAttempt(current, "result_without_fresh_confirmation");
                }
            } else if ("exit".equals(kind)) {
                checkBeforeExit(current, now);
                resetAttempt(current, "left_flow");
            }
        } else if (eventType == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED) {
            if (window == current.result && !current.candidate) scheduleContent(current, now, event.getEventTime());
            if (window == current.confirmation && current.result < 0) scheduleConfirmation(current, now);
        }
        return true;
    }

    private static int fixedLabelHits(AccessibilityNodeInfo root, String label) {
        return root.findAccessibilityNodeInfosByText(label).size();
    }

    private void resetAttempt(Session current, String reason) {
        if (current.input >= 0 || current.result >= 0) {
            log(current, "RESET attempt=" + current.attempt + " reason=" + reason
                + " candidate=" + current.candidate + " hadConfirmationAmount=" + (current.confirmedAmount != null)
                + " successSeen=" + current.successSeen + " samples=" + current.samples + " retries=" + current.retries);
        }
        current.attempt++;
        current.input = current.confirmation = current.result = -1;
        current.inputEventAt = current.confirmationEventAt = 0;
        current.confirmedAmount = null;
        current.confirmQueued = false;
        current.queued = false;
        current.lastContentRead = current.lastConfirmRead = 0;
        current.amountSeen = current.successSeen = current.candidate = false;
        current.resultAmountAmbiguous = false;
        current.resultLocateMissLogged = false;
        current.samples = current.retries = 0;
        current.lastMissingSuccessAt = -1;
    }

    private static long confirmTimeout(Session current) {
        return current.fixture ? FIXTURE_CONFIRM_TIMEOUT : CONFIRM_TIMEOUT;
    }

    private void openConfirmation(Session current, int window, long eventAt, long now) {
        current.confirmation = window;
        current.confirmationEventAt = eventAt;
        current.confirmedAt = now;
        current.confirmedAmount = null;
        current.confirmQueued = false;
        current.confirmScopeLogged = false;
        current.lastConfirmRead = 0;
        long attempt = current.attempt;
        log(current, "CONFIRM attempt=" + attempt + " window=" + window);
        sampleConfirmation(current, attempt, window);
        for (int delay : new int[]{180, 550, 1100, 2400, 5000}) {
            handler.postDelayed(() -> sampleConfirmation(current, attempt, window), delay);
        }
        handler.postAtTime(() -> {
            if (sameConfirmation(current, attempt, window)) resetAttempt(current, "confirmation_timeout");
        }, now + confirmTimeout(current));
    }

    private boolean sameConfirmation(Session current, long attempt, int window) {
        return session == current && !current.finished && current.attempt == attempt
            && current.confirmation == window && current.result < 0;
    }

    private void scheduleConfirmation(Session current, long now) {
        if (now - current.confirmedAt > CONFIRM_READ_WINDOW) {
            current.confirmedAmount = null;
            return;
        }
        if (current.confirmQueued) return;
        if (now >= current.lastConfirmRead + CONTENT_INTERVAL) {
            if (!eligible(service.getRootInActiveWindow(), current, current.confirmation, false)) {
                current.confirmedAmount = null;
                return;
            }
            sampleConfirmation(current, current.attempt, current.confirmation);
            return;
        }
        current.confirmedAmount = null;
        current.confirmQueued = true;
        long attempt = current.attempt;
        int window = current.confirmation;
        handler.postAtTime(() -> {
            if (!sameConfirmation(current, attempt, window)) return;
            current.confirmQueued = false;
            sampleConfirmation(current, attempt, window);
        }, current.lastConfirmRead + CONTENT_INTERVAL);
    }

    private void sampleConfirmation(Session current, long attempt, int window) {
        if (!sameConfirmation(current, attempt, window) || SystemClock.uptimeMillis() - current.confirmedAt
                > Math.min(CONFIRM_READ_WINDOW, confirmTimeout(current))) return;
        current.lastConfirmRead = SystemClock.uptimeMillis();
        var root = service.getRootInActiveWindow();
        if (!eligible(root, current, window, false) || !root.refresh()) return;
        var amounts = confirmationAmounts(root, current, window);
        if (!current.confirmScopeLogged) {
            current.confirmScopeLogged = true;
            int titleHits = 0;
            for (String title : CONFIRM_TITLES) titleHits += fixedLabelHits(root, title);
            int amountLabels = 0;
            for (String label : CONFIRM_AMOUNT_LABELS) amountLabels += fixedLabelHits(root, label);
            log(current, "CONFIRM_SCOPE attempt=" + attempt + " window=" + window
                + " activeRoot=true titleHits=" + titleHits + " amountLabels=" + amountLabels
                + " currencyHits=" + (fixedLabelHits(root, "¥") + fixedLabelHits(root, "￥"))
                + " decimalHits=" + fixedLabelHits(root, ".") + " isolatedAmounts=" + amounts.size());
        }
        Long amount = amounts.size() == 1 ? amounts.get(0) : null;
        if (current.confirmedAmount == null && amount == null) return;
        if (!java.util.Objects.equals(current.confirmedAmount, amount)) {
            log(current, "CONFIRM_AMOUNT attempt=" + attempt + " window=" + window + " present=" + (amount != null)
                + " amountCents=" + (amount == null ? "unknown" : amount));
        }
        current.confirmedAmount = amount;
    }

    private static List<Long> confirmationAmounts(AccessibilityNodeInfo root, Session current, int window) {
        var titles = new ArrayList<AccessibilityNodeInfo>();
        for (String title : CONFIRM_TITLES) {
            for (var node : matchingNodes(root, current, window, title)) {
                if (title.equals(value(node)) && !titles.contains(node)) titles.add(node);
            }
        }
        var explicit = labeledConfirmationAmounts(root, current, window);
        if (explicit != null) return explicit;
        Long unique = null;
        for (var title : titles) {
            var scope = title.getParent();
            for (int depth = 0; depth < 2 && eligible(scope, current, window, false); depth++) {
                if (scope.getChildCount() > 8) break;
                var amounts = amountsInCard(scope, current, window);
                if (amounts.size() > 1) return List.of();
                if (amounts.size() == 1) {
                    if (unique != null && !unique.equals(amounts.get(0))) return List.of();
                    unique = amounts.get(0);
                    break;
                }
                if (root.equals(scope)) break;
                scope = scope.getParent();
            }
        }
        return unique == null ? List.of() : List.of(unique);
    }

    private static List<Long> labeledConfirmationAmounts(AccessibilityNodeInfo root, Session current, int window) {
        var explicit = new ArrayList<AccessibilityNodeInfo>();
        for (String label : CONFIRM_AMOUNT_LABELS) {
            for (var node : matchingNodes(root, current, window, label)) {
                if (!explicit.contains(node)) explicit.add(node);
            }
        }
        if (explicit.isEmpty()) return null;
        // A missing or conflicting labeled amount must not fall back to another price.
        if (explicit.size() != 1) return List.of();
        var node = explicit.get(0);
        String text = value(node);
        Long amount = cents(CONFIRM_AMOUNT, text);
        if (amount == null && CONFIRM_AMOUNT_LABELS.contains(text) && !root.equals(node.getParent()))
            amount = siblingAmount(node, current, window, true);
        return amount == null ? List.of() : List.of(amount);
    }

    private static String page(Session session, String name) {
        if (session.fixture) {
            return switch (name) {
                case "com.dailylife.paymentfixture.JointFixtureActivity$Input" -> "input";
                case "com.dailylife.paymentfixture.JointFixtureActivity$Confirm" -> "confirm";
                case "com.dailylife.paymentfixture.JointFixtureActivity$Result" -> "result";
                case "com.dailylife.paymentfixture.JointFixtureActivity$History" -> "exit";
                default -> "other";
            };
        }
        if ("com.tencent.mm.plugin.remittance.ui.RemittanceUI".equals(name)) return "input";
        if ("dialog.k2".equals(name) || name.startsWith("com.tencent.mm.") && name.endsWith(".dialog.k2"))
            return "confirm";
        if ("com.tencent.mm.framework.app.UIPageFragmentActivity".equals(name)) return "result";
        if (name.startsWith("com.tencent.mm.") && (name.endsWith("UI") || name.endsWith("Activity")))
            return "exit";
        return "other";
    }

    private void openResult(Session current, int window, long eventAt, long callbackAt) {
        current.result = window;
        current.resultWindows.add(window);
        current.resultAt = callbackAt;
        current.resultEventAt = eventAt;
        if (current.confirmQueued) current.confirmedAmount = null;
        long attempt = current.attempt;
        log(current, "RESULT attempt=" + attempt + " window=" + window + " eventAt=" + eventAt + " callbackAt=" + callbackAt
            + " deliveryMs=" + (callbackAt - eventAt));
        sample(current, "state", callbackAt, eventAt);
        for (long delay : RETRIES) handler.postAtTime(() -> {
            if (current.attempt == attempt) sample(current, "retry_" + delay, callbackAt + delay, -1);
        }, callbackAt + delay);
        handler.postAtTime(() -> {
            if (session == current && !current.finished && current.attempt == attempt && !current.candidate)
                resetAttempt(current, "result_timeout");
        }, callbackAt + MAX_RESULT_AGE);
    }

    private void scheduleContent(Session current, long now, long eventAt) {
        if (current.queued) return;
        long at = Math.max(now, current.lastContentRead + CONTENT_INTERVAL);
        if (at == now) {
            current.lastContentRead = now;
            sample(current, "content_now", now, eventAt);
            return;
        }
        current.queued = true;
        long attempt = current.attempt;
        handler.postAtTime(() -> {
            if (current.attempt != attempt) return;
            current.queued = false;
            current.lastContentRead = SystemClock.uptimeMillis();
            sample(current, "content_coalesced", at, eventAt);
        }, at);
    }

    private void checkBeforeExit(Session current, long now) {
        if (current.result >= 0 && !current.candidate) sample(current, "leaving", now, -1);
    }

    private void sample(Session current, String trigger) {
        sample(current, trigger, SystemClock.uptimeMillis(), -1);
    }

    private void sample(Session current, String trigger, long scheduledAt, long eventAt) {
        if (session != current || current.finished || current.candidate
                || !current.recovery && SystemClock.uptimeMillis() - current.resultAt > MAX_RESULT_AGE)
            return;
        long sampleAt = SystemClock.uptimeMillis();
        current.samples++;
        boolean retry = trigger.startsWith("retry_");
        if (retry) current.retries++;
        var root = service.getRootInActiveWindow();
        long fetchedAt = SystemClock.uptimeMillis();
        boolean rootReady = eligible(root, current, false) && root.refresh();
        long refreshAt = SystemClock.uptimeMillis();
        if (!rootReady) {
            if (retry || !trigger.startsWith("content") || current.samples == 1)
                log(current, "SAMPLE trigger=" + trigger + " resultMs=" + (sampleAt - current.resultAt)
                    + " root=false rootFetchMs=" + (fetchedAt - sampleAt) + " rootRefreshMs=" + (refreshAt - fetchedAt)
                    + " scheduleSlipMs=" + Math.max(0, sampleAt - scheduledAt));
            return;
        }
        if (!exact(root, current, "支付失败").isEmpty() || !exact(root, current, "已取消").isEmpty()) {
            if (current.recovery) finish(current, "negative_status");
            else resetAttempt(current, "negative_status");
            return;
        }
        var success = exact(root, current, "支付成功");
        long statusAt = SystemClock.uptimeMillis();
        if (success.isEmpty()) current.lastMissingSuccessAt = statusAt - current.resultAt;
        if (retry || !trigger.startsWith("content") || !current.successSeen && success.size() == 1) {
            log(current, "SAMPLE trigger=" + trigger + " resultMs=" + (sampleAt - current.resultAt)
                + " root=true rootFetchMs=" + (fetchedAt - sampleAt) + " rootRefreshMs=" + (refreshAt - fetchedAt)
                + " statusCheckMs=" + (statusAt - refreshAt) + " successMatches=" + success.size()
                + " scheduleSlipMs=" + Math.max(0, sampleAt - scheduledAt)
                + " signalAgeMs=" + (eventAt < 0 ? "none" : sampleAt - eventAt));
        }
        if (success.size() > 1) return;
        var status = success.isEmpty() ? null : success.get(0);
        Long amount = status == null ? explicitAmount(root, current) : null;
        String method = "unknown";
        if (status != null) {
            if (!current.successSeen) {
                current.successSeen = true;
                log(current, "FIRST field=success trigger=" + trigger + " resultMs=" + sinceResult(current)
                    + " lastMissMs=" + current.lastMissingSuccessAt);
            }
            var located = ResultAmountLocator.locate(root, status, current.packageName, current.result);
            if (located.blocked()) {
                if (!current.resultAmountAmbiguous)
                    log(current, "AMOUNT_BLOCKED window=" + current.result + " requests=" + located.requests()
                        + " locateMs=" + located.elapsedMs() + " resultMs=" + sinceResult(current) + " " + located.geometry());
                current.resultAmountAmbiguous = true;
                return;
            }
            var field = located.amount();
            if (field == null && !current.resultLocateMissLogged) {
                current.resultLocateMissLogged = true;
                log(current, "AMOUNT_NOT_FOUND window=" + current.result + " requests=" + located.requests()
                    + " locateMs=" + located.elapsedMs() + " resultMs=" + sinceResult(current) + " " + located.geometry());
            }
            if (field != null) {
                amount = field.cents();
                var scope = status.getParent(0);
                if (eligible(scope, current, false) && !root.equals(scope)) method = paymentMethod(scope, current);
                log(current, "AMOUNT_LOCATED window=" + current.result + " attribute=" + field.attribute()
                    + " evidence=" + field.evidence() + " role=" + field.role() + " id=" + field.resourceId()
                    + " successDepth=" + field.successDepth() + " amountDepth=" + field.amountDepth()
                    + " position=" + field.position() + " requests=" + located.requests()
                    + " locateMs=" + located.elapsedMs() + " resultMs=" + sinceResult(current));
            }
        }
        if (amount != null && !current.amountSeen) {
            current.amountSeen = true;
            log(current, "FIRST field=amount trigger=" + trigger + " resultMs=" + sinceResult(current));
        }
        if (status == null) return;
        if (current.recovery) {
            if (amount != null) log(current, "RECOVERY_MATCH amountPresent=true candidate=false");
            return;
        }
        String amountSource = "result";
        if (amount == null && "retry_8000".equals(trigger) && !current.amountSeen && !current.resultAmountAmbiguous) {
            amount = current.confirmedAmount;
            amountSource = "confirmation";
        }
        if (amount == null) return;
        if (current.confirmedAmount != null && !current.confirmedAmount.equals(amount)) {
            resetAttempt(current, "amount_mismatch");
            return;
        }
        long commitAt = SystemClock.uptimeMillis();
        current.candidate = true;
        current.candidateCount++;
        if (current.dailyTrial && TransactionIntake.accessibilityEnabled(service)) {
            TransactionIntake.transfer(service, current.trialKey + ":" + current.attempt, amount,
                "result".equals(amountSource));
        }
        report = "本轮候选 " + current.candidateCount + " 条 · 最近一笔微信好友转账 · 转出 · " + amount + " 分";
        log(current, "CANDIDATE attempt=" + current.attempt + " type=friend_transfer direction=out success=true amountCents="
            + "recorded" + " amountSource=" + amountSource + " method=" + method + " window=" + current.result + " trigger=" + trigger
            + " resultMs=" + sinceResult(current) + " eventToCandidateMs="
            + (SystemClock.uptimeMillis() - current.resultEventAt) + " commitMs="
            + (SystemClock.uptimeMillis() - commitAt) + " samples=" + current.samples + " retries=" + current.retries);
    }

    private static Long explicitAmount(AccessibilityNodeInfo root, Session current) {
        var matches = matchingNodes(root, current, "实付金额");
        if (matches.size() != 1) return null;
        return cents(ACTUAL, value(matches.get(0)));
    }

    private static List<Long> amountsInCard(AccessibilityNodeInfo card, Session current, int window) {
        var found = new ArrayList<AccessibilityNodeInfo>();
        for (String marker : List.of("¥", "￥", "实付金额", "元")) {
            for (var node : matchingNodes(card, current, window, marker)) {
                if (!found.contains(node) && descendantWithin(node, card, 2)) found.add(node);
            }
        }
        var amounts = new ArrayList<Long>();
        for (var node : found) {
            String text = value(node);
            Long amount = cents(ACTUAL, text);
            if (amount == null) amount = cents(MONEY, text);
            if (amount == null && ("¥".equals(text) || "￥".equals(text)))
                amount = siblingAmount(node, current, window, false);
            if (amount != null) amounts.add(amount);
        }
        return amounts;
    }

    private static Long siblingAmount(AccessibilityNodeInfo node, Session current, int window, boolean allowCurrency) {
        var row = node.getParent();
        if (!eligible(row, current, window, false) || row.getChildCount() != 2) return null;
        for (int i = 0; i < 2; i++) {
            var sibling = row.getChild(i);
            if (eligible(sibling, current, window, true) && !node.equals(sibling)) {
                String text = value(sibling);
                Long amount = allowCurrency ? cents(MONEY, text) : null;
                return amount == null ? cents(NUMBER, text) : amount;
            }
        }
        return null;
    }

    private static boolean descendantWithin(AccessibilityNodeInfo node, AccessibilityNodeInfo parent, int limit) {
        for (int depth = 0; depth <= limit && node != null; depth++, node = node.getParent()) {
            if (parent.equals(node)) return true;
        }
        return false;
    }

    private static String paymentMethod(AccessibilityNodeInfo card, Session current) {
        String method = "unknown";
        for (String label : List.of("零钱", "零钱通", "银行卡", "模拟余额")) {
            var matches = exact(card, current, label);
            if (matches.size() == 1 && descendantWithin(matches.get(0), card, 2)) {
                if (!"unknown".equals(method)) return "unknown";
                method = label;
            }
        }
        return method;
    }

    private static List<AccessibilityNodeInfo> exact(AccessibilityNodeInfo scope, Session current, String label) {
        return matchingNodes(scope, current, label).stream().filter(node -> label.equals(value(node))).toList();
    }

    private static List<AccessibilityNodeInfo> matchingNodes(AccessibilityNodeInfo scope, Session current, String query) {
        return matchingNodes(scope, current, current.result, query);
    }

    private static List<AccessibilityNodeInfo> matchingNodes(AccessibilityNodeInfo scope, Session current, int window,
            String query) {
        return scope.findAccessibilityNodeInfosByText(query).stream()
            .filter(node -> eligible(node, current, window, true)).toList();
    }

    private static boolean eligible(AccessibilityNodeInfo node, Session current, boolean field) {
        return eligible(node, current, current.result, field);
    }

    private static boolean eligible(AccessibilityNodeInfo node, Session current, int window, boolean field) {
        if (node == null || node.getPackageName() == null || !current.packageName.contentEquals(node.getPackageName())
                || node.getWindowId() != window || node.isPassword() || node.isEditable()
                || !node.isVisibleToUser()) return false;
        return !field || node.getChildCount() == 0;
    }

    private static String value(AccessibilityNodeInfo node) {
        var value = node.getText();
        if (value == null) value = node.getContentDescription();
        return value == null ? "" : value.toString().replace('\u00a0', ' ').replace('\u202f', ' ').strip();
    }

    private static Long cents(Pattern pattern, String value) {
        var match = pattern.matcher(value);
        if (!match.matches()) return null;
        String digits = match.group(1);
        if (digits == null) digits = match.group(2);
        long cents = new BigDecimal(digits).movePointRight(2).longValueExact();
        return cents == 0 ? null : cents;
    }

    private void finish(Session current, String reason) {
        if (session != current || current.finished) return;
        current.finished = true;
        current.confirmedAmount = null;
        if (current.candidateCount == 0) report = "本轮未生成联合识别候选";
        log(current, "END reason=" + reason + " candidates=" + current.candidateCount
            + " successSeen=" + current.successSeen + " amountSeen=" + current.amountSeen
            + " lateEvents=" + current.lateEvents);
    }

    private static long sinceResult(Session current) { return SystemClock.uptimeMillis() - current.resultAt; }

    private static void log(Session current, String message) {
        Log.i(TAG, "session=" + current.started + " elapsedMs=" + (SystemClock.uptimeMillis() - current.started)
            + " " + message);
    }
}
