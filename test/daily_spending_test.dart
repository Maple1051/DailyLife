import 'package:daily_life/features/ledger/ledger_entry.dart';
import 'package:daily_life/features/ledger/monthly_ledger.dart';
import 'package:daily_life/features/statistics/daily_spending.dart';
import 'package:daily_life/features/statistics/spending_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('单日柱宽有限且保持居中', (tester) async {
    final day = SpendingDay(1)..expense = 2271;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SpendingChart(month: 12, days: [day])),
      ),
    );
    final lane = find.byKey(const ValueKey('chart.day.1'));
    final bar = find.descendant(of: lane, matching: find.byType(DecoratedBox));
    expect(tester.getSize(bar).width, closeTo(24, 0.01));
    expect(tester.getCenter(bar).dx, closeTo(tester.getCenter(lane).dx, 0.01));
    await tester.tap(lane);
    await tester.pump();
    expect(find.text('12月1日 · 净支出 ¥22.71'), findsOneWidget);
  });

  testWidgets('消费趋势排除未来、保留空白日并展示负净支出', (tester) async {
    final month = DateTime(2026, 12);
    final ledger = MonthlyLedger(month, [
      PreviewEntry('支出', 600, month, '其他'),
      PreviewEntry(
        '退款',
        500,
        DateTime(2026, 12, 2),
        '其他',
        type: EntryType.refund,
      ),
      PreviewEntry('未来', 9900, DateTime(2026, 12, 4), '其他'),
      PreviewEntry('待确认', 500, month, '其他', pending: true),
    ]);
    final summary = DailySpending(month, DateTime(2026, 12, 3), ledger);
    expect(summary.average, 200);
    expect(summary.peak, 600);
    expect(summary.days.map((day) => day.net), [600, -500, 0]);
    expect(DailySpending(month, DateTime(2027), ledger).days.length, 31);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SpendingChart(month: 12, days: summary.days)),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('chart.day.2')));
    await tester.pumpAndSettle();
    expect(find.text('12月2日 · 净支出 ¥-5.00'), findsOneWidget);
  });
}
