import 'package:daily_life/app/daily_life.dart';
import 'package:daily_life/features/ledger/ledger_entry.dart';
import 'package:daily_life/features/ledger/monthly_ledger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('月度余额允许负数，且进度条保持有效范围', () {
    final date = DateTime(2026, 11, 8);
    final entries = [
      PreviewEntry(
        '生活费',
        500,
        date,
        '其他',
        type: EntryType.income,
        allowance: true,
      ),
      PreviewEntry('消费', 900, date, '其他'),
      PreviewEntry('待确认', 100, date, '其他', pending: true),
      PreviewEntry('转账', 300, date, '其他', type: EntryType.transfer),
    ];
    final month = MonthlyLedger(date, entries);
    expect(month.allowanceBalance, -400);
    expect(month.allowanceUsage, 1);
    expect(money(month.allowanceBalance), '¥-4.00');
    final refunds = MonthlyLedger(date, [
      ...entries,
      PreviewEntry('退款', 1000, date, '其他', type: EntryType.refund),
    ]);
    expect(refunds.allowanceBalance, 600);
    expect(refunds.allowanceUsage, 0);
    expect(MonthlyLedger(DateTime(2026, 12), entries).allowanceTotal, 0);
  });

  testWidgets('生活费支持新增、修改、删除及查看其它月份', (tester) async {
    Finder control(String key) => find.byKey(ValueKey(key));
    tester.view.physicalSize = const Size(440, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const DailyLife(preview: true));
    await tester.pumpAndSettle();
    await tester.tap(control('nav.ledger'));
    await tester.pumpAndSettle();
    expect(find.text('尚未添加生活费'), findsOneWidget);

    Future<void> save(String amount) async {
      await tester.enterText(control('entry.amount'), amount);
      await tester.tap(control('entry.save'));
      await tester.pumpAndSettle();
    }

    await tester.tap(control('allowance.add'));
    await tester.pumpAndSettle();
    expect(find.textContaining('到账日期'), findsOneWidget);
    await save('2000');
    expect(find.text('¥1946.00'), findsOneWidget);
    await tester.tap(control('allowance.add'));
    await tester.pumpAndSettle();
    await save('500');
    expect(find.text('¥2446.00'), findsOneWidget);
    await tester.tap(control('allowance.manage'));
    await tester.pumpAndSettle();
    await tester.tap(control('allowance.record.2'));
    await tester.pumpAndSettle();
    await save('600');
    expect(find.text('¥2546.00'), findsOneWidget);
    await tester.tap(control('allowance.record.2'));
    await tester.pumpAndSettle();
    await tester.tap(control('entry.delete'));
    await tester.pumpAndSettle();
    await tester.tap(control('entry.delete.confirm'));
    await tester.pumpAndSettle();
    expect(find.text('¥1946.00'), findsOneWidget);
    await tester.tap(control('allowance.previousMonth'));
    await tester.pumpAndSettle();
    expect(find.text('尚未添加生活费'), findsOneWidget);
    expect(find.text('¥1946.00'), findsNothing);
  });
}
