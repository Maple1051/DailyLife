import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'daily_theme.dart';

import '../features/today/today_page.dart';
import '../features/today/local_tasks.dart';
import '../features/ledger/ledger_page.dart';
import '../features/ledger/local_ledger.dart';
import '../features/statistics/statistics_page.dart';
import '../features/settings/settings_page.dart';

class DailyLife extends StatefulWidget {
  const DailyLife({super.key, this.preview = false});
  final bool preview;
  @override
  State<DailyLife> createState() => _DailyLifeState();
}

class _DailyLifeState extends State<DailyLife> with WidgetsBindingObserver {
  ThemeMode mode = ThemeMode.system;
  int tab = 0;
  DateTime today = DateUtils.dateOnly(DateTime.now());
  DateTime? selectedTaskDay;
  late final demoTasks = sampleTasks();
  final taskStore = const LocalTasks();
  List<Task> savedTasks = [];
  bool tasksBusy = false;
  bool tasksLoadFailed = false;
  late final demoEntries = sampleEntries(today);
  int nextDemoEntryId = 1;
  final ledger = const LocalLedger();
  LedgerSnapshot? snapshot;
  Timer? poll;
  bool loadFailed = false;
  int refreshVersion = 0;

  @override
  void initState() {
    super.initState();
    if (widget.preview) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(refresh());
    unawaited(loadTasks());
    poll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(refresh());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refresh());
      if (!tasksBusy) unawaited(loadTasks());
    }
  }

  Future<void> loadTasks() async {
    try {
      final selected = selectedTaskDay;
      final tasks = await taskStore.list(
        selected != null && selected.isAfter(today) ? selected : today,
      );
      if (mounted) {
        setState(() {
          savedTasks = tasks;
          tasksLoadFailed = false;
        });
      }
    } on Exception {
      if (mounted) setState(() => tasksLoadFailed = true);
    }
  }

  Future<void> changeTasks(Future<void> Function() change) async {
    if (tasksBusy) return;
    setState(() => tasksBusy = true);
    try {
      await change();
      await loadTasks();
    } finally {
      if (mounted) setState(() => tasksBusy = false);
    }
  }

  Future<void> saveTask(Task? previous, Task task) async {
    if (widget.preview) {
      setState(() {
        if (previous == null) {
          demoTasks.add(task);
        } else {
          demoTasks[demoTasks.indexOf(previous)] = task;
        }
      });
      return;
    }
    await changeTasks(() async {
      await taskStore.save(task, originDay: previous?.day);
      if (mounted && task.day != null) {
        setState(
          () => selectedTaskDay = DateUtils.isSameDay(task.day, today)
              ? null
              : task.day,
        );
      }
    });
  }

  @override
  void dispose() {
    if (!widget.preview) WidgetsBinding.instance.removeObserver(this);
    poll?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    final day = DateUtils.dateOnly(DateTime.now());
    if (mounted && day != today) {
      setState(() => today = day);
      if (!tasksBusy) unawaited(loadTasks());
    }
    final version = ++refreshVersion;
    try {
      final value = await ledger.read();
      if (!mounted || version != refreshVersion) return;
      setState(() {
        snapshot = value;
        loadFailed = false;
      });
    } on Exception {
      if (mounted && version == refreshVersion) {
        setState(() => loadFailed = true);
      }
    }
  }

  Future<void> add(PreviewEntry entry) async {
    if (widget.preview) {
      setState(() {
        final id = entry.id ?? nextDemoEntryId++;
        demoEntries.removeWhere((row) => row.id == id);
        demoEntries.insert(
          0,
          PreviewEntry(
            entry.name,
            entry.cents,
            entry.date,
            entry.category,
            type: entry.type,
            id: id,
            allowance: entry.allowance,
          ),
        );
      });
    } else {
      await ledger.add(entry);
      await refresh();
    }
  }

  Future<void> delete(PreviewEntry entry) async {
    if (widget.preview) {
      setState(() => demoEntries.remove(entry));
    } else {
      await ledger.delete(entry);
      await refresh();
    }
  }

  Future<void> review(PreviewEntry entry, EntryType? type) async {
    if (widget.preview) {
      setState(() => entry.pending = false);
    } else {
      await ledger.review(entry, type);
      await refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = widget.preview ? demoTasks : savedTasks;
    final taskDay = selectedTaskDay ?? today;
    final entries = widget.preview
        ? demoEntries
        : snapshot?.entries ?? <PreviewEntry>[];
    return MaterialApp(
      title: 'DailyLife',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      themeMode: mode,
      theme: DailyPalette.theme(Brightness.light),
      darkTheme: DailyPalette.theme(Brightness.dark),
      home: Builder(
        builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
          value:
              (Theme.of(context).brightness == Brightness.dark
                      ? SystemUiOverlayStyle.light
                      : SystemUiOverlayStyle.dark)
                  .copyWith(statusBarColor: Colors.transparent),
          child: Scaffold(
            body: IndexedStack(
              index: tab,
              children: [
                TodayPage(
                  today: today,
                  day: taskDay,
                  tasks: widget.preview
                      ? tasks
                      : tasks
                            .where(
                              (task) => DateUtils.isSameDay(task.day, taskDay),
                            )
                            .toList(),
                  preview: widget.preview,
                  busy: tasksBusy,
                  loadFailed: tasksLoadFailed,
                  onRetry: () => unawaited(loadTasks()),
                  onSave: saveTask,
                  onDate: (date) {
                    setState(
                      () => selectedTaskDay = DateUtils.isSameDay(date, today)
                          ? null
                          : date,
                    );
                    if (!widget.preview) unawaited(loadTasks());
                  },
                  onComplete: (task, done) => widget.preview
                      ? saveTask(task, task.withFlags(done: done))
                      : changeTasks(() => taskStore.complete(task, done)),
                  onDelete: (task, future) =>
                      changeTasks(() => taskStore.delete(task, future: future)),
                  onSettings: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SettingsPage(
                        preview: widget.preview,
                        initialMode: mode,
                        onTheme: (value) => setState(() => mode = value),
                        onPendingTransactions: () => setState(() => tab = 1),
                      ),
                    ),
                  ),
                ),
                LedgerPage(
                  today: today,
                  entries: entries,
                  preview: widget.preview,
                  snapshot: snapshot,
                  loadFailed: loadFailed,
                  onRefresh: () => unawaited(refresh()),
                  onAdd: add,
                  onDelete: delete,
                  onReview: review,
                ),
                StatisticsPage(
                  today: today,
                  tasks: tasks,
                  entries: entries,
                  preview: widget.preview,
                ),
              ],
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: tab,
              onDestinationSelected: (index) => setState(() => tab = index),
              destinations: const [
                NavigationDestination(
                  key: ValueKey('nav.today'),
                  icon: Icon(Icons.today_outlined),
                  label: '今日',
                ),
                NavigationDestination(
                  key: ValueKey('nav.ledger'),
                  icon: Icon(Icons.receipt_long_outlined),
                  label: '记账',
                ),
                NavigationDestination(
                  key: ValueKey('nav.statistics'),
                  icon: Icon(Icons.insert_chart_outlined),
                  label: '统计',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
