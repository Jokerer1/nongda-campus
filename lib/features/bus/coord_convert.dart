import 'dart:math' as math;

/// WGS-84 → GCJ-02（国测局坐标）。
///
/// 校园巴士 H5（bus.jingzhixx.com/h5）的 lat/lng 参数按 GCJ-02 解释，
/// 内部再用 gcj02ToWgs84 转到天地图底图；Android 定位拿到的是 WGS-84，
/// 直接塞给 H5 会差出几百米。
const double _a = 6378245.0;
const double _ee = 0.00669342162296594323;

bool _outOfChina(double lat, double lng) {
  return lng < 72.004 || lng > 137.8347 || lat < 0.8293 || lat > 55.8271;
}

double _transformLat(double x, double y) {
  double ret = -100.0 +
      2.0 * x +
      3.0 * y +
      0.2 * y * y +
      0.1 * x * y +
      0.2 * math.sqrt(x.abs());
  ret += (20.0 * math.sin(6.0 * x * math.pi) +
          20.0 * math.sin(2.0 * x * math.pi)) *
      2.0 /
      3.0;
  ret += (20.0 * math.sin(y * math.pi) + 40.0 * math.sin(y / 3.0 * math.pi)) *
      2.0 /
      3.0;
  ret += (160.0 * math.sin(y / 12.0 * math.pi) +
          320.0 * math.sin(y * math.pi / 30.0)) *
      2.0 /
      3.0;
  return ret;
}

double _transformLng(double x, double y) {
  double ret = 300.0 +
      x +
      2.0 * y +
      0.1 * x * x +
      0.1 * x * y +
      0.1 * math.sqrt(x.abs());
  ret += (20.0 * math.sin(6.0 * x * math.pi) +
          20.0 * math.sin(2.0 * x * math.pi)) *
      2.0 /
      3.0;
  ret += (20.0 * math.sin(x * math.pi) + 40.0 * math.sin(x / 3.0 * math.pi)) *
      2.0 /
      3.0;
  ret += (150.0 * math.sin(x / 12.0 * math.pi) +
          300.0 * math.sin(x / 30.0 * math.pi)) *
      2.0 /
      3.0;
  return ret;
}

/// 纬度在前、经度在后（与 DeviceLocation 的命名一致）。
({double latitude, double longitude}) wgs84ToGcj02(
  double latitude,
  double longitude,
) {
  if (_outOfChina(latitude, longitude)) {
    return (latitude: latitude, longitude: longitude);
  }
  double dLat = _transformLat(longitude - 105.0, latitude - 35.0);
  double dLng = _transformLng(longitude - 105.0, latitude - 35.0);
  final radLat = latitude / 180.0 * math.pi;
  double magic = math.sin(radLat);
  magic = 1 - _ee * magic * magic;
  final sqrtMagic = math.sqrt(magic);
  dLat = (dLat * 180.0) /
      ((_a * (1 - _ee)) / (magic * sqrtMagic) * math.pi);
  dLng = (dLng * 180.0) /
      (_a / sqrtMagic * math.cos(radLat) * math.pi);
  return (latitude: latitude + dLat, longitude: longitude + dLng);
}
