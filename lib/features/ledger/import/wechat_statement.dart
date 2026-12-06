import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

class WeChatStatementRow {
  const WeChatStatementRow({
    required this.time,
    required this.cents,
    required this.direction,
    required this.type,
    required this.status,
    required this.paymentMethod,
    required this.counterparty,
    required this.description,
    required this.transactionId,
    required this.merchantId,
    required this.note,
  });

  final DateTime time;
  final int cents;
  final String direction, type, status, paymentMethod, counterparty;
  final String description, transactionId, merchantId, note;
}

class WeChatStatement {
  const WeChatStatement(this.rows, this.invalidRows);

  final List<WeChatStatementRow> rows;
  final List<int> invalidRows;

  static const _columns = [
    '交易时间',
    '金额(元)',
    '收/支',
    '交易类型',
    '当前状态',
    '支付方式',
    '交易对方',
    '商品',
    '交易单号',
    '商户单号',
    '备注',
  ];

  static WeChatStatement parse(List<int> bytes) {
    if (bytes.length > 10 * 1024 * 1024 ||
        bytes.length < 4 ||
        bytes[0] != 0x50 ||
        bytes[1] != 0x4b) {
      throw const FormatException('请选择微信个人对账 XLSX 文件（最大 10 MB）');
    }
    try {
      final zip = ZipDecoder().decodeBytes(bytes);
      XmlDocument? part(String path) {
        final entry = zip.findFile(path);
        if (entry == null) return null;
        if (entry.size > 20 * 1024 * 1024) {
          throw const FormatException('账单内容过大');
        }
        return XmlDocument.parse(utf8.decode(entry.content as List<int>));
      }

      final workbook = part('xl/workbook.xml');
      if (workbook == null) throw const FormatException('缺少 XLSX 工作簿');
      final use1904 = workbook
          .findAllElements('workbookPr')
          .any(
            (node) =>
                const {'1', 'true'}.contains(node.getAttribute('date1904')),
          );
      final strings =
          part('xl/sharedStrings.xml')
              ?.findAllElements('si')
              .map(_text)
              .toList() ??
          const <String>[];
      final relations = part('xl/_rels/workbook.xml.rels');
      final targets = {
        for (final link
            in relations?.findAllElements('Relationship') ?? <XmlElement>[])
          link.getAttribute('Id'): link.getAttribute('Target'),
      };
      for (final sheet in workbook.findAllElements('sheet')) {
        final id = sheet.getAttribute(
          'id',
          namespace: 'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
        );
        final target = targets[id];
        if (target == null) continue;
        final path = target.startsWith('/')
            ? target.substring(1)
            : 'xl/$target';
        if (!RegExp(r'^xl/worksheets/[^/]+\.xml$').hasMatch(path)) continue;
        final xml = part(path);
        if (xml == null) continue;
        final result = _readSheet(xml, strings, use1904);
        if (result != null) return result;
      }
    } on FormatException {
      rethrow;
    } on RangeError {
      throw const FormatException('XLSX 文件结构不完整');
    } on Exception {
      throw const FormatException('无法读取 XLSX，请重新下载微信个人对账文件');
    }
    throw const FormatException('未找到微信个人对账表头');
  }

  static String _text(XmlElement element) =>
      element.findAllElements('t').map((node) => node.innerText).join();

  static WeChatStatement? _readSheet(
    XmlDocument xml,
    List<String> strings,
    bool use1904,
  ) {
    Map<String, String>? header;
    final rows = <WeChatStatementRow>[];
    final invalid = <int>[];
    for (final row in xml.findAllElements('row')) {
      final cells = <String, String>{};
      final numeric = <String>{};
      for (final cell in row.findElements('c')) {
        final column = RegExp(r'^[A-Z]+')
            .stringMatch(cell.getAttribute('r') ?? '');
        if (column == null) continue;
        final raw = cell.getElement('v')?.innerText ?? '';
        final type = cell.getAttribute('t') ?? 'n';
        if (cell.getElement('f') != null) continue;
        if (type == 'n') numeric.add(column);
        final index = int.tryParse(raw);
        cells[column] = (switch (type) {
          's' =>
            index != null && index >= 0 && index < strings.length
                ? strings[index]
                : '',
          'inlineStr' => _text(cell),
          'n' || 'd' || 'str' => raw,
          _ => '',
        }).trim();
      }
      if (cells.values.every((value) => value.isEmpty)) continue;
      if (header == null) {
        final labels = {
          for (final cell in cells.entries)
            cell.value.replaceAll('（', '(').replaceAll('）', ')'): cell.key,
        };
        if (_columns.every(labels.containsKey)) header = labels;
        continue;
      }
      final columns = header;
      String value(int index) {
        final text = cells[columns[_columns[index]]] ?? '';
        return const {'/', '-', '--'}.contains(text) ? '' : text;
      }

      final date = _date(
        value(0),
        numeric.contains(columns[_columns[0]]),
        use1904,
      );
      final cents = _cents(value(1));
      final id = value(8);
      if (date == null ||
          cents == null ||
          value(3).isEmpty ||
          value(4).isEmpty ||
          (id.isNotEmpty &&
              (numeric.contains(columns[_columns[8]]) ||
                  !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)))) {
        invalid.add(int.tryParse(row.getAttribute('r') ?? '') ?? 0);
        continue;
      }
      rows.add(
        WeChatStatementRow(
          time: date,
          cents: cents,
          direction: value(2),
          type: value(3),
          status: value(4),
          paymentMethod: value(5),
          counterparty: value(6),
          description: value(7),
          transactionId: id,
          merchantId: numeric.contains(columns[_columns[9]]) ? '' : value(9),
          note: value(10),
        ),
      );
    }
    return header == null
        ? null
        : WeChatStatement(List.unmodifiable(rows), List.unmodifiable(invalid));
  }

  static int? _cents(String value) {
    final match = RegExp(
      r'^[¥￥]?\s*((?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]{1,12}))(?:\.([0-9]{1,2}))?$',
    ).firstMatch(value);
    if (match == null) return null;
    final whole = int.tryParse(match[1]!.replaceAll(',', ''));
    if (whole == null || whole > 999999999999) return null;
    return whole * 100 + int.parse((match[2] ?? '').padRight(2, '0'));
  }

  static DateTime? _date(String value, bool numeric, bool use1904) {
    const chinaOffset = Duration(hours: 8);
    if (numeric) {
      final serial = double.tryParse(value);
      if (serial == null ||
          !serial.isFinite ||
          serial < 61 ||
          serial > 100000) {
        return null;
      }
      final epoch = use1904 ? DateTime.utc(1904) : DateTime.utc(1899, 12, 30);
      return epoch
          .add(Duration(seconds: (serial * 86400).round()))
          .subtract(chinaOffset);
    }
    final match = RegExp(
      r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})[ T](\d{1,2}):(\d{2}):(\d{2})$',
    ).firstMatch(value);
    if (match == null) return null;
    final parts = List.generate(6, (i) => int.parse(match[i + 1]!));
    final date = DateTime.utc(
      parts[0],
      parts[1],
      parts[2],
      parts[3],
      parts[4],
      parts[5],
    );
    if (date.year != parts[0] ||
        date.month != parts[1] ||
        date.day != parts[2] ||
        date.hour != parts[3] ||
        date.minute != parts[4] ||
        date.second != parts[5]) {
      return null;
    }
    return date.subtract(chinaOffset);
  }
}
