import 'dart:math' as math;

import '../ledger/ledger_entry.dart';
import '../ledger/monthly_ledger.dart';

class DailySpending {
  DailySpending(DateTime month, DateTime today, MonthlyLedger ledger)
    : days = List.generate(
        month.year == today.year && month.month == today.month
            ? today.day
            : month.isBefore(DateTime(today.year, today.month))
            ? DateTime(month.year, month.month + 1, 0).day
            : 0,
        (index) => SpendingDay(index + 1),
      ) {
    for (final entry in ledger.entries) {
      if (entry.date.day > days.length) continue;
      final day = days[entry.date.day - 1];
      if (entry.type == EntryType.expense) day.expense += entry.cents;
      if (entry.type == EntryType.refund) day.refund += entry.cents;
    }
  }

  final List<SpendingDay> days;

  int get average => days.isEmpty
      ? 0
      : (days.fold(0, (total, day) => total + day.expense) / days.length)
            .round();
  int get peak => days.fold(0, (peak, day) => math.max(peak, day.expense));
}

class SpendingDay {
  SpendingDay(this.day);
  final int day;
  int expense = 0;
  int refund = 0;
  int get net => expense - refund;
}
