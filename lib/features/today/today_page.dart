import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'local_tasks.dart';

List<Task> sampleTasks() => [
  const Task('复习操作系统', done: true),
  const Task('完成课程作业'),
  const Task('整理书桌'),
];

class TodayPage extends StatelessWidget {
  const TodayPage({
    super.key,
    required this.day,
    required this.today,
    required this.tasks,
    required this.onDate,
    required this.onSettings,
    required this.onSave,
    required this.onComplete,
    required this.onDelete,
    required this.preview,
    required this.busy,
    required this.loadFailed,
    required this.onRetry,
  });

  final DateTime day, today;
  final List<Task> tasks;
  final ValueChanged<DateTime> onDate;
  final VoidCallback onSettings, onRetry;
  final Future<void> Function(Task?, Task) onSave;
  final Future<void> Function(Task, bool) onComplete, onDelete;
  final bool preview, busy, loadFailed;

  Future<void> run(BuildContext context, Future<void> Function() change) async {
    try {
      await change();
    } on PlatformException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message ?? '任务操作失败，请重试')));
      }
    } on Exception {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('任务操作失败，请重试')));
      }
    }
  }

  Future<DateTime?> pickDay(BuildContext context, DateTime initial) =>
      showDatePicker(
        context: context,
        initialDate: initial,
        firstDate: DateTime(1900),
        lastDate: DateTime(today.year + 10, 12, 31),
      );

  Future<void> editTask(BuildContext context, [Task? task]) async {
    var title = task?.title ?? '';
    var date = task?.day ?? day;
    var repeat = TaskRepeat.none;
    final recurring = task != null && task.repeat != TaskRepeat.none;
    final result = await showDialog<Object>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            task == null
                ? '安排一件事'
                : recurring
                ? '编辑这一天'
                : '编辑这件事',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const ValueKey('task.name'),
                  initialValue: title,
                  autofocus: task == null,
                  maxLength: 80,
                  decoration: const InputDecoration(labelText: '任务名称'),
                  onChanged: (value) => update(() => title = value),
                ),
                TextButton(
                  onPressed: () async {
                    final picked = await pickDay(context, date);
                    if (picked != null && context.mounted) {
                      update(() => date = picked);
                    }
                  },
                  child: Text(
                    MaterialLocalizations.of(context).formatFullDate(date),
                  ),
                ),
                if (!recurring)
                  DropdownButtonFormField<TaskRepeat>(
                    initialValue: repeat,
                    decoration: const InputDecoration(labelText: '重复'),
                    items: TaskRepeat.values
                        .map(
                          (option) => DropdownMenuItem(
                            value: option,
                            child: Text(option.label),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        update(() => repeat = value ?? TaskRepeat.none),
                  ),
              ],
            ),
          ),
          actions: [
            if (task != null && !preview)
              TextButton(
                key: const ValueKey('task.delete'),
                onPressed: () async {
                  final removal = await showDialog<String>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('删除这项任务？'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消'),
                        ),
                        if (recurring && !day.isBefore(today))
                          TextButton(
                            onPressed: () => Navigator.pop(context, 'future'),
                            child: const Text('从此日停止重复'),
                          ),
                        FilledButton(
                          key: const ValueKey('task.delete.confirm'),
                          onPressed: () => Navigator.pop(context, 'one'),
                          child: Text(recurring ? '仅删除这一天' : '删除'),
                        ),
                      ],
                    ),
                  );
                  if (removal != null && context.mounted) {
                    Navigator.pop(context, removal);
                  }
                },
                child: const Text('删除'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('task.save'),
              onPressed: title.trim().isEmpty
                  ? null
                  : () => Navigator.pop(
                      context,
                      Task(
                        title.trim(),
                        id: task?.id,
                        day: date,
                        done: task?.done ?? false,
                        repeat: repeat,
                      ),
                    ),
              child: Text(task == null ? '添加' : '保存'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (result is Task) {
      await run(context, () => onSave(task, result));
    } else if (result is String && task != null) {
      await run(context, () => onDelete(task, result == 'future'));
    }
  }

  Widget slot(BuildContext context, int index, Task? task) {
    final colors = Theme.of(context).colorScheme;
    final number = (index + 1).toString().padLeft(2, '0');
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      minLeadingWidth: 36,
      minTileHeight: 64,
      leading: index >= 3
          ? null
          : Text(
              number,
              style: TextStyle(
                color: colors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
      title: Text(
        task?.title ?? '+ 安排一件事',
        style: TextStyle(
          color: task?.done == true || task == null
              ? colors.onSurfaceVariant
              : colors.onSurface,
          decoration: task?.done == true ? TextDecoration.lineThrough : null,
        ),
      ),
      key: task == null && index == tasks.length
          ? const ValueKey('task.add')
          : null,
      onTap: busy ? null : () => editTask(context, task),
      trailing: task == null
          ? null
          : Checkbox(
              semanticLabel: task.title,
              value: task.done,
              onChanged: busy || day.isAfter(today)
                  ? null
                  : (value) =>
                        run(context, () => onComplete(task, value ?? false)),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final done = tasks.where((task) => task.done).length;
    final percent = tasks.isEmpty ? 0 : (done * 100 / tasks.length).round();
    final finished = tasks.isNotEmpty && done == tasks.length;
    return Material(
      color: colors.surface,
      child: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
          children: [
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey('today.date'),
                      onPressed: () async {
                        final picked = await pickDay(context, day);
                        if (picked != null) onDate(picked);
                      },
                      icon: const Icon(Icons.calendar_today_outlined, size: 17),
                      label: Text(
                        '${day.month}月${day.day}日 · 星期${'一二三四五六日'[day.weekday - 1]}',
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('today.settings'),
                  onPressed: onSettings,
                  tooltip: '设置',
                  icon: const Icon(Icons.settings_outlined),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text(
              '一天只做三件事',
              style: theme.textTheme.headlineLarge?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '不赶时间，只管完成。',
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 30),
            Wrap(
              spacing: 10,
              children: [
                Text('已完成 $done / ${tasks.length} 项'),
                Text(
                  '$percent%',
                  style: TextStyle(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              minHeight: 3,
              value: tasks.isEmpty ? 0 : done / tasks.length,
              semanticsLabel: '任务完成进度',
            ),
            const SizedBox(height: 8),
            if (loadFailed)
              ListTile(
                title: const Text('无法读取任务'),
                trailing: TextButton(
                  onPressed: onRetry,
                  child: const Text('重试'),
                ),
              ),
            if (tasks.length > 3)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('这天已有超过三件事，请调整已有任务。'),
              ),
            for (
              var index = 0;
              index < (tasks.length > 3 ? tasks.length : 3);
              index++
            ) ...[
              Divider(height: 1, color: colors.outlineVariant),
              slot(context, index, index < tasks.length ? tasks[index] : null),
            ],
            Divider(height: 1, color: colors.outlineVariant),
            const SizedBox(height: 25),
            if (finished && DateUtils.isSameDay(day, today)) ...[
              const Text('今天的事情已经做完了。'),
              Text(
                '剩下的时间，留给生活。',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ] else
              Text(
                '最多三件，留一点空白也可以。',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}
