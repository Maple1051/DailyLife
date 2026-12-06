import 'package:flutter/services.dart';

import '../ledger_entry.dart';
import 'wechat_import_preview.dart';

class StatementImportClient {
  const StatementImportClient();

  static const _channel = MethodChannel('dailylife/wechat_statement');

  Future<Uint8List?> pick() => _channel.invokeMethod<Uint8List>('pick');

  Future<({String revision, List<ImportLedgerRow> rows})> snapshot() async {
    final data = (await _channel.invokeMapMethod<String, Object?>('snapshot'))!;
    final rows = (data['entries'] as List).cast<Map<Object?, Object?>>();
    return (
      revision: data['revision'] as String,
      rows: [
        for (final row in rows)
          ImportLedgerRow(
            entry: PreviewEntry(
              row['name'] as String,
              row['cents'] as int,
              DateTime.fromMillisecondsSinceEpoch(row['occurred'] as int),
              row['category'] as String,
              id: row['id'] as int,
              type: row['type'] == null
                  ? null
                  : EntryType.values.byName(row['type'] as String),
              pending: row['status'] == 'pending',
              allowance: row['allowance'] == true,
            ),
            source: row['source'] as String,
            referenceHash: row['hash'] as String?,
            officialTransactionId: row['transactionId'] as String?,
            officialStatus: row['officialStatus'] as String?,
            officialDirection: row['direction'] as String?,
            discarded: row['status'] == 'discarded',
          ),
      ],
    );
  }

  Future<List<Map<Object?, Object?>>> batches() async =>
      (await _channel.invokeListMethod<Map<Object?, Object?>>('batches'))!;

  Future<String> apply(String revision, List<ImportDecision> decisions) async =>
      (await _channel.invokeMethod<String>('apply', {
        'revision': revision,
        'changes': [
          for (final decision in decisions)
            if (decision.action == ImportAction.add ||
                decision.action == ImportAction.update)
              {
                'entryId': decision.existing?.entry.id,
                'transactionId': decision.row.transactionId,
                'cents': decision.row.cents,
                'name': decision.row.counterparty,
                'type': decision.type!.name,
                'occurred': decision.row.time.millisecondsSinceEpoch,
                'state': decision.row.status,
                'direction': decision.row.direction,
                'kind': decision.row.type,
                'paymentMethod': decision.row.paymentMethod,
                'merchantId': decision.row.merchantId,
                'note': decision.row.note,
              },
        ],
      }))!;
}
