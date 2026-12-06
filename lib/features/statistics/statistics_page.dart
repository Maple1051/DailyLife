import 'package:flutter/material.dart';

import '../../shared/layout.dart';
import '../../shared/month_picker_button.dart';
import '../ledger/ledger_page.dart';
import '../ledger/monthly_ledger.dart';
import '../today/local_tasks.dart';
import 'daily_spending.dart';
import 'spending_chart.dart';

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({
    super.key,
    required this.today,
    required this.tasks,
    required this.entries,
    this.preview = false,
  });
  final DateTime today;
  final List<Task> tasks;
  final List<PreviewEntry> entries;
  final bool preview;
  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  int offset = 0;

  @override
  Widget build(BuildContext context) {
    final month = DateTime(widget.today.year, widget.today.month + offset);
    final summary = MonthlyLedger(month, widget.entries);
    final expenses = summary.total(EntryType.expense);
    final incomes = summary.total(EntryType.income);
    final refunds = summary.total(EntryType.refund);
    final spending = DailySpending(month, widget.today, summary);
    final todayTasks = widget.tasks.where(
      (task) => widget.preview || DateUtils.isSameDay(task.day, widget.today),
    );
    final done = todayTasks.where((task) => task.done).length;
    final monthTasks = widget.tasks.where(
      (task) => widget.preview
          ? offset == 0
          : task.day?.year == month.year && task.day?.month == month.month,
    );
    final now = DateTime.now();
    final due = monthTasks.where((task) => task.isDue(now));
    final dueDone = due.where((task) => task.done).length;
    String completed(int count, int basis, int total) =>
        '已完成 $count 项${total == 0 ? '' : ' · 完成率 ${(basis / total * 100).round()}%'}';
    return DailyPage(
      title: '统计',
      caption: widget.preview ? '示例数据 · 本次会话有效' : null,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              onPressed: () => setState(() => offset--),
              tooltip: '上一月',
              icon: const Icon(Icons.chevron_left),
            ),
            Flexible(
              child: MonthPickerButton(
                month: month,
                today: widget.today,
                onChanged: (value) => setState(
                  () => offset =
                      (value.year - widget.today.year) * 12 +
                      value.month -
                      widget.today.month,
                ),
              ),
            ),
            IconButton(
              onPressed: offset < 0 ? () => setState(() => offset++) : null,
              tooltip: '下一月',
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Highlight(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('本月累计消费'),
              Text(
                money(expenses),
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 18,
                runSpacing: 8,
                children: [
                  Text('日均消费 ${money(spending.average)}'),
                  Text('最高单日消费 ${money(spending.peak)}'),
                  Text('退款 ${money(refunds)}'),
                  Text('净支出 ${money(summary.netExpense)}'),
                  Text('收入 ${money(incomes)}'),
                ],
              ),
            ],
          ),
        ),
        const SectionTitle('每日消费趋势'),
        if (expenses == 0 && refunds == 0) const Text('本月暂无消费'),
        if (!widget.preview)
          SpendingChart(
            key: ValueKey(month),
            month: month.month,
            days: spending.days,
          ),
        const SectionTitle('任务完成情况'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('今日任务'),
          subtitle: Text(completed(done, done, todayTasks.length)),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(offset == 0 ? '本月任务' : '所选月份任务'),
          subtitle: Text(
            completed(
              monthTasks.where((task) => task.done).length,
              dueDone,
              due.length,
            ),
          ),
        ),
      ],
    );
  }
}
