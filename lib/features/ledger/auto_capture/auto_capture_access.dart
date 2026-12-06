import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract interface class AutoCaptureAccess {
  static const AutoCaptureAccess current = _AndroidAutoCaptureAccess();

  bool get supported;
  Future<void> openSettings();
  Future<void> enable(bool enabled);
}

class _AndroidAutoCaptureAccess implements AutoCaptureAccess {
  const _AndroidAutoCaptureAccess();

  static const _channel = MethodChannel('dailylife/ledger');

  @override
  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> openSettings() async {
    if (!supported) throw UnsupportedError('此平台不支持自动记账');
    await _channel.invokeMethod<void>('openSettings');
  }

  @override
  Future<void> enable(bool enabled) async {
    if (!supported) throw UnsupportedError('此平台不支持自动记账');
    await _channel.invokeMethod<void>('enable', enabled);
  }
}
