part of 'campus_bus_page.dart';

class _CampusBusPageState extends State<CampusBusPage>
    with WidgetsBindingObserver {
  static const Duration _staleAfter = Duration(seconds: 90);
  static const Color _warnColor = Color(0xFFB25E09);

  late final CampusBusGateway _gateway;
  late final BusLocationService _locationService;
  final TransformationController _mapController = TransformationController();

  BusSnapshot? _snapshot;
  DateTime? _lastSuccessAt;
  String? _error;
  bool _manualRefreshing = false;
  bool _initialLoading = true;
  Timer? _timer;
  Future<void>? _inFlight;

  /// 本次会话拿到的真实定位；为 null 时回退到 [widget.userLat]/[widget.userLng] 或校园中心。
  GeoPoint? _deviceLocation;
  bool _locating = false;

  /// 百度地图 WebView 的状态句柄：用于「重置地图视图」时复位到学校中心。
  final GlobalKey<BaiduMapViewState> _mapKey = GlobalKey<BaiduMapViewState>();
  bool _mapFallbackNotified = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _gateway = widget.gateway ?? CampusBusGateway();
    _locationService =
        widget.locationService ?? const PlatformBusLocationService();
    _startTimer();
    unawaited(_refresh());
    // 定位与公交刷新互不等待：定位失败/被拒不能阻塞 5 秒一次的实时数据刷新。
    if (widget.userLat == null || widget.userLng == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_locate());
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _startTimer();
        unawaited(_refresh());
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _timer?.cancel();
        _timer = null;
    }
  }

  void _startTimer() {
    if (_timer != null) return;
    if (widget.pollInterval <= Duration.zero) return;
    _timer = Timer.periodic(widget.pollInterval, (_) => unawaited(_refresh()));
  }

  Future<void> _refresh({bool manual = false}) {
    final existing = _inFlight;
    if (existing != null) return existing;
    final future = _doRefresh(manual: manual);
    _inFlight = future;
    return future;
  }

  Future<void> _doRefresh({required bool manual}) async {
    if (manual && mounted) {
      setState(() => _manualRefreshing = true);
    }
    try {
      final snapshot = await _gateway.fetch();
      if (!mounted) return;
      setState(() {
        _snapshot = snapshot;
        _lastSuccessAt = DateTime.now();
        _error = null;
      });
    } on BusApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '获取实时数据失败');
    } finally {
      _inFlight = null;
      if (mounted) {
        setState(() {
          _manualRefreshing = false;
          _initialLoading = false;
        });
      }
    }
  }

  GeoPoint? get _userLocation {
    final located = _deviceLocation;
    if (located != null) return located;
    final lat = widget.userLat;
    final lng = widget.userLng;
    if (lat != null && lng != null) return GeoPoint(lat, lng);
    return null;
  }

  bool get _hasUserLocation => _userLocation != null;

  GeoPoint get _refPoint =>
      _userLocation ??
      const GeoPoint(CampusBusData.defaultLat, CampusBusData.defaultLng);

  /// 申请权限并取一次真实定位。失败时回退校园中心并提示，不影响公交刷新。
  Future<void> _locate() async {
    if (_locating || !mounted) return;
    setState(() => _locating = true);
    try {
      final position = await _locationService.currentLocation();
      if (!mounted) return;
      setState(() {
        _deviceLocation = GeoPoint(position.latitude, position.longitude);
        _locating = false;
      });
    } on LocationException catch (e) {
      if (!mounted) return;
      setState(() {
        _deviceLocation = null;
        _locating = false;
      });
      _showLocationMessage(e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _deviceLocation = null;
        _locating = false;
      });
      _showLocationMessage('定位失败，已使用校园中心作为参考点');
    }
  }

  void _showLocationMessage(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: '重试',
            onPressed: () => unawaited(_locate()),
          ),
        ),
      );
  }

  _LiveData _deriveLive() {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return (
        arrivals: const <BusArrival>[],
        mapBuses: const <BusGps>[],
        dataStale: false,
      );
    }
    final lastSuccess = _lastSuccessAt ?? snapshot.fetchedAt;
    final dataStale = DateTime.now().difference(lastSuccess) > _staleAfter;

    final pickable = <BusGps>[];
    final arrivals = <BusArrival>[];
    for (final bus in snapshot.buses) {
      if (!bus.hasPosition) continue;
      // 与上游 H5 一致：服务端标记过期、age > 90 秒或 status=0 的车辆不参与排队。
      if (bus.stale || bus.age > 90 || bus.status == 0) continue;
      pickable.add(bus);
      final nearest = closestStationTo(bus.lat!, bus.lng!);
      arrivals.add(
        BusArrival(
          bus: bus,
          station: nearest.station,
          distance: nearest.distance,
        ),
      );
    }
    arrivals.sort((a, b) => a.distance.compareTo(b.distance));
    final top = arrivals.length > 2 ? arrivals.sublist(0, 2) : arrivals;
    return (
      arrivals: top,
      // 数据已过期时地图不再画车辆，避免把旧位置当成实时位置。
      mapBuses: dataStale ? const <BusGps>[] : pickable,
      dataStale: dataStale,
    );
  }

  void _resetMap() {
    _mapController.value = Matrix4.identity();
    unawaited(_mapKey.currentState?.resetView() ?? Future<void>.value());
  }

  /// 百度地图 WebView 降级为自绘示意图时提示一次（原因已由组件 debugPrint）。
  void _onMapFallback(String reason) {
    if (_mapFallbackNotified || !mounted) return;
    _mapFallbackNotified = true;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('地图底图加载失败，已切换为示意地图'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  String _formatTime(DateTime? time) {
    if (time == null) return '--:--:--';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ref = _refPoint;
    final nearest = closestStationTo(ref.lat, ref.lng);
    final live = _deriveLive();
    final snapshot = _snapshot;
    final mapHeightRatio = MediaQuery.sizeOf(context).height < 620
        ? 0.44
        : 0.56;
    final pollSeconds = widget.pollInterval.inSeconds;

    final String statusText;
    final Color statusColor;
    if (_error != null && snapshot != null) {
      statusText = '更新失败 · 保留上次数据';
      statusColor = _warnColor;
    } else if (_error != null) {
      statusText = '实时数据暂不可用';
      statusColor = _warnColor;
    } else if (snapshot == null) {
      statusText = '正在连接公交服务…';
      statusColor = scheme.primary;
    } else if (live.dataStale) {
      statusText = '数据已过期';
      statusColor = _warnColor;
    } else {
      statusText = pollSeconds > 0 ? '实时 · 每 $pollSeconds 秒刷新' : '实时数据';
      statusColor = kBusMovingColor;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('校园地图'),
        actions: <Widget>[
          IconButton(
            tooltip: _hasUserLocation ? '重新定位' : '定位到我的位置',
            onPressed: _locating ? null : () => unawaited(_locate()),
            icon: _locating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    _hasUserLocation
                        ? Icons.my_location
                        : Icons.location_searching,
                  ),
          ),
          if (_manualRefreshing)
            const Padding(
              padding: EdgeInsets.only(right: 18),
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            IconButton(
              tooltip: '刷新公交数据',
              onPressed: () => _refresh(manual: true),
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final mapHeight = constraints.maxHeight * mapHeightRatio;
          return Column(
            children: <Widget>[
              SizedBox(
                height: mapHeight,
                child: _CampusMapArea(
                  buses: live.mapBuses,
                  nearestStation: nearest.station,
                  refPoint: ref,
                  hasUserLocation: _hasUserLocation,
                  userLocation: _userLocation,
                  controller: _mapController,
                  mapKey: _mapKey,
                  onMapFallback: _onMapFallback,
                  statusText: statusText,
                  statusColor: statusColor,
                  onReset: _resetMap,
                ),
              ),
              Expanded(
                child: _buildSheet(
                  context,
                  nearest: nearest,
                  arrivals: live.arrivals,
                  snapshot: snapshot,
                  dataStale: live.dataStale,
                  pollSeconds: pollSeconds,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSheet(
    BuildContext context, {
    required NearestStation nearest,
    required List<BusArrival> arrivals,
    required BusSnapshot? snapshot,
    required bool dataStale,
    required int pollSeconds,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onSurface = scheme.onSurface;
    final soft = onSurface.withOpacity(0.62);
    final faint = onSurface.withOpacity(0.42);
    final primary = scheme.primary;
    final schoolTime =
        snapshot?.schoolServiceText ?? CampusBusData.schoolServiceFallback;
    final refLabel = _hasUserLocation ? '您' : '校园中心';

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: RefreshIndicator(
          color: primary,
          backgroundColor: scheme.surfaceContainerLowest,
          onRefresh: () => _refresh(manual: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            children: <Widget>[
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 8, bottom: 2),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Dim.gutter,
                  10,
                  Dim.gutter,
                  26,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text('最近站点', style: labelCaps(color: faint)),
                              const SizedBox(height: 2),
                              Text(
                                nearest.station.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: displaySerif(
                                  size: 24,
                                  color: onSurface,
                                  weight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: primary.withOpacity(isDark ? 0.22 : 0.08),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '距$refLabel ${nearest.distanceMetersRounded} 米',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _buildArrivalRow(
                      context,
                      arrivals: arrivals,
                      snapshot: snapshot,
                      dataStale: dataStale,
                      pollSeconds: pollSeconds,
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 22,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        _ServiceTimeItem(
                          label: '校内',
                          value: schoolTime,
                          textColor: soft,
                          labelColor: faint,
                        ),
                        _ServiceTimeItem(
                          label: '地铁',
                          value: CampusBusData.subwayService,
                          textColor: soft,
                          labelColor: faint,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_error != null)
                      _buildErrorBanner(context, snapshot)
                    else
                      Row(
                        children: <Widget>[
                          Icon(Icons.schedule, size: 13, color: faint),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _lastSuccessAt == null
                                  ? '尚未获取到实时数据'
                                  : (pollSeconds > 0
                                        ? '更新于 ${_formatTime(_lastSuccessAt)} · 每 $pollSeconds 秒自动刷新'
                                        : '更新于 ${_formatTime(_lastSuccessAt)}'),
                              style: TextStyle(fontSize: 11.5, color: soft),
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 8),
                    _buildLegend(context, refLabel),
                    const SizedBox(height: 6),
                    Text(
                      '线路走线为示意，站点按校园坐标标注，仅供参考',
                      style: TextStyle(fontSize: 10.5, color: faint),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildArrivalRow(
    BuildContext context, {
    required List<BusArrival> arrivals,
    required BusSnapshot? snapshot,
    required bool dataStale,
    required int pollSeconds,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final onSurface = scheme.onSurface;
    final faint = onSurface.withOpacity(0.42);
    final primary = scheme.primary;

    if (arrivals.isEmpty) {
      final String title;
      final String subtitle;
      if (snapshot == null) {
        if (_initialLoading && _error == null) {
          title = '正在获取车辆位置…';
          subtitle = '首次连接公交服务';
        } else {
          title = '实时车辆暂不可用';
          subtitle = _error ?? '请稍后重试';
        }
      } else if (dataStale) {
        title = '实时数据已过期';
        subtitle = '最后成功 ${_formatTime(_lastSuccessAt)}，正在自动重试';
      } else {
        title = '当前暂无在线车辆';
        subtitle = '每 $pollSeconds 秒自动刷新 · 下拉可立即刷新';
      }

      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 13, 10, 13),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              snapshot == null ? Icons.directions_bus_outlined : Icons.schedule,
              size: 20,
              color: faint,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: onSurface.withOpacity(0.82),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.35,
                      color: faint,
                    ),
                  ),
                ],
              ),
            ),
            if (snapshot == null && _error != null)
              TextButton(
                onPressed: _manualRefreshing
                    ? null
                    : () => _refresh(manual: true),
                style: TextButton.styleFrom(foregroundColor: primary),
                child: const Text('重试'),
              ),
          ],
        ),
      );
    }

    final cards = <Widget>[];
    for (var i = 0; i < arrivals.length; i++) {
      if (i > 0) cards.add(const SizedBox(width: 10));
      cards.add(
        Expanded(
          child: _ArrivalCard(arrival: arrivals[i], expired: dataStale),
        ),
      );
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: cards);
  }

  Widget _buildErrorBanner(BuildContext context, BusSnapshot? snapshot) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final hasData = snapshot != null;
    final text = hasData
        ? '更新失败，继续显示 ${_formatTime(_lastSuccessAt)} 的数据：$_error'
        : '公交实时数据获取失败：$_error';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: _warnColor.withOpacity(0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _warnColor.withOpacity(0.32)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.cloud_off_outlined, size: 16, color: _warnColor),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: onSurface.withOpacity(0.8),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLegend(BuildContext context, String refLabel) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final textColor = onSurface.withOpacity(0.45);
    final primary = Theme.of(context).colorScheme.primary;

    Widget item(Widget marker, String label) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          marker,
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: 10.5, color: textColor)),
        ],
      );
    }

    Widget dot(Color color) {
      return Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
    }

    Widget solidLine(Color color) {
      return Container(
        width: 14,
        height: 3,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      );
    }

    Widget dashedLine(Color color) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: List<Widget>.generate(3, (i) {
          return Container(
            width: 3,
            height: 3,
            margin: EdgeInsets.only(left: i == 0 ? 0 : 2),
            decoration: BoxDecoration(color: color),
          );
        }),
      );
    }

    return Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        item(solidLine(primary.withOpacity(0.88)), '校巴线路'),
        item(dashedLine(kMetroTraceColor), '地铁方向'),
        item(dot(kBusMovingColor), '发车'),
        item(dot(kBusParkedColor), '停车'),
        item(dot(kCampusReferenceColor), refLabel == '您' ? '您的位置' : '参考点'),
      ],
    );
  }
}
