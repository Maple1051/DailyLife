import 'package:flutter/material.dart';

import '../local_ledger.dart';
import 'auto_capture_access.dart';

class AutoCaptureStatus extends StatefulWidget {
  const AutoCaptureStatus({super.key});

  @override
  State<AutoCaptureStatus> createState() => _AutoCaptureStatusState();
}

class _AutoCaptureStatusState extends State<AutoCaptureStatus>
    with WidgetsBindingObserver {
  Future<LedgerSnapshot> current = const LocalLedger().read();
  bool busy = false;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  void refresh() => setState(() => current = const LocalLedger().read());

  Future<void> change(Future<void> Function() action) async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      await action();
    } on Exception {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) {
        setState(() => busy = false);
        refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FutureBuilder(
      future: current,
      builder: (context, data) {
        final state = data.data;
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          children: [
            Text('自动记账', style: Theme.of(context).textTheme.titleLarge),
            if (data.hasError)
              TextButton(onPressed: refresh, child: const Text('读取失败，重试'))
            else if (state == null)
              const LinearProgressIndicator()
            else ...[
              SwitchListTile(
                key: const ValueKey('capture.switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('开启自动记账'),
                value: state.enabled,
                onChanged: busy || data.connectionState != ConnectionState.done
                    ? null
                    : (enabled) => change(
                        () =>
                            enabled &&
                                !state.granted &&
                                !(state.captureMode != 'notification' &&
                                    state.accessibilityGranted)
                            ? AutoCaptureAccess.current.openSettings()
                            : AutoCaptureAccess.current.enable(enabled),
                      ),
              ),
              Text(state.granted ? '通知使用权 · 已授权' : '通知使用权 · 未授权'),
              Text(state.connected ? '监听服务 · 已连接' : '监听服务 · 未连接'),
              if (state.accessibilitySupported) ...[
                DropdownButtonFormField<String>(
                  key: ValueKey(state.captureMode),
                  initialValue: state.captureMode,
                  decoration: const InputDecoration(labelText: '自动记账模式'),
                  items: const [
                    DropdownMenuItem(
                      value: 'notification',
                      child: Text('原通知模式'),
                    ),
                    DropdownMenuItem(
                      value: 'trial',
                      child: Text('试运行 · 仅保存候选'),
                    ),
                    DropdownMenuItem(value: 'automatic', child: Text('正式自动入账')),
                  ],
                  onChanged: busy
                      ? null
                      : (mode) {
                          if (mode != null) {
                            change(
                              () => const LocalLedger().setCaptureMode(mode),
                            );
                          }
                        },
                ),
                Text(
                  state.accessibilityGranted ? '微信无障碍 · 已授权' : '微信无障碍 · 未授权',
                ),
                Text(
                  state.accessibilityConnected ? '微信无障碍 · 已连接' : '微信无障碍 · 未连接',
                ),
                if (state.lastAccessibilityEvent > 0)
                  Text(
                    '最近微信回调 ${TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(state.lastAccessibilityEvent)).format(context)}',
                  ),
                Text(
                  state.batteryExempt
                      ? '已获电池优化豁免'
                      : '小米如有漏记，可在应用信息中将省电策略设为无限制。',
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => change(const LocalLedger().openAccessibility),
                  child: const Text('管理无障碍权限'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const _TrialCandidates(),
                    ),
                  ),
                  child: const Text('查看试运行候选'),
                ),
              ],
              if (state.enabled && state.granted && state.connected) ...[
                TextButton(onPressed: refresh, child: const Text('刷新通知诊断')),
                if (state.latestWechatDiagnostic case {
                  'time': final int time,
                  'result': final String result,
                })
                  Text(
                    '最近微信通知 ${TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(time)).format(context)} · $result',
                  )
                else
                  const Text('本次运行尚未收到新的微信通知事件。'),
                if (state.sawWechatSummary)
                  const Text('本次运行收到过不含可识别付款金额的微信消息摘要。核对漏记交易可使用微信官方账单导入。'),
              ],
              if (state.enabled && state.granted && !state.connected)
                TextButton(onPressed: refresh, child: const Text('重新检查监听连接')),
              TextButton(
                onPressed: busy
                    ? null
                    : () => change(AutoCaptureAccess.current.openSettings),
                child: const Text('管理通知使用权'),
              ),
            ],
            if (failed) const Text('操作未完成，请重试'),
            const Text('只在本机处理微信和支付宝的相关通知。未收到通知或通知缺少金额时，交易可能漏记。'),
          ],
        );
      },
    ),
  );
}

class _TrialCandidates extends StatefulWidget {
  const _TrialCandidates();

  @override
  State<_TrialCandidates> createState() => _TrialCandidatesState();
}

class _TrialCandidatesState extends State<_TrialCandidates> {
  final rows = const LocalLedger().trialCandidates();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('试运行候选')),
    body: FutureBuilder<List<Object?>>(
      future: rows,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Center(child: Text('候选读取失败'));
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data!;
        if (data.isEmpty) return const Center(child: Text('暂无候选，不影响正式账本'));
        return ListView.builder(
          itemCount: data.length,
          itemBuilder: (context, index) {
            final row = data[index] as Map;
            return ListTile(
              title: Text(
                "${row['kind']} · ¥${((row['cents'] as int) / 100).toStringAsFixed(2)}",
              ),
              subtitle: Text(
                "${row['source']} · ${row['payment']} ${row['reason']}",
              ),
            );
          },
        );
      },
    ),
  );
}
