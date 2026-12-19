import 'dart:convert';

import 'package:dio/dio.dart';

import 'bus_models.dart';

/// 公交接口异常，message 可直接展示给用户。
class BusApiException implements Exception {
  const BusApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 校园公交实时数据网关。
///
/// 数据源：上游 H5（bus.jingzhixx.com/h5/）页面内写死的
/// `POST https://bus.jingzhixx.com/index.php/api/device/busGps`，
/// 请求体为空 JSON，响应 `data.gps_data` 为车辆数组、`data.service_time` 为服务时间。
class CampusBusGateway {
  CampusBusGateway({Dio? dio, Duration timeout = const Duration(seconds: 8)})
    : _dio = dio ?? Dio(),
      _timeout = timeout;

  static const String gpsUrl =
      'https://bus.jingzhixx.com/index.php/api/device/busGps';

  final Dio _dio;
  final Duration _timeout;

  Future<BusSnapshot> fetch() async {
    final Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>(
        gpsUrl,
        data: const <String, dynamic>{},
        options: Options(
          headers: const <String, String>{
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          responseType: ResponseType.json,
          sendTimeout: _timeout,
          receiveTimeout: _timeout,
        ),
      );
    } on DioException catch (e) {
      throw BusApiException(_describeDioException(e));
    } catch (_) {
      throw const BusApiException('网络异常，请稍后重试');
    }

    final statusCode = response.statusCode;
    if (statusCode == null || statusCode < 200 || statusCode >= 300) {
      throw BusApiException('服务返回异常（HTTP ${statusCode ?? '未知'}）');
    }

    final Object? body = response.data is String
        ? _tryDecode(response.data as String)
        : response.data;
    if (body is! Map) {
      throw const BusApiException('接口返回格式异常');
    }
    return _parseSnapshot(Map<String, dynamic>.from(body));
  }

  BusSnapshot _parseSnapshot(Map<String, dynamic> root) {
    final code = root['code'];
    final data = root['data'];
    if (data is! Map) {
      final message = (root['msg'] ?? '').toString();
      if (code != null && code != 1) {
        throw BusApiException(
          message.isNotEmpty ? message : '接口返回异常（code=$code）',
        );
      }
      throw const BusApiException('接口返回数据缺失');
    }

    final rawList = data['gps_data'];
    if (rawList is! List) {
      final message = (root['msg'] ?? '').toString();
      throw BusApiException(
        message.isNotEmpty ? '接口返回异常：$message' : '接口缺少 gps_data',
      );
    }

    final buses = <BusGps>[];
    for (final item in rawList) {
      if (item is Map) {
        buses.add(BusGps.fromJson(Map<String, dynamic>.from(item)));
      }
    }

    final rawServiceTime = data['service_time'];
    final serviceTime = rawServiceTime is Map
        ? BusServiceTime.fromJson(Map<String, dynamic>.from(rawServiceTime))
        : null;

    return BusSnapshot(
      buses: List<BusGps>.unmodifiable(buses),
      serviceTime: serviceTime,
      fetchedAt: DateTime.now(),
    );
  }

  Object? _tryDecode(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  String _describeDioException(DioException e) {
    return switch (e.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.transformTimeout => '请求超时，请检查网络后重试',
      DioExceptionType.connectionError => '无法连接公交服务，请检查网络',
      DioExceptionType.badResponse =>
        '服务返回异常（HTTP ${e.response?.statusCode ?? '未知'}）',
      DioExceptionType.cancel => '请求已取消',
      DioExceptionType.badCertificate => '证书校验失败',
      DioExceptionType.unknown => '网络请求失败，请稍后重试',
    };
  }
}
