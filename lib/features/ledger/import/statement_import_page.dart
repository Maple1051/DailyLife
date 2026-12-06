import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ledger_entry.dart';
import 'statement_import_client.dart';
import 'wechat_import_preview.dart';
import 'wechat_statement.dart';

class StatementImportPage extends StatefulWidget {
  const StatementImportPage({super.key});

  @override
  State<StatementImportPage> createState() => _StatementImportPageState();
}

class _StatementImportPageState extends State<StatementImportPage> {
  final client = const StatementImportClient();
  WeChatStatement? statement;
  WeChatImportPreview? preview;
  String? revision, message;
  bool busy = false;
  final choices = <ImportDecision, ImportDecision>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) chooseFile();
    });
  }

  Future<void> chooseFile() async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final bytes = await client.pick();
      if (bytes == null || !mounted) return;
      await prepare(await compute(WeChatStatement.parse, bytes));
    } on FormatException catch (error) {
      if (mounted) {
        setState(() {
          preview = null;
          message = error.message;
        });
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          preview = null;
          message = error.message ?? '无法读取账单';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> prepare(WeChatStatement parsed) async {
    final data = await client.snapshot();
    if (!mounted) return;
    setState(() {
      statement = parsed;
      revision = data.revision;
      preview = WeChatImportPreview.plan(parsed, data.rows);
      choices.clear();
    });
  }

  Future<void> apply(List<ImportDecision> decisions) async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final result = await client.apply(revision!, decisions);
      if (!mounted) return;
      if (result == 'stale') {
        await prepare(statement!);
        if (mounted) setState(() => message = '账本已变化，请核对更新后的预览');
      } else if (result == 'saved') {
        Navigator.of(context).pop(true);
      }
    } on PlatformException {
      if (mounted) setState(() => message = '导入失败，本批未保存');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> review(ImportDecision decision) async {
    final candidates = decision.candidates.where(
      (item) =>
          !item.discarded &&
          item.referenceHash == null &&
          item.officialTransactionId == null &&
          !choices.values.any(
            (choice) =>
                choice.existing?.entry.id == item.entry.id &&
                choice.row != decision.row,
          ),
    );
    final selection = await showModalBottomSheet<ImportDecision>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final item in candidates)
              ListTile(
                title: Text('关联 ${item.entry.name}'),
                subtitle: Text(
                  '${formatStatementDate(item.entry.date)} · ${money(item.entry.cents)}',
                ),
                onTap: () => Navigator.pop(
                  context,
                  ImportDecision(
                    decision.row,
                    ImportAction.update,
                    '手动确认匹配',
                    type: decision.type,
                    existing: item,
                  ),
                ),
              ),
            ListTile(
              title: const Text('这是另一笔交易，新增'),
              onTap: () => Navigator.pop(
                context,
                ImportDecision(
                  decision.row,
                  ImportAction.add,
                  '手动确认独立交易',
                  type: decision.type,
                ),
              ),
            ),
            ListTile(
              title: const Text('暂缓导入这笔'),
              onTap: () => Navigator.pop(context, decision),
            ),
          ],
        ),
      ),
    );
    if (selection != null && mounted) {
      setState(() => choices[decision] = selection);
    }
  }

  @override
  Widget build(BuildContext context) {
    final base = preview;
    final effective = base?.withDecisions([
      for (final item in base.decisions) choices[item] ?? item,
    ]);
    final added = effective?.count(ImportAction.add) ?? 0;
    final updated = effective?.count(ImportAction.update) ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('导入微信官方账单')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          OutlinedButton(
            onPressed: busy ? null : chooseFile,
            child: const Text('选择微信个人对账 XLSX'),
          ),
          if (busy) const LinearProgressIndicator(),
          if (message != null) Text(message!),
          if (base != null && effective != null) ...[
            Text('共 ${effective.total} 条 · 新增 $added · 更新 $updated'),
            Text(
              '已有 ${effective.count(ImportAction.existing)} · 文件内重复 ${effective.count(ImportAction.skip)} · 待核对 ${effective.reviewCount}',
            ),
            if (effective.invalidRows.isNotEmpty)
              Text('格式异常 ${effective.invalidRows.length} 行'),
            for (final month in effective.affectedMonths)
              Builder(
                builder: (_) {
                  final impact = effective.impact(month);
                  return Text(
                    '${month.year}年${month.month}月  支出变化 ${money(impact.expenseCents)}'
                    ' · 收入变化 ${money(impact.incomeCents)} · 生活费余额变化 ${money(impact.allowanceBalanceCents)}',
                  );
                },
              ),
            if (effective.reviewCount > 0) const Text('仍待核对的交易会暂缓导入'),
            for (final item in base.decisions.where(
              (item) => item.action == ImportAction.review,
            ))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${item.row.type} · ${money(item.row.cents)}'),
                subtitle: Text(
                  '${formatStatementDate(item.row.time)} · ${choices[item]?.reason ?? item.reason}',
                ),
                trailing: item.type != null
                    ? const Icon(Icons.chevron_right)
                    : null,
                onTap: !busy && item.type != null ? () => review(item) : null,
              ),
            FilledButton(
              key: const ValueKey('statement.confirm'),
              onPressed: busy || added + updated == 0
                  ? null
                  : () => apply(effective.decisions),
              child: const Text('确认导入'),
            ),
          ],
        ],
      ),
    );
  }
}

String formatStatementDate(DateTime date) {
  final local = date.toUtc().add(const Duration(hours: 8));
  return local.toIso8601String().substring(0, 16).replaceFirst('T', ' ');
}

class StatementHistoryPage extends StatefulWidget {
  const StatementHistoryPage({super.key});

  @override
  State<StatementHistoryPage> createState() => _StatementHistoryPageState();
}

class _StatementHistoryPageState extends State<StatementHistoryPage> {
  late final history = const StatementImportClient().batches();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('账单导入记录')),
    body: FutureBuilder(
      future: history,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Center(child: Text('无法读取导入记录'));
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final rows = snapshot.data!;
        if (rows.isEmpty) return const Center(child: Text('暂无导入记录'));
        return ListView(
          children: [
            for (final row in rows)
              ListTile(
                title: Text(
                  formatStatementDate(
                    DateTime.fromMillisecondsSinceEpoch(row['created'] as int),
                  ),
                ),
                subtitle: Text('新增 ${row['added']} 条 · 更新 ${row['updated']} 条'),
              ),
          ],
        );
      },
    ),
  );
}
