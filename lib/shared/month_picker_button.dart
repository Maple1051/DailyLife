import 'dart:math' as math;

import 'package:flutter/material.dart';

class MonthPickerButton extends StatelessWidget {
  const MonthPickerButton({
    super.key,
    required this.month,
    required this.today,
    required this.onChanged,
  });

  final DateTime month;
  final DateTime today;
  final ValueChanged<DateTime> onChanged;

  Future<void> _pick(BuildContext context) async {
    var year = month.year;
    final selected = await showDialog<DateTime>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('选择月份'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<int>(
                value: year,
                menuMaxHeight: 320,
                items: [
                  for (var y = today.year; y >= math.min(1900, month.year); y--)
                    DropdownMenuItem(value: y, child: Text('$y年')),
                ],
                onChanged: (value) {
                  if (value != null) update(() => year = value);
                },
              ),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (var m = 1; m <= 12; m++)
                    TextButton(
                      onPressed: year == today.year && m > today.month
                          ? null
                          : () => Navigator.pop(context, DateTime(year, m)),
                      child: Text('$m月'),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
    if (context.mounted && selected != null) onChanged(selected);
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => _pick(context),
    child: Text('${month.year}年${month.month}月', textAlign: TextAlign.center),
  );
}
