import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'baidu_map_view.dart';
import 'bus_gateway.dart';
import 'bus_models.dart';
import 'campus_map_painter.dart';
import 'location_service.dart';

part 'campus_bus_page_state.dart';
part 'campus_bus_widgets.dart';

typedef _LiveData = ({
  List<BusArrival> arrivals,
  List<BusGps> mapBuses,
  bool dataStale,
});

/// 校园地图 + 实时公交页。
///
/// - 地图底图为真实百度地图（WebView + JS API GL）；WebView 不可用或加载失败时
///   自动回退到自绘示意图（站点与走线取自上游 H5 的静态数据）。
/// - 车辆位置每 [pollInterval] 自动刷新，也可下拉或点右上角刷新。
/// - 刷新失败保留上一次成功数据并提示；超过 90 秒未成功更新的数据标记为已过期。
/// - 进入页面或点右上角定位按钮时向系统申请定位权限并取一次真实位置；
///   拿到后参考点切换为「您」，站点距离与地图点位按真实位置计算。
/// - 权限被拒或定位失败时提示原因并回退到校园中心，不影响公交数据刷新。
/// - [userLat] / [userLng] 为可选的初始参考点（设备定位）；未提供且定位失败时
///   使用校园中心，文案显示「距校园中心」而不是「距您」。
class CampusBusPage extends StatefulWidget {
  const CampusBusPage({
    super.key,
    this.userLat,
    this.userLng,
    this.pollInterval = const Duration(seconds: 5),
    this.gateway,
    this.locationService,
  });

  final double? userLat;
  final double? userLng;
  final Duration pollInterval;

  /// 测试或复用场景可注入自定义网关。
  final CampusBusGateway? gateway;

  /// 测试场景可注入自定义定位实现；默认使用 Android 原生定位通道。
  final BusLocationService? locationService;

  @override
  State<CampusBusPage> createState() => _CampusBusPageState();
}
