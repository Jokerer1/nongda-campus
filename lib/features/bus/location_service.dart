import 'dart:async';

import 'package:flutter/services.dart';

/// 设备定位结果（WGS-84 经纬度）。
class DeviceLocation {
  const DeviceLocation({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;
}

/// 定位失败，message 可直接展示给用户（已包含回退说明）。
class LocationException implements Exception {
  const LocationException(this.message, {this.code = 'unknown'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

/// 定位能力抽象：默认走原生 MethodChannel，测试可注入假实现。
abstract class BusLocationService {
  Future<DeviceLocation> currentLocation();
}

/// Android 原生定位实现。
///
/// 对应 MainActivity.kt 里的 `nongda/location` 通道：
/// - 首次调用会申请 ACCESS_FINE_LOCATION / ACCESS_COARSE_LOCATION 运行时权限；
/// - 拿到权限后请求一次 GPS/网络定位，10 秒超时后回退到最近一次已知位置；
/// - 失败以 PlatformException(code) 返回，这里翻译成中文提示。
class PlatformBusLocationService implements BusLocationService {
  const PlatformBusLocationService();

  static const MethodChannel _channel = MethodChannel('nongda/location');

  @override
  Future<DeviceLocation> currentLocation() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getLocation',
      );
      final lat = raw?['latitude'];
      final lng = raw?['longitude'];
      if (lat is num &&
          lng is num &&
          lat.isFinite &&
          lng.isFinite &&
          lat.abs() <= 90 &&
          lng.abs() <= 180) {
        return DeviceLocation(
          latitude: lat.toDouble(),
          longitude: lng.toDouble(),
        );
      }
      throw const LocationException('定位结果无效，已使用校园中心作为参考点');
    } on PlatformException catch (e) {
      throw LocationException(_messageFor(e.code), code: e.code);
    } on MissingPluginException {
      throw const LocationException(
        '当前平台不支持定位，已使用校园中心作为参考点',
        code: 'unsupported',
      );
    }
  }

  String _messageFor(String code) {
    return switch (code) {
      'permission_denied' => '未授予定位权限，已使用校园中心作为参考点',
      'provider_disabled' => '系统定位服务未开启，已使用校园中心作为参考点',
      'timeout' => '定位超时，已使用校园中心作为参考点',
      'busy' => '正在定位中，请稍候',
      _ => '定位失败，已使用校园中心作为参考点',
    };
  }
}
