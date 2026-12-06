package com.dailylife.daily_life.payments

import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class PaymentProbeBridge(private val activity: FlutterActivity, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "dailylife/payment_probe").setMethodCallHandler { call, reply ->
            when (call.method) {
                "state" -> {
                    val granted = hasPaymentNotificationAccess(activity)
                    if (!granted) PaymentProbe.stop()
                    reply.success(PaymentProbe.state() + ("granted" to granted))
                }
                "openSettings" -> try {
                    activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    reply.success(null)
                } catch (_: ActivityNotFoundException) {
                    reply.error("settings_unavailable", "无法打开通知使用权设置", null)
                }
                "start" -> {
                    val target = PaymentChannel.entries.firstOrNull { it.name == call.arguments }
                    if (!hasPaymentNotificationAccess(activity) || !PaymentProbe.connected || target == null) {
                        reply.error("probe_unavailable", "需要先授权并等待系统连接", null)
                    } else {
                        PaymentProbe.start(target)
                        reply.success(null)
                    }
                }
                "stop" -> { PaymentProbe.stop(); reply.success(null) }
                else -> reply.notImplemented()
            }
        }
    }

}

internal fun hasPaymentNotificationAccess(context: Context): Boolean {
        val component = ComponentName(context, PaymentNotificationListener::class.java)
        if (Build.VERSION.SDK_INT >= 27) {
            return context.getSystemService(NotificationManager::class.java)
                .isNotificationListenerAccessGranted(component)
        }
        return Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
            ?.split(':')?.any { ComponentName.unflattenFromString(it) == component } == true
}
