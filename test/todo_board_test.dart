import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda_core/nongda_core.dart';
import 'package:nongda/core/todo_board.dart';
import 'package:nongda/core/todo_reminders.dart';
import 'package:nongda/core/todo_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('nongda/alarm');
  late InMemoryKeyValueStore kv;
  late TodoStore store;
  late TodoReminderService reminders;
  late TodoBoard board;
  late List<MethodCall> calls;
  late ValueNotifier<String?> openTab;
  late int changes;

  setUp(() {
    kv = InMemoryKeyValueStore();
    store = TodoStore(kv);
    openTab = ValueNotifier<String?>(null);
    changes = 0;
    calls = <MethodCall>[];
    reminders = TodoReminderService(openTabNotifier: openTab, channel: channel);
    board = TodoBoard(
      store: store,
      reminders: reminders,
      onChanged: () => changes++,
    );
    // 测试替身：不依赖真机通知，只记录原生通道收到的调用。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'status') {
        return {
          'permission': true,
          'exactAlarm': true,
          'notificationsEnabled': true,
          'channelEnabled': true,
        };
      }
      if (call.method == 'schedule') return true;
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    reminders.dispose();
    openTab.dispose();
  });

  Map<String, dynamic> argMap(MethodCall c) =>
      Map<String, dynamic>.from(c.arguments as Map);

  test('addReminder → list 可见，提醒参数、闹钟 id、文案与落盘格式不变', () async {
    final due = DateTime.now().add(const Duration(days: 2));
    final item = await board.addReminder(
      title: '交作业：高数',
      note: '理学院',
      dueAt: due,
      remindMinutes: 60,
      source: 'homework',
      sourceId: 'hw-1',
    );

    expect(item, isNotNull);
    expect(board.items.length, 1);
    expect(board.pending.single.title, '交作业：高数');
    expect(changes, 1);

    // 落盘 key 与 JSON 字段保持原样（不迁移）。
    final raw = await kv.getString('nongda.todo.items');
    expect(raw, isNotNull);
    final decoded = (jsonDecode(raw!) as List).cast<Map<String, dynamic>>();
    expect(decoded.single.keys.toSet(), {
      'id',
      'title',
      'note',
      'due',
      'remindMinutes',
      'done',
      'source',
      'sourceId',
      'pinned',
      'group',
    });
    expect(decoded.single['due'], due.toIso8601String());
    expect(decoded.single['remindMinutes'], 60);

    // 原生 schedule 参数：id = hashCode & 0x7fffffff，atMillis 提前 60 分钟，文案不变。
    final schedule = calls.firstWhere((c) => c.method == 'schedule');
    final args = argMap(schedule);
    expect(args['id'], item!.id.hashCode & 0x7fffffff);
    expect(
      args['atMillis'],
      due.subtract(const Duration(minutes: 60)).millisecondsSinceEpoch,
    );
    expect(args['title'], '交作业：高数');
    expect(args['body'], '截止 ${formatTodoDue(due)}');
  });

  test('自动来源按 source+sourceId 去重，重复添加返回 null', () async {
    final due = DateTime.now().add(const Duration(days: 1));
    final first = await board.addReminder(
      title: '交作业：线代',
      dueAt: due,
      source: 'homework',
      sourceId: 'hw-2',
    );
    final second = await board.addReminder(
      title: '交作业：线代',
      dueAt: due,
      source: 'homework',
      sourceId: 'hw-2',
    );
    expect(first, isNotNull);
    expect(second, isNull);
    expect(board.items.length, 1);
    expect(board.findBySource('homework', 'hw-2')?.title, '交作业：线代');
    expect(changes, 1);
  });

  test('complete / reopen / delete 生效并同步原生提醒', () async {
    final due = DateTime.now().add(const Duration(days: 1));
    final item = (await board.addReminder(
      title: '复习',
      dueAt: due,
      remindMinutes: 30,
    ))!;
    final alarmId = item.id.hashCode & 0x7fffffff;

    await board.complete(item.id);
    expect(board.items.single.done, isTrue);
    expect(board.pending, isEmpty);
    expect(board.finished.single.id, item.id);
    expect(argMap(calls.lastWhere((c) => c.method == 'cancel'))['id'], alarmId);
    expect(changes, 2);

    await board.reopen(item.id);
    expect(board.items.single.done, isFalse);
    expect(board.pending.single.id, item.id);
    expect(argMap(calls.lastWhere((c) => c.method == 'schedule'))['id'], alarmId);
    expect(changes, 3);

    await board.delete(item.id);
    expect(board.items, isEmpty);
    expect(argMap(calls.lastWhere((c) => c.method == 'cancel'))['id'], alarmId);
    expect(changes, 4);
  });

  test('兼容已落盘的旧数据：原 key 原结构读入不丢，新增仍写回同一 key', () async {
    final oldDue = DateTime(2026, 12, 25, 8);
    // 旧版本写出的条目：没有 pinned / group 字段。
    await kv.setString(
      'nongda.todo.items',
      jsonEncode([
        {
          'id': 'old-1',
          'title': '旧待办',
          'note': '',
          'due': oldDue.toIso8601String(),
          'remindMinutes': 0,
          'done': false,
          'source': 'manual',
          'sourceId': '',
        }
      ]),
    );
    await board.load();
    expect(board.items.single.title, '旧待办');
    expect(board.items.single.due, oldDue);

    final due = DateTime.now().add(const Duration(days: 1));
    await board.addReminder(title: '新待办', dueAt: due);

    final decoded =
        jsonDecode((await kv.getString('nongda.todo.items'))!) as List;
    expect(decoded.length, 2);
    expect((decoded.first as Map)['title'], '旧待办');
    expect((decoded.last as Map)['title'], '新待办');
    expect((decoded.last as Map).containsKey('group'), isTrue);
  });
}
