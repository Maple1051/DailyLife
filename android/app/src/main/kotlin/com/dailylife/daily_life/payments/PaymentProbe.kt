package com.dailylife.daily_life.payments

import android.os.SystemClock

internal val PaymentProbe = PaymentProbeSession()

internal class PaymentProbeSession {
    @Volatile var connected = false
    private var deadline = 0L
    private var channel: PaymentChannel? = null
    private var captured: Map<String, Any?>? = null

    fun start(target: PaymentChannel) {
        stop()
        channel = target
        deadline = SystemClock.elapsedRealtime() + 15 * 60 * 1000L
    }

    fun stop() {
        channel = null
        captured = null
        deadline = 0
    }

    fun accepts(target: PaymentChannel): Boolean {
        expire()
        return connected && channel == target
    }

    fun record(target: PaymentChannel, fields: PaymentFields, postedAt: Long) {
        if (!accepts(target) || captured?.get("cents") != null) return
        captured = mapOf(
            "cents" to fields.cents,
            "merchant" to fields.merchant,
            "transactionTime" to fields.transactionTime,
            "transactionIdSuffix" to fields.transactionId?.takeLast(4),
            "type" to fields.type,
            "postedAt" to postedAt,
            "issue" to fields.issue,
        )
    }

    fun state(): Map<String, Any?> {
        expire()
        return mapOf("connected" to connected, "channel" to channel?.name, "result" to captured)
    }

    private fun expire() {
        if (channel != null && SystemClock.elapsedRealtime() >= deadline) stop()
    }
}
