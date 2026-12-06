import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'payment_probe_client.dart';

class PaymentProbeDialog extends StatefulWidget {
  const PaymentProbeDialog({super.key});

  @override
  State<PaymentProbeDialog> createState() => _PaymentProbeDialogState();
}

class _PaymentProbeDialogState extends State<PaymentProbeDialog> {
  final _client = const PaymentProbeClient();
  late final Timer _poll;
  PaymentProbeState? _state;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _poll = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_busy) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _poll.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final state = await _client.state();
      if (mounted) setState(() => _state = state);
    } on PlatformException {
      if (mounted) setState(() => _error = '无法读取 Android 通知测试状态');
    } on MissingPluginException {
      if (mounted) setState(() => _error = '请使用支持支付通知测试的 Android APK');
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _refresh();
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? '操作失败');
    } on MissingPluginException {
      if (mounted) setState(() => _error = '此设备不支持支付通知测试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final active = state?.channel;
    final result = state?.result;
    final cents = result?['cents'] as int?;
    final postedAt = result?['postedAt'] as int?;
    final posted = postedAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(postedAt);
    final canStart =
        state?.granted == true && state?.connected == true && !_busy;
    return AlertDialog(
      title: const Text('支付通知实测'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Android 通知使用权可让系统向 DailyLife 提供通知。开始测试后，仅筛选所选支付应用的支付通知。结果只留在内存，不保存原文，不上传，不计入示例账本。',
            ),
            TextButton(
              onPressed: _busy ? null : () => _run(_client.openSettings),
              child: const Text('管理通知使用权'),
            ),
            Text(
              state?.granted == true
                  ? (state?.connected == true ? '通知监听已连接' : '已授权，等待 Android 连接')
                  : '尚未授权通知使用权',
            ),
            const SizedBox(height: 8),
            if (active == null) ...[
              const Text('选择渠道开启 15 分钟测试。每轮保留第一笔成功识别的结果。'),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: canStart
                        ? () => _run(() => _client.start('WECHAT'))
                        : null,
                    child: const Text('测试微信'),
                  ),
                  OutlinedButton(
                    onPressed: canStart
                        ? () => _run(() => _client.start('ALIPAY'))
                        : null,
                    child: const Text('测试支付宝'),
                  ),
                ],
              ),
            ] else ...[
              Text(active == 'WECHAT' ? '当前测试：微信支付' : '当前测试：支付宝'),
              if (result == null) const Text('等待新的支付相关通知…'),
              if (result != null) ...[
                Text(
                  cents == null
                      ? '金额：未识别'
                      : '金额：¥${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}',
                ),
                Text('推断类型：${result['type']}'),
                Text('商家：${result['merchant'] ?? '未识别'}'),
                Text('交易时间：${result['transactionTime'] ?? '未识别'}'),
                Text('通知发出时间：${posted?.toString().split('.').first ?? '未知'}'),
                Text(
                  '交易或订单号：${result['transactionIdSuffix'] == null ? '未识别' : '尾号 ${result['transactionIdSuffix']}'}',
                ),
                if (result['issue'] case final String issue) Text(issue),
              ],
              TextButton(
                onPressed: _busy ? null : () => _run(_client.stop),
                child: const Text('结束测试并清除结果'),
              ),
            ],
            if (_error case final String error) Text(error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
