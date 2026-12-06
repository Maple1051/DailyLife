package com.dailylife.daily_life.payments;

import android.graphics.Rect;
import android.os.SystemClock;
import android.view.accessibility.AccessibilityNodeInfo;
import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

/** Locates one paid amount in the summary anchored by a known success node. */
final class ResultAmountLocator {
    private static final int MAX_ANCESTORS = 7;
    private static final int MAX_DEPTH = 9;
    private static final int MAX_CHILD_REQUESTS = 64;
    private static final long MAX_SCAN_MS = 180;
    private static final Set<String> PAID = Set.of("实付金额", "实付", "支付金额", "付款金额", "转账金额");
    private static final Set<String> OTHER = Set.of("余额", "账户余额", "零钱余额", "可用余额", "剩余余额",
        "优惠", "优惠金额", "原价", "折扣", "立减", "手续费", "服务费");
    private static final Pattern NUMBER = Pattern.compile("[0-9]{1,9}[.．][0-9]{2}");
    private static final Pattern MONEY = Pattern.compile("(?:[¥￥]\\s*([0-9]{1,9}[.．][0-9]{2})|([0-9]{1,9}[.．][0-9]{2})\\s*元)");
    private static final Pattern LABELED = Pattern.compile("([\\p{IsHan}]{1,12})\\s*[:：]?\\s*[¥￥]?\\s*([0-9]{1,9}[.．][0-9]{2})\\s*元?");
    private static final Pattern PRICE_FRAGMENT = Pattern.compile("[0-9]+[.．][0-9]{2}");

    record Amount(long cents, String role, String resourceId, int successDepth, int amountDepth,
                  String position, String attribute, String evidence) {}
    record Result(Amount amount, boolean blocked, int requests, long elapsedMs, String geometry) {}
    private record Leaf(AccessibilityNodeInfo node, AccessibilityNodeInfo parent, int siblings, int depth,
                        Rect bounds, String text, boolean anchorAligned, String attribute) {}
    private record Price(long cents, Leaf leaf) {}

    static Result locate(AccessibilityNodeInfo root, AccessibilityNodeInfo success, String owner, int window) {
        long started = SystemClock.uptimeMillis();
        if (!safe(success, owner, window)) return new Result(null, true, 0, 0, "anchor_unavailable");
        var anchor = bounds(success);
        var screen = bounds(root);
        if (anchor.isEmpty() || screen.isEmpty()) return new Result(null, true, 0, 0, "empty_bounds");
        var scope = success.getParent(0);
        int successDepth = 1;
        if (!safe(scope, owner, window)) return new Result(null, true, 0, 0, "parent_unavailable");
        while (!root.equals(scope) && successDepth < MAX_ANCESTORS) {
            var parent = scope.getParent(0);
            if (!safe(parent, owner, window)) break;
            scope = parent;
            successDepth++;
        }
        // The band follows the success label and the window size, independent of display coordinates.
        var area = new Rect(screen.left, Math.max(screen.top, anchor.top - anchor.height()),
            screen.right, Math.min(screen.bottom, anchor.bottom + Math.max(anchor.height() * 6, screen.height() / 3)));
        var search = new Search(owner, window, anchor, area, screen.width(), started + MAX_SCAN_MS);
        search.visit(scope, null, 0, 0);
        return search.choose(successDepth, started);
    }

    private static final class Search {
        final String owner;
        final int window;
        final Rect anchor, area;
        final int alignment;
        final long deadline;
        final List<Leaf> leaves = new ArrayList<>();
        int requests;
        boolean limited;

        Search(String owner, int window, Rect anchor, Rect area, int width, long deadline) {
            this.owner = owner;
            this.window = window;
            this.anchor = anchor;
            this.area = area;
            this.alignment = width / 4;
            this.deadline = deadline;
        }

        void visit(AccessibilityNodeInfo node, AccessibilityNodeInfo parent, int siblings, int depth) {
            if (!safe(node, owner, window)) return;
            var rect = bounds(node);
            if (!Rect.intersects(rect, area)) return;
            int children = node.getChildCount();
            if (children == 0 && area.contains(rect)) {
                CharSequence text = node.getText();
                String attribute = text == null ? "description" : "text";
                if (text == null) text = node.getContentDescription();
                if (text != null && text.length() <= 32) {
                    String value = text.toString().replace('\u00a0', ' ').replace('\u202f', ' ').strip();
                    if (!value.isEmpty()) leaves.add(new Leaf(node, parent, siblings, depth, rect, value,
                        Math.abs(rect.centerX() - anchor.centerX()) <= alignment, attribute));
                }
            }
            for (int i = 0; i < children; i++) {
                if (requests >= MAX_CHILD_REQUESTS || depth >= MAX_DEPTH || SystemClock.uptimeMillis() > deadline) {
                    limited = true;
                    return;
                }
                requests++;
                visit(node.getChild(i, 0), node, children, depth + 1);
            }
        }

        Result choose(int successDepth, long started) {
            var paid = new ArrayList<Price>();
            var currency = new ArrayList<Price>();
            boolean unresolved = false;
            for (var leaf : leaves) {
                String text = leaf.text();
                var labeled = LABELED.matcher(text);
                if (labeled.matches()) {
                    String label = labeled.group(1);
                    if (PAID.contains(label)) paid.add(new Price(cents(labeled.group(2)), leaf));
                    else if (!OTHER.contains(label)) unresolved = true;
                    continue;
                }
                if (OTHER.contains(text) || PAID.contains(text)) {
                    // A labeled value must be isolated in the same two-child row.
                    var sibling = sibling(leaf);
                    if (sibling == null || numeric(sibling.text()) == null) unresolved = true;
                    continue;
                }
                String number = numeric(text);
                if (number == null) {
                    if (PRICE_FRAGMENT.matcher(text).find()) unresolved = true;
                    continue;
                }
                var sibling = sibling(leaf);
                String companion = sibling == null ? "" : sibling.text();
                if (OTHER.contains(companion)) continue;
                if (PAID.contains(companion)) {
                    paid.add(new Price(cents(number), leaf));
                } else if (MONEY.matcher(text).matches() || "¥".equals(companion) || "￥".equals(companion)) {
                    if (leaf.anchorAligned() && leaf.bounds().centerY() >= anchor.centerY())
                        currency.add(new Price(cents(number), leaf));
                    else unresolved = true;
                } else {
                    unresolved = true;
                }
            }
            long elapsed = SystemClock.uptimeMillis() - started;
            String geometry = "anchor=" + anchor.toShortString() + " area=" + area.toShortString() + " leaves=" + leaves.size();
            if (limited || paid.size() > 1 || paid.isEmpty() && (currency.size() > 1 || unresolved))
                return new Result(null, true, requests, elapsed, geometry);
            List<Price> accepted = paid.isEmpty() ? currency : paid;
            if (accepted.isEmpty() || accepted.get(0).cents() <= 0) return new Result(null, false, requests, elapsed, geometry);
            var price = accepted.get(0);
            var leaf = price.leaf();
            String rawId = leaf.node().getViewIdResourceName();
            String id = rawId != null && rawId.startsWith(owner + ":id/")
                    && rawId.substring(owner.length() + 4).matches("[A-Za-z0-9_]{1,80}") ? rawId : "none";
            String role = "android.widget.TextView".contentEquals(String.valueOf(leaf.node().getClassName()))
                ? "TextView" : "other_leaf";
            String position = leaf.bounds().centerY() >= anchor.centerY() ? "below" : "above";
            return new Result(new Amount(price.cents(), role, id, successDepth, leaf.depth(), position,
                leaf.attribute(), paid.isEmpty() ? "single_currency" : "paid_label"),
                false, requests, elapsed, geometry);
        }

        Leaf sibling(Leaf leaf) {
            if (leaf.siblings() != 2 || leaf.parent() == null) return null;
            for (var other : leaves) {
                if (leaf != other && leaf.parent().equals(other.parent())) return other;
            }
            return null;
        }
    }

    private static String numeric(String text) {
        if (NUMBER.matcher(text).matches()) return text;
        var match = MONEY.matcher(text);
        if (!match.matches()) return null;
        return match.group(1) != null ? match.group(1) : match.group(2);
    }

    private static long cents(String number) {
        return new BigDecimal(number.replace('．', '.')).movePointRight(2).longValueExact();
    }

    private static Rect bounds(AccessibilityNodeInfo node) {
        var rect = new Rect();
        node.getBoundsInScreen(rect);
        return rect;
    }

    private static boolean safe(AccessibilityNodeInfo node, String owner, int window) {
        return node != null && node.getWindowId() == window && node.getPackageName() != null
            && owner.contentEquals(node.getPackageName()) && node.isVisibleToUser()
            && !node.isEditable() && !node.isPassword() && !node.isAccessibilityDataSensitive();
    }
}
