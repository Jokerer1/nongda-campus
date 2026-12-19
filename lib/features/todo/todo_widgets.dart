part of 'todo_page.dart';

class _GroupHead extends StatelessWidget {
  const _GroupHead({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 8),
      child: Text(
        '$label · $count',
        style: theme.textTheme.labelSmall?.copyWith(
          color: Pal.inkSoft,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

class _GroupBar extends StatelessWidget {
  const _GroupBar({
    required this.groups,
    required this.filter,
    required this.hasUngrouped,
    required this.onSelect,
    required this.onAdd,
    required this.onDelete,
  });

  final List<TodoGroup> groups;
  final String? filter;
  final bool hasUngrouped;
  final ValueChanged<String?> onSelect;
  final VoidCallback onAdd;
  final ValueChanged<TodoGroup> onDelete;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
        children: [
          _GroupChip(
            label: '全部',
            selected: filter == null,
            onTap: () => onSelect(null),
          ),
          for (final g in groups)
            _GroupChip(
              label: g.name,
              selected: filter == g.id,
              onTap: () => onSelect(g.id),
              onLongPress: () => onDelete(g),
            ),
          if (hasUngrouped)
            _GroupChip(
              label: '未分组',
              selected: filter == '',
              onTap: () => onSelect(''),
            ),
          // 「已完成」是固定分组：常驻、不可删除。
          _GroupChip(
            label: '已完成',
            selected: filter == _doneGroup,
            onTap: () => onSelect(_doneGroup),
          ),
          _GroupChip(label: '+ 分组', selected: false, onTap: onAdd),
        ],
      ),
    );
  }
}

class _GroupChip extends StatelessWidget {
  const _GroupChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? Pal.ink : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: selected ? Pal.ink : Pal.rule),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: selected ? Colors.white : Pal.inkSoft,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TodoRow extends StatefulWidget {
  const _TodoRow({
    super.key,
    required this.item,
    required this.openId,
    required this.onToggle,
    required this.onTap,
    required this.onDelete,
    required this.onPin,
    required this.onMove,
  });

  final TodoItem item;
  final ValueNotifier<String?> openId;
  final VoidCallback onToggle;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback onPin;
  final VoidCallback onMove;

  @override
  State<_TodoRow> createState() => _TodoRowState();
}

class _TodoRowState extends State<_TodoRow> {
  static const double _btnWidth = 76;
  static const double _actionsWidth = _btnWidth * 3;

  double _dx = 0;
  bool _snap = false;

  @override
  void initState() {
    super.initState();
    widget.openId.addListener(_onOpenIdChanged);
  }

  @override
  void dispose() {
    widget.openId.removeListener(_onOpenIdChanged);
    super.dispose();
  }

  void _onOpenIdChanged() {
    if (widget.openId.value != widget.item.id && _dx != 0) {
      setState(() {
        _snap = true;
        _dx = 0;
      });
    }
  }

  void _close() {
    if (widget.openId.value == widget.item.id) {
      widget.openId.value = null;
    }
    if (_dx != 0) {
      setState(() {
        _snap = true;
        _dx = 0;
      });
    }
  }

  void _onDragStart(DragStartDetails details) {
    if (_snap) setState(() => _snap = false);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    setState(() {
      _dx = (_dx + details.delta.dx).clamp(-_actionsWidth, 0.0);
    });
  }

  void _onDragEnd(DragEndDetails details) {
    final v = details.primaryVelocity ?? 0;
    final open = _dx < -_actionsWidth / 2 || v < -400;
    final target = open ? -_actionsWidth : 0.0;
    setState(() {
      _snap = true;
      _dx = target;
    });
    widget.openId.value = open ? widget.item.id : null;
  }

  void _run(VoidCallback action) {
    _close();
    action();
  }

  /// 隐藏时用等长圆点占位，字数能看出长度，但看不出内容。
  static String _mask(String title) {
    final n = title.length.clamp(2, 14);
    return '•' * n;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final theme = Theme.of(context);
    final danger = item.overdue;
    final hidden = CampusScope.of(context).todoHidden;
    final pinned = item.pinned;
    final groupText = item.group.isEmpty
        ? ''
        : CampusScope.of(context).todoBoard.groupName(item.group);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      child: Stack(
        children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerRight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SwipeAction(
                    width: _btnWidth,
                    label: pinned ? '取消置顶' : '置顶',
                    icon: pinned
                        ? Icons.vertical_align_bottom
                        : Icons.vertical_align_top,
                    background: Pal.paperAlt,
                    foreground: Pal.ink,
                    onTap: () => _run(widget.onPin),
                  ),
                  _SwipeAction(
                    width: _btnWidth,
                    label: '移动',
                    icon: Icons.drive_file_move_outline,
                    background: Pal.paperAlt,
                    foreground: Pal.ink,
                    onTap: () => _run(widget.onMove),
                  ),
                  _SwipeAction(
                    width: _btnWidth,
                    label: '删除',
                    icon: Icons.delete_outline,
                    background: Pal.accent,
                    foreground: Colors.white,
                    onTap: () => _run(widget.onDelete),
                  ),
                ],
              ),
            ),
          ),
          AnimatedContainer(
            duration: _snap ? const Duration(milliseconds: 180) : Duration.zero,
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(_dx, 0, 0),
            child: Material(
              color: theme.colorScheme.surface,
              child: InkWell(
                onTap: () {
                  if (_dx < 0) {
                    _close();
                    return;
                  }
                  widget.onTap();
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 20, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InkWell(
                        onTap: widget.onToggle,
                        borderRadius: BorderRadius.circular(20),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            item.done
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            size: 21,
                            color: item.done ? Pal.inkFaint : Pal.inkSoft,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              hidden ? _mask(item.title) : item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                height: 1.4,
                                decoration:
                                    item.done ? TextDecoration.lineThrough : null,
                                color: item.done ? Pal.inkFaint : Pal.ink,
                                fontWeight:
                                    item.done ? FontWeight.w400 : FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Icon(
                                  todoSourceIcon(item.source),
                                  size: 12,
                                  color: Pal.inkFaint,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  formatTodoDue(item.due),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontSize: 11.5,
                                    color: danger ? Pal.accent : Pal.inkFaint,
                                  ),
                                ),
                                if (!item.done) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    hidden ? '•••' : item.remainingLabel,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontSize: 11.5,
                                      color: danger ? Pal.accent : Pal.inkFaint,
                                    ),
                                  ),
                                ],
                                // 提醒已到点（闹钟已触发/已过期）后不再显示铃铛，与原生状态一致。
                                if (item.reminded &&
                                    !item.done &&
                                    item.remindAt.isAfter(DateTime.now())) ...[
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.notifications_active_outlined,
                                    size: 12,
                                    color: Pal.inkFaint,
                                  ),
                                ],
                                if (pinned) ...[
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.vertical_align_top,
                                    size: 12,
                                    color: Pal.accent,
                                  ),
                                ],
                                if (groupText.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      hidden ? '•••' : groupText,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        fontSize: 11.5,
                                        color: Pal.inkFaint,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SwipeAction extends StatelessWidget {
  const _SwipeAction({
    required this.width,
    required this.label,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.onTap,
  });

  final double width;
  final String label;
  final IconData icon;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Material(
        color: background,
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: foreground),
              const SizedBox(height: 3),
              Text(label, style: TextStyle(fontSize: 11, color: foreground)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TodoEditor extends StatefulWidget {
  const _TodoEditor({this.existing});

  final TodoItem? existing;

  @override
  State<_TodoEditor> createState() => _TodoEditorState();
}

class _TodoEditorState extends State<_TodoEditor> with WidgetsBindingObserver {
  late final TextEditingController _title;
  late final TextEditingController _note;
  late DateTime _due;
  late int _remind;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? '');
    _note = TextEditingController(text: e?.note ?? '');
    _due = e?.due ?? DateTime.now().add(const Duration(days: 1));
    _remind = e?.remindMinutes ?? 1440;
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统设置页授权回来立刻刷新，提示随之消失。
    if (state == AppLifecycleState.resumed && mounted) _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    if (!mounted) return;
    await CampusScope.read(context).todoBoard.refreshStatus();
  }

  Future<void> _goRequestNotification() async {
    final board = CampusScope.read(context).todoBoard;
    await board.requestNotificationPermission();
    await board.refreshStatus();
  }

  Future<void> _goRequestExactAlarm() async {
    await CampusScope.read(context).todoBoard.requestExactAlarmPermission();
    // 返回时由 didChangeAppLifecycleState 刷新；这里再查一次兜底（有些机型不回调 resumed）。
    await _refreshStatus();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _due.isBefore(now) ? now : _due,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 400)),
    );
    if (picked == null) return;
    setState(() {
      _due = DateTime(picked.year, picked.month, picked.day, _due.hour, _due.minute);
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimeWheelSheet(
      context,
      initialHour: _due.hour,
      initialMinute: _due.minute,
    );
    if (picked == null) return;
    setState(() {
      _due = DateTime(_due.year, _due.month, _due.day, picked.hour, picked.minute);
    });
  }

  void _save() {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    Navigator.of(context).pop(
      TodoItem(
        id: widget.existing?.id ?? newTodoId(),
        title: title,
        note: _note.text.trim(),
        due: _due,
        remindMinutes: _remind,
        done: widget.existing?.done ?? false,
        source: widget.existing?.source ?? 'manual',
        sourceId: widget.existing?.sourceId ?? '',
        pinned: widget.existing?.pinned ?? false,
        group: widget.existing?.group ?? '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final insets = MediaQuery.of(context).viewInsets.bottom;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 24 + insets),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.existing == null ? '新建待办' : '编辑待办',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            autofocus: widget.existing == null,
            decoration: const InputDecoration(hintText: '要做什么'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _note,
            decoration: const InputDecoration(hintText: '备注（可选）'),
          ),
          const SizedBox(height: 18),
          InkWell(
            onTap: () async {
              await _pickDate();
              if (!mounted) return;
              await _pickTime();
            },
            child: InputDecorator(
              decoration: const InputDecoration(labelText: '截止时间'),
              child: Text(
                formatTodoDue(_due),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<int>(
            key: ValueKey('remind-$_remind'),
            initialValue: _remind,
            decoration: const InputDecoration(labelText: '提醒'),
            items: [
              for (final e in todoRemindOptions.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _remind = v ?? 0),
          ),
          // 选了提醒才提示提醒能力缺失：不悄悄退化，给出明确原因和去授权入口。
          if (_remind > 0)
            ValueListenableBuilder<Map<String, bool>>(
              valueListenable: CampusScope.of(context).todoBoard.statusListenable,
              builder: (context, status, _) {
                final permissionOff = status['permission'] == false;
                final exactOff = status['exactAlarm'] == false;
                if (!permissionOff && !exactOff) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (permissionOff)
                      _RemindHint(
                        key: const ValueKey('remind-permission-hint'),
                        text: '未授予通知权限，到点不会弹出提醒',
                        actionLabel: '去授权',
                        onAction: _goRequestNotification,
                      ),
                    if (exactOff)
                      _RemindHint(
                        key: const ValueKey('remind-exact-hint'),
                        text: '未开启精确闹钟，提醒可能延迟最多 20 分钟',
                        actionLabel: '去授权',
                        onAction: _goRequestExactAlarm,
                      ),
                  ],
                );
              },
            ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _save,
              child: const Text('保存'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 提醒设置下的一行提示（通知权限 / 精确闹钟缺失），带「去授权」入口。
class _RemindHint extends StatelessWidget {
  const _RemindHint({
    super.key,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 16, color: Pal.accent),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(color: Pal.accent),
            ),
          ),
          if (actionLabel != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(actionLabel!),
            ),
        ],
      ),
    );
  }
}
