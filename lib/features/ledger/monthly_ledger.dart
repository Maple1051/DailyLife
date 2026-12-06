import 'ledger_entry.dart';

class MonthlyLedger {
  MonthlyLedger(DateTime month, Iterable<PreviewEntry> entries)
    : entries = entries
          .where(
            (entry) =>
                !entry.pending &&
                entry.date.year == month.year &&
                entry.date.month == month.month,
          )
          .toList();

  final List<PreviewEntry> entries;
  Iterable<PreviewEntry> get allowances => entries.where(
    (entry) => entry.allowance && entry.type == EntryType.income,
  );

  int total(EntryType type) => entries
      .where((entry) => entry.type == type)
      .fold(0, (sum, entry) => sum + entry.cents);
  int get netExpense => total(EntryType.expense) - total(EntryType.refund);
  int get allowanceTotal =>
      allowances.fold(0, (sum, entry) => sum + entry.cents);
  int get allowanceBalance => allowanceTotal - netExpense;

  double get allowanceUsage =>
      allowanceTotal <= 0 ? 0 : (netExpense / allowanceTotal).clamp(0.0, 1.0);

  double get allowanceRemaining => allowanceTotal <= 0
      ? 0
      : (allowanceBalance / allowanceTotal).clamp(0.0, 1.0);
}
