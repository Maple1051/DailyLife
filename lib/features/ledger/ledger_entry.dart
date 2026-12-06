enum EntryType {
  expense('消费'),
  income('收入'),
  refund('退款'),
  transfer('转账'),
  nonExpense('非消费');

  const EntryType(this.label);
  final String label;
}

class PreviewEntry {
  PreviewEntry(
    this.name,
    this.cents,
    this.date,
    this.category, {
    this.type = EntryType.expense,
    this.pending = false,
    this.id,
    this.source,
    this.reason,
    this.usesPostTime = false,
    this.allowance = false,
    this.officialStatus,
  });
  final String name, category;
  final int cents;
  final DateTime date;
  final EntryType? type;
  bool pending;
  final int? id;
  final String? source, reason;
  final String? officialStatus;
  final bool usesPostTime;
  final bool allowance;
}

String decimalAmount(int cents) {
  final absolute = cents.abs();
  return '${cents < 0 ? '-' : ''}${absolute ~/ 100}.${(absolute % 100).toString().padLeft(2, '0')}';
}

String money(int cents) => '¥${decimalAmount(cents)}';

List<PreviewEntry> sampleEntries(DateTime today) => [
  PreviewEntry('食堂午餐', 1850, today, '餐饮'),
  PreviewEntry('地铁', 400, today, '交通'),
  PreviewEntry('待分类商家', 1290, today, '其他', pending: true),
  PreviewEntry(
    '示例收入',
    80000,
    DateTime(today.year, today.month, 1),
    '其他',
    type: EntryType.income,
  ),
  PreviewEntry(
    '书店退款',
    500,
    DateTime(today.year, today.month, 1),
    '学习',
    type: EntryType.refund,
  ),
  PreviewEntry('购书', 3650, DateTime(today.year, today.month, 1), '学习'),
];
