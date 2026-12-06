import 'package:daily_life/features/ledger/auto_capture/payment_probe_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('mocked listener result displays amount and clears on stop', (
    tester,
  ) async {
    const channel = MethodChannel('dailylife/payment_probe');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? selected;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'start':
          selected = call.arguments as String;
        case 'stop':
          selected = null;
        case 'state':
          return {
            'granted': true,
            'connected': true,
            'channel': selected,
            'result': selected == null ? null : {'cents': 1, 'type': '消费'},
          };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: PaymentProbeDialog())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试微信'));
    await tester.pumpAndSettle();
    expect(find.text('金额：¥0.01'), findsOneWidget);
    expect(find.text('交易时间：未识别'), findsOneWidget);
    await tester.tap(find.text('结束测试并清除结果'));
    await tester.pumpAndSettle();
    expect(find.text('金额：¥0.01'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
