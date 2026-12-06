import 'package:flutter/services.dart';

import 'ledger_entry.dart';

class LedgerSnapshot {
  LedgerSnapshot(Map<Object?, Object?> data)
    : enabled = data['enabled'] == true,
      granted = data['granted'] == true,
      connected = data['connected'] == true,
      captureMode = data['captureMode'] as String? ?? 'notification',
      accessibilitySupported = data['accessibilitySupported'] == true,
      accessibilityGranted = data['accessibilityGranted'] == true,
      accessibilityConnected = data['accessibilityConnected'] == true,
      lastAccessibilityEvent = data['lastAccessibilityEvent'] as int? ?? 0,
      batteryExempt = data['batteryExempt'] == true,
      sawWechatSummary = data['sawWechatSummary'] == true,
      latestWechatDiagnostic = data['latestWechatDiagnostic'] as Map?,
      entries = (data['entries'] as List<Object?>)
          .cast<Map<Object?, Object?>>()
          .map((row) {
            final type = row['type'] as String?;
            return PreviewEntry(
              row['name'] as String,
              row['cents'] as int,
              DateTime.fromMillisecondsSinceEpoch(row['occurredAt'] as int),
              row['category'] as String? ?? '其他',
              type: type == null ? null : EntryType.values.byName(type),
              pending: row['pending'] == true,
              id: row['id'] as int,
              source: row['source'] as String,
              reason: row['reason'] as String?,
              usesPostTime: row['usesPostTime'] == true,
              allowance: row['allowance'] == true,
              officialStatus: row['officialStatus'] as String?,
            );
          })
          .toList();

  final bool enabled, granted, connected, sawWechatSummary;
  final String captureMode;
  final bool accessibilitySupported,
      accessibilityGranted,
      accessibilityConnected,
      batteryExempt;
  final int lastAccessibilityEvent;
  final Map? latestWechatDiagnostic;
  final List<PreviewEntry> entries;
}

class LocalLedger {
  const LocalLedger();
  static const _channel = MethodChannel('dailylife/ledger');

  Future<void> openAccessibility() =>
      _channel.invokeMethod<void>('accessibilitySettings');
  Future<void> setCaptureMode(String mode) =>
      _channel.invokeMethod<void>('captureMode', mode);
  Future<List<Object?>> trialCandidates() async =>
      await _channel.invokeListMethod<Object?>('trialCandidates') ?? [];

  Future<LedgerSnapshot> read() async => LedgerSnapshot(
    (await _channel.invokeMapMethod<Object?, Object?>('state'))!,
  );
  Future<void> add(PreviewEntry entry) => _channel.invokeMethod('add', {
    'id': entry.id,
    'name': entry.name,
    'cents': entry.cents,
    'type': entry.type!.name,
    'occurredAt': entry.date.millisecondsSinceEpoch,
    'allowance': entry.allowance,
    'category': entry.category,
  });
  Future<void> delete(PreviewEntry entry) =>
      _channel.invokeMethod('delete', {'id': entry.id!});
  Future<void> review(PreviewEntry entry, EntryType? type) =>
      _channel.invokeMethod('review', {'id': entry.id!, 'type': type?.name});
}
