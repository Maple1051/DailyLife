package com.dailylife.daily_life

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.concurrent.Executors

internal enum class ReminderKind(val code: Int, val defaultHour: Int) {
    MORNING(61, 8), EVENING(62, 21)
}

internal object DailyReminders {
    private const val CHANNEL = "daily_plan"
    private const val PREFIX = "com.dailylife.daily_life.reminder."
    private fun prefs(context: Context) = context.getSharedPreferences("daily_reminders", Context.MODE_PRIVATE)
    private fun alarm(context: Context) = context.getSystemService(AlarmManager::class.java)
    private fun notifications(context: Context) = context.getSystemService(NotificationManager::class.java)

    fun available(context: Context): Boolean = notifications(context).areNotificationsEnabled() &&
        (Build.VERSION.SDK_INT < 26 ||
            notifications(context).getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE) &&
        (Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)

    fun exactAllowed(context: Context): Boolean =
        Build.VERSION.SDK_INT < 31 || alarm(context).canScheduleExactAlarms()

    fun state(context: Context): Map<String, Any> {
        val preferences = prefs(context)
        return mapOf("allowed" to available(context), "exactAllowed" to exactAllowed(context)) +
            ReminderKind.entries.associate { kind ->
            kind.name to mapOf(
                "enabled" to preferences.getBoolean("${kind.name}.enabled", false),
                "minute" to preferences.getInt("${kind.name}.minute", kind.defaultHour * 60),
                "nextAt" to preferences.getLong("${kind.name}.trigger", 0),
                "lastAt" to preferences.getLong("${kind.name}.lastAt", 0),
                "lastResult" to preferences.getString("${kind.name}.lastResult", "").orEmpty(),
            )
        }
    }

    @Synchronized
    fun save(context: Context, kind: ReminderKind, enabled: Boolean, minute: Int) {
        require(minute in 0..1439)
        prefs(context).edit().putBoolean("${kind.name}.enabled", enabled)
            .putInt("${kind.name}.minute", minute).apply()
        schedule(context, kind)
    }

    @Synchronized
    fun restore(context: Context) {
        ReminderKind.entries.forEach { schedule(context, it) }
    }

    private fun intent(context: Context, kind: ReminderKind) =
        Intent(context, DailyReminderReceiver::class.java).setAction(PREFIX + kind.name)

    private fun schedule(context: Context, kind: ReminderKind) {
        val preferences = prefs(context)
        val triggerKey = "${kind.name}.trigger"
        val base = intent(context, kind)
        if (!preferences.getBoolean("${kind.name}.enabled", false)) {
            PendingIntent.getBroadcast(context, kind.code, base,
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)?.let {
                alarm(context).cancel(it)
                it.cancel()
            }
            notifications(context).cancel(kind.code)
            preferences.edit().remove(triggerKey).apply()
            return
        }
        val minute = preferences.getInt("${kind.name}.minute", kind.defaultHour * 60)
        val now = Calendar.getInstance()
        val midnight = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }
        fun timeAt(dayOffset: Int): Long = (midnight.clone() as Calendar).apply {
            add(Calendar.DAY_OF_MONTH, dayOffset)
            set(Calendar.HOUR_OF_DAY, minute / 60)
            set(Calendar.MINUTE, minute % 60)
        }.timeInMillis
        val today = timeAt(0)
        val trigger = if (today > now.timeInMillis) today else timeAt(1)
        val token = PendingIntent.getBroadcast(context, kind.code, base.putExtra("trigger", trigger),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        alarm(context).cancel(token)
        preferences.edit().putLong(triggerKey, trigger).apply()
        scheduleAlarm(context, trigger, token)
    }

    fun schedulePreview(context: Context) {
        check(available(context))
        val event = Intent(context, DailyReminderReceiver::class.java).setAction(PREFIX + "PREVIEW")
        val token = PendingIntent.getBroadcast(context, 63, event,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        scheduleAlarm(context, System.currentTimeMillis() + 15000L, token)
    }

    private fun scheduleAlarm(context: Context, trigger: Long, token: PendingIntent) {
        val manager = alarm(context)
        if (exactAllowed(context)) {
            try {
                manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, trigger, token)
                return
            } catch (_: SecurityException) {
                // Access can change between the permission check and scheduling.
            }
        }
        manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, trigger, token)
    }

    fun eveningNeeded(context: Context, day: String): Boolean =
        TaskDatabase(context).use { db -> db.list(day, onlyDay = true).any { it["done"] != true } }

    fun hasScheduledIntent(context: Context, kind: ReminderKind): Boolean =
        PendingIntent.getBroadcast(context, kind.code, intent(context, kind),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE) != null

    @Synchronized
    fun deliver(context: Context, event: Intent) {
        if (event.action == PREFIX + "PREVIEW") {
            if (available(context)) post(context, 63, "锁屏提醒测试", "这是一条每日计划测试提醒。")
            return
        }
        val kind = ReminderKind.entries.firstOrNull { event.action == PREFIX + it.name } ?: return
        val trigger = event.getLongExtra("trigger", 0)
        val preferences = prefs(context)
        if (trigger == 0L || trigger != preferences.getLong("${kind.name}.trigger", 0) ||
            !preferences.getBoolean("${kind.name}.enabled", false)) return
        if (trigger > System.currentTimeMillis()) return
        schedule(context, kind)
        val firedDay = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.ROOT)
            .format(java.util.Date(trigger))
        val morning = kind == ReminderKind.MORNING
        val result = when {
            firedDay != TaskDates.today() -> "系统延迟触发，已跨日"
            !available(context) -> "系统通知已关闭"
            !morning && !eveningNeeded(context, firedDay) -> "当天没有未完成任务"
            else -> {
                post(context, kind.code, if (morning) "早间计划提醒" else "晚间完成提醒",
                    if (morning) "安排或查看今天的三件事。" else "看看今天还有哪些事没有完成。")
                "已提交到系统通知"
            }
        }
        preferences.edit().putLong("${kind.name}.lastAt", System.currentTimeMillis())
            .putString("${kind.name}.lastResult", result).apply()
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT >= 26) {
            notifications(context).createNotificationChannel(NotificationChannel(CHANNEL, "每日计划", NotificationManager.IMPORTANCE_DEFAULT))
        }
    }

    fun openChannelSettings(context: Context) {
        if (Build.VERSION.SDK_INT >= 26) {
            ensureChannel(context)
            val channel = Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, CHANNEL)
            try {
                context.startActivity(channel)
                return
            } catch (_: android.content.ActivityNotFoundException) {
                // Some system variants only expose application settings.
            }
        }
        context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)))
    }

    private fun post(context: Context, id: Int, title: String, message: String) {
        val manager = notifications(context)
        ensureChannel(context)
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL)
            else Notification.Builder(context)
        val open = PendingIntent.getActivity(context, 60, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        manager.notify(id, builder
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setSmallIcon(android.R.drawable.ic_menu_today)
            .setContentTitle(title)
            .setContentText(message)
            .setContentIntent(open).setAutoCancel(true).build())
    }
}

class DailyReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        worker.execute {
            try {
                when (intent.action) {
                    Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
                    Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED ->
                        DailyReminders.restore(context)
                    AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED ->
                        if (DailyReminders.exactAllowed(context)) DailyReminders.restore(context)
                    else -> DailyReminders.deliver(context, intent)
                }
            } finally {
                pending.finish()
            }
        }
    }
    private companion object { val worker = Executors.newSingleThreadExecutor() }
}

internal class ReminderBridge(activity: FlutterActivity, messenger: BinaryMessenger) {
    init {
        val automation = activity.packageName == "com.dailylife.daily_life.automation" &&
            activity.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0
        DailyReminders.restore(activity)
        MethodChannel(messenger, "dailylife/reminders").setMethodCallHandler { call, reply ->
            try {
                when (call.method) {
                    "state" -> reply.success(DailyReminders.state(activity))
                    "preview" -> {
                        DailyReminders.schedulePreview(activity)
                        reply.success(null)
                    }
                    "save" -> {
                        val kind = ReminderKind.valueOf(call.argument<String>("kind")!!)
                        val enabled = call.argument<Boolean>("enabled") == true
                        DailyReminders.save(activity, kind, enabled, call.argument<Int>("minute")!!)
                        if (!automation && enabled && Build.VERSION.SDK_INT >= 33 &&
                            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 610)
                        }
                        reply.success(DailyReminders.state(activity))
                    }
                    "openSettings" -> {
                        activity.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName))
                        reply.success(null)
                    }
                    "openChannelSettings" -> {
                        DailyReminders.openChannelSettings(activity)
                        reply.success(null)
                    }
                    "openExactSettings" -> {
                        if (Build.VERSION.SDK_INT >= 31 && !automation) {
                            activity.startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                Uri.fromParts("package", activity.packageName, null)))
                        }
                        reply.success(null)
                    }
                    "testEvening" -> {
                        if (automation) {
                            reply.success(DailyReminders.eveningNeeded(activity, call.arguments as String))
                        } else reply.notImplemented()
                    }
                    "testScheduled" -> {
                        if (automation) reply.success(DailyReminders.hasScheduledIntent(
                            activity, ReminderKind.valueOf(call.arguments as String),
                        )) else reply.notImplemented()
                    }
                    else -> reply.notImplemented()
                }
            } catch (_: Exception) {
                reply.error("reminder_error", "无法更新每日提醒", null)
            }
        }
    }
}
