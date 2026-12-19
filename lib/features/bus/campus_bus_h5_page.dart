import 'dart:async';

import 'package:flutter/material.dart';

import '../webapp/webapp_page.dart';
import 'coord_convert.dart';
import 'location_service.dart';

/// 校园地图：直接打开官方校车 H5（天地图底图 + 实时公交）。
///
/// H5 只从 URL 参数读当前位置（lat/lng 走 GCJ-02，内部自己转 WGS-84 画到天地图）；
/// 不带参数时位置固定为校园中心，「我的位置 / 距您 xx 米」就永远是图书馆附近。
/// 所以这里先拿一次设备定位（Android 返回 WGS-84），转成 GCJ-02 拼进 URL；
/// 定位被拒 / 超时就退回不带参数的地址（H5 会停在校园中心）。
class CampusBusH5Page extends StatefulWidget {
  const CampusBusH5Page({
    super.key,
    this.locationService = const PlatformBusLocationService(),
  });

  final BusLocationService locationService;

  static const String baseUrl = 'https://bus.jingzhixx.com/h5/';

  @override
  State<CampusBusH5Page> createState() => _CampusBusH5PageState();
}

class _CampusBusH5PageState extends State<CampusBusH5Page> {
  static const Duration _locateTimeout = Duration(seconds: 7);

  String? _url;

  @override
  void initState() {
    super.initState();
    _resolveUrl();
  }

  Future<void> _resolveUrl() async {
    var url = CampusBusH5Page.baseUrl;
    try {
      final loc = await widget.locationService
          .currentLocation()
          .timeout(_locateTimeout);
      final gcj = wgs84ToGcj02(loc.latitude, loc.longitude);
      url = '${CampusBusH5Page.baseUrl}'
          '?lat=${gcj.latitude.toStringAsFixed(6)}'
          '&lng=${gcj.longitude.toStringAsFixed(6)}';
    } catch (_) {
      // 定位不可用时 H5 会退回校园中心，不挡用户打开。
    }
    if (!mounted) return;
    setState(() => _url = url);
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    if (url == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('宝宝巴士')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return WebAppPage.site('campus_bus', url: url);
  }
}
