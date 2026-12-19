import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/features/bus/coord_convert.dart';

void main() {
  test('wgs84ToGcj02 在长沙校内偏移约数百米且落在合理范围', () {
    const lat = 28.18238;
    const lng = 113.084098;
    final gcj = wgs84ToGcj02(lat, lng);
    final dLat = gcj.latitude - lat;
    final dLng = gcj.longitude - lng;
    // 中国境内 GCJ-02 相对 WGS-84 的偏移为几百米（约 0.001~0.01 度）。
    expect(dLat.abs(), greaterThan(0.0005));
    expect(dLat.abs(), lessThan(0.02));
    expect(dLng.abs(), greaterThan(0.0005));
    expect(dLng.abs(), lessThan(0.02));
  });

  test('境外坐标原样返回', () {
    final p = wgs84ToGcj02(37.422, -122.084);
    expect(p.latitude, 37.422);
    expect(p.longitude, -122.084);
  });
}
