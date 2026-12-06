import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../ledger_entry.dart';
import 'wechat_statement.dart';

enum ImportAction { add, existing, update, review, skip }

class ImportLedgerRow {
  const ImportLedgerRow({
    required this.entry,
    required this.source,
    this.referenceHash,
    this.officialTransactionId,
    this.officialStatus,
    this.officialDirection,
    this.discarded = false,
  });

  final PreviewEntry entry;
  final String source;
  final String? referenceHash,
      officialTransactionId,
      officialStatus,
      officialDirection;
  final bool discarded;
}

class ImportDecision {
  const ImportDecision(
    this.row,
    this.action,
    this.reason, {
    this.type,
    this.existing,
    this.candidates = const [],
  });

  final WeChatStatementRow row;
  final ImportAction action;
  final String reason;
  final EntryType? type;
  final ImportLedgerRow? existing;
  final List<ImportLedgerRow> candidates;
}

class ImportImpact {
  const ImportImpact(this.expenseCents, this.incomeCents, this.refundCents);
  final int expenseCents, incomeCents, refundCents;
  int get allowanceBalanceCents => refundCents - expenseCents;
}

class WeChatImportPreview {
  const WeChatImportPreview._(this.decisions, this.invalidRows);

  final List<ImportDecision> decisions;
  final List<int> invalidRows;
  WeChatImportPreview withDecisions(List<ImportDecision> value) =>
      WeChatImportPreview._(List.unmodifiable(value), invalidRows);

  List<DateTime> get affectedMonths {
    DateTime month(DateTime time) {
      final china = time.toUtc().add(const Duration(hours: 8));
      return DateTime(china.year, china.month);
    }

    final months = <DateTime>{};
    for (final item in decisions) {
      if (item.action != ImportAction.add &&
          item.action != ImportAction.update) {
        continue;
      }
      months.add(month(item.row.time));
      if (item.existing case final old?) months.add(month(old.entry.date));
    }
    return months.toList()..sort();
  }

  int get total => decisions.length + invalidRows.length;
  int count(ImportAction action) =>
      decisions.where((item) => item.action == action).length;
  int get reviewCount => count(ImportAction.review) + invalidRows.length;

  static WeChatImportPreview plan(
    WeChatStatement statement,
    List<ImportLedgerRow> ledger,
  ) {
    final byId = <String, List<WeChatStatementRow>>{};
    for (final row in statement.rows) {
      if (row.transactionId.isNotEmpty) {
        (byId[row.transactionId] ??= []).add(row);
      }
    }

    final byReference = <String, List<ImportLedgerRow>>{};
    final byCents = <int, List<ImportLedgerRow>>{};
    for (final item in ledger) {
      if (item.source == 'WECHAT' || item.source == 'manual') {
        (byCents[item.entry.cents] ??= []).add(item);
      }
      if (item.source != 'WECHAT') continue;
      if (item.officialTransactionId case final id?) {
        (byReference['id:$id'] ??= []).add(item);
      }
      if (item.referenceHash case final hash?) {
        (byReference['hash:$hash'] ??= []).add(item);
      }
    }

    final seen = <String>{};
    return WeChatImportPreview._(
      List.unmodifiable([
        for (final row in statement.rows)
          _decide(row, byId, byReference, byCents, seen),
      ]),
      statement.invalidRows,
    );
  }

  static ImportDecision _decide(
    WeChatStatementRow row,
    Map<String, List<WeChatStatementRow>> byId,
    Map<String, List<ImportLedgerRow>> byReference,
    Map<int, List<ImportLedgerRow>> byCents,
    Set<String> seen,
  ) {
    final id = row.transactionId;
    if (id.isEmpty || row.cents <= 0) {
      return ImportDecision(row, ImportAction.review, '缺少可靠交易单号或金额');
    }
    if (byId[id]!.any(
      (other) =>
          other.time != row.time ||
          other.cents != row.cents ||
          other.direction != row.direction ||
          other.type != row.type ||
          other.status != row.status,
    )) {
      return ImportDecision(row, ImportAction.review, '同一交易单号的交易信息存在冲突');
    }
    if (!seen.add(id)) return ImportDecision(row, ImportAction.skip, '文件内重复行');

    final type = _supportedType(row);
    if (type == null) {
      return ImportDecision(row, ImportAction.review, '交易类型、方向或状态需要核对');
    }
    final matches = {
      ...?byReference['id:$id'],
      for (final possible in EntryType.values)
        ...?byReference['hash:${_legacyHash(possible, id)}'],
    };
    if (matches.length > 1) {
      return ImportDecision(
        row,
        ImportAction.review,
        '有多条编号匹配',
        candidates: matches.toList(),
      );
    }
    if (matches.isNotEmpty) {
      final item = matches.single;
      if (item.discarded ||
          item.entry.cents != row.cents ||
          (item.officialTransactionId != null &&
              item.officialTransactionId != id) ||
          (item.officialDirection != null &&
              item.officialDirection != row.direction) ||
          !_validTransition(item.officialStatus, row.status)) {
        return ImportDecision(
          row,
          ImportAction.review,
          '编号相同，但金额、状态或历史处理结果存在冲突',
          candidates: [item],
        );
      }
      final changed =
          item.officialTransactionId != id ||
          item.officialStatus != row.status ||
          item.entry.pending ||
          item.entry.type != type;
      return ImportDecision(
        row,
        changed ? ImportAction.update : ImportAction.existing,
        changed ? '按交易单号匹配，预览补充字段或状态' : '交易已存在',
        existing: item,
        type: type,
      );
    }
    final nearby = (byCents[row.cents] ?? []).where((item) {
      if (item.officialTransactionId != null ||
          item.referenceHash != null ||
          item.entry.allowance) {
        return false;
      }
      final date = item.entry.date.toUtc();
      final difference = date.difference(row.time).abs();
      final descriptionMatch = [
        row.counterparty,
        row.description,
      ].any((value) => value.isNotEmpty && item.entry.name.trim() == value);
      if (item.source == 'manual') {
        return _chinaDay(date) == _chinaDay(row.time) &&
            (item.entry.type != EntryType.income || row.direction == '收入');
      }
      return difference <= const Duration(minutes: 15) ||
          (descriptionMatch && _chinaDay(date) == _chinaDay(row.time));
    }).toList();
    if (nearby.isNotEmpty) {
      return ImportDecision(
        row,
        ImportAction.review,
        '找到缺少可靠编号的同额邻近记录',
        type: type,
        candidates: nearby,
      );
    }
    return ImportDecision(row, ImportAction.add, '未找到对应交易', type: type);
  }

  static String _legacyHash(EntryType type, String id) =>
      sha256.convert(utf8.encode('WECHAT:${type.name}:$id')).toString();

  static String _chinaDay(DateTime date) => date
      .toUtc()
      .add(const Duration(hours: 8))
      .toIso8601String()
      .split('T')
      .first;

  static bool _validTransition(String? before, String after) =>
      before == null ||
      before == after ||
      (before == '等待对方确认收钱' && const {'已转账', '对方已收钱'}.contains(after)) ||
      (before == '已转账' && after == '对方已收钱');

  static EntryType? _supportedType(WeChatStatementRow row) {
    final outgoing = row.direction == '支出';
    final incoming = row.direction == '收入';
    if (const {'商户消费', '扫二维码付款'}.contains(row.type) &&
        outgoing &&
        row.status == '支付成功') {
      return EntryType.expense;
    }
    if (incoming &&
        const {'二维码收款', '收款码收款'}.contains(row.type) &&
        const {'收款成功', '已到账', '已存入零钱'}.contains(row.status)) {
      return EntryType.income;
    }
    if (row.type == '转账' || row.type == '微信红包' || row.type == '微信红包（单发）') {
      if (outgoing &&
          const {'支付成功', '等待对方确认收钱', '已转账', '对方已收钱'}.contains(row.status)) {
        return EntryType.transfer;
      }
      if (incoming && const {'已存入零钱', '已到账', '已收钱'}.contains(row.status)) {
        return EntryType.income;
      }
    }
    if (row.type == '零钱提现' && row.status == '提现已到账') {
      return EntryType.nonExpense;
    }
    return null;
  }

  ImportImpact impact(DateTime month) {
    var expenses = 0;
    var incomes = 0;
    var refunds = 0;
    void add(EntryType? type, DateTime time, int cents) {
      final day = time.toUtc().add(const Duration(hours: 8));
      if (day.year != month.year || day.month != month.month) return;
      switch (type) {
        case EntryType.expense:
          expenses += cents;
        case EntryType.income:
          incomes += cents;
        case EntryType.refund:
          refunds += cents;
        default:
          break;
      }
    }

    for (final item in decisions) {
      if (item.action != ImportAction.add &&
          item.action != ImportAction.update) {
        continue;
      }
      final previous = item.existing?.entry;
      if (previous != null && !previous.pending) {
        add(previous.type, previous.date, -previous.cents);
      }
      add(item.type, item.row.time, item.row.cents);
    }
    return ImportImpact(expenses, incomes, refunds);
  }
}
