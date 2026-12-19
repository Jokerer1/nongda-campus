part of 'notices_page.dart';

class _NoticesPageState extends State<NoticesPage> {
  final List<MessageModel> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  String? _nextCursor;
  bool _hasMore = false;
  _NoticeFilter _filter = _NoticeFilter.all;
  bool _markingRead = false;
  final Set<String> _collapsed = <String>{};

  // 课程实况提醒（本地课表 + Android 原生 AlarmManager/通知）。
  bool _reminderEnabled = false;
  int _leadMinutes = 15;
  List<CourseReminderAlert> _alerts = const [];
  List<CourseReminderItem> _upcoming = const [];
  CourseReminderStatus? _reminderStatus;
  DateTime? _lastSync;
  String? _reminderMessage;
  String? _reminderError;
  bool _reminderBusy = false;

  /// 「先旧后新」缓存键：第一页通知 + 课程提醒本地快照。
  static const _cacheKey = 'notices.p1';

  /// 是否已有可展示的数据（缓存或本次网络结果）。
  bool _hasCache = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  CourseReminderScheduler get _scheduler {
    final controller = CampusScope.of(context);
    return CourseReminderScheduler(
      store: controller.store,
      cache: controller.localCache,
    );
  }

  Future<void> _load() async {
    if (!_hasCache) {
      await _restoreCache();
      if (!mounted) return;
    }
    setState(() {
      _loading = !_hasCache;
      _error = null;
    });
    await Future.wait([_loadNotices(), _loadCourseReminder(sync: true)]);
  }

  /// 先用本地快照立刻铺满界面，随后再由 [_loadNotices] 网络刷新。
  Future<void> _restoreCache() async {
    final cache = CampusScope.of(context).dataCache;
    final entry = await cache.read<Map<String, dynamic>>(
      _cacheKey,
      (json) => Map<String, dynamic>.from(json as Map),
    );
    if (entry == null || !mounted) return;
    final data = entry.value;
    List<T> decodeList<T>(Object? raw, T Function(Map<String, dynamic>) f) {
      if (raw is! List) return <T>[];
      return [
        for (final e in raw)
          if (e is Map) f(Map<String, dynamic>.from(e)),
      ];
    }

    final messages = decodeList(data['messages'], _noticeFromMap);
    final alerts = decodeList(data['alerts'], CourseReminderAlert.fromJson);
    final upcoming = decodeList(data['upcoming'], _upcomingFromMap);
    final statusRaw = data['reminderStatus'];
    final status = statusRaw is Map
        ? CourseReminderStatus(
            notificationPermission: statusRaw['notificationPermission'] == true,
            exactAlarm: statusRaw['exactAlarm'] == true,
          )
        : null;
    final leadRaw = data['leadMinutes'];
    setState(() {
      _items
        ..clear()
        ..addAll(messages);
      _nextCursor = data['nextCursor']?.toString();
      _hasMore = data['hasMore'] == true;
      _reminderEnabled = data['reminderEnabled'] == true;
      _leadMinutes = leadRaw is int ? leadRaw : _leadMinutes;
      _alerts = alerts;
      _upcoming = upcoming;
      _reminderStatus = status;
      _lastSync = DateTime.tryParse(data['lastSync']?.toString() ?? '');
      _loading = false;
      _error = null;
      _hasCache = true;
    });
  }

  /// 把当前展示状态写成轻量 JSON 快照（不含任何登录态）。
  void _writeSnapshot() {
    if (!mounted) return;
    final cache = CampusScope.of(context).dataCache;
    final status = _reminderStatus;
    final data = <String, dynamic>{
      'messages': [for (final m in _items) _noticeToMap(m)],
      'nextCursor': _nextCursor,
      'hasMore': _hasMore,
      'reminderEnabled': _reminderEnabled,
      'leadMinutes': _leadMinutes,
      'alerts': [for (final a in _alerts) a.toJson()],
      'upcoming': [for (final u in _upcoming) _upcomingToMap(u)],
      'reminderStatus': status == null
          ? null
          : {
              'notificationPermission': status.notificationPermission,
              'exactAlarm': status.exactAlarm,
            },
      'lastSync': _lastSync?.toIso8601String(),
    };
    _hasCache = true;
    unawaited(cache.write(_cacheKey, data));
  }

  Future<void> _loadNotices() async {
    try {
      final result = await CampusScope.of(context).api.notices.fetchMessageList();
      if (!mounted) return;
      await CampusScope.of(context).setNoticeItems(result.messages);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(result.messages);
        _nextCursor = result.nextLastValue;
        _hasMore = result.hasMore;
        _loading = false;
        _error = null;
      });
      _writeSnapshot();
    } catch (e) {
      if (!mounted) return;
      final showingCache = _hasCache || _items.isNotEmpty || _alerts.isNotEmpty;
      setState(() {
        _loading = false;
        if (!showingCache) _error = e;
      });
      if (showingCache) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('刷新失败：${humanize(e)}')),
        );
      }
    }
  }

  Future<void> _loadCourseReminder({bool sync = false}) async {
    final scheduler = _scheduler;
    try {
      final settings = await scheduler.readSettings();
      if (sync && settings.enabled) {
        final result = await scheduler.sync();
        if (mounted) {
          setState(() => _reminderMessage = result.message);
        }
      }
      final alerts = await scheduler.alerts();
      final upcoming = settings.enabled
          ? await scheduler.upcoming()
          : const <CourseReminderItem>[];
      final status = settings.enabled ? await scheduler.status() : null;
      final lastSync = await scheduler.lastSyncAt();
      if (!mounted) return;
      setState(() {
        _reminderEnabled = settings.enabled;
        _leadMinutes = settings.leadMinutes;
        _alerts = alerts;
        _upcoming = upcoming;
        _reminderStatus = status;
        _lastSync = lastSync;
        _reminderError = null;
        if (!settings.enabled) _reminderMessage = null;
      });
      _writeSnapshot();
    } catch (e) {
      if (mounted) setState(() => _reminderError = humanize(e));
    }
  }

  Future<void> _loadMore() async {
    final cursor = _nextCursor;
    if (_loadingMore || cursor == null || cursor.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final result = await CampusScope.of(context)
          .api
          .notices
          .fetchMessageList(lastValue: cursor);
      if (!mounted) return;
      await CampusScope.of(context).setNoticeItems([..._items, ...result.messages]);
      if (!mounted) return;
      setState(() {
        _items.addAll(result.messages);
        _nextCursor = result.nextLastValue;
        _hasMore = result.hasMore;
        _loadingMore = false;
      });
      _writeSnapshot();
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  MessageModel _asRead(MessageModel old) => MessageModel(
        idCode: old.idCode,
        title: old.title,
        content: old.content,
        createrName: old.createrName,
        sendTime: old.sendTime,
        isRead: true,
        hasRedDot: false,
        countAll: old.countAll,
        countRead: old.countRead,
        uuid: old.uuid,
      );

  Future<void> _open(MessageModel item) async {
    final controller = CampusScope.of(context);
    await controller.markNoticeRead(item);
    if (!mounted) return;
    setState(() {
      final idx = _items.indexWhere((m) => m.idCode == item.idCode);
      if (idx >= 0) _items[idx] = _asRead(_items[idx]);
    });
    _writeSnapshot();
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => _NoticeDetailPage(item: item)),
    );
  }

  Future<void> _clearDots() async {
    await CampusScope.of(context).clearAllDots();
    if (!mounted) return;
    setState(() {
      for (var i = 0; i < _items.length; i++) {
        final old = _items[i];
        if (!old.hasRedDot) continue;
        _items[i] = MessageModel(
          idCode: old.idCode,
          title: old.title,
          content: old.content,
          createrName: old.createrName,
          sendTime: old.sendTime,
          isRead: old.isRead,
          hasRedDot: false,
          countAll: old.countAll,
          countRead: old.countRead,
          uuid: old.uuid,
        );
      }
    });
    _writeSnapshot();
  }

  /// 顶部「全部已读」：逐条上报学校算已读，同时把课程提醒记录全部标为已读。
  Future<void> _markAllRead() async {
    if (_markingRead) return;
    final unreadNotices = _items.where((m) => !m.isRead).toList();
    final hasUnreadAlerts = _alerts.any((a) => !a.read);
    if (unreadNotices.isEmpty && !hasUnreadAlerts) return;

    final controller = CampusScope.of(context);
    final scheduler = _scheduler;
    setState(() => _markingRead = true);
    try {
      for (final item in unreadNotices) {
        await controller.markNoticeRead(item);
      }
      if (hasUnreadAlerts) {
        await scheduler.markAllAlertsRead();
      }
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _items.length; i++) {
          if (!_items[i].isRead) _items[i] = _asRead(_items[i]);
        }
        if (hasUnreadAlerts) {
          _alerts = [for (final a in _alerts) a.copyWith(read: true)];
        }
      });
      _writeSnapshot();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('标记已读失败：${humanize(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _markingRead = false);
    }
  }

  Future<void> _toggleReminder(bool value) async {
    if (_reminderBusy) return;
    setState(() {
      _reminderBusy = true;
      _reminderError = null;
      _reminderMessage = null;
    });
    try {
      final scheduler = _scheduler;
      await scheduler.setEnabled(value);
      await _loadCourseReminder(sync: value);
    } catch (e) {
      if (mounted) setState(() => _reminderError = humanize(e));
    } finally {
      if (mounted) setState(() => _reminderBusy = false);
    }
  }

  Future<void> _setLeadMinutes(int minutes) async {
    if (_reminderBusy) return;
    setState(() => _reminderBusy = true);
    try {
      final scheduler = _scheduler;
      await scheduler.setLeadMinutes(minutes);
      await _loadCourseReminder(sync: true);
    } catch (e) {
      if (mounted) setState(() => _reminderError = humanize(e));
    } finally {
      if (mounted) setState(() => _reminderBusy = false);
    }
  }

  Future<void> _requestNotificationPermission() async {
    final scheduler = _scheduler;
    final granted = await scheduler.requestNotificationPermission();
    if (!mounted) return;
    await _loadCourseReminder(sync: false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(granted ? '已取得通知权限' : '系统未授予通知权限，请到系统设置里开启'),
      ),
    );
  }

  Future<void> _openAlert(CourseReminderAlert alert) async {
    final scheduler = _scheduler;
    await scheduler.markAlertRead(alert.id);
    if (!mounted) return;
    setState(() {
      _alerts = [
        for (final a in _alerts) a.id == alert.id ? a.copyWith(read: true) : a,
      ];
    });
    _writeSnapshot();
  }

  Future<void> _markAllAlertsRead() async {
    final scheduler = _scheduler;
    await scheduler.markAllAlertsRead();
    if (!mounted) return;
    setState(() {
      _alerts = [for (final a in _alerts) a.copyWith(read: true)];
    });
    _writeSnapshot();
  }

  @override
  Widget build(BuildContext context) {
    final controller = CampusScope.of(context);
    final hasDot = controller.unreadNoticeCount > 0;
    final unreadTotal =
        _items.where((m) => !m.isRead).length + _alerts.where((a) => !a.read).length;
    return Scaffold(
      backgroundColor: Pal.paper,
      appBar: AppBar(
        backgroundColor: Pal.paper,
        toolbarHeight: 44,
        title: const SizedBox.shrink(),
        actions: [
          if (hasDot)
            TextButton(
              onPressed: _clearDots,
              child: const Text(
                '清红点',
                style: TextStyle(color: Pal.inkSoft, fontSize: 13),
              ),
            ),
          IconButton(
            onPressed: _loading ? null : _load,
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          _buildHeader(unreadTotal),
          _buildFilterBar(),
          Expanded(child: _buildBody(controller)),
        ],
      ),
    );
  }

  Widget _buildHeader(int unreadTotal) {
    final now = DateTime.now();
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final dateText =
        '${now.month} 月 ${now.day} 日 · ${weekdays[now.weekday - 1]}';
    final canMarkAll = unreadTotal > 0 && !_markingRead;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  '通知',
                  style: displaySerif(size: 36, weight: FontWeight.w600),
                ),
              ),
              Opacity(
                opacity: unreadTotal > 0 || _markingRead ? 1 : 0.42,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: canMarkAll ? _markAllRead : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Pal.panel,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0xFFE3CFC9)),
                      ),
                      child: Text(
                        _markingRead ? '处理中…' : '全部已读',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Pal.accent,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                dateText,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.3,
                  color: Pal.inkFaint,
                ),
              ),
              Container(
                width: 1,
                height: 9,
                margin: const EdgeInsets.symmetric(horizontal: 9),
                color: Pal.rule,
              ),
              Text(
                '$unreadTotal 条未读',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.1,
                  color: unreadTotal > 0 ? Pal.accent : Pal.inkFaint,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    final unreadNotices = _items.where((m) => !m.isRead).length;
    final unreadAlerts = _alerts.where((a) => !a.read).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 13, 20, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _FilterPill(
            label: '全部',
            count: _items.length + _alerts.length,
            selected: _filter == _NoticeFilter.all,
            onTap: () => setState(() => _filter = _NoticeFilter.all),
          ),
          _FilterPill(
            label: '未读',
            count: unreadNotices + unreadAlerts,
            selected: _filter == _NoticeFilter.unread,
            onTap: () => setState(() => _filter = _NoticeFilter.unread),
          ),
          _FilterPill(
            label: '课程提醒',
            count: _alerts.length,
            selected: _filter == _NoticeFilter.course,
            onTap: () => setState(() => _filter = _NoticeFilter.course),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(CampusController controller) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_filter == _NoticeFilter.course) {
      return RefreshIndicator(onRefresh: _load, child: _buildCourseTab());
    }
    if (_error != null) {
      return AsyncErrorView(message: humanize(_error!), onRetry: _load);
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: _buildMergedList(),
    );
  }

  Widget _buildMergedList() {
    final unreadOnly = _filter == _NoticeFilter.unread;
    final now = DateTime.now();
    final entries = <_NoticeEntry>[
      for (final a in _alerts)
        if (!unreadOnly || !a.read) _NoticeEntry.alert(a),
      for (final m in _items)
        if (!unreadOnly || !m.isRead) _NoticeEntry.notice(m),
    ];
    if (entries.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 84),
          _NoticeEmpty(
            title: unreadOnly ? '没有未读通知' : '暂无通知',
            subtitle: unreadOnly
                ? '新的教务、图书馆与课程提醒会出现在这里；已读的都在「全部」。'
                : '新的教务、图书馆与课程提醒会出现在这里。',
            actionLabel: unreadOnly ? '查看全部通知' : null,
            onAction: unreadOnly
                ? () => setState(() => _filter = _NoticeFilter.all)
                : null,
          ),
        ],
      );
    }

    entries.sort((a, b) {
      final aa = a.at;
      final bb = b.at;
      if (aa == null && bb == null) return 0;
      if (aa == null) return 1;
      if (bb == null) return -1;
      return bb.compareTo(aa);
    });

    // 今天 / 昨天 / 更早 → 来源 → 该来源的通知（新的在前）。
    final buckets = <String, Map<String, List<_NoticeEntry>>>{
      '今天': {},
      '昨天': {},
      '更早': {},
    };
    for (final entry in entries) {
      final section = _sectionOf(entry.at, now);
      buckets[section]!.putIfAbsent(entry.source, () => []).add(entry);
    }

    final children = <Widget>[];
    for (final section in const ['今天', '昨天', '更早']) {
      final groups = buckets[section]!;
      if (groups.isEmpty) continue;
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 20, 8),
          child: Text(
            section,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 2.2,
              color: Pal.inkFaint,
            ),
          ),
        ),
      );
      for (final group in groups.entries) {
        children.add(
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              group.value.length > 1 ? 11 : 6,
            ),
            child: _buildGroupCard(section, group.key, group.value, now),
          ),
        );
      }
    }

    if (!unreadOnly && _hasMore && _nextCursor != null) {
      children.add(
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMore());
    }
    children.add(const SizedBox(height: 24));

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 8),
      children: children,
    );
  }

  Widget _buildGroupCard(
    String section,
    String source,
    List<_NoticeEntry> entries,
    DateTime now,
  ) {
    final key = '$section|$source';
    final collapsed = _collapsed.contains(key);
    final style = _styleForSource(source);
    final card = Material(
      color: Pal.panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Pal.rule),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() {
              if (collapsed) {
                _collapsed.remove(key);
              } else {
                _collapsed.add(key);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
              child: Row(
                children: [
                  _SourceSeal(style: style, size: 26, radius: 7, fontSize: 13),
                  const SizedBox(width: 8),
                  Text(
                    source,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.3,
                      color: Pal.ink,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${entries.length} 条',
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: Pal.inkFaint,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    collapsed ? Icons.chevron_right : Icons.expand_more,
                    size: 16,
                    color: Pal.inkFaint,
                  ),
                ],
              ),
            ),
          ),
          if (!collapsed)
            for (var i = 0; i < entries.length; i++) ...[
              if (i > 0)
                const Divider(
                  height: 1,
                  thickness: 1,
                  indent: 34,
                  color: Pal.ruleSoft,
                ),
              _buildEntryRow(entries[i], now),
            ],
        ],
      ),
    );
    if (collapsed || entries.length == 1) return card;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        Container(
          height: 7,
          margin: const EdgeInsets.symmetric(horizontal: 14),
          decoration: const BoxDecoration(
            color: Color(0xFFF8F6F2),
            borderRadius: BorderRadius.vertical(bottom: Radius.circular(13)),
            border: Border(
              left: BorderSide(color: Pal.rule),
              right: BorderSide(color: Pal.rule),
              bottom: BorderSide(color: Pal.rule),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEntryRow(_NoticeEntry entry, DateTime now) {
    final unread = entry.unread;
    final preview = entry.preview;
    final detail = entry.alert;
    final notice = entry.notice;
    final time = _formatEntryTime(
      entry.at,
      detail == null ? (notice?.sendTime ?? '') : '',
      now,
    );
    return InkWell(
      onTap: () {
        if (detail != null) {
          _openAlert(detail);
        } else if (notice != null) {
          _open(notice);
        }
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(34, 8, 0, 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.35,
                      fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                      color: unread ? Pal.ink : Pal.inkSoft,
                    ),
                  ),
                  if (preview.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          height: 1.45,
                          color: Pal.inkFaint,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Padding(
              padding: const EdgeInsets.only(right: 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    time,
                    style: const TextStyle(
                      fontSize: 10.5,
                      letterSpacing: 0.3,
                      color: Pal.inkFaint,
                    ),
                  ),
                  if (unread)
                    Container(
                      width: 7,
                      height: 7,
                      margin: const EdgeInsets.only(top: 7, right: 1),
                      decoration: const BoxDecoration(
                        color: Pal.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCourseTab() {
    final theme = Theme.of(context);
    final unreadAlerts = _alerts.where((a) => !a.read).length;
    final now = DateTime.now();
    final children = <Widget>[
      _buildReminderCard(theme),
      if (!_reminderEnabled)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Text(
            '打开「课前提醒」后，会按本地课表在课前提醒，并记录上课地点变化。'
            '提醒由手机本地闹钟触发，不依赖服务器推送。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: Pal.inkFaint,
              height: 1.6,
            ),
          ),
        )
      else ...[
        _SectionHeader(
          title: '接下来的提醒',
          trailing: _lastSync == null
              ? null
              : Text(
                  '上次同步 ${courseReminderWhenText(_lastSync!, now)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: Pal.inkFaint,
                    fontSize: 11,
                  ),
                ),
        ),
        if (_upcoming.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Text(
              '近三周没有可提醒的课程',
              style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint),
            ),
          )
        else
          for (final item in _upcoming.take(5))
            _UpcomingRow(item: item, now: now),
        _SectionHeader(
          title: '提醒记录',
          trailing: unreadAlerts > 0
              ? TextButton(
                  onPressed: _markAllAlertsRead,
                  child: const Text('全部已读'),
                )
              : null,
        ),
        if (_alerts.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Text(
              '暂无课程提醒记录',
              style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint),
            ),
          )
        else
          for (var i = 0; i < _alerts.length; i++) ...[
            _AlertRow(
              alert: _alerts[i],
              onTap: () => _openAlert(_alerts[i]),
            ),
            if (i < _alerts.length - 1) _divider(),
          ],
      ],
    ];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      children: children,
    );
  }

  Widget _divider() => const Divider(
        height: 1,
        thickness: 1,
        color: Pal.ruleSoft,
        indent: 20,
        endIndent: 20,
      );

  Widget _buildReminderCard(ThemeData theme) {
    final status = _reminderStatus;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              title: const Text('课前提醒'),
              subtitle: const Text('按本地课表课前 N 分钟提醒，地点变化时提醒'),
              value: _reminderEnabled,
              onChanged: _reminderBusy ? null : _toggleReminder,
            ),
            if (_reminderEnabled) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                child: Text(
                  '提前多久提醒',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: Pal.inkSoft,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final minutes in CourseReminderScheduler.leadOptions)
                      ChoiceChip(
                        label: Text('$minutes 分钟'),
                        selected: _leadMinutes == minutes,
                        onSelected: _reminderBusy
                            ? null
                            : (_) => _setLeadMinutes(minutes),
                      ),
                  ],
                ),
              ),
              if (status != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!status.notificationPermission) ...[
                        Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded,
                                size: 16, color: Pal.accent),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '通知权限未授予，提醒不会弹出',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: Pal.accent,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _requestNotificationPermission,
                              child: const Text('请求权限'),
                            ),
                          ],
                        ),
                      ] else if (!status.exactAlarm)
                        Text(
                          '精确闹钟未授权，提醒可能延后几分钟（系统设置 → 闹钟和提醒）',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Pal.inkSoft,
                            height: 1.5,
                          ),
                        )
                      else
                        Row(
                          children: [
                            const Icon(Icons.check_circle_outline,
                                size: 16, color: Pal.inkSoft),
                            const SizedBox(width: 6),
                            Text(
                              '通知与精确闹钟均可用',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: Pal.inkSoft,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
            if (_reminderMessage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  _reminderMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Pal.inkSoft,
                    height: 1.5,
                  ),
                ),
              ),
            if (_reminderError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  '课程提醒出错：$_reminderError',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Pal.accent,
                    height: 1.5,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
