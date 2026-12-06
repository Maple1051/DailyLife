package com.dailylife.daily_life.payments

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

class PaymentNotificationListener : NotificationListenerService() {
    companion object {
        private var lastRequest: Long? = null
        @Volatile var sawWechatSummary = false
            private set
        private val wechatSummary = Regex("""\d+\s*个联系人发来\s*\d+\s*条消息""")
        @Volatile var latestWechatDiagnostic: Map<String, Any>? = null
            private set

        @Synchronized
        fun recover(context: android.content.Context) {
            if (PaymentProbe.connected || !LedgerRuntime.enabled(context) ||
                !hasPaymentNotificationAccess(context)) return
            val now = android.os.SystemClock.elapsedRealtime()
            if (lastRequest?.let { now - it < 5000 } == true) return
            lastRequest = now
            try {
                NotificationListenerService.requestRebind(
                    android.content.ComponentName(context, PaymentNotificationListener::class.java))
            } catch (_: SecurityException) {
                // Access can be revoked after the permission check.
            }
        }
    }
    override fun onListenerConnected() {
        PaymentProbe.connected = true
        if (LedgerRuntime.enabled(this) && hasPaymentNotificationAccess(this)) {
            activeNotifications.orEmpty().forEach { process(it, reconcileOnly = true) }
        }
    }

    override fun onListenerDisconnected() {
        PaymentProbe.connected = false
        PaymentProbe.stop()
        recover(this)
    }

    override fun onDestroy() {
        PaymentProbe.connected = false
        PaymentProbe.stop()
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) = process(sbn)

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        val channel = PaymentChannel.fromPackage(sbn.packageName) ?: return
        if (!LedgerRuntime.enabled(this) || !hasPaymentNotificationAccess(this)) return
        val key = sbn.key
        val posted = sbn.postTime
        LedgerRuntime.run(this) {
            if (LedgerRuntime.enabled(this) && TransactionIntake.mode(this) != "trial") {
                it.releaseNotification(channel, key, posted)
            }
        }
    }

    private fun process(sbn: StatusBarNotification, reconcileOnly: Boolean = false) {
        val channel = PaymentChannel.fromPackage(sbn.packageName) ?: return
        val probing = PaymentProbe.accepts(channel)
        val capturing = LedgerRuntime.enabled(this) && hasPaymentNotificationAccess(this)
        if (!probing && !capturing) return
        val notification = sbn.notification
        fun diagnose(result: String) {
            if (capturing && !reconcileOnly && channel == PaymentChannel.WECHAT) {
                latestWechatDiagnostic = mapOf("time" to sbn.postTime, "result" to result)
            }
        }
        diagnose(when {
            notification.flags and Notification.FLAG_GROUP_SUMMARY != 0 -> "分组摘要，已跳过"
            notification.extras == null -> "系统未提供通知字段"
            else -> "收到通知，正在识别"
        })
        if (notification.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        val extras = notification.extras ?: return
        val lines = buildList {
            for (key in listOf(Notification.EXTRA_TITLE, Notification.EXTRA_TEXT, Notification.EXTRA_BIG_TEXT)) {
                extras.getCharSequence(key)?.toString()?.take(2048)?.let(::add)
            }
            extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)?.take(8)?.forEach {
                add(it.toString().take(512))
            }
        }
        val fields = PaymentParser.parse(channel, lines)
        diagnose(when {
            lines.isEmpty() -> "常用通知字段为空"
            fields == null -> "未匹配支付格式"
            fields.cents == null -> "匹配支付格式，未识别出金额"
            else -> "已识别金额，交给账本处理"
        })
        if (capturing && channel == PaymentChannel.WECHAT &&
            fields?.cents == null && lines.any { wechatSummary.containsMatchIn(it) }) {
            sawWechatSummary = true
        }
        if (fields == null) return
        if (probing) PaymentProbe.record(channel, fields, sbn.postTime)
        if (capturing && fields.cents != null) {
            val key = sbn.key
            val posted = sbn.postTime
            LedgerRuntime.run(this) { ledger ->
                if (LedgerRuntime.enabled(this) && hasPaymentNotificationAccess(this)) {
                    TransactionIntake.submit(this, ledger, channel, fields, key, posted, reconcileOnly)
                }
            }
        }
    }
}
