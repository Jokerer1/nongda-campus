import 'dart:math' as math;

/// 地理坐标点（纬度、经度）。
class GeoPoint {
  const GeoPoint(this.lat, this.lng);

  final double lat;
  final double lng;
}

/// 站点名称的摆放方位，避免密集区域标签互相压住。
enum StationLabelSide { above, below, left, right }

/// 校内站点。
class BusStation {
  const BusStation(
    this.name,
    this.lat,
    this.lng, {
    this.labelSide = StationLabelSide.right,
  });

  final String name;
  final double lat;
  final double lng;
  final StationLabelSide labelSide;
}

/// 校园公交静态资料（站点坐标、线路走线）。
///
/// 坐标与走线取自上游 H5（bus.jingzhixx.com/h5/）页面内置的 STATIONS /
/// routePoints / topTracePoints，仅作为示意图使用，不是精确的地理底图。
abstract final class CampusBusData {
  /// 上游 H5 未拿到定位时的默认参考点。
  static const double defaultLat = 28.18238;
  static const double defaultLng = 113.084098;

  static const String schoolServiceFallback = '7点-21点半';
  static const String subwayService = '9点-14点 · 17点-21点';

  /// 地图显示范围（由站点与走线的经纬度极值决定）。
  static const double minLat = 28.17797;
  static const double maxLat = 28.19165;
  static const double minLng = 113.07714;
  static const double maxLng = 113.08603;

  static const List<BusStation> stations = <BusStation>[
    BusStation('红旗市场', 28.183275, 113.080035, labelSide: StationLabelSide.left),
    BusStation('丰泽公寓', 28.184162, 113.081375, labelSide: StationLabelSide.left),
    BusStation(
      '丰泽公寓南门',
      28.18447,
      113.08288,
      labelSide: StationLabelSide.above,
    ),
    BusStation('修业广场', 28.18452, 113.08403, labelSide: StationLabelSide.below),
    BusStation('北门', 28.18589, 113.08393, labelSide: StationLabelSide.right),
    BusStation('农大地铁站', 28.19165, 113.07929, labelSide: StationLabelSide.right),
    BusStation('实验室', 28.18198, 113.07765, labelSide: StationLabelSide.right),
    BusStation('西门', 28.18012, 113.07778, labelSide: StationLabelSide.right),
    BusStation('金岸公寓', 28.18454, 113.08487, labelSide: StationLabelSide.above),
    BusStation('图书馆', 28.181948, 113.084995, labelSide: StationLabelSide.left),
    BusStation('东田径场', 28.18054, 113.085045, labelSide: StationLabelSide.left),
    BusStation('芷兰二食堂', 28.179698, 113.08512, labelSide: StationLabelSide.left),
    BusStation('二教南', 28.17798, 113.08382, labelSide: StationLabelSide.above),
    BusStation('七教南', 28.177999, 113.08209, labelSide: StationLabelSide.above),
    BusStation('西南角', 28.17801, 113.07987, labelSide: StationLabelSide.left),
    BusStation('十三教', 28.18017, 113.07883, labelSide: StationLabelSide.above),
  ];

  /// 校巴主线闭环。
  static const List<GeoPoint> mainRoute = <GeoPoint>[
    GeoPoint(28.18255, 113.07939),
    GeoPoint(28.18305, 113.079785),
    GeoPoint(28.183275, 113.080035),
    GeoPoint(28.183578, 113.080375),
    GeoPoint(28.184162, 113.081375),
    GeoPoint(28.184297, 113.081905),
    GeoPoint(28.18447, 113.08288),
    GeoPoint(28.18452, 113.08403),
    GeoPoint(28.18454, 113.08487),
    GeoPoint(28.18388, 113.084915),
    GeoPoint(28.18346, 113.084938),
    GeoPoint(28.181948, 113.084995),
    GeoPoint(28.18054, 113.085045),
    GeoPoint(28.179698, 113.08512),
    GeoPoint(28.179715, 113.085957),
    GeoPoint(28.178885, 113.085955),
    GeoPoint(28.17797, 113.08603),
    GeoPoint(28.17798, 113.08382),
    GeoPoint(28.17799, 113.08209),
    GeoPoint(28.17801, 113.07987),
    GeoPoint(28.17873, 113.079325),
    GeoPoint(28.17916, 113.07909),
    GeoPoint(28.17946, 113.07897),
    GeoPoint(28.18017, 113.07883),
    GeoPoint(28.18073, 113.07879),
    GeoPoint(28.18129, 113.078855),
    GeoPoint(28.18175, 113.07902),
    GeoPoint(28.18203, 113.07911),
    GeoPoint(28.18255, 113.07939),
  ];

  /// 北门 / 农大地铁站方向的延伸走线（H5 中为绿色折线）。
  static const List<GeoPoint> topTrace = <GeoPoint>[
    GeoPoint(28.18452, 113.08403),
    GeoPoint(28.18589, 113.08393),
    GeoPoint(28.18676, 113.08387),
    GeoPoint(28.18907, 113.08369),
    GeoPoint(28.19157, 113.08352),
    GeoPoint(28.19165, 113.07929),
    GeoPoint(28.18769, 113.07887),
    GeoPoint(28.18655, 113.078805),
    GeoPoint(28.18529, 113.07858),
    GeoPoint(28.18021, 113.07714),
    GeoPoint(28.18013, 113.07727),
    GeoPoint(28.18012, 113.07778),
    GeoPoint(28.18017, 113.07883),
  ];
}

/// 球面距离（米），与上游 H5 的近似算法一致。
double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
  const double earthRadius = 6371000;
  final double dLat = _radians(lat2 - lat1);
  final double dLng = _radians(lng2 - lng1);
  final double midLat = _radians((lat1 + lat2) / 2);
  final double x = dLng * math.cos(midLat);
  return earthRadius * math.sqrt(dLat * dLat + x * x);
}

double _radians(double degrees) => degrees * math.pi / 180;

/// 距离最近的站点及其距离。
class NearestStation {
  const NearestStation(this.station, this.distance);

  final BusStation station;
  final double distance;

  int get distanceMetersRounded => distance.round();
}

NearestStation closestStationTo(double lat, double lng) {
  var best = CampusBusData.stations.first;
  var bestDistance = double.infinity;
  for (final station in CampusBusData.stations) {
    final d = distanceMeters(lat, lng, station.lat, station.lng);
    if (d < bestDistance) {
      bestDistance = d;
      best = station;
    }
  }
  return NearestStation(best, bestDistance);
}

/// 单辆校车的实时位置。
class BusGps {
  const BusGps({
    required this.busId,
    this.lat,
    this.lng,
    this.direct = 0,
    this.speed = 0,
    this.status = 0,
    this.statusTxt = '',
    this.age = 0,
    this.stale = false,
    this.updatedAt = 0,
  });

  factory BusGps.fromJson(Map<String, dynamic> json) {
    return BusGps(
      busId: (json['bus_id'] ?? '').toString(),
      lat: _toDoubleOrNull(json['lat']),
      lng: _toDoubleOrNull(json['lng']),
      direct: _toDouble(json['direct']),
      speed: _toDouble(json['speed']),
      status: _toInt(json['status']),
      statusTxt: (json['status_txt'] ?? '').toString(),
      age: _toInt(json['age']),
      stale: _toBool(json['stale']),
      updatedAt: _toInt(json['updated_at']),
    );
  }

  final String busId;
  final double? lat;
  final double? lng;
  final double direct;
  final double speed;

  /// 1 发车 / 2 停车 / 0 离线。
  final int status;
  final String statusTxt;
  final int age;
  final bool stale;
  final int updatedAt;

  bool get hasPosition => lat != null && lng != null;

  bool get isMoving => status == 1 && !stale;

  bool get isParked => status == 2 && !stale;

  /// 接口未给文案时的兜底状态名。
  String get statusLabel {
    if (statusTxt.isNotEmpty) return statusTxt;
    return switch (status) {
      1 => '发车',
      2 => '停车',
      _ => '离线',
    };
  }
}

/// 校内 / 地铁的服务时间。
class BusServiceTime {
  const BusServiceTime({
    required this.start,
    required this.end,
    required this.text,
  });

  factory BusServiceTime.fromJson(Map<String, dynamic> json) {
    final start = (json['start'] ?? '').toString();
    final end = (json['end'] ?? '').toString();
    var text = (json['text'] ?? '').toString();
    if (text.isEmpty && start.isNotEmpty && end.isNotEmpty) {
      text = '$start-$end';
    }
    return BusServiceTime(start: start, end: end, text: text);
  }

  final String start;
  final String end;
  final String text;

  String get displayText =>
      text.isNotEmpty ? text : CampusBusData.schoolServiceFallback;
}

/// 一次成功拉取的快照。
class BusSnapshot {
  const BusSnapshot({
    required this.buses,
    required this.fetchedAt,
    this.serviceTime,
  });

  final List<BusGps> buses;
  final DateTime fetchedAt;
  final BusServiceTime? serviceTime;

  String get schoolServiceText =>
      serviceTime?.displayText ?? CampusBusData.schoolServiceFallback;
}

/// 当前显示的在线车辆（已按到最近站点距离排序）。
class BusArrival {
  const BusArrival({
    required this.bus,
    required this.station,
    required this.distance,
  });

  final BusGps bus;
  final BusStation station;
  final double distance;

  int get distanceMetersRounded => distance.round();
}

double _toDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}

double? _toDoubleOrNull(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

int _toInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return num.tryParse(value)?.round() ?? 0;
  return 0;
}

bool _toBool(Object? value) {
  if (value is bool) return value;
  if (value is String) return value.toLowerCase() == 'true';
  if (value is num) return value != 0;
  return false;
}
