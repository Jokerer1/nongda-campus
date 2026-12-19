import 'package:flutter/foundation.dart';

import 'todo_reminders.dart';
import 'todo_store.dart';

/// 待办 / 提醒板统一门面。
///
/// 所有待办读写与提醒排程都从这里收口：内部仍委托 [TodoStore]
/// （存储 key 与 JSON 结构保持原样：`nongda.todo.items` / `nongda.todo.groups`，
/// 不做任何迁移）和 [TodoReminderService]（原生 `nongda/alarm` 通道，
/// 闹钟 id 仍是 `todoId.hashCode & 0x7fffffff`，通知文案不变）。
class TodoBoard {
  TodoBoard({
    required TodoStore store,
    required TodoReminderService reminders,
    VoidCallback? onChanged,
  })  : _store = store,
        _reminders = reminders,
        _onChanged = onChanged;

  final TodoStore _store;
  final TodoReminderService _reminders;

  /// 待办内容变化后的回调：接到 controller 的 bumpTodoRevision，
  /// 让首页待办摘要等常驻页面刷新。
  final VoidCallback? _onChanged;

  void _notify() => _onChanged?.call();

  // ── 读 ────────────────────────────────────────────────────────────

  List<TodoItem> get items => _store.items;
  List<TodoItem> get pending => _store.pending;
  List<TodoItem> get finished => _store.finished;
  List<TodoGroup> get groups => _store.groups;
  String groupName(String id) => _store.groupName(id);

  TodoItem? byId(String id) {
    for (final e in _store.items) {
      if (e.id == id) return e;
    }
    return null;
  }

  /// 按来源去重键查找（自动来源用 source + sourceId 去重）。
  TodoItem? findBySource(String source, String sourceId) {
    for (final e in _store.items) {
      if (e.source == source && e.sourceId == sourceId) return e;
    }
    return null;
  }

  Future<void> load() => _store.load();

  // ── 写 ────────────────────────────────────────────────────────────

  /// 新增一条提醒：落盘 → 排原生提醒 → 通知首页。
  ///
  /// 自动来源（[source] != 'manual' 且 [sourceId] 非空）已存在同键条目时
  /// 不重复添加并返回 null；否则返回新增的条目。
  Future<TodoItem?> addReminder({
    String? id,
    required String title,
    String note = '',
    required DateTime dueAt,
    int remindMinutes = 0,
    String source = 'manual',
    String sourceId = '',
    bool pinned = false,
    String group = '',
  }) async {
    final item = TodoItem(
      id: id ?? newTodoId(),
      title: title,
      note: note,
      due: dueAt,
      remindMinutes: remindMinutes,
      source: source,
      sourceId: sourceId,
      pinned: pinned,
      group: group,
    );
    final before = _store.items.length;
    await _store.add(item);
    // TodoStore.add 对自动来源做了去重：条数没变说明是重复条目。
    if (_store.items.length == before) return null;
    await _reminders.schedule(item);
    _notify();
    return item;
  }

  /// 保存编辑器返回的条目：新建走 add，编辑走 update；随后按该条重排提醒
  /// （已完成 / 不提醒 / 已过期时 schedule 内部会撤掉旧闹钟）。
  Future<void> save(TodoItem item, {required bool isNew}) async {
    if (isNew) {
      await _store.add(item);
    } else {
      await _store.update(item);
    }
    await _reminders.schedule(item);
    _notify();
  }

  /// 标记完成：落盘 → 撤掉该条提醒 → 通知首页。
  Future<void> complete(String id) async {
    final item = byId(id);
    if (item == null || item.done) return;
    await _store.update(item.copyWith(done: true));
    await _reminders.cancel(id);
    _notify();
  }

  /// 取消完成：落盘 → 重新排提醒 → 通知首页。
  Future<void> reopen(String id) async {
    final item = byId(id);
    if (item == null || !item.done) return;
    final next = item.copyWith(done: false);
    await _store.update(next);
    await _reminders.schedule(next);
    _notify();
  }

  /// 删除：落盘 → 撤掉提醒 → 通知首页。
  Future<void> delete(String id) async {
    await _store.remove(id);
    await _reminders.cancel(id);
    _notify();
  }

  /// 只改条目自身字段（置顶 / 移动分组等），不动提醒、不通知首页。
  /// 与原待办页这两个操作的行为保持一致（都只 update 后 setState）。
  Future<void> update(TodoItem item) => _store.update(item);

  /// 从校园数据（作业 / 考试）汇入一条：只去重落盘，不立刻排提醒；
  /// 全部汇入后由调用方走 [rescheduleReminded]。返回是否真的新增。
  Future<bool> addFromSync(TodoItem item) async {
    final before = _store.items.length;
    await _store.add(item);
    return _store.items.length > before;
  }

  /// 把未完成且设了提醒的条目逐个交给原生排程（待办页同步汇入后调用）。
  Future<void> rescheduleReminded() async {
    for (final item in _store.items.where((e) => !e.done && e.reminded)) {
      await _reminders.schedule(item);
    }
  }

  // ── 分组 ──────────────────────────────────────────────────────────

  Future<TodoGroup> addGroup(String name) => _store.addGroup(name);

  Future<void> removeGroup(String id) => _store.removeGroup(id);

  // ── 提醒能力 / 原生桥接（统一从门面进出） ─────────────────────────

  /// 原生状态缓存（通知权限 / 精确闹钟 / 通知总开关 / 渠道开关）。
  ValueListenable<Map<String, bool>> get statusListenable =>
      _reminders.statusNotifier;

  Future<Map<String, bool>> refreshStatus() => _reminders.refreshStatus();

  Future<bool> requestNotificationPermission() =>
      _reminders.requestNotificationPermission();

  Future<bool> requestExactAlarmPermission() =>
      _reminders.requestExactAlarmPermission();

  /// 让原生按落盘的 atMillis 重排全部待办提醒，返回重排条数。
  Future<int> rescheduleAll() => _reminders.rescheduleAll();
}
