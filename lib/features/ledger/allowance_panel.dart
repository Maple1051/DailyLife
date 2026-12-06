import 'package:flutter/material.dart';

import '../../shared/layout.dart';
import '../../shared/month_picker_button.dart';
import 'ledger_entry.dart';
import 'monthly_ledger.dart';

class AllowancePanel extends StatefulWidget {
  const AllowancePanel({
    super.key,
    required this.today,
    required this.entries,
    required this.onAdd,
    required this.onEdit,
  });

  final DateTime today;
  final List<PreviewEntry> entries;
  final ValueChanged<DateTime> onAdd;
  final ValueChanged<PreviewEntry> onEdit;

  @override
  State<AllowancePanel> createState() => _AllowancePanelState();
}

class _AllowancePanelState extends State<AllowancePanel> {
  DateTime? selectedMonth;
  bool managing = false;

  @override
  Widget build(BuildContext context) {
    final current = DateTime(widget.today.year, widget.today.month);
    final month = selectedMonth ?? current;
    final summary = MonthlyLedger(month, widget.entries);
    final hasAllowance = summary.allowanceTotal > 0;
    final localizations = MaterialLocalizations.of(context);
    return Highlight(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  month == current ? '本月生活费' : '生活费',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              IconButton(
                key: const ValueKey('allowance.previousMonth'),
                tooltip: '上一个生活费月份',
                onPressed: () => setState(
                  () => selectedMonth = DateTime(month.year, month.month - 1),
                ),
                icon: const Icon(Icons.chevron_left),
              ),
              Flexible(
                child: MonthPickerButton(
                  month: month,
                  today: widget.today,
                  onChanged: (value) => setState(
                    () => selectedMonth = value == current ? null : value,
                  ),
                ),
              ),
              IconButton(
                tooltip: '下一个生活费月份',
                onPressed: month.isBefore(current)
                    ? () {
                        final next = DateTime(month.year, month.month + 1);
                        setState(
                          () => selectedMonth = next == current ? null : next,
                        );
                      }
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (hasAllowance) ...[
            Semantics(
              key: const ValueKey('allowance.balance'),
              label: '剩余生活费 ${money(summary.allowanceBalance)}',
              excludeSemantics: true,
              child: Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('剩余生活费'),
                  Text(
                    money(summary.allowanceBalance),
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                Text('到账 ${money(summary.allowanceTotal)}'),
                Text('累计净支出 ${money(summary.netExpense)}'),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              minHeight: 4,
              value: summary.allowanceRemaining,
              semanticsLabel: '剩余生活费比例',
            ),
          ] else
            const Text('尚未添加生活费'),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                key: const ValueKey('allowance.add'),
                onPressed: () =>
                    widget.onAdd(month == current ? widget.today : month),
                child: const Text('添加生活费'),
              ),
              if (hasAllowance || managing)
                TextButton(
                  key: const ValueKey('allowance.manage'),
                  onPressed: () => setState(() => managing = !managing),
                  child: Text(managing ? '收起记录' : '管理记录'),
                ),
            ],
          ),
          if (managing)
            for (final entry in summary.allowances)
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  key: ValueKey('allowance.record.${entry.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(money(entry.cents)),
                  subtitle: Text(localizations.formatShortDate(entry.date)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => widget.onEdit(entry),
                ),
              ),
        ],
      ),
    );
  }
}
