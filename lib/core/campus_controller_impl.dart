part of 'campus_controller.dart';

/// 全局校园状态：持有唯一一个 [CampusApi]，把登录/会话暴露成可监听状态。
///
/// 凭据存在系统密钥库里（[SecureCredentialStore]），冷启动后 SDK 会自动
/// 用它重新登录 —— 报修、问卷这类要换 CAS ticket 的子系统才不会失效。
class CampusController extends ChangeNotifier {
  CampusController({
    KeyValueStore? store,
    CampusApi? api,
    CampusDataSource? dataSource,
  }) : _store = store ?? SecureKeyValueStore() {
    _api = api ??
        CampusApi(
          keyValueStore: _store,
          authGateway: HunauAuthGateway(),
          credentialStore: SecureCredentialStore(_store),
          logger: _log,
          onSessionRenewed: notifyListeners,
        );
    _data = dataSource ?? ApiCampusDataSource(_api);
  }

  final KeyValueStore _store;

  /// 首页那一屏的本地缓存，冷启动先读它再后台刷新。
  late final LocalCache localCache = LocalCache(_store);

  /// 各原生列表页的「先旧后新」缓存盒（按账号隔离，退出清空）。
  late final CacheBox dataCache = CacheBox(_store, user: () => _username);
  late final CampusApi _api;

  /// 取数入口；测试注入替身，生产走 [_api]。
  late final CampusDataSource _data;

  CampusApi get api => _api;

  /// 确保当前会话有效；页面统一走控制器，不直接操纵 [CampusApi]。
  Future<void> ensureAuthenticated({bool force = false}) =>
      _api.ensureAuthenticated(force: force);

  /// 供待办等本地模块复用同一份加密存储。
  KeyValueStore get store => _store;

  /// 课表与余额的最后一次成功刷新时间，首页用来标注数据有多旧。
  DateTime? get timetableUpdatedAt => _timetableAt;
  DateTime? get electricityUpdatedAt => _electricityAt;

  /// 全局唯一的待办仓库，首页摘要与待办页共用同一份数据。
  late final TodoStore todoStore = TodoStore(_store);

  // ── 细分通知 ───────────────────────────────────────────────
  // CampusScope 在 MaterialApp 之内，依赖它的页面仍走 notifyListeners 全量；
  // 首页不依赖 InheritedNotifier，改用这些 tick 精确重建各自区块，
  // 避免任意状态变化（待办、通知点、登录进度…）都把首页整棵树重建。
  final ValueNotifier<int> timetableTick = ValueNotifier<int>(0);
  final ValueNotifier<int> cardTick = ValueNotifier<int>(0);
  final ValueNotifier<int> electricityTick = ValueNotifier<int>(0);
  final ValueNotifier<int> profileTick = ValueNotifier<int>(0);
  final ValueNotifier<int> todoTick = ValueNotifier<int>(0);

  /// 登录阶段单独暴露，_Root 只订阅它，不再订阅整个 controller。
  final ValueNotifier<AuthStage> stageNotifier =
      ValueNotifier<AuthStage>(AuthStage.booting);

  /// 开屏文案单独暴露，_Splash 只订阅它。
  final ValueNotifier<String> bootMessageNotifier = ValueNotifier<String>('');

  /// 原生通知点击带来的目标 tab（目前只有 'todo'）；HomeShell 消费后清空。
  final ValueNotifier<String?> openTabNotifier = ValueNotifier<String?>(null);

  /// 待办提醒的原生桥接；状态缓存通过 [todoReminderStatusNotifier] 暴露给旧调用点。
  late final TodoReminderService todoReminders =
      TodoReminderService(openTabNotifier: openTabNotifier);

  /// 待办 / 提醒板统一门面：页面与快速添加都经这里读写待办和排提醒。
  late final TodoBoard todoBoard = TodoBoard(
    store: todoStore,
    reminders: todoReminders,
    onChanged: bumpTodoRevision,
  );

  /// 提醒设置处据此提示「去授权」。默认全 true，未查到前不打扰。
  ValueNotifier<Map<String, bool>> get todoReminderStatusNotifier =>
      todoReminders.statusNotifier;

  static void _bump(ValueNotifier<int> tick) => tick.value = tick.value + 1;

  /// 待办增删改后自增，用来让首页那种常驻页面知道该刷新了。
  int todoRevision = 0;

  void bumpTodoRevision() {
    todoRevision++;
    _bump(todoTick);
    notifyListeners();
  }

  static const _kTodoHidden = 'nongda.todo.hidden';
  static const _kTodoSyncSources = 'nongda.todo.syncSources';

  /// 待办内容是否被藏起来。状态持久化，下次打开还是上次选的。
  bool _todoHidden = false;
  bool get todoHidden => _todoHidden;

  /// 自动同步的来源，可选 'homework' / 'exam'。
  Set<String> _todoSyncSources = const {'homework', 'exam'};
  Set<String> get todoSyncSources => _todoSyncSources;

  Future<void> loadUiPreferences() async {
    try {
      _todoHidden = (await _store.getString(_kTodoHidden)) == '1';
      final raw = await _store.getString(_kTodoSyncSources);
      if (raw != null && raw.isNotEmpty) {
        _todoSyncSources =
            raw.split(',').where((e) => e.isNotEmpty).toSet();
      }
    } catch (_) {
      // 偏好读不出来就用默认值，不影响主流程。
    }
  }

  Future<void> setTodoHidden(bool value) async {
    _todoHidden = value;
    _bump(todoTick);
    notifyListeners();
    try {
      await _store.setString(_kTodoHidden, value ? '1' : '0');
    } catch (_) {}
  }

  Future<void> setTodoSyncSources(Set<String> value) async {
    _todoSyncSources = value;
    _bump(todoTick);
    notifyListeners();
    try {
      await _store.setString(_kTodoSyncSources, value.join(','));
    } catch (_) {}
  }

  AuthStage get stage => stageNotifier.value;
  set _stage(AuthStage value) => stageNotifier.value = value;

  String? _error;
  String? get error => _error;

  String _progress = '';
  String get progress => _progress;

  /// 开屏阶段文案：首次启动走接口自检，之后读本地数据。
  String get bootMessage => bootMessageNotifier.value;
  set _bootMessage(String value) => bootMessageNotifier.value = value;

  /// 本机是否留有上次登录的痕迹（真实姓名只有成功登录过才会写）。
  bool _hasLocalData = false;
  bool get hasLocalData => _hasLocalData;

  String _username = '';
  String get username => _username;

  /// 当前学期标签，形如 `2026-2027-1`；未知时给年份区间。
  String get semesterLabel {
    final now = DateTime.now();
    final startYear = now.month >= 8 ? now.year : now.year - 1;
    final term = (now.month >= 8 || now.month <= 1) ? 1 : 2;
    return '$startYear-${startYear + 1}-$term';
  }

  /// 门户页面里渲染出来的真实姓名；会话是恢复来的时候可能为空。
  String get realName {
    final fromPortal = _api.sessionManager.identity?.realName;
    if (fromPortal != null && fromPortal.isNotEmpty) return fromPortal;
    return _cachedName ?? '';
  }

  String? _cachedName;

  // ── 共享缓存 ───────────────────────────────────────────────
  // 首页、课表页、服务页读同一份数据，避免每切一次 tab 就重拉一遍。
  // 校园网拉一次课表要好几秒，重复拉体验很差。
  static const _cacheTtl = Duration(minutes: 10);

  TimetableFetchResult? _timetable;
  DateTime? _timetableAt;
  TimetableFetchResult? get timetableCache => _timetable;

  CampusCardInfo? _cardInfo;
  DateTime? _cardAt;
  CampusCardInfo? get cardInfoCache => _cardInfo;

  /// 宿舍有两个电表：slot 0 一般是照明，slot 1 是空调。
  final List<ElectricityBalance?> _electricityBalances = [null, null];
  final List<SavedElectricityRoom?> _electricityRooms = [null, null];
  DateTime? _electricityAt;
  Future<int>? _autoBindInFlight;

  // 分项 loading / error：刷新期间保留旧数据，只翻这些标志。
  bool _timetableLoading = false;
  String? _timetableError;
  bool get isTimetableLoading => _timetableLoading;
  String? get timetableError => _timetableError;
  bool get hasTimetableError => _timetableError != null;

  bool _cardLoading = false;
  String? _cardError;
  bool get isCardLoading => _cardLoading;
  String? get cardError => _cardError;
  bool get hasCardError => _cardError != null;

  bool _electricityLoading = false;
  String? _electricityError;
  bool get isElectricityLoading => _electricityLoading;
  String? get electricityError => _electricityError;
  bool get hasElectricityError => _electricityError != null;

  // 同一数据源的并发刷新合并（single-flight）。
  final SingleFlight<TimetableFetchResult> _timetableFlight =
      SingleFlight<TimetableFetchResult>();
  final SingleFlight<CampusCardInfo?> _cardFlight =
      SingleFlight<CampusCardInfo?>();
  final SingleFlight<void> _electricityFlight = SingleFlight<void>();

  /// 一键绑定用的查询缓存：片区 → 楼栋、片区+楼栋 → 房间，10 分钟内不重复请求。
  final Map<String, ({DateTime at, List<ElectricityBuilding> data})>
      _buildingCache = {};
  final Map<String, ({DateTime at, List<ElectricityRoom> data})> _roomCache =
      {};

  ElectricityBalance? get electricityCache => _electricityBalances[0];
  SavedElectricityRoom? get electricityRoomCache => _electricityRooms[0];

  ElectricityBalance? balanceAt(int slot) =>
      slot >= 0 && slot < _electricityBalances.length
          ? _electricityBalances[slot]
          : null;

  SavedElectricityRoom? roomAt(int slot) =>
      slot >= 0 && slot < _electricityRooms.length ? _electricityRooms[slot] : null;

  /// 两个电表的展示数据，按 slot 顺序，供首页和电费页共用。
  List<({String label, ElectricityBalance? balance})> get electricitySlots => [
        for (var i = 0; i < _electricityRooms.length; i++)
          (
            label: _shortLabel(_electricityRooms[i]?.areaName, i),
            balance: _electricityBalances[i],
          ),
      ];

  static String _shortLabel(String? areaName, int slot) {
    final name = areaName ?? '';
    if (name.contains('空调')) return '空调';
    if (name.contains('照明')) return '照明';
    return slot == 0 ? '照明' : '空调';
  }

  bool _cacheFresh(DateTime? at) =>
      at != null && DateTime.now().difference(at) < _cacheTtl;

  static bool _sameDay(DateTime? at) {
    if (at == null) return false;
    final now = DateTime.now();
    return at.year == now.year && at.month == now.month && at.day == now.day;
  }

  /// 课表缓存按自然日失效：同一天内切来切去不再重复逐周拉取，
  /// 跨天或用户手动刷新才重新抓。
  bool get timetableFresh => _timetable != null && _sameDay(_timetableAt);

  /// 拉本学期课表。带内存缓存，除非 [force]；并发调用共用同一个请求。
  ///
  /// 刷新开始即置 [isTimetableLoading] 并保留旧课表；失败只设
  /// [timetableError] 并重新抛出，旧数据原样保留。
  Future<TimetableFetchResult> loadTimetable({
    bool force = false,
    void Function(String message)? onProgress,
  }) async {
    if (!force && timetableFresh) return _timetable!;
    return _timetableFlight.run(
      () => _fetchTimetable(onProgress: onProgress),
    );
  }

  Future<TimetableFetchResult> _fetchTimetable({
    void Function(String message)? onProgress,
  }) async {
    _timetableLoading = true;
    _timetableError = null;
    _bump(timetableTick);
    try {
      final result = await _data.fetchTimetable(onProgress: onProgress);
      _timetable = result;
      _timetableAt = DateTime.now();
      _timetableError = null;
      _timetableLoading = false;
      notifyListeners();
      _bump(timetableTick);
      _syncWidget();
      unawaited(localCache.saveTimetable(result));
      return result;
    } catch (e) {
      _timetableLoading = false;
      _timetableError = '课表刷新失败';
      notifyListeners();
      _bump(timetableTick);
      rethrow;
    }
  }

  /// 后台预热付款码（55 秒 TTL），让进校园卡页时可以直接出码。
  ///
  /// 只在登录/静默恢复成功之后调用：此时 cookie 已就位，能直接走授权链。
  /// 静默失败即可，不影响首页，也不弹错误。
  void prefetchPaymentCode() {
    unawaited(() async {
      try {
        await _api.campusCard.fetchPaymentCode();
      } catch (_) {
        // 流量下学校接口不可达是常态，预热失败下次进页面再取。
      }
    }());
  }

  /// 拉一卡通账户信息（含余额）。先给缓存，再补最新。
  ///
  /// 并发调用合并；失败保留旧值，只设 [cardError]，沿用原契约返回旧值。
  Future<CampusCardInfo?> loadCardInfo({bool force = false}) async {
    if (!force && _cardInfo != null && _cacheFresh(_cardAt)) return _cardInfo;
    return _cardFlight.run(() async {
      _cardLoading = true;
      _cardError = null;
      _bump(cardTick);
      try {
        final info = await _data.fetchCardInfo(forceRefresh: force);
        _cardInfo = info;
        _cardAt = DateTime.now();
        _cardError = null;
        _cardLoading = false;
        notifyListeners();
        _bump(cardTick);
        _syncWidget();
        unawaited(localCache.saveCard(info));
        return info;
      } catch (e) {
        Telemetry.trackApiError('card', e, page: 'home');
        _cardLoading = false;
        _cardError = '校园卡刷新失败';
        notifyListeners();
        _bump(cardTick);
        // 一卡通子系统偶尔要额外授权，失败不阻塞首页。
        return _cardInfo;
      }
    });
  }

  /// 读两个电表（照明/空调）的余额。没有绑定过的 slot 跳过。
  ///
  /// 并发调用共用同一个在途请求；强制刷新（绑定成功后）若撞上旧请求，
  /// 会等旧请求结束再按最新绑定重查一次，避免拿到绑定前的旧结果。
  Future<void> loadElectricityBalances({bool force = false}) async {
    if (!force && _electricityBalances[0] != null && _cacheFresh(_electricityAt)) {
      return;
    }
    await _electricityFlight.run(
      _loadElectricityBalances,
      afterCurrent: force,
    );
  }

  Future<void> _loadElectricityBalances() async {
    _electricityLoading = true;
    _electricityError = null;
    _bump(electricityTick);
    try {
      final rooms = await _data.fetchSavedElectricityRooms(maxSlots: 2);
      for (var slot = 0; slot < _electricityRooms.length; slot++) {
        final room = slot < rooms.length ? rooms[slot] : null;
        _electricityRooms[slot] = room;
        if (room == null) {
          // 槽位已经不在本地绑定里时，别留着上一次的余额继续显示。
          _electricityBalances[slot] = null;
          continue;
        }
        try {
          _electricityBalances[slot] = await _data.fetchElectricityBalance(
            areaName: room.areaName,
            buildingName: room.buildingName,
            roomId: room.roomId,
            mertype: room.mertype,
            slot: slot,
          );
        } catch (e) {
          Telemetry.trackApiError('electricity', e, page: 'home');
          // 失败保留旧余额，只标分项错误；兜底读本地保存的余额也不抛出。
          _electricityError = '电费刷新失败';
          try {
            _electricityBalances[slot] ??=
                await _data.fetchSavedElectricityBalance(slot: slot);
          } catch (_) {}
        }
      }
      _electricityAt = DateTime.now();
      for (var slot = 0; slot < _electricityBalances.length; slot++) {
        final b = _electricityBalances[slot];
        final room = _electricityRooms[slot];
        if (b == null || room == null) continue;
        unawaited(localCache.saveElectricity(slot, b.balance, room.areaName));
      }
      _electricityLoading = false;
      notifyListeners();
      _bump(electricityTick);
      _syncWidget();
    } catch (e) {
      _electricityLoading = false;
      _electricityError = '电费刷新失败';
      notifyListeners();
      _bump(electricityTick);
      rethrow;
    }
  }

  /// 兼容旧调用：只关心第一个电表。
  Future<ElectricityBalance?> loadElectricityBalance({bool force = false}) async {
    await loadElectricityBalances(force: force);
    return _electricityBalances[0];
  }

  /// 按宿舍分配的房间号把两个电表一次绑好（照明进 slot 0、空调进 slot 1）。
  ///
  /// 返回绑好的个数；宿舍没分配或片区对不上时返回 0，让调用方退回手动选择。
  /// 上一次自动匹配失败的细节，首页/电费页据此给出可操作的提示。
  String _bindHint = '';
  String get bindHint => _bindHint;

  /// 最近一次一键匹配的分槽结果（照明 slot 0 / 空调 slot 1）。
  List<ElectricityBindOutcome> _bindOutcomes = const [];
  List<ElectricityBindOutcome> get bindOutcomes => _bindOutcomes;

  /// 楼栋名归一化：「东湖1栋南」与「东湖1南」视为同一个。
  static String _normBuilding(String s) => s
      .replaceAll(RegExp(r'[栋幢号舍＃#\s]'), '')
      .replaceAll('楼', '')
      .replaceAll('公寓', '')
      .toUpperCase();

  /// 房间号归一化：去掉空格与前导零，`0324` 与 `324` 视为同一个。
  static String _normRoom(String s) {
    final t = s.replaceAll(RegExp(r'\s'), '').toUpperCase();
    final digits = RegExp(r'^0*(\d+)$').firstMatch(t);
    return digits != null ? digits.group(1)! : t;
  }

  /// 片区归类：0 照明 / 1 空调 / null 无关或两类关键词同时出现（无法判断）。
  /// 像「A区照明」这种带前缀的命名仍能识别；但两个都含的片区不猜。
  static int? _areaSlot(String name) {
    final isAircon = name.contains('空调');
    final isLight = name.contains('照明');
    if (isAircon == isLight) return null;
    return isLight ? 0 : 1;
  }

  static List<T> _distinctBy<T>(Iterable<T> items, String Function(T) key) {
    final seen = <String>{};
    final out = <T>[];
    for (final item in items) {
      if (seen.add(key(item))) out.add(item);
    }
    return out;
  }

  static _Match<ElectricityBuilding> _matchBuilding(
    List<ElectricityBuilding> buildings,
    String requested,
  ) {
    final raw = requested.trim();
    final bNorm = _normBuilding(raw);
    Iterable<ElectricityBuilding> hits =
        buildings.where((b) => b.name.trim() == raw);
    if (hits.isEmpty && bNorm.isNotEmpty) {
      hits = buildings.where((b) => _normBuilding(b.name) == bNorm);
    }
    if (hits.isEmpty && bNorm.isNotEmpty) {
      hits = buildings.where((b) {
        final n = _normBuilding(b.name);
        return n.isNotEmpty && (n.contains(bNorm) || bNorm.contains(n));
      });
    }
    return _Match(_distinctBy(hits, (b) => '${b.id}\u0000${b.name}').toList());
  }

  static String _stripSpacesUpper(String s) =>
      s.replaceAll(RegExp(r'\s'), '').toUpperCase();

  /// 房间核心号：去掉楼栋前缀/后缀，再去掉末尾「室/房/号」。
  /// 例：「东湖1栋南324室」「324」「0324」在楼栋「东湖1栋南」下都归成 `324`。
  static String _roomCore(String s, Iterable<String> stripAliases) {
    var t = _stripSpacesUpper(s);
    final aliases = stripAliases.where((a) => a.isNotEmpty).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final alias in aliases) {
      if (alias.length < 2) continue;
      if (t.startsWith(alias)) {
        t = t.substring(alias.length);
        break;
      }
      if (t.endsWith(alias)) {
        t = t.substring(0, t.length - alias.length);
        break;
      }
    }
    t = t.replaceAll(RegExp(r'(室|房)$'), '');
    t = t.replaceAll(RegExp(r'^[-_·.#]+|[-_·.#]+$'), '');
    if (t.isEmpty) return '';
    return _normRoom(t);
  }

  /// 房间分级匹配：归一化精确 → 去楼栋前缀/室 → 唯一包含。
  /// 返回全部命中项，调用方必须确认唯一才绑定。
  static _Match<ElectricityRoom> _matchRoom(
    List<ElectricityRoom> rooms,
    String requested,
    Iterable<String> buildingAliases,
  ) {
    final rNorm = _normRoom(requested);
    if (rNorm.isEmpty) return const _Match([]);
    Iterable<ElectricityRoom> hits =
        rooms.where((r) => _normRoom(r.name) == rNorm);
    if (hits.isEmpty) {
      hits = rooms.where((r) => _roomCore(r.name, buildingAliases) == rNorm);
    }
    if (hits.isEmpty) {
      final cores = <ElectricityRoom, String>{
        for (final r in rooms) r: _roomCore(r.name, buildingAliases),
      };
      hits = rooms.where((r) {
        final core = cores[r] ?? '';
        if (core.isEmpty) return false;
        if (core == rNorm) return true;
        // 短号（如「1」）不参与包含，避免吞掉整栋。
        if (core.length < 2 && rNorm.length < 2) return false;
        return core.contains(rNorm) || rNorm.contains(core);
      });
    }
    return _Match(_distinctBy(hits, (r) => '${r.id}\u0000${r.name}').toList());
  }

  /// 按片区缓存楼栋列表，10 分钟内复用；空列表不缓存，避免把瞬时失败留十分钟。
  Future<List<ElectricityBuilding>> _getBuildingsCached(String areaName) async {
    final hit = _buildingCache[areaName];
    if (hit != null && DateTime.now().difference(hit.at) < _cacheTtl) {
      return hit.data;
    }
    final data = await _api.electricity.getBuildings(areaName);
    if (data.isNotEmpty) {
      _buildingCache[areaName] = (at: DateTime.now(), data: data);
    }
    return data;
  }

  /// 按片区+楼栋缓存房间列表，避免两个槽位重复拉同一栋的房间。
  Future<List<ElectricityRoom>> _getRoomsCached(
    String areaName,
    String buildingName,
  ) async {
    final key = '$areaName\u0000$buildingName';
    final hit = _roomCache[key];
    if (hit != null && DateTime.now().difference(hit.at) < _cacheTtl) {
      return hit.data;
    }
    final data = await _api.electricity.getRooms(areaName, buildingName);
    if (data.isNotEmpty) {
      _roomCache[key] = (at: DateTime.now(), data: data);
    }
    return data;
  }

  /// 绑定成功后强制重查（single-flight 的 afterCurrent 会先等旧请求结束），
  /// 保证拿到新房间的余额。
  Future<void> _reloadElectricityAfterBind() async {
    await loadElectricityBalances(force: true);
  }

  /// 自动绑定的单飞入口：首页/电费页同时点也只跑一轮，共用同一个结果。
  Future<int> autoBindElectricity() {
    final inFlight = _autoBindInFlight;
    if (inFlight != null) return inFlight;
    final future = _autoBindElectricityInternal();
    _autoBindInFlight = future;
    return future.whenComplete(() {
      if (identical(_autoBindInFlight, future)) _autoBindInFlight = null;
    });
  }

  Future<int> _autoBindElectricityInternal() async {
    _bindHint = '';
    _bindOutcomes = const [];
    // 冷启动时凭据可能刚恢复、宿舍缓存还是空的，先确保登录再拉一次。
    await _api.ensureAuthenticated();
    final dorm = await _api.dormitory.fetchDormitoryInfo();
    final building = (dorm.building ?? '').trim();
    final room = (dorm.room ?? '').trim();
    if (!dorm.isAssigned) {
      _bindHint = '宿舍系统里还没登记你的床位，先去服务页打开「宿舍」看一眼';
      return -1;
    }
    if (building.isEmpty || room.isEmpty) {
      _bindHint = '宿舍信息里缺楼栋或房间号（楼栋="$building"，房间="$room"）';
      return -2;
    }

    final areas = await _api.electricity.getAreas();
    // 先按关键词把片区归到两个槽位；每个槽位必须唯一命中对应关键词的片区。
    final areasBySlot = <int, List<ElectricityArea>>{0: [], 1: []};
    for (final area in areas) {
      final slot = _areaSlot(area.name);
      if (slot != null) areasBySlot[slot]!.add(area);
    }
    var bound = 0;
    final outcomes = <ElectricityBindOutcome>[];
    for (final slot in const [0, 1]) {
      final isAircon = slot == 1;
      final label = isAircon ? '空调' : '照明';
      void record(
        ElectricityBindState state,
        String message, {
        List<String> candidates = const [],
      }) {
        outcomes.add(ElectricityBindOutcome(
          slot: slot,
          label: label,
          state: state,
          message: message,
          candidates: candidates,
        ));
      }

      final areaCandidates = areasBySlot[slot]!;
      if (areaCandidates.isEmpty) {
        final names = areas
            .map((a) => a.name.trim())
            .where((n) => n.isNotEmpty)
            .take(6)
            .join('、');
        record(
          ElectricityBindState.notFound,
          '缴费系统里没有「$label」片区'
              '${names.isEmpty ? '' : '（现有片区：$names）'}，请手动选择',
        );
        continue;
      }
      if (areaCandidates.length > 1) {
        final names = areaCandidates.map((a) => a.name).toList();
        record(
          ElectricityBindState.ambiguous,
          '找到多个$label片区：${names.join('、')}，无法确定，已跳过，请手动选择',
          candidates: names,
        );
        continue;
      }
      final area = areaCandidates.single;
      try {
        final buildings = await _getBuildingsCached(area.name);
        final bMatch = _matchBuilding(buildings, building);
        if (bMatch.isEmpty) {
          final sample = buildings.take(4).map((b) => b.name).join('、');
          record(
            ElectricityBindState.notFound,
            '${area.name} 里找不到楼栋「$building」'
                '${sample.isEmpty ? '' : '（有：$sample 等）'}',
          );
          continue;
        }
        if (!bMatch.isUnique) {
          final names = bMatch.hits.map((b) => b.name).toList();
          record(
            ElectricityBindState.ambiguous,
            '${area.name} 有多个楼栋匹配「$building」：'
                '${names.take(5).join('、')}${names.length > 5 ? ' 等' : ''}，'
                '已跳过，请手动选择',
            candidates: names,
          );
          continue;
        }
        final target = bMatch.single!;
        final rooms = await _getRoomsCached(area.name, target.name);
        final aliases = <String>{
          _stripSpacesUpper(building),
          _normBuilding(building),
          _stripSpacesUpper(target.name),
          _normBuilding(target.name),
        }..removeWhere((e) => e.isEmpty);
        final rMatch = _matchRoom(rooms, room, aliases);
        if (rMatch.isEmpty) {
          final sample = rooms.take(6).map((r) => r.name).join('、');
          record(
            ElectricityBindState.notFound,
            '${target.name} 里找不到房间「$room」'
                '${sample.isEmpty ? '' : '（有：$sample 等）'}',
          );
          continue;
        }
        if (!rMatch.isUnique) {
          final names = rMatch.hits.map((r) => r.name).toList();
          record(
            ElectricityBindState.ambiguous,
            '${target.name} 有多个房间匹配「$room」：'
                '${names.take(6).join('、')}${names.length > 6 ? ' 等' : ''}，'
                '无法确定，请手动选择',
            candidates: names,
          );
          continue;
        }
        final hit = rMatch.single!;
        final realMertype = hit.mertype.trim();
        await _api.electricity.saveSavedRoom(
          SavedElectricityRoom(
            areaName: area.name,
            buildingName: target.name,
            roomId: hit.id,
            roomName: hit.name,
            // 优先用接口返回的真实计费类型；只有缺省时才回退旧约定。
            mertype: realMertype.isEmpty ? (isAircon ? '2' : '1') : realMertype,
          ),
          slot: slot,
        );
        bound++;
        record(
          ElectricityBindState.bound,
          '${target.name} ${hit.name}',
        );
      } catch (e) {
        record(
          ElectricityBindState.failed,
          e.toString().split('\n').first,
        );
      }
    }
    _bindOutcomes = outcomes;
    if (bound > 0) {
      // 只保留本轮真正没绑上的槽位，成功的不进提示。
      _bindHint = outcomes
          .where((o) => o.state != ElectricityBindState.bound)
          .map((o) => o.summary)
          .join('；');
      await _reloadElectricityAfterBind();
    } else {
      _bindHint = outcomes.isEmpty
          ? '缴费系统里没有「照明」或「空调」片区'
          : outcomes.map((o) => o.summary).join('；');
    }
    _bump(electricityTick);
    notifyListeners();
    return bound;
  }

  /// 解绑某个电表槽位（0 照明 / 1 空调）。
  Future<void> clearElectricitySlot(int slot) async {
    await _api.electricity.clearSavedRoom(slot: slot);
    if (slot >= 0 && slot < _electricityRooms.length) {
      _electricityRooms[slot] = null;
      _electricityBalances[slot] = null;
    }
    _bindHint = '';
    _bindOutcomes = const [];
    _bump(electricityTick);
    notifyListeners();
    _syncWidget();
  }

  /// 把最新数据推给桌面小组件。失败不影响界面。
  void _syncWidget() {
    double? toDouble(Object? v) {
      if (v == null) return null;
      return double.tryParse(v.toString().replaceAll(RegExp(r'[^\d.\-]'), ''));
    }

    WidgetBridge.sync(
      timetable: _timetable,
      cardBalance: toDouble(_cardInfo?.balance),
      electricityBalance: toDouble(_electricityBalances[0]?.balance),
      airconBalance: toDouble(_electricityBalances[1]?.balance),
    );
  }

  /// 启动时先试免登录：会话 cookie 已加密落盘就直接进主页。
  ///
  /// 有本地登录痕迹时不等网络：先把上次的课表/余额顶上，界面立刻进首页，
  /// 登录在后台静默完成；后台失败也不把用户踢回登录页（流量下校园网不可达
  /// 是常态，页面各自展示错误并提供重试）。
  Future<void> bootstrap() async {
    final profile = await Future.wait([
      _store.getString(_kProfileUser),
      _store.getString(_kProfileName),
    ]);
    _username = profile[0] ?? '';
    _cachedName = profile[1];
    _hasLocalData = (_cachedName ?? '').isNotEmpty || _username.isNotEmpty;
    _bootMessage = _hasLocalData ? '读取本地数据' : '正在自检接口';
    _bump(profileTick);

    // 先把上次的课表与卡余额读出来，界面立刻有内容，不必等网络。
    if (_hasLocalData) {
      try {
        final cached = await localCache.readTimetable();
        if (cached != null) {
          _timetable = cached;
          _timetableAt = await localCache.readTimetableAt();
        }
        // 一卡通 SDK 自己落盘的那份带 openid，优先读它：getStoredCardInfo
        // 会顺手把 openid 回填进网关，付款码就不用重新走授权链。
        CampusCardInfo? card;
        try {
          card = await _api.campusCard.getStoredCardInfo();
        } catch (_) {}
        card ??= await localCache.readCard();
        if (card != null) {
          _cardInfo = card;
          _cardAt = await localCache.readCardAt();
        }
        // 电表：缓存里只有余额文本和片区名，房间对象要靠后台重新读，
        // 所以这里只填数字，等 loadElectricityBalances 跑完再补全。
        for (var slot = 0; slot < _electricityBalances.length; slot++) {
          final cached = await localCache.readElectricity(slot);
          if (cached == null) continue;
          _electricityBalances[slot] = ElectricityBalance(balance: cached.balance);
        }
      } catch (_) {
        // 缓存坏了就当没有。
      }
    }

    await todoBoard.load();
    if (_hasLocalData) {
      _stage = AuthStage.signedIn;
      _bootMessage = '';
      notifyListeners();
      unawaited(_silentAuth());
      return;
    }
    notifyListeners();
    try {
      final result = await _api.sessionManager.ensureAuthenticated();
      _adoptIdentity(result);
      await _rememberIdentity();
      _stage = AuthStage.signedIn;
      prefetchPaymentCode();
    } on CampusException catch (e) {
      Telemetry.trackApiError('bootstrap', e, page: 'login');
      _stage = AuthStage.signedOut;
    } catch (e) {
      Telemetry.trackApiError('bootstrap', e, page: 'login');
      _stage = AuthStage.signedOut;
    }
    notifyListeners();
  }

  /// 后台静默登录：成功只更新身份与姓名，失败不改登录态。
  Future<void> _silentAuth() async {
    try {
      final result = await _api.sessionManager.ensureAuthenticated();
      _adoptIdentity(result);
      await _rememberIdentity();
      notifyListeners();
      prefetchPaymentCode();
    } catch (e) {
      Telemetry.trackApiError('silent_auth', e);
      // 静默登录失败（例如流量下校园网不可达）不影响首页使用缓存。
    }
  }

  Future<void> _rememberIdentity() async {
    try {
      final identity = _api.sessionManager.identity;
      final name = identity?.realName ?? _cachedName;
      if (_username.isNotEmpty) await _store.setString(_kProfileUser, _username);
      if (name != null && name.isNotEmpty) {
        await _store.setString(_kProfileName, name);
      }
    } catch (_) {}
  }

  Future<void> login(String rawUsername, String password) async {
    final user = rawUsername.trim();
    if (user.isEmpty || password.isEmpty) {
      _error = '学号和密码都要填';
      _stage = AuthStage.signedOut;
      notifyListeners();
      return;
    }

    _error = null;
    _progress = '正在连接学校 SSO…';
    _stage = AuthStage.signingIn;
    notifyListeners();

    try {
      final result = await _api.sessionManager.loginWithCredentials(
        user,
        password,
        onProgress: (message) {
          _progress = message;
          notifyListeners();
        },
      );
      _adoptIdentity(result);
      _username = _api.sessionManager.identity?.username ?? user;
      _cachedName = _api.sessionManager.identity?.realName;
      _bump(profileTick);
      await _store.setString(_kProfileUser, _username);
      final name = _cachedName;
      if (name != null && name.isNotEmpty) {
        await _store.setString(_kProfileName, name);
      }
      await _api.sessionManager.persistCookies();
      _stage = AuthStage.signedIn;
      _progress = '';
      prefetchPaymentCode();
      Telemetry.track(
        'action',
        page: 'login',
        ok: true,
        props: {'name': 'login_ok'},
      );
      unawaited(Telemetry.flush());
    } catch (error) {
      _error = humanize(error);
      _progress = '';
      _stage = AuthStage.signedOut;
      Telemetry.track(
        'action',
        page: 'login',
        ok: false,
        props: {'name': 'login_fail'},
      );
    }
    notifyListeners();
  }

  Future<void> logout() async {
    try {
      await _api.logout(clearCredentials: true);
    } catch (_) {
      // 上游不可达也要允许本地退出。
    }
    await _store.remove(_kProfileUser);
    await _store.remove(_kProfileName);
    await _store.remove(_kClearedDots);
    await localCache.clear();
    await dataCache.clear();
    _clearedDots = null;
    _noticeItems = const [];
    _cachedName = null;
    _username = '';
    _error = null;
    _progress = '';
    _timetable = null;
    _timetableAt = null;
    _cardInfo = null;
    _cardAt = null;
    _electricityAt = null;
    for (var i = 0; i < _electricityRooms.length; i++) {
      _electricityRooms[i] = null;
      _electricityBalances[i] = null;
    }
    _timetableLoading = false;
    _timetableError = null;
    _cardLoading = false;
    _cardError = null;
    _electricityLoading = false;
    _electricityError = null;
    _stage = AuthStage.signedOut;
    _bump(timetableTick);
    _bump(cardTick);
    _bump(electricityTick);
    _bump(profileTick);
    _bump(todoTick);
    notifyListeners();
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  // ── 通知未读与红点 ─────────────────────────────────────────
  // 红点（hasRedDot）和已读（isRead）在超星那边是两个独立状态：
  // 点进详情才算真已读，而"清红点"只是把红点消掉、并不标记已读。
  // 本地记一份已清红的 id，避免下次拉列表又冒出来。

  static const _kClearedDots = 'nongda.notice.clearedDots';

  Set<String>? _clearedDots;
  List<MessageModel> _noticeItems = const [];
  List<MessageModel> get noticeItems => _noticeItems;

  Future<Set<String>> _loadClearedDots() async {
    final cached = _clearedDots;
    if (cached != null) return cached;
    final raw = await _store.getString(_kClearedDots);
    final set = <String>{};
    if (raw != null && raw.isNotEmpty) {
      set.addAll(raw.split('\n').where((e) => e.isNotEmpty));
    }
    _clearedDots = set;
    return set;
  }

  bool _dotVisible(MessageModel m, Set<String> cleared) =>
      m.hasRedDot && !cleared.contains(m.idCode);

  /// 真正没读过的条数（红点还在、且没被本地消掉的）。
  int get unreadNoticeCount {
    final cleared = _clearedDots ?? const <String>{};
    return _noticeItems.where((m) => _dotVisible(m, cleared)).length;
  }

  Future<void> setNoticeItems(List<MessageModel> items) async {
    _noticeItems = items;
    await _loadClearedDots();
    notifyListeners();
  }

  /// 服务页用：没拉过通知就先拉一页，好让红点数字出来。
  /// 失败不报错，红点留着 0 即可。
  Future<void> ensureNoticesLoaded() async {
    if (_noticeItems.isNotEmpty) return;
    try {
      final result = await _api.notices.fetchMessageList();
      await setNoticeItems(result.messages);
    } catch (_) {}
  }

  /// 点开一条通知：上报学校算已读，同时从本地清红集合里摘掉。
  Future<void> markNoticeRead(MessageModel item) async {
    final cleared = await _loadClearedDots();
    if (cleared.remove(item.idCode)) {
      await _store.setString(_kClearedDots, cleared.join('\n'));
    }
    try {
      await _api.notices.setNoticeRead(item.idCode);
    } catch (_) {
      // 上报失败不阻断阅读；本地按已读处理即可。
    }
    final idx = _noticeItems.indexWhere((m) => m.idCode == item.idCode);
    if (idx >= 0) {
      _noticeItems = List<MessageModel>.from(_noticeItems)
        ..[idx] = MessageModel(
          idCode: item.idCode,
          title: item.title,
          content: item.content,
          createrName: item.createrName,
          sendTime: item.sendTime,
          isRead: true,
          hasRedDot: false,
          countAll: item.countAll,
          countRead: item.countRead,
          uuid: item.uuid,
        );
    }
    notifyListeners();
  }

  /// 只清红点，不标记已读。
  Future<void> clearAllDots() async {
    final cleared = await _loadClearedDots();
    for (final m in _noticeItems) {
      if (m.hasRedDot) cleared.add(m.idCode);
    }
    await _store.setString(_kClearedDots, cleared.join('\n'));
    notifyListeners();
  }

  void _adoptIdentity(AuthLoginResult result) {
    final identity = result.identity;
    if (identity == null) return;
    _username = identity.username;
    if (identity.realName.isNotEmpty) _cachedName = identity.realName;
    _bump(profileTick);
  }

  /// 待办提醒走原生 AlarmManager，具体桥接在 [TodoReminderService]。
  Future<Map<String, bool>> todoReminderStatus() => todoReminders.status();

  /// 主动申请通知权限（Android 13+ POST_NOTIFICATIONS），返回是否已授权。
  Future<bool> requestTodoNotificationPermission() =>
      todoReminders.requestNotificationPermission();

  /// 让原生按落盘的 atMillis 重排全部待办提醒，返回重排条数。
  Future<int> rescheduleTodoReminders() => todoReminders.rescheduleAll();

  /// 订阅原生推来的「打开某个 tab」（通知点击深链），并取走冷启动时挂起的目标。
  Future<void> initDeepLinks() => todoReminders.initDeepLinks();

  /// 打开系统「精确闹钟」授权页（Android 12+）；返回是否已拉起或本来就不需要。
  Future<bool> requestTodoExactAlarmPermission() =>
      todoReminders.requestExactAlarmPermission();

  /// 重新查询待办提醒原生状态并更新 [todoReminderStatusNotifier]。
  Future<Map<String, bool>> refreshTodoReminderStatus() =>
      todoReminders.refreshStatus();

  Future<void> scheduleTodoReminder(TodoItem item) =>
      todoReminders.schedule(item);

  Future<void> cancelTodoReminder(String todoId) => todoReminders.cancel(todoId);

  static void _log(CampusLogLevel level, String message) {
    if (kDebugMode) debugPrint('[campus/${level.name}] $message');
  }

  @override
  void dispose() {
    timetableTick.dispose();
    cardTick.dispose();
    electricityTick.dispose();
    profileTick.dispose();
    todoTick.dispose();
    stageNotifier.dispose();
    bootMessageNotifier.dispose();
    openTabNotifier.dispose();
    todoReminders.dispose();
    super.dispose();
  }
}
