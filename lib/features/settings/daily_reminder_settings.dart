import 'package:flutter/material.dart';

import 'daily_reminder_service.dart';

class DailyReminderSettings extends StatefulWidget {
  const DailyReminderSettings({super.key});

  @override
  State<DailyReminderSettings> createState() => _DailyReminderSettingsState();
}

class _DailyReminderSettingsState extends State<DailyReminderSettings>
    with WidgetsBindingObserver {
  static const service = DailyReminderService.current;
  Map<Object?, Object?>? state;
  bool busy = false;
  String? error;
  bool get remindersEnabled =>
      state?.values.whereType<Map>().any((item) => item['enabled'] == true) ??
      false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState value) {
    if (value == AppLifecycleState.resumed) load();
  }

  Future<void> load() async {
    if (!service.supported) return;
    try {
      final value = await service.read();
      if (mounted) {
        setState(() {
          state = value;
          error = null;
        });
      }
    } on Exception {
      if (mounted) setState(() => error = '无法读取每日提醒');
    }
  }

  Future<void> save(String kind, bool enabled, int minute) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await service.save(kind, enabled, minute);
      await load();
    } on Exception {
      if (mounted) setState(() => error = '无法保存每日提醒');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget reminder(String kind, String title) {
    final settings = state![kind] as Map<Object?, Object?>;
    final enabled = settings['enabled'] as bool;
    final minutes = settings['minute'] as int;
    final time = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
    final next = settings['nextAt'] as int? ?? 0;
    final last = settings['lastAt'] as int? ?? 0;
    String formatAt(int millis) {
      final date = DateTime.fromMillisecondsSinceEpoch(millis);
      return '${MaterialLocalizations.of(context).formatShortDate(date)} '
          '${TimeOfDay.fromDateTime(date).format(context)}';
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton(
            onPressed: busy
                ? null
                : () async {
                    final selected = await showTimePicker(
                      context: context,
                      initialTime: time,
                    );
                    if (selected != null && mounted) {
                      await save(
                        kind,
                        enabled,
                        selected.hour * 60 + selected.minute,
                      );
                    }
                  },
            child: Text(time.format(context)),
          ),
          if (enabled && next > 0) Text('下次计划 ${formatAt(next)}'),
          if (enabled && last > 0)
            Text('上次触发 ${formatAt(last)} · ${settings['lastResult']}'),
        ],
      ),
      trailing: Switch(
        value: enabled,
        onChanged: busy ? null : (value) => save(kind, value, minutes),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('每日提醒', style: Theme.of(context).textTheme.titleLarge),
      if (!service.supported) const Text('此平台暂未支持每日提醒'),
      if (state != null) ...[
        reminder('MORNING', '早间计划提醒'),
        reminder('EVENING', '晚间完成提醒'),
        TextButton.icon(
          icon: const Icon(Icons.notifications_outlined),
          label: const Text('15 秒后测试锁屏提醒'),
          onPressed: state!['allowed'] != true
              ? null
              : () async {
                  try {
                    await service.preview();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          state?['exactAllowed'] == true
                              ? '测试已安排，请现在锁屏。'
                              : '测试已安排，请现在锁屏。系统可能延后发送。',
                        ),
                      ),
                    );
                  } on Exception {
                    if (mounted) setState(() => error = '无法安排测试提醒');
                  }
                },
        ),
        TextButton.icon(
          icon: const Icon(Icons.lock_outline),
          label: const Text('锁屏通知设置'),
          onPressed: () async {
            try {
              await service.openChannelSettings();
            } on Exception {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('请在系统设置中搜索「锁屏通知」')),
                );
              }
            }
          },
        ),
        if (state!['allowed'] != true)
          TextButton(
            onPressed: () async {
              try {
                await service.openSettings();
              } on Exception {
                if (mounted) setState(() => error = '无法打开系统通知设置');
              }
            },
            child: const Text('开启系统通知'),
          ),
        if (remindersEnabled && state!['exactAllowed'] == false) ...[
          const Text('Android 可能延后提醒。开启「闹钟和提醒」后可按设定时间调度。'),
          TextButton(
            onPressed: () async {
              try {
                await service.openExactSettings();
              } on Exception {
                if (mounted) setState(() => error = '无法打开闹钟和提醒设置');
              }
            },
            child: const Text('允许准时提醒'),
          ),
        ],
      ],
      if (error != null) TextButton(onPressed: load, child: Text('$error，重试')),
    ],
  );
}
