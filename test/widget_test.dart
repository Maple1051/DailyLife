import 'package:daily_life/app/daily_life.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('窄屏大字号可切换三个页面', (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(const DailyLife(preview: true));
    for (final tab in ['today', 'ledger', 'statistics']) {
      await tester.tap(find.byKey(ValueKey('nav.$tab')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('未提供原生桥接时明确标记自动记账及提醒不可用', (tester) async {
    await tester.pumpWidget(const DailyLife());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('此平台暂未支持每日提醒'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav.ledger')));
    await tester.pumpAndSettle();
    expect(find.text('此平台暂未支持读取支付通知'), findsOneWidget);
    expect(find.byKey(const ValueKey('ledger.capture')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('窄屏下可浏览三个页面、更改主题和月份', (tester) async {
    final expectedToday = DateTime.now().day == 1 ? '¥59.00' : '¥22.50';
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const DailyLife(preview: true));
    await tester.pumpAndSettle();
    expect(find.text('已完成 1 / 3 项'), findsOneWidget);
    expect(find.text('33%'), findsOneWidget);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('外观'))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('记账').last);
    await tester.pumpAndSettle();
    expect(find.text(expectedToday), findsOneWidget);
    await tester.tap(find.text('统计').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('上一月'));
    await tester.pumpAndSettle();
    expect(find.text('本月暂无消费'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('补录退款冲减月净支出', (tester) async {
    await tester.pumpWidget(const DailyLife(preview: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('记账').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('补记'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('entry.kind.refund')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '示例退款');
    await tester.enterText(find.byType(TextField).at(1), '2.50');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('统计').last);
    await tester.pumpAndSettle();
    expect(find.text('退款 ¥7.50'), findsOneWidget);
    expect(find.text('净支出 ¥51.50'), findsOneWidget);
  });

  testWidgets('好友转账只输入金额即可补记，且不计入消费', (tester) async {
    final expectedToday = DateTime.now().day == 1 ? '¥59.00' : '¥22.50';
    await tester.pumpWidget(const DailyLife(preview: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav.ledger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('entry.add')));
    await tester.pumpAndSettle();
    expect(find.text('补记未自动记录的微信好友转账'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('entry.quickTransfer')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('entry.amount')), '9.87');
    await tester.tap(find.byKey(const ValueKey('entry.save')));
    await tester.pumpAndSettle();
    expect(find.text(expectedToday), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('微信好友转账'),
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    expect(find.text('微信好友转账'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nav.statistics')));
    await tester.pumpAndSettle();
    expect(find.text('¥59.00'), findsOneWidget);
    expect(find.text('收入 ¥800.00'), findsOneWidget);
  });
}
