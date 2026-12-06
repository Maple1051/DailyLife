import 'package:flutter/material.dart';

import '../ledger/auto_capture/auto_capture_status.dart';
import 'daily_reminder_settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.initialMode,
    required this.onTheme,
    this.onPendingTransactions,
    this.preview = false,
  });
  final ThemeMode initialMode;
  final ValueChanged<ThemeMode> onTheme;
  final VoidCallback? onPendingTransactions;
  final bool preview;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late ThemeMode mode = widget.initialMode;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('设置')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('外观', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        RadioGroup<ThemeMode>(
          groupValue: mode,
          onChanged: (value) {
            if (value == null) return;
            setState(() => mode = value);
            widget.onTheme(value);
          },
          child: const Column(
            children: [
              RadioListTile(
                key: ValueKey('theme.system'),
                value: ThemeMode.system,
                title: Text('跟随系统'),
              ),
              RadioListTile(
                key: ValueKey('theme.light'),
                value: ThemeMode.light,
                title: Text('浅色'),
              ),
              RadioListTile(
                key: ValueKey('theme.dark'),
                value: ThemeMode.dark,
                title: Text('深色'),
              ),
            ],
          ),
        ),
        const Divider(),
        if (!widget.preview)
          ListTile(
            title: const Text('自动记账'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: AutoCaptureStatus()),
              ),
            ),
          ),
        if (!widget.preview && widget.onPendingTransactions != null)
          ListTile(
            title: const Text('待核对交易'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              Navigator.of(context).pop();
              widget.onPendingTransactions?.call();
            },
          ),
        if (!widget.preview) const DailyReminderSettings(),
      ],
    ),
  );
}
