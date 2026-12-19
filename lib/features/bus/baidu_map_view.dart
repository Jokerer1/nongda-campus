import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'bus_models.dart';

/// 百度地图开放平台「农大校园地图」浏览器端应用 AK（Referer 白名单为 `*`）。
const String kBaiduMapBrowserAk = 'Z4FiQcMKoSfZUhkwym9FKRaXcBSRKc8b';

/// loadHtmlString 的 baseUrl：给页面一个 https 来源，地图 JS 请求据此带 Referer。
const String kBaiduMapBaseUrl = 'https://fufubot.xyz/';

/// JS 通道名：页面回 `ready` 或 `error:<原因>`。
const String kBaiduMapBridgeName = 'BaiduMapBridge';

/// 地图就绪超时：超时（WebView 起不来 / 脚本拿不到）后回退自绘示意图。
const Duration kBaiduMapLoadTimeout = Duration(seconds: 15);

/// 构建百度地图 JS API GL 页面。
///
/// 站点与线路按 [CampusBusData] 写进 HTML 一次建好；车辆与用户位置由 Flutter
/// 通过 `window.updateBuses(...)` / `window.updateUser(...)` 推送，JS 自己不联网取数。
String buildBaiduMapHtml({int initialZoom = 17}) {
  final stationsJson = _scriptJson(<Map<String, Object>>[
    for (final station in CampusBusData.stations)
      <String, Object>{
        'name': station.name,
        'lat': station.lat,
        'lng': station.lng,
        'side': station.labelSide.name,
      },
  ]);
  final mainRouteJson = _scriptJson(<List<double>>[
    for (final point in CampusBusData.mainRoute)
      <double>[point.lat, point.lng],
  ]);
  final topTraceJson = _scriptJson(<List<double>>[
    for (final point in CampusBusData.topTrace)
      <double>[point.lat, point.lng],
  ]);
  return _kBaiduMapHtmlTemplate
      .replaceFirst('__AK__', kBaiduMapBrowserAk)
      .replaceFirst('__STATIONS__', stationsJson)
      .replaceFirst('__MAIN_ROUTE__', mainRouteJson)
      .replaceFirst('__TOP_TRACE__', topTraceJson)
      .replaceFirst('__INIT_LNG__', CampusBusData.defaultLng.toString())
      .replaceFirst('__INIT_LAT__', CampusBusData.defaultLat.toString())
      .replaceFirst('__INIT_ZOOM__', initialZoom.toString());
}

/// JSON 嵌进 `<script>` 前把 `<` 转义，避免提前闭合标签。
String _scriptJson(Object value) => jsonEncode(value).replaceAll('<', r'\u003c');

/// 真实百度地图底图（WebView + JS API GL）。
///
/// - 地图就绪后页面通过 [BaiduMapBridge] 通道回 `ready`；任一步失败（WebView
///   不可用、主文档 onWebResourceError、脚本加载失败、超时）都会调用
///   [onFallback] 并改渲染 [fallback]（原自绘示意图）。
/// - 车辆 / 用户位置变化时由 Flutter 推给 JS；[resetView] 复位到学校中心。
class BaiduMapView extends StatefulWidget {
  const BaiduMapView({
    super.key,
    required this.buses,
    required this.userLocation,
    required this.fallback,
    this.onFallback,
    this.initialZoom = 17,
  });

  /// 当前要显示的车辆（已过滤掉无位置 / 过期的）。
  final List<BusGps> buses;

  /// 设备定位；为空则隐藏用户位置标记。
  final GeoPoint? userLocation;

  /// 降级时显示的原自绘地图。
  final Widget fallback;

  /// 首次降级时回调一次原因（页面据此提示 / 记日志）。
  final ValueChanged<String>? onFallback;

  final int initialZoom;

  @override
  State<BaiduMapView> createState() => BaiduMapViewState();
}

class BaiduMapViewState extends State<BaiduMapView> {
  WebViewController? _controller;
  Timer? _timeout;
  bool _failed = false;
  bool _ready = false;

  /// 地图是否已就绪（测试与页面可选读）。
  bool get isReady => _ready;

  /// 是否已回退自绘地图。
  bool get isFallback => _failed;

  @override
  void initState() {
    super.initState();
    unawaited(_boot());
  }

  @override
  void didUpdateWidget(covariant BaiduMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_failed || !_ready) return;
    if (!_sameBuses(oldWidget.buses, widget.buses)) {
      _pushBuses();
    }
    final oldUser = oldWidget.userLocation;
    final newUser = widget.userLocation;
    if (oldUser?.lat != newUser?.lat || oldUser?.lng != newUser?.lng) {
      _pushUser(pan: newUser != null);
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _timeout = null;
    super.dispose();
  }

  Future<void> _boot() async {
    final WebViewController controller;
    try {
      controller = WebViewController();
    } catch (error) {
      _fail('当前设备无法创建 WebView：$error');
      return;
    }
    _controller = controller;
    _timeout = Timer(kBaiduMapLoadTimeout, () => _fail('地图加载超时'));
    try {
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(const Color(0xFFF2F0EA));
      await controller.addJavaScriptChannel(
        kBaiduMapBridgeName,
        onMessageReceived: _onJsMessage,
      );
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) => _onPageFinished(),
          onWebResourceError: _onWebResourceError,
          onNavigationRequest: _onNavigationRequest,
        ),
      );
      if (!mounted || _failed) return;
      await controller.loadHtmlString(
        buildBaiduMapHtml(initialZoom: widget.initialZoom),
        baseUrl: kBaiduMapBaseUrl,
      );
    } catch (error) {
      _fail('地图页面加载失败：$error');
    }
  }

  void _onJsMessage(JavaScriptMessage message) {
    final text = message.message;
    if (text == 'ready') {
      if (!mounted || _failed) return;
      _timeout?.cancel();
      _timeout = null;
      if (!_ready) {
        setState(() => _ready = true);
      }
      _pushBuses();
      _pushUser(pan: false);
      return;
    }
    if (text.startsWith('error:')) {
      _fail(text.substring('error:'.length));
    }
  }

  void _onPageFinished() {
    if (!mounted || _failed) return;
    // 即使地图尚未 ready 也先推一次：JS 会先缓存数据，初始化完成后再渲染。
    _pushBuses();
    _pushUser(pan: false);
  }

  void _onWebResourceError(WebResourceError error) {
    final isMainFrame = error.isForMainFrame ?? false;
    if (isMainFrame) {
      if (!_failed) {
        _fail('WebView 加载失败（${error.errorCode}）：${error.description}');
      }
      return;
    }
    if (kDebugMode) {
      debugPrint(
        '[BaiduMap] 子资源加载失败（忽略）：${error.errorCode} ${error.description}',
      );
    }
  }

  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    final url = request.url;
    final allowed = url == 'about:blank' ||
        url.startsWith(kBaiduMapBaseUrl) ||
        url.startsWith('data:') ||
        url.startsWith('blob:') ||
        url.startsWith('https://api.map.baidu.com/') ||
        url.startsWith('https://map.baidu.com/');
    if (allowed) return NavigationDecision.navigate;
    if (kDebugMode) debugPrint('[BaiduMap] 拦截外部跳转：$url');
    return NavigationDecision.prevent;
  }

  void _fail(String reason) {
    if (!mounted || _failed) return;
    _timeout?.cancel();
    _timeout = null;
    setState(() {
      _failed = true;
      _ready = false;
    });
    if (kDebugMode) debugPrint('[BaiduMap] 回退到自绘地图：$reason');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onFallback?.call(reason);
    });
  }

  /// 复位地图视角（回到学校中心与初始缩放），供页面「重置地图视图」按钮调用。
  Future<void> resetView() async {
    if (_failed || _controller == null) return;
    await _runJs('window.resetView();');
  }

  void _pushBuses() {
    final payload = _scriptJson(<Map<String, Object?>>[
      for (final bus in widget.buses)
        if (bus.hasPosition)
          <String, Object?>{
            'id': bus.busId,
            'lat': bus.lat,
            'lng': bus.lng,
            'direct': bus.direct,
            'moving': bus.isMoving,
            'statusText': bus.statusLabel,
          },
    ]);
    unawaited(_runJs('window.updateBuses($payload);'));
  }

  void _pushUser({required bool pan}) {
    final location = widget.userLocation;
    final locationJson = location == null
        ? 'null'
        : _scriptJson(<String, double>{'lat': location.lat, 'lng': location.lng});
    unawaited(_runJs('window.updateUser($locationJson, $pan);'));
  }

  Future<void> _runJs(String script) async {
    final controller = _controller;
    if (controller == null || _failed) return;
    try {
      await controller.runJavaScript(script);
    } catch (error) {
      if (kDebugMode) debugPrint('[BaiduMap] JS 推送失败：$error');
    }
  }

  static bool _sameBuses(List<BusGps> a, List<BusGps> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.busId != y.busId ||
          x.lat != y.lat ||
          x.lng != y.lng ||
          x.direct != y.direct ||
          x.isMoving != y.isMoving ||
          x.statusLabel != y.statusLabel) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_failed || controller == null) {
      return widget.fallback;
    }
    return WebViewWidget(controller: controller);
  }
}

const String _kBaiduMapHtmlTemplate = r'''<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0, minimum-scale=1.0, maximum-scale=1.0, user-scalable=no">
<style>
  html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; background: #f2f0ea; }
  #map { width: 100%; height: 100%; }
  .bus-card { font: 12px/1.65 -apple-system, "PingFang SC", "Microsoft YaHei", sans-serif; color: #1f2328; min-width: 112px; padding: 2px 0; }
  .bus-card b { font-size: 13px; }
  .bus-card .k { color: #6b6f76; }
</style>
<script>
(function () {
  'use strict';

  var STATIONS = __STATIONS__;
  var MAIN_ROUTE = __MAIN_ROUTE__;
  var TOP_TRACE = __TOP_TRACE__;
  var INIT_LNG = __INIT_LNG__;
  var INIT_LAT = __INIT_LAT__;
  var INIT_ZOOM = __INIT_ZOOM__;

  var COLORS = {
    main: '#9E2A2B',
    metro: '#2F7D6B',
    station: '#8F2D2D',
    moving: '#2E8B57',
    parked: '#B7791F',
    user: '#2F6FED'
  };
  var FONT = '-apple-system, "PingFang SC", "Microsoft YaHei", sans-serif';

  var map = null;
  var infoWindow = null;
  var mapReady = false;
  var busOverlays = {};
  var userMarker = null;
  var userLabel = null;
  var pinnedBus = null;
  var readyTimer = null;

  // Flutter 推来的数据先缓存在这里；地图就绪后统一渲染。
  window.__mapData = { buses: [], user: null };

  function post(msg) {
    try {
      if (window.BaiduMapBridge && window.BaiduMapBridge.postMessage) {
        window.BaiduMapBridge.postMessage(String(msg));
      }
    } catch (err) { /* 通道不可用时忽略 */ }
  }

  function fail(msg) {
    if (readyTimer) { clearTimeout(readyTimer); readyTimer = null; }
    post('error:' + msg);
  }

  window.__baiduMapScriptError = function () {
    fail('百度地图脚本加载失败');
  };

  function esc(s) {
    return String(s == null ? '' : s)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }

  function dataIcon(svg, w, h) {
    return new BMapGL.Icon(
      'data:image/svg+xml;charset=UTF-8,' + encodeURIComponent(svg),
      new BMapGL.Size(w, h),
      { anchor: new BMapGL.Size(w / 2, h / 2) }
    );
  }

  function busSvg(fill) {
    return "<svg xmlns='http://www.w3.org/2000/svg' width='32' height='32' viewBox='0 0 32 32'>" +
      "<circle cx='16' cy='17' r='13' fill='rgba(0,0,0,0.18)'/>" +
      "<circle cx='16' cy='15' r='13' fill='" + fill + "' stroke='#ffffff' stroke-width='2.2'/>" +
      "<rect x='9.5' y='7.5' width='13' height='12.5' rx='2.6' fill='#ffffff'/>" +
      "<rect x='11.4' y='9.6' width='9.2' height='4.6' rx='1' fill='" + fill + "'/>" +
      "<circle cx='12.4' cy='21.4' r='1.7' fill='#ffffff'/>" +
      "<circle cx='19.6' cy='21.4' r='1.7' fill='#ffffff'/>" +
      "</svg>";
  }

  function stationSvg() {
    return "<svg xmlns='http://www.w3.org/2000/svg' width='18' height='18' viewBox='0 0 18 18'>" +
      "<circle cx='9' cy='9' r='7' fill='#ffffff' stroke='" + COLORS.station + "' stroke-width='2.6'/>" +
      "</svg>";
  }

  function userSvg() {
    return "<svg xmlns='http://www.w3.org/2000/svg' width='28' height='28' viewBox='0 0 28 28'>" +
      "<circle cx='14' cy='14' r='13' fill='rgba(47,111,237,0.18)'/>" +
      "<circle cx='14' cy='14' r='7.5' fill='#ffffff'/>" +
      "<circle cx='14' cy='14' r='5.5' fill='" + COLORS.user + "'/>" +
      "</svg>";
  }

  function labelStyle(color, bold) {
    return {
      color: color,
      fontSize: '11px',
      fontFamily: FONT,
      fontWeight: bold ? '600' : '500',
      backgroundColor: 'rgba(255,255,255,0.88)',
      border: '0',
      padding: '2px 5px',
      borderRadius: '4px',
      whiteSpace: 'nowrap'
    };
  }

  // 站点文字按 labelSide 摆在圆点旁边。
  function stationLabelOffset(side) {
    switch (side) {
      case 'above': return new BMapGL.Size(0, -28);
      case 'below': return new BMapGL.Size(0, 12);
      case 'left': return new BMapGL.Size(-70, -9);
      default: return new BMapGL.Size(12, -9);
    }
  }

  function toPoints(list) {
    var pts = [];
    for (var i = 0; i < list.length; i++) {
      // BMapGL.Point 参数顺序是 (lng, lat)，数据里按 [lat, lng] 传
      pts.push(new BMapGL.Point(list[i][1], list[i][0]));
    }
    return pts;
  }

  function drawRoutes() {
    var mainPts = toPoints(MAIN_ROUTE);
    if (mainPts.length >= 2) {
      map.addOverlay(new BMapGL.Polyline(mainPts, {
        strokeColor: '#ffffff', strokeWeight: 8, strokeOpacity: 0.7
      }));
      map.addOverlay(new BMapGL.Polyline(mainPts, {
        strokeColor: COLORS.main, strokeWeight: 4.5, strokeOpacity: 0.92
      }));
    }
    var tracePts = toPoints(TOP_TRACE);
    if (tracePts.length >= 2) {
      var trace = new BMapGL.Polyline(tracePts, {
        strokeColor: COLORS.metro, strokeWeight: 3.5, strokeOpacity: 0.9,
        strokeStyle: 'dashed'
      });
      try { trace.setStrokeStyle('dashed'); } catch (err) {}
      map.addOverlay(trace);
    }
  }

  function drawStations() {
    var markerIcon = dataIcon(stationSvg(), 18, 18);
    for (var i = 0; i < STATIONS.length; i++) {
      var st = STATIONS[i];
      var pt = new BMapGL.Point(st.lng, st.lat);
      var marker = new BMapGL.Marker(pt, { icon: markerIcon, title: st.name });
      map.addOverlay(marker);
      var label = new BMapGL.Label(st.name, {
        position: pt,
        offset: stationLabelOffset(st.side)
      });
      label.setStyle(labelStyle('#1f2328', false));
      map.addOverlay(label);
    }
  }

  function compassText(deg) {
    if (typeof deg !== 'number' || !isFinite(deg)) return '';
    var dirs = ['北', '东北', '东', '东南', '南', '西南', '西', '西北'];
    var norm = ((deg % 360) + 360) % 360;
    return dirs[Math.round(norm / 45) % 8] + '（' + Math.round(norm) + '°）';
  }

  function busName(b) {
    return b.id ? (b.id + '号车') : '校车';
  }

  function busStateText(b) {
    return b.statusText || (b.moving ? '发车' : '停车');
  }

  function busTitle(b) {
    return busName(b) + ' · ' + busStateText(b);
  }

  function busCardHtml(b) {
    var html = '<div class="bus-card"><b>' + esc(busName(b)) + '</b><br>' +
      '<span class="k">状态：</span>' + esc(busStateText(b));
    var dir = compassText(b.direct);
    if (dir) {
      html += '<br><span class="k">车头朝向：</span>' + esc(dir);
    }
    html += '</div>';
    return html;
  }

  function showBusInfo(key) {
    var entry = busOverlays[key];
    if (!entry || !infoWindow || !map) return;
    infoWindow.setContent(busCardHtml(entry.bus));
    map.openInfoWindow(infoWindow, entry.marker.getPosition());
  }

  function renderBuses() {
    if (!mapReady || !map) return;
    var list = window.__mapData.buses || [];
    var seen = {};
    for (var i = 0; i < list.length; i++) {
      var b = list[i];
      if (typeof b.lat !== 'number' || typeof b.lng !== 'number' ||
          !isFinite(b.lat) || !isFinite(b.lng)) continue;
      var key = String(b.id == null ? '' : b.id);
      if (!key) key = 'bus-' + i;
      if (seen[key]) key = key + '-' + i;
      seen[key] = true;

      var pt = new BMapGL.Point(b.lng, b.lat);
      var fill = b.moving ? COLORS.moving : COLORS.parked;
      var entry = busOverlays[key];
      if (!entry) {
        var marker = new BMapGL.Marker(pt, {
          icon: dataIcon(busSvg(fill), 32, 32),
          title: busTitle(b)
        });
        map.addOverlay(marker);
        var label = new BMapGL.Label(busName(b), {
          position: pt,
          offset: new BMapGL.Size(-18, 16)
        });
        label.setStyle(labelStyle(b.moving ? '#1E6B42' : '#8A5A12', true));
        map.addOverlay(label);
        entry = { marker: marker, label: label, bus: b };
        busOverlays[key] = entry;
        (function (k, m) {
          m.addEventListener('click', function () {
            pinnedBus = k;
            showBusInfo(k);
          });
          m.addEventListener('mouseover', function () {
            if (pinnedBus === null) showBusInfo(k);
          });
          m.addEventListener('mouseout', function () {
            if (pinnedBus === null && map) map.closeInfoWindow();
          });
        })(key, marker);
      } else {
        entry.bus = b;
        entry.marker.setPosition(pt);
        entry.label.setPosition(pt);
        entry.marker.setIcon(dataIcon(busSvg(fill), 32, 32));
        if (entry.marker.setTitle) entry.marker.setTitle(busTitle(b));
        entry.label.setContent(busName(b));
        entry.label.setStyle(labelStyle(b.moving ? '#1E6B42' : '#8A5A12', true));
      }
    }
    Object.keys(busOverlays).forEach(function (k) {
      if (seen[k]) return;
      try {
        map.removeOverlay(busOverlays[k].marker);
        map.removeOverlay(busOverlays[k].label);
      } catch (err) {}
      delete busOverlays[k];
      if (pinnedBus === k) pinnedBus = null;
    });
  }

  function renderUser() {
    if (!mapReady || !map) return;
    var loc = window.__mapData.user;
    if (!loc) {
      if (userMarker) { map.removeOverlay(userMarker); userMarker = null; }
      if (userLabel) { map.removeOverlay(userLabel); userLabel = null; }
      return;
    }
    var pt = new BMapGL.Point(loc.lng, loc.lat);
    if (!userMarker) {
      userMarker = new BMapGL.Marker(pt, {
        icon: dataIcon(userSvg(), 28, 28),
        title: '我的位置'
      });
      map.addOverlay(userMarker);
      userLabel = new BMapGL.Label('我的位置', {
        position: pt,
        offset: new BMapGL.Size(-22, 14)
      });
      userLabel.setStyle(labelStyle(COLORS.user, true));
      map.addOverlay(userLabel);
    } else {
      userMarker.setPosition(pt);
      userLabel.setPosition(pt);
    }
  }

  function focusUser() {
    var loc = window.__mapData.user;
    if (!mapReady || !map || !loc) return;
    map.setCenter(new BMapGL.Point(loc.lng, loc.lat));
  }

  // ===== 以下为 Flutter 调用的 JS 接口 =====

  window.updateBuses = function (list) {
    window.__mapData.buses = (list && list.length) ? list : [];
    renderBuses();
  };

  window.updateUser = function (loc, pan) {
    if (loc && typeof loc.lat === 'number' && typeof loc.lng === 'number' &&
        isFinite(loc.lat) && isFinite(loc.lng)) {
      window.__mapData.user = { lat: loc.lat, lng: loc.lng };
    } else {
      window.__mapData.user = null;
    }
    renderUser();
    if (pan && window.__mapData.user) focusUser();
  };

  window.resetView = function () {
    if (!mapReady || !map) return;
    pinnedBus = null;
    map.closeInfoWindow();
    map.centerAndZoom(new BMapGL.Point(INIT_LNG, INIT_LAT), INIT_ZOOM);
  };

  // 百度 JS API 加载完成后的回调（script 标签的 callback 参数）
  window.__baiduMapInit = function () {
    if (mapReady) return;
    try {
      if (typeof BMapGL === 'undefined') {
        fail('BMapGL 未加载');
        return;
      }
      map = new BMapGL.Map('map', { enableMapClick: false });
      map.centerAndZoom(new BMapGL.Point(INIT_LNG, INIT_LAT), INIT_ZOOM);
      try { map.enableScrollWheelZoom(true); } catch (err) {}
      // 尽量关掉底图 POI 文字/图标，避免和自绘标注打架
      try { map.setDisplayOptions({ poiText: false, poiIcon: false }); } catch (err) {}
      // 关掉点击底图弹出百度 POI 信息
      try { if (map.disableMapClick) map.disableMapClick(); } catch (err) {}

      infoWindow = new BMapGL.InfoWindow('', { width: 160, enableClose: true });
      try {
        infoWindow.addEventListener('close', function () { pinnedBus = null; });
      } catch (err) {}

      drawRoutes();
      drawStations();
      mapReady = true;
      if (readyTimer) { clearTimeout(readyTimer); readyTimer = null; }
      renderBuses();
      renderUser();
      post('ready');
    } catch (err) {
      fail('BMapGL 初始化失败：' + (err && err.message ? err.message : String(err)));
    }
  };

  readyTimer = setTimeout(function () {
    if (!mapReady) fail('百度地图初始化超时');
  }, 12000);
})();
</script>
</head>
<body>
<div id="map"></div>
<script src="https://api.map.baidu.com/api?type=webgl&v=1.0&ak=__AK__&callback=__baiduMapInit"
        onerror="window.__baiduMapScriptError()"></script>
</body>
</html>
''';
