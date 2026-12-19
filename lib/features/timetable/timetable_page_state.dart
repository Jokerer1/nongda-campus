part of 'timetable_page.dart';

class _TimetablePageState extends State<TimetablePage> {
  bool _loading = false;
  bool _firstLoadDone = false;
  String? _error;
  String _progress = '';
  List<CourseModel> _courses = const [];
  DateTime? _firstMonday;
  int _week = 1;
  int _maxWeek = 20;
  bool _kickedOff = false;

  /// 日视图：一次只看一天，早上出门前用得多；周视图看全局。
  bool _dayMode = false;

  /// 日视图当前看的是周几（1=周一 … 7=周日）。
  int _day = DateTime.now().weekday;

  /// 课程自定义颜色：课程键 -> 色号。仅本机生效，不参与导出/ICS。
  Map<String, String> _colorIds = <String, String>{};
  late CourseColorStore _colorStore;
  bool _colorsLoaded = false;
  bool _exportingSchedule = false;

  /// 周视图横向翻页：每页一周，跟手滑动 + 松手后按速度/阈值落页。
  late PageController _weekPager;

  /// 日视图横向翻页：每页一天，周一/周日继续滑会进入相邻周。
  late PageController _dayPager;

  /// 程序化翻页（箭头 / 回到今天）进行中时忽略 onPageChanged 的中间页，
  /// 免得跨多周动画时顶栏周次来回跳。
  bool _weekAnimating = false;
  bool _dayAnimating = false;
  int _weekAnimToken = 0;
  int _dayAnimToken = 0;

  static const _pageSlideCurve = Curves.easeOutCubic;
  static const _minPageMs = 260;
  static const _maxPageMs = 520;

  @override
  void initState() {
    super.initState();
    _weekPager = PageController(initialPage: _week - 1);
    _dayPager = PageController(initialPage: _dayIndex(_week, _day));
  }

  @override
  void dispose() {
    _weekAnimToken++;
    _dayAnimToken++;
    _weekPager.dispose();
    _dayPager.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_kickedOff) return;
    _kickedOff = true;
    _colorStore = CourseColorStore(CampusScope.of(context).store);
    unawaited(_loadColors());
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _loadColors() async {
    if (_colorsLoaded) return;
    final colors = await _colorStore.load();
    _colorsLoaded = true;
    if (!mounted) return;
    setState(() => _colorIds = colors);
  }

  String? _colorIdOf(CourseModel course) => _colorIds[courseColorKey(course)];

  Future<void> _setCourseColor(CourseModel course, String? swatchId) async {
    final key = courseColorKey(course);
    final next = Map<String, String>.from(_colorIds);
    if (swatchId == null) {
      next.remove(key);
    } else {
      next[key] = swatchId;
    }
    setState(() => _colorIds = next);
    await _colorStore.save(next);
  }

  Future<void> _openCourseDetail(CourseModel course) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _CourseDetailSheet(
        course: course,
        colorId: _colorIdOf(course),
        onPick: (swatchId) => _setCourseColor(course, swatchId),
      ),
    );
  }

  Future<void> _exportSchedule() async {
    if (_exportingSchedule) return;
    final messenger = ScaffoldMessenger.of(context);
    final controller = CampusScope.of(context);
    final cache = controller.timetableCache;
    if (cache == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('还没拉到课表，先去课表页下拉刷新一次')),
      );
      return;
    }
    final first = cache.firstWeekMonday;
    final total = cache.weeksFetched <= 0 ? 20 : cache.weeksFetched;
    final week = first == null
        ? 1
        : ((DateTime.now().difference(first).inDays ~/ 7) + 1)
            .clamp(1, total);
    setState(() => _exportingSchedule = true);
    try {
      final outcome = await exportSchedule(
        courses: cache.courses,
        studentName: controller.realName,
        semesterName: controller.semesterLabel,
        currentWeek: week,
        totalWeeks: total,
      );
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            outcome.empty
                ? '已导出空白课表：${outcome.fileName}'
                : '已导出 ${outcome.courseCount} 门课',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
    } finally {
      if (mounted) setState(() => _exportingSchedule = false);
    }
  }

  void _applyResult(TimetableFetchResult result, {bool firstTime = false}) {
    final first = result.firstWeekMonday;
    final maxWeek = result.weeksFetched <= 0 ? 20 : result.weeksFetched;
    final currentWeek =
        first == null ? 1 : (DateTime.now().difference(first).inDays ~/ 7) + 1;
    setState(() {
      _courses = result.courses;
      _firstMonday = first;
      _maxWeek = maxWeek;
      // 手动刷新不重置用户正在看的那一周，只做边界夹紧。
      _week = firstTime ? currentWeek.clamp(1, maxWeek) : _week.clamp(1, maxWeek);
      _firstLoadDone = true;
      // 周数可能变化（首次进入直接定位到当前周），重建分页控制器对齐状态。
      _resetPagers();
    });
  }

  /// 数据刷新 / 切换日周视图时，按当前周次和日重建分页控制器，
  /// 让新挂载的 PageView 直接从正确的一页开始，避免闪一下旧页。
  /// 只能在 setState 内调用。
  void _resetPagers() {
    final oldWeek = _weekPager;
    final oldDay = _dayPager;
    _weekPager = PageController(initialPage: _week - 1);
    _dayPager = PageController(initialPage: _dayIndex(_week, _day));
    _weekAnimToken++;
    _dayAnimToken++;
    _weekAnimating = false;
    _dayAnimating = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldWeek.dispose();
      oldDay.dispose();
    });
  }

  Future<void> _load({bool force = false}) async {
    if (_loading) return;
    final controller = CampusScope.of(context);
    final cached = controller.timetableCache;
    if (cached != null && !_firstLoadDone) {
      _applyResult(cached, firstTime: true);
    }
    // 同一天内已有缓存直接展示，不再逐周重拉；手动刷新或跨天才走网络。
    if (!force && controller.timetableFresh) return;
    setState(() {
      _loading = true;
      _error = null;
      _progress = '正在连接教务…';
    });
    try {
      final result = await controller.loadTimetable(
        force: force,
        onProgress: (message) {
          if (mounted) setState(() => _progress = message);
        },
      );
      if (!mounted) return;
      _applyResult(result, firstTime: !_firstLoadDone);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = humanize(error));
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _progress = '';
        });
      }
    }
  }

  DateTime? _dateOf(int day) => _dateOfInWeek(_week, day);

  DateTime? _dateOfInWeek(int week, int day) {
    final first = _firstMonday;
    if (first == null) return null;
    return first.add(Duration(days: (week - 1) * 7 + day - 1));
  }

  /// 日视图分页下标：把「第几周 + 周几」摊平成连续的天，跨周自然衔接。
  int _dayIndex(int week, int day) => (week - 1) * 7 + (day - 1);

  int _currentWeek() {
    final first = _firstMonday;
    if (first == null) return 1;
    final w = (DateTime.now().difference(first).inDays ~/ 7) + 1;
    return w.clamp(1, _maxWeek);
  }

  /// 程序化翻页时长随跨越页数略增，短距离 260ms，远距离封顶 520ms。
  Duration _slideDuration(double pages) {
    final ms = _minPageMs + (pages.abs() * 45).round();
    return Duration(milliseconds: ms > _maxPageMs ? _maxPageMs : ms);
  }

  /// 周视图翻到第 [target] 周（1 基），夹到合法范围并走平滑动画。
  Future<void> _goWeek(int target) async {
    final w = target.clamp(1, _maxWeek).toInt();
    if (w == _week) return;
    final token = ++_weekAnimToken;
    setState(() => _week = w);
    final controller = _weekPager;
    if (!controller.hasClients) {
      if (token == _weekAnimToken) _weekAnimating = false;
      return;
    }
    _weekAnimating = true;
    final from = controller.page ?? (w - 1).toDouble();
    try {
      await controller.animateToPage(
        w - 1,
        duration: _slideDuration((w - 1) - from),
        curve: _pageSlideCurve,
      );
    } finally {
      if (token == _weekAnimToken) {
        _weekAnimating = false;
        if (mounted) {
          final page = controller.hasClients ? controller.page : null;
          final actual = (page?.round() ?? (w - 1)) + 1;
          if (actual != _week) setState(() => _week = actual);
        }
      }
    }
  }

  void _stepWeek(int delta) => unawaited(_goWeek(_week + delta));

  /// 日视图翻到连续天数下标 [index]，跨周时周次/日期/课程一起更新。
  Future<void> _goDayIndex(int index) async {
    final maxIndex = _maxWeek * 7 - 1;
    final target = index.clamp(0, maxIndex).toInt();
    final week = target ~/ 7 + 1;
    final day = target % 7 + 1;
    if (week == _week && day == _day) return;
    final token = ++_dayAnimToken;
    setState(() {
      _week = week;
      _day = day;
    });
    final controller = _dayPager;
    if (!controller.hasClients) {
      if (token == _dayAnimToken) _dayAnimating = false;
      return;
    }
    _dayAnimating = true;
    final from = controller.page ?? target.toDouble();
    try {
      await controller.animateToPage(
        target,
        duration: _slideDuration((target - from).abs()),
        curve: _pageSlideCurve,
      );
    } finally {
      if (token == _dayAnimToken) {
        _dayAnimating = false;
        if (mounted) {
          final page = controller.hasClients ? controller.page : null;
          final actual =
              page?.round().clamp(0, maxIndex).toInt() ?? target;
          final w = actual ~/ 7 + 1;
          final d = actual % 7 + 1;
          if (w != _week || d != _day) {
            setState(() {
              _week = w;
              _day = d;
            });
          }
        }
      }
    }
  }

  /// 「回到本周 / 回到今天」：平滑滑回今天所在的那一页。
  void _goToday() {
    final now = DateTime.now();
    final week = _currentWeek();
    if (_dayMode) {
      unawaited(_goDayIndex(_dayIndex(week, now.weekday)));
    } else {
      if (_day != now.weekday) setState(() => _day = now.weekday);
      unawaited(_goWeek(week));
    }
  }

  void _toggleDayMode() {
    setState(() {
      _dayMode = !_dayMode;
      if (_dayMode) {
        _day = _week == _currentWeek() ? DateTime.now().weekday : 1;
      }
      _resetPagers();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: _ttPaper,
      appBar: AppBar(
        backgroundColor: _ttPaper,
        foregroundColor: _ttInk,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text('课表'),
        actions: [
          IconButton(
            tooltip: '导出课表（Excel）',
            onPressed: _exportingSchedule ? null : _exportSchedule,
            icon: _exportingSchedule
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.table_chart_outlined),
          ),
          IconButton(
            tooltip: _dayMode ? '切到周视图' : '切到日视图',
            onPressed: _toggleDayMode,
            icon: Icon(
              _dayMode ? Icons.view_week_outlined : Icons.view_day_outlined,
            ),
          ),
          IconButton(
            tooltip: '重新拉取',
            onPressed: _loading ? null : () => _load(force: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: _loading && _firstLoadDone
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: _dayMode ? _buildDayArea(theme) : _buildWeekArea(theme),
    );
  }

  /// 周视图：顶栏固定，下面整页（日期头 + 课表网格）放横向 PageView，
  /// 手指拖动时相邻周会跟着露出来，松手由 PageScrollPhysics 平滑落页/回弹。
  Widget _buildWeekArea(ThemeData theme) {
    final hasGrid = _firstLoadDone && _courses.isNotEmpty;
    return _withRefreshBanner(
      Column(
        children: [
          _WeekBar(
            week: _week,
            maxWeek: _maxWeek,
            showToday: _week != _currentWeek(),
            onPrev: _week > 1 ? () => _stepWeek(-1) : null,
            onNext: _week < _maxWeek ? () => _stepWeek(1) : null,
            onToday: _goToday,
          ),
          if (hasGrid)
            Expanded(child: _buildWeekPager(theme))
          else ...[
            _DayHeader(week: _week, dateOf: _dateOf),
            Expanded(child: _buildBody(theme)),
          ],
        ],
      ),
    );
  }

  Widget _buildWeekPager(ThemeData theme) {
    return PageView.builder(
      controller: _weekPager,
      physics: const PageScrollPhysics(parent: BouncingScrollPhysics()),
      itemCount: _maxWeek,
      onPageChanged: (index) {
        if (_weekAnimating) return;
        final w = index + 1;
        if (w != _week) setState(() => _week = w);
      },
      itemBuilder: (context, index) => _buildWeekPage(theme, index + 1),
    );
  }

  Widget _buildWeekPage(ThemeData theme, int week) {
    return Column(
      children: [
        _DayHeader(
          week: week,
          dateOf: (day) => _dateOfInWeek(week, day),
        ),
        Expanded(child: _buildWeekGrid(theme, week)),
      ],
    );
  }

  /// 日视图：每页一整天（日期头 + 课程列表），横向跟手切天，跨周自动衔接。
  Widget _buildDayArea(ThemeData theme) {
    if ((_loading && !_firstLoadDone) ||
        (_error != null && !_firstLoadDone)) {
      return _withRefreshBanner(_buildBody(theme));
    }
    return _withRefreshBanner(
      PageView.builder(
        controller: _dayPager,
        physics: const PageScrollPhysics(parent: BouncingScrollPhysics()),
        itemCount: _maxWeek * 7,
        onPageChanged: (index) {
          if (_dayAnimating) return;
          final w = index ~/ 7 + 1;
          final d = index % 7 + 1;
          if (w != _week || d != _day) {
            setState(() {
              _week = w;
              _day = d;
            });
          }
        },
        itemBuilder: (context, index) {
          final week = index ~/ 7 + 1;
          final day = index % 7 + 1;
          return _buildDayPage(theme, week, day);
        },
      ),
    );
  }

  /// 已有缓存时刷新失败：内容保留，顶部给一条可重试的提示，不清空整页。
  Widget _withRefreshBanner(Widget content) {
    if (_error == null || !_firstLoadDone) return content;
    return Column(
      children: [
        Container(
          width: double.infinity,
          color: Pal.accent.withValues(alpha: 0.08),
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '刷新失败：$_error',
                  style: const TextStyle(fontSize: 12, color: Pal.ink),
                ),
              ),
              TextButton(
                onPressed: _loading ? null : () => _load(force: true),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
        Expanded(child: content),
      ],
    );
  }

  /// 日视图的某一页：指定周次某天的课，按时间竖排，大字看得清。
  Widget _buildDayPage(ThemeData theme, int week, int day) {
    final now = DateTime.now();
    final first = _firstMonday;
    final todayWeek = first == null
        ? 1
        : ((DateTime(now.year, now.month, now.day).difference(first).inDays ~/
                    7) +
                1);
    final isToday = todayWeek == week && day == now.weekday;
    final livePeriod = isToday ? _livePeriod(now) : 0;

    final list = _courses
        .where((c) => c.dayOfWeek == day && weekMatches(c.weeks, week))
        .toList()
      ..sort((a, b) => a.startPeriod.compareTo(b.startPeriod));

    const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final date = _dateOfInWeek(week, day) ?? now;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              names[day - 1],
              style: const TextStyle(
                fontSize: 26,
                height: 1.2,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                color: _ttInk,
              ),
            ),
            const SizedBox(width: 10),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${date.month} 月 ${date.day} 日',
                style: const TextStyle(fontSize: 12.5, color: _ttMuted),
              ),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Text(
                '第 $week 周',
                style: const TextStyle(fontSize: 12, color: _ttMuted),
              ),
            ),
            if (!isToday) ...[
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: _TodayPill(label: '回到今天', onTap: _goToday),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        const Divider(height: 20, color: _ttLine),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: Column(
              children: [
                const Icon(Icons.event_available_outlined,
                    size: 40, color: Pal.rule),
                const SizedBox(height: 12),
                Text(
                  '这天没有课',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Pal.inkSoft,
                  ),
                ),
              ],
            ),
          )
        else
          for (final c in list)
            _DayCard(
              course: c,
              livePeriod: livePeriod,
              trackTime: isToday,
              colorId: _colorIdOf(c),
              onTap: () => _openCourseDetail(c),
            ),
      ],
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading && !_firstLoadDone) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 18),
            Text(
              _progress.isEmpty ? '正在获取课表…' : _progress,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '首次同步需要逐周拉取，约十几秒',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ),
          ],
        ),
      );
    }

    if (_error != null && !_firstLoadDone) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_outlined,
                size: 42,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 14),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 18),
              OutlinedButton.icon(
                onPressed: () => _load(force: true),
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    if (_courses.isEmpty) {
      return Center(
        child: Text(
          '这学期还没有排课数据',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return _buildWeekGrid(theme, _week);
  }

  /// 周课表网格（不含日期头与顶栏），供周视图的每一页复用。
  Widget _buildWeekGrid(ThemeData theme, int week) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final dayWidth = (constraints.maxWidth - _gutterWidth) / 7;
        final now = DateTime.now();
        final todayWeek = _firstMonday == null
            ? 1
            : ((DateTime(now.year, now.month, now.day)
                            .difference(_firstMonday!)
                            .inDays ~/
                        7) +
                    1);
        final isThisWeek = todayWeek == week;
        final livePeriod = isThisWeek ? _livePeriod(now) : 0;
        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 24),
          child: SizedBox(
            height: _sections * _cellHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(
                  width: _gutterWidth,
                  child: _PeriodGutter(),
                ),
                for (var day = 1; day <= 7; day++)
                  SizedBox(
                    width: dayWidth,
                    child: _DayColumn(
                      day: day,
                      livePeriod: livePeriod,
                      trackTime: isThisWeek && day == now.weekday,
                      colorOf: _colorIdOf,
                      onCourseTap: _openCourseDetail,
                      courses: _courses
                          .where((c) =>
                              c.dayOfWeek == day && weekMatches(c.weeks, week))
                          .toList(growable: false),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 现在正上第几小节：按农大真实作息反查（见 core/schedule.dart）。
  static int _livePeriod(DateTime now) {
    final minutes = now.hour * 60 + now.minute;
    for (var p = _sections; p >= 1; p--) {
      if (minutes >= minuteOfPeriod(p)) return p;
    }
    return 0;
  }

  static String _hhmm(int minute) => hhmm(minute);
}
