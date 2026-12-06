package com.dailylife.daily_life.payments

import android.content.Context

object TransactionIntake {
    private fun settings(context: Context) = context.getSharedPreferences("ledger_settings", Context.MODE_PRIVATE)
    internal fun mode(context: Context) = settings(context).getString("capture_mode", "notification") ?: "notification"
    internal fun setMode(context: Context, value: String) {
        require(value in setOf("notification", "trial", "automatic"))
        require(value == "notification" || android.os.Build.VERSION.SDK_INT >= 34)
        check(settings(context).edit().putString("capture_mode", value).commit())
    }

    @JvmStatic fun accessibilityEnabled(context: Context): Boolean = LedgerRuntime.enabled(context) && mode(context) != "notification"

    @JvmStatic fun transfer(context: Context, event: String, cents: Long, resultAmount: Boolean) {
        val now = System.currentTimeMillis()
        LedgerRuntime.run(context) { ledger ->
            if (accessibilityEnabled(context)) {
                val fields = PaymentFields("转账", cents, "微信好友转账 · 转出", null, null, null)
                submit(context, ledger, PaymentChannel.WECHAT, fields, event, now, fromScreen = true,
                    trialOnly = !resultAmount)
            }
        }
    }

    internal fun submit(context: Context, ledger: LocalLedger, channel: PaymentChannel, fields: PaymentFields,
                        key: String, posted: Long, reconcileOnly: Boolean = false, fromScreen: Boolean = false,
                        trialOnly: Boolean = false) {
        val current = mode(context)
        val cents = fields.cents ?: return
        if (current == "trial" || trialOnly) {
            if (!reconcileOnly) TrialStore(context).use {
                it.submit(if (fromScreen) "无障碍" else "通知", TrialStore.digest("${channel.name}:$key:$posted"),
                    posted, cents, if (fromScreen || fields.type == "消费") "out" else "unknown",
                    fields.type, if (fromScreen) "支付成功" else "通知识别")
            }
            return
        }
        val combined = current == "automatic" && channel == PaymentChannel.WECHAT
        val review = combined && !fromScreen && fields.type in setOf("转账", "红包")
        ledger.capture(channel, fields, if (fromScreen) "screen:$key" else key, posted, reconcileOnly,
            if (fromScreen) "screen" else "notification", channel == PaymentChannel.WECHAT, review)
    }
}
