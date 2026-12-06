import 'package:flutter/services.dart';

class PaymentProbeState {
  PaymentProbeState(Map<Object?, Object?> data)
    : granted = data['granted'] == true,
      connected = data['connected'] == true,
      channel = data['channel'] as String?,
      result = (data['result'] as Map<Object?, Object?>?)
          ?.cast<String, Object?>();

  final bool granted, connected;
  final String? channel;
  final Map<String, Object?>? result;
}

class PaymentProbeClient {
  const PaymentProbeClient();

  static const _bridge = MethodChannel('dailylife/payment_probe');

  Future<PaymentProbeState> state() async => PaymentProbeState(
    await _bridge.invokeMapMethod<Object?, Object?>('state') ?? {},
  );

  Future<void> openSettings() => _bridge.invokeMethod<void>('openSettings');
  Future<void> start(String channel) =>
      _bridge.invokeMethod<void>('start', channel);
  Future<void> stop() => _bridge.invokeMethod<void>('stop');
}
