package com.dailylife.daily_life.payments

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

internal object LedgerRuntime {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private fun settings(context: Context) = context.getSharedPreferences("ledger_settings", Context.MODE_PRIVATE)

    fun enabled(context: Context): Boolean = settings(context).getBoolean("capture_enabled", false)

    fun setEnabled(context: Context, enabled: Boolean) {
        check(settings(context).edit().putBoolean("capture_enabled", enabled).commit())
    }

    fun run(context: Context, reply: MethodChannel.Result? = null, operation: (LocalLedger) -> Any?) {
        val app = context.applicationContext
        worker.execute {
            try {
                val value = LocalLedger(app).use(operation)
                if (reply != null) main.post { reply.success(value) }
            } catch (_: Exception) {
                Log.e("DailyLifeLedger", "Local ledger operation failed")
                if (reply != null) main.post { reply.error("ledger_failure", "本地账本操作失败", null) }
            }
        }
    }
}

internal class LedgerBridge(activity: FlutterActivity, messenger: BinaryMessenger) {
    init {
        val context = activity.applicationContext
        fun accessibilityGranted(): Boolean = context.getSystemService(AccessibilityManager::class.java)
            .getEnabledAccessibilityServiceList(-1).any {
                it.resolveInfo.serviceInfo.name == TransferAccessibilityService::class.java.name &&
                    it.resolveInfo.serviceInfo.packageName == context.packageName
            }
        MethodChannel(messenger, "dailylife/ledger").setMethodCallHandler { call, reply ->
            when (call.method) {
                "state" -> LedgerRuntime.run(context, reply) { ledger ->
                    PaymentNotificationListener.recover(context)
                    mapOf("entries" to ledger.list(), "enabled" to LedgerRuntime.enabled(context),
                        "granted" to hasPaymentNotificationAccess(context), "connected" to PaymentProbe.connected,
                        "sawWechatSummary" to PaymentNotificationListener.sawWechatSummary,
                        "latestWechatDiagnostic" to PaymentNotificationListener.latestWechatDiagnostic,
                        "captureMode" to TransactionIntake.mode(context),
                        "accessibilitySupported" to (android.os.Build.VERSION.SDK_INT >= 34),
                        "accessibilityGranted" to accessibilityGranted(),
                        "accessibilityConnected" to TransferAccessibilityService.connected,
                        "lastAccessibilityEvent" to TransferAccessibilityService.lastEventAt,
                        "batteryExempt" to context.getSystemService(android.os.PowerManager::class.java)
                            .isIgnoringBatteryOptimizations(context.packageName))
                }
                "accessibilitySettings" -> {
                    activity.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    reply.success(null)
                }
                "captureMode" -> LedgerRuntime.run(context, reply) {
                    TransactionIntake.setMode(context, call.arguments as String)
                    null
                }
                "trialCandidates" -> LedgerRuntime.run(context, reply) {
                    TrialStore(context).use { store ->
                        store.readableDatabase.rawQuery(
                            "SELECT source,seen,cents,direction,kind,payment,reason FROM candidates ORDER BY id DESC LIMIT 100", null
                        ).use { cursor -> buildList {
                            while (cursor.moveToNext()) add(mapOf("source" to cursor.getString(0), "time" to cursor.getLong(1),
                                "cents" to cursor.getLong(2), "direction" to cursor.getString(3), "kind" to cursor.getString(4),
                                "payment" to cursor.getString(5), "reason" to cursor.getString(6)))
                        } }
                    }
                }
                "openSettings" -> try {
                    activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    reply.success(null)
                } catch (_: android.content.ActivityNotFoundException) {
                    reply.error("settings_unavailable", "无法打开通知使用权设置", null)
                }
                "enable" -> LedgerRuntime.run(context, reply) {
                    val enabled = call.arguments == true
                    require(!enabled || hasPaymentNotificationAccess(context) ||
                        (TransactionIntake.mode(context) != "notification" && accessibilityGranted()))
                    LedgerRuntime.setEnabled(context, enabled)
                    if (enabled) PaymentNotificationListener.recover(context)
                    null
                }
                "add" -> LedgerRuntime.run(context, reply) {
                    it.save(call.argument<Number>("id")?.toLong(), call.argument<String>("name").orEmpty(),
                        call.argument<Number>("cents")?.toLong() ?: 0, call.argument<String>("type").orEmpty(),
                        call.argument<Number>("occurredAt")?.toLong(), call.argument<Boolean>("allowance") == true,
                        call.argument<String>("category") ?: "其他")
                    null
                }
                "delete" -> LedgerRuntime.run(context, reply) {
                    it.delete(requireNotNull(call.argument<Number>("id")).toLong())
                    null
                }
                "review" -> LedgerRuntime.run(context, reply) {
                    it.review(requireNotNull(call.argument<Number>("id")).toLong(), call.argument<String>("type"))
                    null
                }
                else -> reply.notImplemented()
            }
        }
    }
}
