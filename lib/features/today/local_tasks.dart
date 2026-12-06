import 'package:flutter/services.dart';

enum TaskRepeat {
  none('不重复'),
  daily('每天'),
  weekly('每周');

  const TaskRepeat(this.label);
  final String label;
}

String taskDay(DateTime date) => date.toIso8601String().split('T').first;

class Task {
  const Task(
    this.title, {
    this.id,
    this.day,
    this.done = false,
    this.repeat = TaskRepeat.none,
  });

  final int? id;
  final DateTime? day;
  final String title;
  final bool done;
  final TaskRepeat repeat;

  Task withFlags({bool? done}) =>
      Task(title, id: id, day: day, done: done ?? this.done, repeat: repeat);

  bool isDue(DateTime now) {
    final scheduled = day ?? now;
    return !now.isBefore(
      DateTime(scheduled.year, scheduled.month, scheduled.day + 1),
    );
  }
}

class LocalTasks {
  const LocalTasks();
  static const _channel = MethodChannel('dailylife/tasks');

  Future<List<Task>> list([DateTime? through]) async {
    final rows = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'list',
      through == null ? null : taskDay(through),
    );
    return rows!
        .map(
          (row) => Task(
            row['title'] as String,
            id: row['id'] as int,
            day: DateTime.parse(row['day'] as String),
            done: row['done'] == true,
            repeat: TaskRepeat.values.byName(
              row['repeat'] as String? ?? 'none',
            ),
          ),
        )
        .toList();
  }

  Future<void> save(Task task, {DateTime? originDay}) =>
      _channel.invokeMethod('save', {
        'id': task.id,
        'title': task.title,
        'day': taskDay(task.day!),
        'originDay': originDay == null ? null : taskDay(originDay),
        'done': task.done,
        'repeat': task.repeat.name,
      });

  Future<void> complete(Task task, bool done) => _channel.invokeMethod(
    'complete',
    {'id': task.id, 'day': taskDay(task.day!), 'done': done},
  );

  Future<void> delete(Task task, {bool future = false}) =>
      _channel.invokeMethod('delete', {
        'id': task.id,
        'day': taskDay(task.day!),
        'future': future,
      });
}
