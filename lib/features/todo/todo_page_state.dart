part of 'todo_page.dart';

class _TodoPageState extends State<TodoPage> {
  TodoBoard? _boardRef;

  /// build 阶段就可能用到（页面被 IndexedStack 常驻），不能等到 postFrame 再赋值。
  TodoBoard get _board => _boardRef ??= CampusScope.of(context).todoBoard;
  bool _loading = true;
  bool _syncing = false;

  /// 当前筛选的分组：null=全部，''=未分组，_doneGroup=已完成，其它=分组 id。
  String? _filterGroup;
  final ValueNotifier<String?> _openId = ValueNotifier<String?>(null);

  Timer? _clockTimer;

  @override
  void dispose() {
    _clockTimer?.cancel();
    _openId.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _boardRef ??= CampusScope.of(context).todoBoard;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
    // 到点后把「提醒中」铃铛和剩余时间刷新掉（列表是常驻页，不会自己重建）。
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _init() async {
    await _board.load();
    if (!mounted) return;
    setState(() => _loading = false);
    await _syncFromCampus();
  }

  /// 把作业截止、考试时间汇入待办。用户明确不要「借书到期」。
  Future<void> _syncFromCampus() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    final controller = CampusScope.of(context);
    var added = 0;
    try {
      final identity = controller.api.sessionManager.identity;
      final sid = identity?.username ?? controller.username;
      final sources = controller.todoSyncSources;
      if (sid.isNotEmpty && sources.contains('homework')) {
        final homework = await controller.api.homework.fetchHomeworkList(
          studentId: sid,
        );
        for (final hw in homework) {
          final due = hw.endTime;
          if (due == null || due.isBefore(DateTime.now())) continue;
          final id = hw.id.isEmpty ? hw.title : hw.id;
          if (await _board.addFromSync(TodoItem(
            id: newTodoId(),
            title: '交作业：${hw.title}',
            note: hw.courseName,
            due: due,
            remindMinutes: 1440,
            source: 'homework',
            sourceId: id,
          ))) {
            added++;
          }
        }
      }
      if (sources.contains('exam')) {
        final exams = await controller.api.exams.fetchExams();
        for (final ex in exams) {
          final due = ex.time;
          if (due == null || due.isBefore(DateTime.now())) continue;
          final id = '${ex.id}-${ex.title}';
          if (await _board.addFromSync(TodoItem(
            id: newTodoId(),
            title: '考试：${ex.title}',
            note: ex.location ?? ex.courseName,
            due: due,
            remindMinutes: 1440,
            source: 'exam',
            sourceId: id,
          ))) {
            added++;
          }
        }
      }
    } catch (_) {
      // 同步失败不影响手动待办。
    }
    if (!mounted) return;
    setState(() => _syncing = false);
    if (added > 0) {
      await _rescheduleAll();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('从作业和考试汇入 $added 条待办')),
      );
    }
  }

  Future<void> _rescheduleAll() async {
    // 提醒交给原生 AlarmManager；门面里只把需要提醒的条目推过去。
    await _board.rescheduleReminded();
  }

  Future<void> _edit({TodoItem? existing}) async {
    final board = CampusScope.of(context).todoBoard;
    final result = await showModalBottomSheet<TodoItem>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _TodoEditor(existing: existing),
    );
    if (result == null) return;
    // 门面内部：新建/编辑落盘 → 重排提醒 → 通知首页（路径与原来一致）。
    await board.save(result, isNew: existing == null);
    if (!mounted) return;
    // 保存时再查一次提醒能力：精确闹钟缺失就明确告知并可一键去授权，不悄悄退化。
    if (result.remindMinutes > 0 &&
        !result.done &&
        result.remindAt.isAfter(DateTime.now())) {
      final status = await board.refreshStatus();
      if (!mounted) return;
      if (status['exactAlarm'] == false) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('提醒已保存，但未开启精确闹钟，可能延迟最多 20 分钟'),
            action: SnackBarAction(
              label: '去授权',
              onPressed: () => board.requestExactAlarmPermission(),
            ),
          ),
        );
      } else if (status['permission'] == false) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('提醒已保存，但未授予通知权限，到点不会弹出通知'),
            action: SnackBarAction(
              label: '去授权',
              onPressed: () async {
                await board.requestNotificationPermission();
                await board.refreshStatus();
              },
            ),
          ),
        );
      }
    }
    setState(() {});
  }

  Future<void> _toggle(TodoItem item) async {
    final board = _board;
    if (item.done) {
      await board.reopen(item.id);
    } else {
      await board.complete(item.id);
    }
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _delete(TodoItem item) async {
    await _board.delete(item.id);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _togglePin(TodoItem item) async {
    await _board.update(item.copyWith(pinned: !item.pinned));
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _moveToGroup(TodoItem item) async {
    final board = _board;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final t = Theme.of(ctx);
        Widget tile(String id, String name) {
          final sel = item.group == id;
          return ListTile(
            dense: true,
            title: Text(
              name,
              style: t.textTheme.bodyLarge?.copyWith(
                color: sel ? t.colorScheme.primary : null,
                fontWeight: sel ? FontWeight.w600 : null,
              ),
            ),
            trailing: sel
                ? Icon(Icons.check, size: 18, color: t.colorScheme.primary)
                : null,
            onTap: () => Navigator.pop(ctx, id),
          );
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 16, 6),
                child: Row(
                  children: [
                    Text('移动到分组', style: t.textTheme.titleMedium),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              tile('', '未分组'),
              for (final g in board.groups) tile(g.id, g.name),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (picked == null) return;
    await _board.update(item.copyWith(group: picked));
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _addGroup() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建分组'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '分组名，例如：考试 / 生活'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    final group = await _board.addGroup(name);
    if (!mounted) return;
    setState(() => _filterGroup = group.id);
  }

  Future<void> _deleteGroup(TodoGroup group) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除分组「${group.name}」？'),
        content: const Text('组内待办会回到「未分组」，不会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _board.removeGroup(group.id);
    if (!mounted) return;
    setState(() {
      if (_filterGroup == group.id) _filterGroup = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String? filter = _filterGroup;
    if (filter != null &&
        filter != _doneGroup &&
        filter.isNotEmpty &&
        !_board.groups.any((g) => g.id == filter)) {
      filter = null;
    }
    final allPending = _board.pending;
    final allFinished = _board.finished;
    final pending = filter == null
        ? allPending
        : (filter == _doneGroup
            ? const <TodoItem>[]
            : allPending.where((e) => e.group == filter).toList());
    final finished = filter == null || filter == _doneGroup
        ? allFinished
        : const <TodoItem>[];
    // 「全部」时未完成项按分组展示（自定义分组在前，未分组收尾）。
    final sections = <MapEntry<String, List<TodoItem>>>[];
    if (filter == null) {
      for (final g in _board.groups) {
        final list = allPending.where((e) => e.group == g.id).toList();
        if (list.isNotEmpty) sections.add(MapEntry(g.name, list));
      }
      final un = allPending
          .where((e) =>
              e.group.isEmpty || !_board.groups.any((g) => g.id == e.group))
          .toList();
      if (un.isNotEmpty) sections.add(MapEntry('未分组', un));
    } else if (filter != _doneGroup && pending.isNotEmpty) {
      sections.add(MapEntry(
        filter.isEmpty ? '未分组' : _board.groupName(filter),
        pending,
      ));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('待办'),
        actions: [
          IconButton(
            tooltip: '同步设置',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const TodoSyncPage()),
            ),
            icon: const Icon(Icons.tune),
          ),
          if (_syncing)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: Center(
                child: SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                ),
              ),
            )
          else
            IconButton(
              tooltip: '立即同步',
              onPressed: _syncFromCampus,
              icon: const Icon(Icons.sync),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(),
        backgroundColor: Pal.ink,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                _GroupBar(
                  groups: _board.groups,
                  filter: filter,
                  hasUngrouped: _board.items.any((e) => e.group.isEmpty),
                  onSelect: (g) => setState(() => _filterGroup = g),
                  onAdd: _addGroup,
                  onDelete: _deleteGroup,
                ),
                if (allPending.isEmpty && allFinished.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 60, 22, 0),
                    child: Column(
                      children: [
                        Icon(Icons.done_all, size: 40, color: Pal.rule),
                        const SizedBox(height: 12),
                        Text('还没有待办', style: theme.textTheme.bodyMedium),
                        const SizedBox(height: 6),
                        Text(
                          '点右下角添加，或从作业与考试同步',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  )
                else if (pending.isEmpty && finished.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 60, 22, 0),
                    child: Center(
                      child: Text('这个分组还没有待办', style: theme.textTheme.bodyMedium),
                    ),
                  ),
                if (filter == _doneGroup) ...[
                  if (finished.isNotEmpty) ...[
                    _GroupHead(label: '已完成', count: finished.length),
                    for (final item in finished)
                      _TodoRow(
                        key: ValueKey(item.id),
                        item: item,
                        openId: _openId,
                        onToggle: () => _toggle(item),
                        onTap: () => _edit(existing: item),
                        onDelete: () => _delete(item),
                        onPin: () => _togglePin(item),
                        onMove: () => _moveToGroup(item),
                      ),
                  ],
                ] else ...[
                  for (final section in sections) ...[
                    _GroupHead(
                      label: section.key,
                      count: section.value.length,
                    ),
                    for (final item in section.value)
                      _TodoRow(
                        key: ValueKey(item.id),
                        item: item,
                        openId: _openId,
                        onToggle: () => _toggle(item),
                        onTap: () => _edit(existing: item),
                        onDelete: () => _delete(item),
                        onPin: () => _togglePin(item),
                        onMove: () => _moveToGroup(item),
                      ),
                  ],
                  if (filter == null && finished.isNotEmpty) ...[
                    _GroupHead(label: '已完成', count: finished.length),
                    for (final item in finished)
                      _TodoRow(
                        key: ValueKey(item.id),
                        item: item,
                        openId: _openId,
                        onToggle: () => _toggle(item),
                        onTap: () => _edit(existing: item),
                        onDelete: () => _delete(item),
                        onPin: () => _togglePin(item),
                        onMove: () => _moveToGroup(item),
                      ),
                  ],
                ],
              ],
            ),
    );
  }
}
