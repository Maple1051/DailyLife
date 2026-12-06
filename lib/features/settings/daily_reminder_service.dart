import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract interface class DailyReminderService {
  static const DailyReminderService current = _AndroidDailyReminderService();

  bool get supported;
  Future<Map<Object?, Object?>?> read();
  Future<void> save(String kind, bool enabled, int minute);
  Future<void> openSettings();
  Future<void> openChannelSettings();
  Future<void> preview();
  Future<void> openExactSettings();
}

class _AndroidDailyReminderService implements DailyReminderService {
  const _AndroidDailyReminderService();

  static const _channel = MethodChannel('dailylife/reminders');

  @override
  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<Map<Object?, Object?>?> read() =>
      _channel.invokeMapMethod<Object?, Object?>('state');

  @override
  Future<void> save(String kind, bool enabled, int minute) =>
      _channel.invokeMethod<void>('save', {
        'kind': kind,
        'enabled': enabled,
        'minute': minute,
      });

  @override
  Future<void> openSettings() => _channel.invokeMethod<void>('openSettings');

  @override
  Future<void> openChannelSettings() =>
      _channel.invokeMethod<void>('openChannelSettings');

  @override
  Future<void> preview() => _channel.invokeMethod<void>('preview');

  @override
  Future<void> openExactSettings() =>
      _channel.invokeMethod<void>('openExactSettings');
}
