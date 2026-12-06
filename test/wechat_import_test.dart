import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:daily_life/features/ledger/import/statement_import_page.dart';
import 'package:daily_life/features/ledger/import/wechat_import_preview.dart';
import 'package:daily_life/features/ledger/import/wechat_statement.dart';
import 'package:daily_life/features/ledger/ledger_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> workbook(List<List<String>> records) {
  final archive = Archive();
  void add(String name, String contents) {
    final bytes = utf8.encode(contents);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add('xl/workbook.xml', '''
<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets><sheet name="测试" r:id="rId7"/></sheets>
</workbook>''');
  add(
    'xl/_rels/workbook.xml.rels',
    '''
<Relationships><Relationship Id="rId7" Target="worksheets/sheet7.xml"/></Relationships>''',
  );
  const header = [
    '交易时间',
    '交易类型',
    '交易对方',
    '商品',
    '收/支',
    '金额(元)',
    '支付方式',
    '当前状态',
    '交易单号',
    '商户单号',
    '备注',
  ];
  final rows = [
    ['示例说明'],
    <String>[],
    header,
    ...records,
  ];
  add(
    'xl/worksheets/sheet7.xml',
    '<worksheet><sheetData>${[
      for (var i = 0; i < rows.length; i++) '<row r="${i + 1}">${[for (var j = 0; j < rows[i].length; j++) '<c r="${String.fromCharCode(65 + j)}${i + 1}" t="inlineStr"><is><t>${rows[i][j]}</t></is></c>'].join()}</row>',
    ].join()}</sheetData></worksheet>',
  );
  return ZipEncoder().encode(archive)!;
}

List<String> record(
  String id, {
  String type = '商户消费',
  String status = '支付成功',
  String direction = '支出',
  String amount = '¥1,005.03',
  String time = '2026-04-08 14:13:01',
}) => [
  time,
  type,
  '示例商店',
  '测试商品',
  direction,
  amount,
  '零钱',
  status,
  id,
  '00000222222333333',
  '测试备注',
];

void main() {
  testWidgets('取消选择时保留导入入口，导入历史可显示批次', (tester) async {
    const channel = MethodChannel('dailylife/wechat_statement');
    var picks = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pick') {
        picks++;
        return null;
      }
      if (call.method == 'batches') {
        return [
          {
            'created': DateTime.utc(2026, 4, 8).millisecondsSinceEpoch,
            'added': 2,
            'updated': 1,
          },
        ];
      }
      fail('Unexpected native action: ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MaterialApp(home: StatementImportPage()));
    await tester.pumpAndSettle();
    expect(picks, 1);
    expect(find.text('选择微信个人对账 XLSX'), findsOneWidget);
    expect(find.text('确认导入'), findsNothing);
    await tester.pumpWidget(const MaterialApp(home: StatementHistoryPage()));
    await tester.pumpAndSettle();
    expect(find.text('新增 2 条 · 更新 1 条'), findsOneWidget);
  });

  test('发现实际表头，精确转分，保留时间及文本交易号并报告异常', () {
    final statement = WeChatStatement.parse(
      workbook([
        record('00000111111222222'),
        record('bad', amount: '1.001'),
        record('bad-date', time: '2026-02-30 14:13:01'),
      ]),
    );
    final row = statement.rows.single;
    expect(row.time, DateTime.utc(2026, 4, 8, 6, 13, 1));
    expect(row.cents, 100503);
    expect(row.transactionId, '00000111111222222');
    expect(row.merchantId, '00000222222333333');
    expect(row.paymentMethod, '零钱');
    expect(row.note, '测试备注');
    expect(statement.invalidRows, [5, 6]);
    expect(
      () => WeChatStatement.parse(utf8.encode('CSV')),
      throwsFormatException,
    );
  });

  test('重复、重叠、同额交易和取消方向的保守匹配', () {
    final statement = WeChatStatement.parse(
      workbook([
        record('EXISTING'),
        record('EXISTING'),
        record('NEW'),
        record('REVIEW', amount: '5'),
        record('CONFLICT'),
        record('CONFLICT', amount: '99'),
        record('REFUND', type: '退款', direction: '收入'),
      ]),
    );
    final date = statement.rows.first.time;
    final old = ImportLedgerRow(
      entry: PreviewEntry('已编辑', 100503, date, '学习', id: 1),
      source: 'WECHAT',
      officialTransactionId: 'EXISTING',
      officialStatus: '支付成功',
    );
    final manual = ImportLedgerRow(
      entry: PreviewEntry('手工补记', 500, date, '其他', id: 2),
      source: 'manual',
    );
    final preview = WeChatImportPreview.plan(statement, [old, manual]);
    expect(preview.decisions.map((item) => item.action), [
      ImportAction.existing,
      ImportAction.skip,
      ImportAction.add,
      ImportAction.review,
      ImportAction.review,
      ImportAction.review,
      ImportAction.review,
    ]);
    expect(preview.decisions[3].candidates.single, manual);
    expect(preview.decisions.first.existing!.entry.category, '学习');
    expect(preview.impact(DateTime(2026, 4)).allowanceBalanceCents, -100503);
    final newEntry = ImportLedgerRow(
      entry: PreviewEntry('示例商店', 100503, date, '其他', id: 3),
      source: 'WECHAT',
      officialTransactionId: 'NEW',
      officialStatus: '支付成功',
    );
    expect(
      WeChatImportPreview.plan(statement, [
        old,
        manual,
        newEntry,
      ]).count(ImportAction.add),
      0,
    );
  });

  test('按官方收支方向和到账状态分别计算消费、收入和生活费', () {
    final statement = WeChatStatement.parse(
      workbook([
        record('PAY', type: '扫二维码付款', amount: '10'),
        record(
          'GET',
          type: '二维码收款',
          direction: '收入',
          status: '收款成功',
          amount: '13',
        ),
        record(
          'GIFT',
          type: '微信红包',
          direction: '收入',
          status: '已存入零钱',
          amount: '2',
        ),
        record('WAIT', type: '转账', direction: '收入', status: '等待对方确认收钱'),
        record('BAD', type: '扫二维码付款', direction: '收入'),
      ]),
    );
    final preview = WeChatImportPreview.plan(statement, []);
    expect(preview.reviewCount, 2);
    final impact = preview.impact(DateTime(2026, 4));
    expect(impact.expenseCents, 1000);
    expect(impact.incomeCents, 1500);
    expect(impact.allowanceBalanceCents, -1000);
  });

  test('转账先记录扣款，领取只更新，待领取收入隔离', () {
    final waiting = record('TRANSFER', type: '转账', status: '等待对方确认收钱');
    final initial = WeChatStatement.parse(workbook([waiting]));
    final first = WeChatImportPreview.plan(initial, []);
    expect(first.decisions.single.type, EntryType.transfer);
    expect(first.count(ImportAction.add), 1);
    expect(first.impact(DateTime(2026, 4)).allowanceBalanceCents, 0);
    final prior = ImportLedgerRow(
      entry: PreviewEntry(
        '已补充备注的账单',
        100503,
        initial.rows.single.time,
        '其他',
        type: EntryType.transfer,
        id: 1,
      ),
      source: 'WECHAT',
      officialTransactionId: 'TRANSFER',
      officialStatus: '等待对方确认收钱',
      officialDirection: '支出',
    );
    final next = WeChatStatement.parse(
      workbook([
        record('TRANSFER', type: '转账', status: '对方已收钱'),
        record('INCOMING', type: '微信红包', status: '等待对方确认收钱', direction: '收入'),
      ]),
    );
    final result = WeChatImportPreview.plan(next, [prior]);
    expect(result.count(ImportAction.update), 1);
    expect(result.reviewCount, 1);
    expect(result.impact(DateTime(2026, 4)).expenseCents, 0);
    final completed = ImportLedgerRow(
      entry: prior.entry,
      source: 'WECHAT',
      officialTransactionId: 'TRANSFER',
      officialStatus: '对方已收钱',
      officialDirection: '支出',
    );
    expect(WeChatImportPreview.plan(initial, [completed]).reviewCount, 1);
  });

  final local = Platform.environment['DAILYLIFE_WECHAT_SAMPLE'];
  if (local != null) {
    test('本地真实样本只输出结构化计数', () async {
      final statement = WeChatStatement.parse(await File(local).readAsBytes());
      final preview = WeChatImportPreview.plan(statement, []);
      expect(statement.rows, isNotEmpty);
      expect(statement.invalidRows.length, 0);
      stdout.writeln(
        '本地样本行数 ${statement.rows.length}，空账本预览新增 '
        '${preview.count(ImportAction.add)}，待核对 ${preview.reviewCount}',
      );
    });
  }
}
