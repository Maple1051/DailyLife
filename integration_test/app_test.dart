import 'package:daily_life/app/daily_life.dart';
import 'package:daily_life/features/ledger/import/statement_import_client.dart';
import 'package:daily_life/features/ledger/import/wechat_import_preview.dart';
import 'package:daily_life/features/ledger/import/wechat_statement.dart';
import 'package:daily_life/features/ledger/ledger_entry.dart';
import 'package:daily_life/features/ledger/local_ledger.dart';
import 'package:daily_life/features/ledger/monthly_ledger.dart';
import 'package:daily_life/features/today/local_tasks.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/wechat_import_test.dart' as statement_fixture;

Finder control(String key) => find.byKey(ValueKey(key));

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('capture the six redesigned Android screens', (tester) async {
    const ledger = LocalLedger();
    const tasks = LocalTasks();
    final today = DateUtils.dateOnly(DateTime.now());
    final prior = DateTime(today.year, today.month - 1);
    final next = DateTime(today.year, today.month);
    // Only the isolated package reaches this fixture.
    for (final row in (await ledger.read()).entries.where(
      (row) => row.name.startsWith('界面样例'),
    )) {
      await ledger.delete(row);
    }
    for (final task in (await tasks.list()).where(
      (task) => task.title.startsWith('界面样例'),
    )) {
      await tasks.delete(task);
    }
    await tasks.save(Task('界面样例 · 阅读十页', day: today, done: true));
    await tasks.save(Task('界面样例 · 整理书桌', day: today));
    await ledger.add(
      PreviewEntry(
        '界面样例生活费',
        150000,
        next,
        '其他',
        type: EntryType.income,
        allowance: true,
      ),
    );
    await ledger.add(PreviewEntry('界面样例午餐', 1800, DateTime.now(), '餐饮'));
    await ledger.add(PreviewEntry('界面样例车票', 450, DateTime.now(), '交通'));
    for (final (offset, cents) in const [
      (0, 2200),
      (1, 1100),
      (2, 6250),
      (4, 3800),
      (6, 4530),
    ]) {
      await ledger.add(
        PreviewEntry('界面样例开支', cents, prior.add(Duration(days: offset)), '其他'),
      );
    }
    await ledger.add(
      PreviewEntry(
        '界面样例退款',
        1400,
        prior.add(const Duration(days: 3)),
        '其他',
        type: EntryType.refund,
      ),
    );

    await tester.pumpWidget(const DailyLife());
    await tester.pumpAndSettle();
    await tester.runAsync(() => binding.convertFlutterSurfaceToImage());
    Future<void> capture(String name) async {
      await tester.pumpAndSettle();
      await binding.takeScreenshot(name);
    }

    await capture('01-today');
    await tester.tap(control('nav.ledger'));
    await capture('02-ledger');
    await tester.tap(control('entry.add'));
    await capture('04-quick-entry');
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await tester.tap(control('nav.statistics'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('上一月'));
    await capture('03-statistics');
    await tester.tap(control('nav.today'));
    await tester.pumpAndSettle();
    await tester.tap(control('today.settings'));
    await tester.pumpAndSettle();
    await tester.tap(control('theme.dark'));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await tester.tap(control('nav.ledger'));
    await capture('06-dark');
    await tester.tap(control('nav.today'));
    await tester.pumpAndSettle();
    await tester.tap(control('today.settings'));
    await tester.pumpAndSettle();
    await tester.tap(control('theme.light'));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await tester.tap(control('nav.ledger'));
    await tester.pumpAndSettle();

    const importChannel = MethodChannel('dailylife/wechat_statement');
    final actualSnapshot = await importChannel.invokeMethod<Object?>(
      'snapshot',
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(importChannel, (call) async {
      if (call.method == 'snapshot') return actualSnapshot;
      if (call.method == 'pick') {
        return Uint8List.fromList(
          statement_fixture.workbook([
            statement_fixture.record('UISAMPLE001'),
            statement_fixture.record(
              'UISAMPLE002',
              type: '转账',
              status: '等待对方确认收钱',
              amount: '30',
            ),
            statement_fixture.record(
              'UISAMPLE003',
              type: '扫二维码付款',
              amount: '12',
            ),
          ]),
        );
      }
      fail('Screenshot test must not write statement data');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(importChannel, null));
    await tester.tap(control('ledger.more'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入官方账单'));
    await capture('05-import-preview');
    expect(find.byKey(const ValueKey('statement.confirm')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('微信账单确认入库、状态更新、去重和事务回滚', (tester) async {
    const client = StatementImportClient();
    const ledger = LocalLedger();
    const debug = MethodChannel('dailylife/debug_payment_simulation');
    final now = DateTime.now().toUtc();
    final tag = 'WRITE${now.microsecondsSinceEpoch}';
    WeChatStatementRow row(
      String id, {
      String kind = '商户消费',
      String status = '支付成功',
      int cents = 78133,
    }) => WeChatStatementRow(
      time: now,
      cents: cents,
      direction: '支出',
      type: kind,
      status: status,
      paymentMethod: '零钱',
      counterparty: tag,
      description: '',
      transactionId: id,
      merchantId: '',
      note: '测试备注',
    );
    final purchase = row(tag);
    final sameAmount = row('${tag}OTHER');
    final transfer = row(
      '${tag}TRANSFER',
      kind: '转账',
      status: '等待对方确认收钱',
      cents: 21,
    );
    final file = WeChatStatement([purchase, sameAmount, transfer], []);
    var data = await client.snapshot();
    var plan = WeChatImportPreview.plan(file, data.rows);
    expect(plan.count(ImportAction.add), 3);
    expect(plan.impact(DateTime(now.year, now.month)).expenseCents, 156266);
    final initialRevision = data.revision;
    final initialBatches = await client.batches();
    await expectLater(
      client.apply(initialRevision, [
        plan.decisions.first,
        plan.decisions.first,
      ]),
      throwsA(isA<PlatformException>()),
    );
    expect((await client.snapshot()).revision, initialRevision);
    expect(await client.batches(), initialBatches);
    expect(await client.apply(initialRevision, plan.decisions), 'saved');
    expect(await client.apply(initialRevision, plan.decisions), 'stale');
    data = await client.snapshot();
    plan = WeChatImportPreview.plan(file, data.rows);
    expect(plan.count(ImportAction.existing), 3);
    final oldTransfer = plan.decisions.last.existing!.entry;
    await ledger.add(
      PreviewEntry(
        oldTransfer.name,
        oldTransfer.cents,
        oldTransfer.date,
        '学习',
        id: oldTransfer.id,
        type: EntryType.transfer,
      ),
    );
    final completed = row(
      '${tag}TRANSFER',
      kind: '转账',
      status: '对方已收钱',
      cents: 21,
    );
    data = await client.snapshot();
    plan = WeChatImportPreview.plan(
      WeChatStatement([sameAmount, completed], []),
      data.rows,
    );
    expect(plan.count(ImportAction.existing), 1);
    expect(plan.count(ImportAction.update), 1);
    expect(await client.apply(data.revision, plan.decisions), 'saved');
    final revision = (await client.snapshot()).revision;
    await debug.invokeMethod<void>('emitLedger', {
      'package': 'com.tencent.mm',
      'lines': ['微信支付', '已支付¥781.33', '交易号：$tag'],
      'posted': now.millisecondsSinceEpoch,
      'key': tag,
    });
    final result = await client.snapshot();
    expect(result.revision, revision);
    final updated = result.rows.singleWhere(
      (item) => item.officialTransactionId == completed.transactionId,
    );
    expect(updated.entry.id, oldTransfer.id);
    expect(updated.officialStatus, '对方已收钱');
    expect(updated.entry.category, '学习');
    expect((await client.batches()).first['updated'], 1);
  });

  testWidgets('微信预览核对隔离 SQLite 的通知编号和手动补记', (tester) async {
    const debug = MethodChannel('dailylife/debug_payment_simulation');
    const ledger = LocalLedger();
    final now = DateTime.now().toUtc();
    final id = 'IMPORT${now.microsecondsSinceEpoch}';
    await debug.invokeMethod<void>('emitLedger', {
      'package': 'com.tencent.mm',
      'lines': ['微信支付', '已支付¥31.29', '交易号：$id'],
      'posted': now.millisecondsSinceEpoch,
      'key': id,
    });
    await ledger.add(PreviewEntry(id, 1555, now, '学习'));

    Future<List<Map<Object?, Object?>>> snapshot() async => (await debug
        .invokeListMethod<Map<Object?, Object?>>('statementPreviewSnapshot'))!;

    final before = await snapshot();
    final rows = [
      for (final row in before)
        ImportLedgerRow(
          entry: PreviewEntry(
            row['name'] as String,
            row['cents'] as int,
            DateTime.fromMillisecondsSinceEpoch(row['occurred'] as int),
            '其他',
            id: row['id'] as int,
            type: row['type'] == null
                ? null
                : EntryType.values.byName(row['type'] as String),
            pending: row['status'] == 'pending',
            allowance: row['allowance'] == true,
          ),
          source: row['source'] as String,
          referenceHash: row['hash'] as String?,
          discarded: row['status'] == 'discarded',
        ),
    ];
    WeChatStatementRow bill(String identifier, int cents) => WeChatStatementRow(
      time: now,
      cents: cents,
      direction: '支出',
      type: '商户消费',
      status: '支付成功',
      paymentMethod: '零钱',
      counterparty: '测试商家',
      description: '',
      transactionId: identifier,
      merchantId: '',
      note: '',
    );
    final preview = WeChatImportPreview.plan(
      WeChatStatement([bill(id, 3129), bill('${id}MANUAL', 1555)], []),
      rows,
    );
    expect(preview.decisions.first.action, ImportAction.update);
    expect(preview.decisions.first.existing?.source, 'WECHAT');
    expect(preview.decisions.last.action, ImportAction.review);
    expect(
      preview.decisions.last.candidates.any((item) => item.entry.name == id),
      true,
    );
    expect(await snapshot(), unorderedEquals(before));
  });

  testWidgets('daily tasks are saved, edited, completed and deleted', (
    tester,
  ) async {
    const store = LocalTasks();
    const title = '自动化本地任务';
    const edited = '自动化任务已编辑';
    for (final task in await store.list()) {
      if (task.title == title || task.title == edited) await store.delete(task);
    }
    await tester.pumpWidget(const DailyLife());
    await tester.pumpAndSettle();
    await tester.tap(control('task.add'));
    await tester.pumpAndSettle();
    await tester.enterText(control('task.name'), title);
    await tester.tap(control('task.save'));
    await tester.pumpAndSettle();

    Future<void> waitForTitle(String name) async {
      for (
        var count = 0;
        count < 30 && find.text(name).evaluate().isEmpty;
        count++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text(name), findsOneWidget);
    }

    await waitForTitle(title);
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    await tester.enterText(control('task.name'), edited);
    await tester.tap(control('task.save'));
    await tester.pumpAndSettle();
    await waitForTitle(edited);
    final checkbox = find.byWidgetPredicate(
      (widget) => widget is Checkbox && widget.semanticLabel == edited,
    );
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    final stored = (await store.list()).singleWhere(
      (task) => task.title == edited,
    );
    expect(stored.done, true);
    expect(DateUtils.isSameDay(stored.day, DateTime.now()), true);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const DailyLife());
    await waitForTitle(edited);
    expect(tester.widget<Checkbox>(checkbox).value, true);
    await tester.tap(find.text(edited));
    await tester.pumpAndSettle();
    await tester.tap(control('task.delete'));
    await tester.pumpAndSettle();
    await tester.tap(control('task.delete.confirm'));
    await tester.pumpAndSettle();
    expect((await store.list()).where((task) => task.id == stored.id), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('three slots, repeating occurrences and daily reminders', (
    _,
  ) async {
    const store = LocalTasks();
    const reminders = MethodChannel('dailylife/reminders');
    await const MethodChannel('dailylife/tasks')
        .invokeMethod<void>('testLegacyTasks');
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day + 20);
    final tomorrow = DateTime(start.year, start.month, start.day + 1);
    final nextWeek = DateTime(start.year, start.month, start.day + 7);
    final tag = '三项回归${now.microsecondsSinceEpoch}';
    Future<List<Task>> on(DateTime day) async =>
        (await store.list(day))
            .where((task) => DateUtils.isSameDay(task.day, day))
            .toList();
    Future<bool?> evening(DateTime day) =>
        reminders.invokeMethod<bool>('testEvening', taskDay(day));
    expect(await evening(start), false);
    await store.save(Task('$tag每日', day: start, repeat: TaskRepeat.daily));
    await store.save(Task('$tag每周', day: start, repeat: TaskRepeat.weekly));
    await store.save(Task('$tag单次', day: start));
    expect(await evening(start), true);
    final firstDay = await on(start);
    expect(firstDay, hasLength(3));
    for (final task in firstDay) {
      await store.complete(task, true);
    }
    expect(await evening(start), false);
    await expectLater(
      store.save(Task('$tag超限', day: start)),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'day_full',
        ),
      ),
    );
    expect((await on(tomorrow)).single.done, false);
    expect(await on(nextWeek), hasLength(2));
    await store.save(Task('$tag下周单次', day: nextWeek));
    await expectLater(
      store.save(Task('$tag未来冲突', day: tomorrow, repeat: TaskRepeat.daily)),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'day_full',
        ),
      ),
    );
    await store.delete((await on(tomorrow)).single);
    expect(await on(tomorrow), isEmpty);
    expect((await on(start)).every((task) => task.done), true);

    Future<void> setReminder(String kind, bool enabled, int minute) =>
        reminders.invokeMethod<void>('save', {
          'kind': kind,
          'enabled': enabled,
          'minute': minute,
        });
    await setReminder('MORNING', true, 480);
    await setReminder('EVENING', true, 1260);
    await setReminder('MORNING', true, 510);
    expect(
      await reminders.invokeMethod<bool>('testScheduled', 'MORNING'),
      true,
    );
    expect(
      await reminders.invokeMethod<bool>('testScheduled', 'EVENING'),
      true,
    );
    final state = await reminders.invokeMapMethod<Object?, Object?>('state');
    expect((state!['MORNING'] as Map)['minute'], 510);
    expect(state['exactAllowed'], isA<bool>());
    final nextMorning = DateTime.fromMillisecondsSinceEpoch(
      (state['MORNING'] as Map)['nextAt'] as int,
    );
    final nextEvening = DateTime.fromMillisecondsSinceEpoch(
      (state['EVENING'] as Map)['nextAt'] as int,
    );
    expect(nextMorning.isAfter(DateTime.now()), isTrue);
    expect((nextMorning.hour, nextMorning.minute), (8, 30));
    expect((nextEvening.hour, nextEvening.minute), (21, 0));
    await setReminder('MORNING', false, 510);
    expect(
      await reminders.invokeMethod<bool>('testScheduled', 'MORNING'),
      false,
    );
    expect(
      await reminders.invokeMethod<bool>('testScheduled', 'EVENING'),
      true,
    );
    await setReminder('EVENING', false, 1260);

    for (final task in firstDay) {
      await store.delete(task, future: task.repeat != TaskRepeat.none);
    }
    await store.delete((await on(nextWeek)).single);
  });

  testWidgets('complete a task, add an expense and verify totals', (
    tester,
  ) async {
    final expectedToday = DateTime.now().day == 1 ? '¥62.25' : '¥25.75';
    await tester.pumpWidget(const DailyLife(preview: true));
    await tester.pumpAndSettle();
    final checkbox = find.byWidgetPredicate(
      (widget) => widget is Checkbox && widget.semanticLabel == '完成课程作业',
    );
    await tester.ensureVisible(checkbox);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(checkbox).value, true);

    await tester.tap(control('nav.ledger'));
    await tester.pumpAndSettle();
    await tester.tap(control('entry.add'));
    await tester.pumpAndSettle();
    await tester.tap(control('entry.kind.expense'));
    await tester.pumpAndSettle();
    await tester.enterText(control('entry.name'), '自动化消费');
    await tester.enterText(control('entry.amount'), '3.25');
    await tester.tap(control('entry.save'));
    await tester.pumpAndSettle();
    expect(find.text(expectedToday), findsOneWidget);
    await tester.tap(control('nav.statistics'));
    await tester.pumpAndSettle();
    expect(find.text('¥62.25'), findsOneWidget);
    expect(find.textContaining('已完成 2 项'), findsWidgets);

    await tester.tap(control('nav.today'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(control('today.settings'));
    await tester.tap(control('today.settings'));
    await tester.pumpAndSettle();
    await tester.tap(control('theme.dark'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(control('theme.dark'))).brightness,
      Brightness.dark,
    );
    await tester.tap(control('theme.light'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(control('theme.light'))).brightness,
      Brightness.light,
    );
    await tester.tap(control('theme.system'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );
  });

  testWidgets(
    'local ledger persists rows, flags repeats and reviews a payment',
    (tester) async {
      const ledger = MethodChannel('dailylife/ledger');
      const simulation = MethodChannel('dailylife/debug_payment_simulation');
      const posted = 946684800000;
      Future<void> emit(String key, int time, List<String> lines) =>
          simulation.invokeMethod<void>('emitLedger', {
            'package': 'com.eg.android.AlipayGphone',
            'key': key,
            'posted': time,
            'lines': lines,
          });
      Future<List<Map<Object?, Object?>>> rows() async {
        final state = await ledger.invokeMapMethod<Object?, Object?>('state');
        return (state!['entries'] as List).cast<Map<Object?, Object?>>();
      }

      const first = ['交易提醒', '你有一笔34.56元的支出，点击领取7个支付宝积分。', '收款方：自动化账本候选'];
      await emit('ledger-demo-first', posted, first);
      await emit('ledger-demo-first', posted, first);
      await emit('ledger-demo-first', posted + 1000, [
        '消费成功',
        '支付金额：34.56',
        '商户名称：自动化账本疑似重复',
      ]);
      final original = (await rows()).singleWhere(
        (row) => row['name'] == '自动化账本候选',
      );
      final repeated = (await rows()).singleWhere(
        (row) => row['name'] == '自动化账本疑似重复',
      );
      expect(original['cents'], 3456);
      expect(original['usesPostTime'], true);
      expect(repeated['pending'], true);
      expect(repeated['reason'], 'similar');
      if (original['type'] != 'transfer') {
        await ledger.invokeMethod<void>('review', {
          'id': original['id'],
          'type': 'transfer',
        });
      }
      final reviewed = (await rows()).singleWhere(
        (row) => row['id'] == original['id'],
      );
      expect(reviewed['pending'], false);
      expect(reviewed['type'], 'transfer');
      await tester.pumpWidget(const DailyLife());
      await tester.pumpAndSettle();
      await tester.tap(control('nav.ledger'));
      await tester.pumpAndSettle();
      final scrollable = find.byType(Scrollable).hitTestable().first;
      await tester.scrollUntilVisible(
        find.text('¥34.56 · 疑似重复'),
        160,
        scrollable: scrollable,
      );
      expect(find.text('¥34.56 · 疑似重复'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('自动化账本候选'),
        160,
        scrollable: scrollable,
      );
      expect(find.text('自动化账本候选'), findsOneWidget);
      expect(find.text('食堂午餐'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('allowance uses migrated ledger, net expenses and review state', (
    _,
  ) async {
    const debug = MethodChannel('dailylife/debug_payment_simulation');
    const ledger = LocalLedger();
    await debug.invokeMethod<void>('checkAllowanceMigration');
    await debug.invokeMethod<void>('checkCombinedCapture');

    final month = DateTime(2020, 7, 15, 12);
    final token = '生活费回归${DateTime.now().microsecondsSinceEpoch}';
    Future<List<PreviewEntry>> entries() async => (await ledger.read()).entries
        .where((row) => row.name.startsWith(token))
        .toList();
    Future<MonthlyLedger> summary([DateTime? date]) async =>
        MonthlyLedger(date ?? month, await entries());
    Future<void> add(
      String name,
      int cents,
      EntryType type, {
      bool allowance = false,
      int? id,
      DateTime? date,
    }) => ledger.add(
      PreviewEntry(
        '$token$name',
        cents,
        date ?? month,
        '其他',
        id: id,
        type: type,
        allowance: allowance,
      ),
    );
    Future<void> emit(String key, String package, List<String> lines) =>
        debug.invokeMethod<void>('emitLedger', {
          'package': package,
          'key': '$token$key',
          'posted': DateTime(2020, 8, 1, 12).millisecondsSinceEpoch,
          'lines': [
            ...lines,
            '交易时间：2020-07-15 12:00:00',
            '${key == '待确认' ? '收款方' : '商户名称'}：$token$key',
          ],
        });
    const wechat = 'com.tencent.mm';
    const alipay = 'com.eg.android.AlipayGphone';
    const payment = ['微信支付', '付款成功', '支付金额：25.00'];

    await add('首笔', 200000, EntryType.income, allowance: true);
    expect((await summary()).allowanceBalance, 200000);
    await emit('微信消费', wechat, payment);
    await emit('微信消费', wechat, payment);
    expect((await summary()).allowanceBalance, 197500);
    await emit('支付宝消费', alipay, ['交易提醒', '你有一笔15.00元的支出。']);
    expect((await summary()).allowanceBalance, 196000);
    await add('追加', 50000, EntryType.income, allowance: true);
    expect((await summary()).allowanceBalance, 246000);
    await emit('退款', wechat, ['微信支付', '退款成功', '退款金额：25.00']);
    expect((await summary()).allowanceBalance, 248500);
    await add('补录', 1000, EntryType.expense);
    await add('普通收入', 12300, EntryType.income);
    await add('转账', 99000, EntryType.transfer);
    expect((await summary()).allowanceBalance, 247500);
    expect((await summary()).total(EntryType.income), 262300);

    await emit('待确认', alipay, ['交易提醒', '支付金额：6.00']);
    final pending = (await entries()).singleWhere(
      (row) => row.name == '$token待确认',
    );
    expect(pending.pending, true);
    expect((await summary()).allowanceBalance, 247500);
    await ledger.review(pending, EntryType.expense);
    expect((await summary()).allowanceBalance, 246900);

    final captured = (await entries()).singleWhere(
      (row) => row.name == '$token微信消费',
    );
    expect(captured.category, '其他');
    expect(captured.pending, false);
    await ledger.add(
      PreviewEntry(
        captured.name,
        captured.cents,
        captured.date,
        '餐饮',
        id: captured.id,
        type: EntryType.expense,
      ),
    );
    expect(
      (await entries()).singleWhere((row) => row.id == captured.id).category,
      '餐饮',
    );
    expect((await summary()).allowanceBalance, 246900);
    await add(
      '微信消费',
      3000,
      EntryType.expense,
      id: captured.id,
      date: DateTime(2020, 8, 2),
    );
    expect((await summary()).allowanceBalance, 249400);
    final nextMonth = await summary(DateTime(2020, 8));
    expect(nextMonth.allowanceTotal, 0);
    expect(nextMonth.netExpense, 3000);
    expect(nextMonth.allowanceBalance, -3000);
    await ledger.delete(captured);
    await emit('微信消费', wechat, payment);
    expect((await summary(DateTime(2020, 8))).netExpense, 0);
    expect((await entries()).where((row) => row.id == captured.id), isEmpty);

    final extra = (await entries()).singleWhere(
      (row) => row.name == '$token追加',
    );
    await add('追加', 40000, EntryType.income, id: extra.id, allowance: true);
    expect((await summary()).allowanceBalance, 239400);
    await ledger.delete(extra);
    expect((await summary()).allowanceBalance, 199400);
    final reopened = await const LocalLedger().read();
    expect(
      reopened.entries.singleWhere((row) => row.name == '$token首笔').allowance,
      true,
    );
  });

  testWidgets(
    'ordinary notification defaults, same amounts and explicit exceptions',
    (_) async {
      const debug = MethodChannel('dailylife/debug_payment_simulation');
      const ledger = LocalLedger();
      const wechat = 'com.tencent.mm';
      const alipay = 'com.eg.android.AlipayGphone';
      final month = DateTime(2020, 10);
      final posted = month.millisecondsSinceEpoch;
      final tag = DateTime.now().microsecondsSinceEpoch.toString();
      final tagDate = DateTime(2020, 10, 2);
      Future<void> emit(
        String source,
        String key,
        int time,
        List<String> lines,
      ) => debug.invokeMethod<void>('emitLedger', {
        'package': source,
        'key': '$tag$key',
        'posted': posted + time,
        'lines': lines,
      });
      Future<MonthlyLedger> summary() async =>
          MonthlyLedger(month, (await ledger.read()).entries);
      await ledger.add(
        PreviewEntry(
          '合成生活费',
          100000,
          tagDate,
          '其他',
          type: EntryType.income,
          allowance: true,
        ),
      );
      await emit(wechat, 'batch', 1000, ['[5条]微信支付：已支付¥0.01']);
      await emit(wechat, 'batch', 1000, ['[5条]微信支付：已支付¥0.01']);
      await emit(alipay, 'application', 1000, ['基金申购申请受理成功通知', '申请金额：¥10.00']);
      await emit(alipay, 'payment', 1000, ['交易提醒：你有一笔10.00元的支出']);
      expect((await summary()).allowanceBalance, 98999);
      await emit(wechat, 'batch', 2000, ['[6条]微信支付：已支付¥0.01']);
      await emit(wechat, 'another', 2100, ['微信支付', '已支付¥0.01']);
      await emit(wechat, 'batch', 2200, ['[6条]微信支付：已支付¥0.01']);
      await emit(wechat, 'friend', 2600, [
        '微信支付',
        '付款成功',
        '个人收款码',
        '付款金额：¥0.01',
      ]);
      await emit(alipay, 'bill', 2700, ['账单提醒', '支付金额：¥35.00']);
      final result = await summary();
      expect(
        result.entries.where(
          (entry) => entry.type == EntryType.expense && entry.cents == 1,
        ),
        hasLength(3),
      );
      expect(
        result.entries.where(
          (entry) => entry.type == EntryType.transfer && entry.cents == 1,
        ),
        hasLength(1),
      );
      final expense = result.entries.singleWhere(
        (entry) => entry.cents == 1000,
      );
      expect(expense.category, '其他');
      expect(result.allowanceBalance, 98997);
      await ledger.review(expense, EntryType.nonExpense);
      expect((await summary()).allowanceBalance, 99997);
    },
  );

  testWidgets('isolated synthetic payments use native parser and session', (
    _,
  ) async {
    const debug = MethodChannel('dailylife/debug_payment_simulation');
    const real = MethodChannel('dailylife/payment_probe');
    const wechat = 'com.tencent.mm';
    const alipay = 'com.eg.android.AlipayGphone';

    Future<void> start(String source) =>
        debug.invokeMethod<void>('start', source);
    Future<void> emit(String source, List<String> lines) =>
        debug.invokeMethod<void>('emit', {'package': source, 'lines': lines});
    Future<Map<Object?, Object?>?> result() async {
      final state = await debug.invokeMapMethod<Object?, Object?>('state');
      expect(state?['source'], 'simulation');
      return state?['result'] as Map<Object?, Object?>?;
    }

    await start(wechat);
    const expense = [
      '微信支付',
      '消费成功',
      '支付金额：¥3.21',
      '商户名称：测试商户',
      '支付时间：2026-01-01 10:12:30',
      '交易号：SYNTHETIC1234',
    ];
    await emit('com.example.unrelated', expense);
    await emit(wechat, ['聊天好友', '支付成功 ¥9.99']);
    expect(await result(), isNull);
    await emit(wechat, expense);
    final captured = await result();
    expect(captured?['cents'], 321);
    expect(captured?['merchant'], '测试商户');
    expect(captured?['transactionTime'], '2026-01-01 10:12:30');
    expect(captured?['transactionIdSuffix'], '1234');
    await emit(wechat, expense);
    expect(await result(), captured);

    await start(wechat);
    await emit(wechat, ['好友：[微信红包]']);
    expect((await result())?['cents'], isNull);
    await emit(wechat, ['微信支付', '红包领取成功', '领取金额：¥2.00']);
    expect((await result())?['type'], '红包');
    expect((await result())?['cents'], 200);

    await start(alipay);
    await emit(alipay, ['交易提醒', '你有一笔12.34元的支出，点击领取8个支付宝积分。']);
    expect((await result())?['cents'], 1234);
    expect((await result())?['type'], '消费');
    await start(alipay);
    await emit(alipay, ['退款成功', '退款金额：5元']);
    expect((await result())?['type'], '退款');
    await start(alipay);
    await emit(alipay, ['转账成功', '转账金额：10元']);
    expect((await result())?['type'], '转账');

    final realState = await real.invokeMapMethod<Object?, Object?>('state');
    expect(realState?['connected'], false);
    expect(realState?['result'], isNull);

    await debug.invokeMethod<void>('emitLedgerWhileStopped', {
      'package': wechat,
      'key': 'ledger-background-transfer',
      'posted': 946695000000,
      'lines': ['微信支付', '付款成功', '个人收款码', '付款金额：¥4.56', '收款方：自动化后台转账'],
    });
    const ledger = MethodChannel('dailylife/ledger');
    final state = await ledger.invokeMapMethod<Object?, Object?>('state');
    final transfer = (state!['entries'] as List)
        .cast<Map<Object?, Object?>>()
        .singleWhere((row) => row['name'] == '自动化后台转账');
    expect(transfer['cents'], 456);
    expect(transfer['type'], 'transfer');
    expect(transfer['pending'], false);
  });
}
