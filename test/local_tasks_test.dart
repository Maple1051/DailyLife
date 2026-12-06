import 'package:daily_life/app/daily_life.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('task changes persist when the app widget is recreated', (
    tester,
  ) async {
    const tasks = MethodChannel('dailylife/tasks');
    const ledger = MethodChannel('dailylife/ledger');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final history = <Object?, Object?>{
      'id': 99,
      'title': '昨天的任务',
      'day': yesterday.toIso8601String().split('T').first,
      'start': '09:00',
      'end': '10:00',
      'done': false,
      'important': false,
    };
    final saved = <Map<Object?, Object?>>[history];
    messenger.setMockMethodCallHandler(ledger, (_) async => {'entries': []});
    messenger.setMockMethodCallHandler(tasks, (call) async {
      switch (call.method) {
        case 'list':
          return saved;
        case 'save':
          final row = Map<Object?, Object?>.from(call.arguments as Map);
          row['id'] ??= 1;
          saved.removeWhere((entry) => entry['id'] == row['id']);
          saved.add(row);
        case 'delete':
          final data = call.arguments as Map;
          saved.removeWhere((entry) => entry['id'] == data['id']);
        case 'complete':
          final data = call.arguments as Map;
          saved.singleWhere((entry) => entry['id'] == data['id'])['done'] =
              data['done'];
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(tasks, null);
      messenger.setMockMethodCallHandler(ledger, null);
    });
    Finder control(String key) => find.byKey(ValueKey(key));
    await tester.pumpWidget(const DailyLife());
    await tester.pumpAndSettle();
    expect(find.text('昨天的任务'), findsNothing);
    await tester.tap(control('task.add'));
    await tester.pumpAndSettle();
    expect(find.text('开始时间'), findsNothing);
    expect(find.text('结束时间'), findsNothing);
    await tester.enterText(control('task.name'), '新任务');
    await tester.tap(control('task.save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新任务'));
    await tester.pumpAndSettle();
    await tester.enterText(control('task.name'), '编辑过的任务');
    await tester.tap(control('task.save'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(saved.last['done'], true);
    expect(saved.last.containsKey('start'), false);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const DailyLife());
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, true);
    await tester.tap(find.text('编辑过的任务'));
    await tester.pumpAndSettle();
    await tester.tap(control('task.delete'));
    await tester.pumpAndSettle();
    await tester.tap(control('task.delete.confirm'));
    await tester.pumpAndSettle();
    expect(saved, [history]);
    expect(find.text('+ 安排一件事'), findsNWidgets(3));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
