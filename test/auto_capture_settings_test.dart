import 'package:daily_life/features/settings/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('设置中的自动记账页面显示 Android 开关和权限状态', (tester) async {
    const ledger = MethodChannel('dailylife/ledger');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      ledger,
      (_) async => {'entries': [], 'accessibilitySupported': true},
    );
    addTearDown(() => messenger.setMockMethodCallHandler(ledger, null));

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(initialMode: ThemeMode.system, onTheme: (_) {}),
      ),
    );
    await tester.tap(find.text('自动记账'));
    await tester.pumpAndSettle();

    expect(find.text('开启自动记账'), findsOneWidget);
    expect(find.text('自动记账模式'), findsOneWidget);
    expect(find.text('微信无障碍 · 未授权'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
