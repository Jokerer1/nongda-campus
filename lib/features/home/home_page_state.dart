part of 'home_page.dart';

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  /// 一键匹配防重入；与控制器层的单飞一起兜底连点。
  bool _autoBindingElectricity = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      Telemetry.track('page_open', page: 'home');
      // 更新检查延后 3s，不阻塞首屏；12 小时内最多一次。
      Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        unawaited(UpdateService.maybeAutoCheckOnLaunch(context));
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回前台补一次付款码预热（55 秒有效），点到校园卡直接出码。
    if (state == AppLifecycleState.resumed && mounted) {
      CampusScope.read(context).prefetchPaymentCode();
    }
  }

  Future<void> _load() async {
    final controller = CampusScope.read(context);
    // 三路并发，不再等课表跑完才去拿余额/电费。同一时刻的静默登录由
    // SDK 的会话管理器 single-flight 收敛，不会重复打 SSO。
    unawaited(controller.loadTimetable().then<void>((_) {}, onError: (_) {}));
    unawaited(controller.loadCardInfo());
    unawaited(
      controller.loadElectricityBalance().then<void>(
        (_) => Telemetry.track(
          'action',
          page: 'home',
          ok: true,
          props: {'name': 'elec_load'},
        ),
        onError: (Object _) => Telemetry.track(
          'action',
          page: 'home',
          ok: false,
          props: {'name': 'elec_load'},
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    final controller = CampusScope.read(context);
    var failed = false;
    Future<void> guard(Future<Object?> future) async {
      try {
        await future;
      } catch (_) {
        failed = true;
      }
    }

    await Future.wait([
      guard(controller.loadTimetable(force: true)),
      guard(controller.loadCardInfo(force: true)),
      guard(controller.loadElectricityBalance(force: true)),
    ]);
    controller.prefetchPaymentCode();
    if (failed && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('部分数据刷新失败，稍后再试')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // 只取实例不订阅：整页 build 不再随 controller 的任何 notifyListeners 重跑，
    // 各区块用 ValueListenable tick 精确订阅自己关心的数据。
    final controller = CampusScope.read(context);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          edgeOffset: 60,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(22, 6, 22, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListenableBuilder(
                  listenable: RemoteConfig.instance,
                  builder: (context, _) {
                    final n = RemoteConfig.instance.visibleNotice;
                    if (n == null) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _NoticeStrip(notice: n),
                    );
                  },
                ),
                ListenableBuilder(
                  listenable: controller.profileTick,
                  builder: (context, _) => _TopBar(name: controller.realName),
                ),
                const SizedBox(height: 16),
                ListenableBuilder(
                  listenable: Listenable.merge([
                    controller.profileTick,
                    controller.timetableTick,
                  ]),
                  builder: (context, _) {
                    final courses = _todayCourses(
                      controller.timetableCache,
                      DateTime.now(),
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Greeting(
                          name: controller.realName,
                          courseCount: courses.length,
                          sections: courses.isEmpty
                              ? 0
                              : courses.fold<int>(
                                  0,
                                  (sum, c) =>
                                      sum +
                                      (c.endPeriod - c.startPeriod + 1)
                                          .clamp(0, 20),
                                ),
                        ),
                        const SizedBox(height: 16),
                        _NextUpCard(courses: courses),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                ListenableBuilder(
                  listenable: Listenable.merge([
                    controller.cardTick,
                    controller.electricityTick,
                  ]),
                  builder: (context, _) => _BalanceRow(
                    cardBalance: controller.cardInfoCache?.balance,
                    electricity: controller.electricityCache,
                    electricitySlots: controller.electricitySlots,
                    bindHint: controller.bindHint,
                    autoBinding: _autoBindingElectricity,
                    onTapCard: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const CardPage()),
                    ),
                    onTapElectricity: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ElectricityPage(),
                      ),
                    ),
                    onAutoBindElectricity: () => _autoBindElectricity(context),
                  ),
                ),
                const SizedBox(height: 12),
                const _QuickGrid(),
                ListenableBuilder(
                  listenable: controller.todoTick,
                  builder: (context, _) {
                    final pending = controller.todoBoard.pending;
                    if (pending.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _TodoBrief(
                        items: pending.take(3).toList(),
                        onToggle: (item) async {
                          // 完成 + 撤提醒 + bumpTodoRevision 全在门面里。
                          await controller.todoBoard.complete(item.id);
                        },
                        onOpen: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const TodoPage(),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),
                const Divider(height: 1),
                const SizedBox(height: 10),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onOpenTimetable,
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      controller.timetableTick,
                      controller.electricityTick,
                    ]),
                    builder: (context, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _SemesterBar(controller: controller),
                        const SizedBox(height: 10),
                        _WeekStrip(controller: controller),
                        const SizedBox(height: 8),
                        _FreshnessLine(controller: controller),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _autoBindElectricity(BuildContext context) async {
    if (_autoBindingElectricity) return;
    _autoBindingElectricity = true;
    if (mounted) setState(() {});
    final controller = CampusScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(content: Text('正在按宿舍匹配电表…')),
    );
    try {
      final bound = await controller.autoBindElectricity();
      messenger.hideCurrentSnackBar();
      final hint = controller.bindHint;
      final outcomes = controller.bindOutcomes;
      final String text;
      if (outcomes.isNotEmpty) {
        // 按槽位分别列出结果，一个成功一个失败也能同时看清。
        text = outcomes.map((o) => o.summary).join('\n');
      } else if (bound <= 0) {
        text = hint.isNotEmpty
            ? hint
            : '没对上：缴费系统里没有同名的楼栋房间';
      } else {
        text = '已绑定 $bound 个电表';
      }
      // 失败/部分成功给足阅读时间，不在 6 秒内一闪而过。
      messenger.showSnackBar(SnackBar(
        content: Text(text),
        duration: Duration(seconds: bound >= 2 ? 4 : 10),
      ));
    } catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text(humanize(e)),
        duration: const Duration(seconds: 10),
      ));
    } finally {
      _autoBindingElectricity = false;
      if (mounted) setState(() {});
    }
  }

  /// 当日课程：按星期匹配，再按起始节排序。
  static List<CourseModel> _todayCourses(
    TimetableFetchResult? result,
    DateTime now,
  ) {
    if (result == null) return const [];
    final weekday = now.weekday; // 1 = 周一
    final week = _weekNumber(result.firstWeekMonday, now);
    final list = result.courses
        .where((c) => c.dayOfWeek == weekday && weekMatches(c.weeks, week))
        .toList()
      ..sort((a, b) => a.startPeriod.compareTo(b.startPeriod));
    return list;
  }

  static int _weekNumber(DateTime? firstMonday, DateTime now) {
    if (firstMonday == null) return 1;
    final diff = DateTime(now.year, now.month, now.day)
        .difference(DateTime(firstMonday.year, firstMonday.month, firstMonday.day))
        .inDays;
    if (diff < 0) return 1;
    return diff ~/ 7 + 1;
  }
}
