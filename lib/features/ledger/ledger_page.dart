import 'package:flutter/material.dart';

import '../../shared/layout.dart';
import 'allowance_panel.dart';
import 'auto_capture/payment_probe_dialog.dart';

import 'ledger_entry.dart';
import 'auto_capture/auto_capture_access.dart';
import 'auto_capture/auto_capture_status.dart';
import 'import/statement_import_page.dart';
import 'local_ledger.dart';

export 'ledger_entry.dart';

class LedgerPage extends StatelessWidget {
  const LedgerPage({
    super.key,
    required this.today,
    required this.entries,
    required this.onAdd,
    required this.onDelete,
    required this.onReview,
    required this.preview,
    required this.snapshot,
    required this.onRefresh,
    this.loadFailed = false,
  });
  final DateTime today;
  final List<PreviewEntry> entries;
  final Future<void> Function(PreviewEntry) onAdd;
  final Future<void> Function(PreviewEntry) onDelete;
  final Future<void> Function(PreviewEntry, EntryType?) onReview;
  final bool preview, loadFailed;
  final LedgerSnapshot? snapshot;
  final VoidCallback onRefresh;

  Future<void> runAction(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } on Exception {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('操作未完成，请检查账本或通知使用权后重试')));
      }
    }
  }

  Future<void> reviewEntry(BuildContext context, PreviewEntry entry) async {
    if (preview) {
      await onReview(entry, entry.type);
      return;
    }
    final selection = await showDialog<Object>(
      context: context,
      builder: (context) {
        EntryType? type = entry.type;
        return StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text('${entry.pending ? '确认' : '调整'} ${money(entry.cents)}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  entry.reason == 'similar'
                      ? '近期有同渠道同金额记录。请核对后保留或忽略。'
                      : '请选择这笔交易的类型。',
                ),
                DropdownButtonFormField<EntryType>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: '交易类型'),
                  items: EntryType.values
                      .map(
                        (value) => DropdownMenuItem(
                          value: value,
                          child: Text(value.label),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => update(() => type = value),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('忽略'),
              ),
              FilledButton(
                onPressed: type == null
                    ? null
                    : () => Navigator.pop(context, type),
                child: Text(entry.pending ? '确认入账' : '保存类型'),
              ),
            ],
          ),
        );
      },
    );
    if (selection != null && context.mounted) {
      await runAction(
        context,
        () => onReview(entry, selection is EntryType ? selection : null),
      );
    }
  }

  Future<void> addEntry(
    BuildContext context, {
    bool quickTransfer = false,
    EntryType initialType = EntryType.expense,
    DateTime? allowanceDay,
    PreviewEntry? existing,
  }) async {
    final allowance = allowanceDay != null || existing?.allowance == true;
    var name =
        existing?.name ??
        (allowance
            ? '生活费'
            : quickTransfer
            ? '微信好友转账'
            : '');
    var amount = existing == null ? '' : decimalAmount(existing.cents);
    var category = existing?.category ?? '其他';
    var type =
        existing?.type ??
        (allowance
            ? EntryType.income
            : quickTransfer
            ? EntryType.transfer
            : initialType);
    var date = existing?.date ?? allowanceDay ?? DateTime.now();
    var usesPostTime = existing?.usesPostTime ?? false;
    String? error;
    final result = await showDialog<Object>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            allowance
                ? (existing == null ? '添加生活费' : '修改生活费')
                : existing != null
                ? '编辑交易'
                : quickTransfer
                ? '补记微信好友转账'
                : '手动补录',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!quickTransfer && !allowance)
                  DropdownButtonFormField<EntryType>(
                    key: const ValueKey('entry.type'),
                    initialValue: type,
                    decoration: const InputDecoration(labelText: '交易类型'),
                    items: EntryType.values
                        .map(
                          (item) => DropdownMenuItem(
                            value: item,
                            child: Text(item.label),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        update(() => type = value ?? EntryType.expense),
                  ),
                if (!allowance)
                  TextFormField(
                    key: const ValueKey('entry.name'),
                    initialValue: name,
                    maxLength: 60,
                    decoration: const InputDecoration(labelText: '名称'),
                    onChanged: (value) => name = value,
                  ),
                TextFormField(
                  key: const ValueKey('entry.amount'),
                  initialValue: amount,
                  autofocus: quickTransfer,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: '金额（元）',
                    errorText: error,
                  ),
                  onChanged: (value) => amount = value.trim(),
                ),
                if (existing != null && type == EntryType.expense)
                  TextFormField(
                    key: const ValueKey('entry.category'),
                    initialValue: category,
                    maxLength: 20,
                    decoration: const InputDecoration(labelText: '消费分类'),
                    onChanged: (value) => category = value.trim(),
                  ),
                if (!quickTransfer)
                  TextButton.icon(
                    key: const ValueKey('entry.date'),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: DateUtils.dateOnly(date),
                        firstDate: DateTime(1900),
                        lastDate: DateUtils.dateOnly(
                          date.isAfter(today) ? date : today,
                        ),
                      );
                      if (picked != null && context.mounted) {
                        update(() {
                          date = picked;
                          usesPostTime = false;
                        });
                      }
                    },
                    icon: const Icon(Icons.calendar_today_outlined, size: 16),
                    label: Text(
                      '${allowance ? '到账日期' : '交易日期'} ${MaterialLocalizations.of(context).formatShortDate(date)}',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                key: const ValueKey('entry.delete'),
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(allowance ? '删除这笔生活费？' : '删除这笔交易？'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          key: const ValueKey('entry.delete.confirm'),
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('删除'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true && context.mounted) {
                    Navigator.pop(context, true);
                  }
                },
                child: const Text('删除'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('entry.save'),
              onPressed: () {
                final valid = RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(amount);
                final parts = amount.split('.');
                final cents = valid
                    ? int.parse(parts.first) * 100 +
                          (parts.length == 2
                              ? int.parse(parts.last.padRight(2, '0'))
                              : 0)
                    : 0;
                if (cents <= 0 || name.trim().isEmpty) {
                  update(() => error = '请输入名称和有效金额');
                  return;
                }
                Navigator.pop(
                  context,
                  PreviewEntry(
                    name.trim(),
                    cents,
                    date,
                    category.isEmpty ? '其他' : category,
                    type: type,
                    id: existing?.id,
                    allowance: allowance,
                    source: existing?.source,
                    usesPostTime: usesPostTime,
                  ),
                );
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (result is PreviewEntry) {
      await runAction(context, () => onAdd(result));
    } else if (result == true && existing != null) {
      await runAction(context, () => onDelete(existing));
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = entries.where((entry) => entry.pending).toList();
    final spent = entries
        .where(
          (entry) =>
              entry.type == EntryType.expense &&
              !entry.pending &&
              DateUtils.isSameDay(entry.date, today),
        )
        .fold(0, (sum, entry) => sum + entry.cents);
    return DailyPage(
      title: '记账',
      action: !preview && AutoCaptureAccess.current.supported
          ? PopupMenuButton<bool>(
              tooltip: '更多',
              key: const ValueKey('ledger.more'),
              itemBuilder: (_) => const [
                PopupMenuItem(value: true, child: Text('导入官方账单')),
                PopupMenuItem(value: false, child: Text('账单导入记录')),
              ],
              onSelected: (import) async {
                final saved = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => import
                        ? const StatementImportPage()
                        : const StatementHistoryPage(),
                  ),
                );
                if (saved == true && context.mounted) {
                  onRefresh();
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('导入完成')));
                }
              },
            )
          : null,
      caption: preview ? '示例数据 · 本次会话有效' : null,
      children: [
        AllowancePanel(
          today: today,
          entries: entries,
          onAdd: (day) => addEntry(context, allowanceDay: day),
          onEdit: (entry) => addEntry(context, existing: entry),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('今日消费'),
                  Text(
                    money(spent),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ],
              ),
            ),
            FilledButton.tonalIcon(
              key: const ValueKey('entry.add'),
              onPressed: () => showEntryKinds(context),
              icon: const Icon(Icons.add, size: 20),
              label: const Text('补记'),
            ),
          ],
        ),
        if (!preview && loadFailed)
          ListTile(
            title: const Text('无法读取本地账本'),
            trailing: TextButton(onPressed: onRefresh, child: const Text('重试')),
          ),
        if (preview && AutoCaptureAccess.current.supported)
          ListTile(
            key: const ValueKey('entry.paymentProbe'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.sync_outlined),
            title: const Text('支付通知实测'),
            subtitle: const Text('微信支付、支付宝 · 与示例账本独立'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => const PaymentProbeDialog(),
            ),
          ),
        if (!preview && !AutoCaptureAccess.current.supported)
          const ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('自动记账'),
            subtitle: Text('此平台暂未支持读取支付通知'),
          ),
        if (!preview && AutoCaptureAccess.current.supported)
          ListTile(
            key: const ValueKey('ledger.capture'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('自动记账'),
            trailing: const Icon(Icons.chevron_right),
            subtitle: Text(captureStatus),
            onTap: () async {
              await showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => const AutoCaptureStatus(),
              );
              onRefresh();
            },
          ),
        if (pending.isNotEmpty) ...[
          SectionTitle('待确认 · ${pending.length} 笔'),
          for (final entry in pending)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(entry.name),
              subtitle: Text(
                '${money(entry.cents)}${entry.reason == 'similar' ? ' · 疑似重复' : ''}',
              ),
              trailing: TextButton(
                onPressed: () => reviewEntry(context, entry),
                child: const Text('确认'),
              ),
            ),
        ],
        const SectionTitle('近期交易'),
        if (!preview &&
            snapshot != null &&
            entries.every((entry) => entry.pending))
          const Text('暂无已确认交易'),
        for (final entry in entries.where((item) => !item.pending))
          ListTile(
            onTap: !preview ? () => addEntry(context, existing: entry) : null,
            contentPadding: EdgeInsets.zero,
            dense: true,
            minVerticalPadding: 8,
            leading: Icon(
              entry.type == EntryType.expense
                  ? Icons.shopping_bag_outlined
                  : Icons.swap_horiz,
              color: Theme.of(context).colorScheme.primary,
            ),
            title: Text(entry.name),
            subtitle: Text(entryDetails(entry)),
            trailing: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * .35,
              ),
              child: Text(
                money(entry.cents),
                textAlign: TextAlign.end,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
      ],
    );
  }

  String get captureStatus {
    final state = snapshot;
    if (loadFailed) return '暂无法读取';
    if (state == null) return '读取状态中';
    if (!state.granted) return '未授权通知使用权';
    if (!state.enabled) return '已关闭';
    return state.connected ? '监听已连接' : '监听未连接';
  }

  String entryDetails(PreviewEntry entry) {
    final date = entry.date;
    final time =
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final channel = switch (entry.source) {
      'WECHAT' => '微信支付',
      'ALIPAY' => '支付宝',
      _ => null,
    };
    return [
      if (channel != null && entry.name != channel) channel,
      entry.allowance ? '生活费' : entry.type?.label ?? '待确认',
      if (entry.type == EntryType.expense) entry.category,
      '${date.month}/${date.day} $time',
      if (entry.officialStatus != null) ...[
        '官方账单',
        entry.officialStatus!,
      ] else if (channel != null)
        entry.usesPostTime ? '通知时间' : '支付通知'
      else if (!preview)
        '手动',
    ].join(' · ');
  }

  Future<void> showEntryKinds(BuildContext context) async {
    final type = await showModalBottomSheet<EntryType>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          children: [
            Text('补记', style: Theme.of(context).textTheme.titleLarge),
            for (final (type, icon) in const [
              (EntryType.expense, Icons.shopping_bag_outlined),
              (EntryType.transfer, Icons.swap_horiz),
              (EntryType.income, Icons.south_west),
              (EntryType.refund, Icons.undo),
              (EntryType.nonExpense, Icons.more_horiz),
            ])
              ListTile(
                key: ValueKey(
                  type == EntryType.transfer
                      ? 'entry.quickTransfer'
                      : 'entry.kind.${type.name}',
                ),
                leading: Icon(icon),
                title: Text(type.label),
                subtitle: type == EntryType.transfer
                    ? const Text('补记未自动记录的微信好友转账')
                    : null,
                onTap: () => Navigator.pop(context, type),
              ),
          ],
        ),
      ),
    );
    if (type != null && context.mounted) {
      await addEntry(
        context,
        initialType: type,
        quickTransfer: type == EntryType.transfer,
      );
    }
  }
}
