import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'app_info.dart';
import 'crash_reporter.dart';
import 'log_redactor.dart';

/// 反馈接口封装：POST /api/feedback、GET /api/feedback/mine?deviceId=。
class FeedbackService {
  static const String baseUrl = 'https://fufubot.xyz/nongda';

  static final _jsonOptions = Options(
    contentType: 'application/json; charset=utf-8',
    responseType: ResponseType.json,
  );

  static Dio _dio() => Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 15),
      ));

  /// 构造反馈请求体（默认不附带学号与姓名，且日志强制脱敏）。
  static Map<String, dynamic> buildPayload({
    required String title,
    required String description,
    String contact = '',
    String studentId = '',
    String name = '',
    String page = '',
    List<Uint8List> images = const [],
    bool attachLogs = true,
    bool attachIdentity = false,
    String? rawLog,
  }) {
    final logText = attachLogs
        ? redactSensitiveText(rawLog ?? CrashReporter.recentLogs(maxLines: 100))
        : '';
    return <String, dynamic>{
      'deviceId': AppInfo.deviceId,
      'sessionId': AppInfo.sessionId,
      'versionName': AppInfo.versionName,
      'versionCode': AppInfo.versionCode,
      'model': AppInfo.model,
      'os': AppInfo.os,
      'androidSdk': AppInfo.androidSdk,
      'studentId': attachIdentity ? studentId : '',
      'name': attachIdentity ? name : '',
      'title': title,
      'content': description,
      'contact': contact,
      'page': page,
      'images': [
        for (var i = 0; i < images.length; i++)
          {'name': 'shot${i + 1}.jpg', 'dataBase64': base64Encode(images[i])},
      ],
      'log': logText,
    };
  }

  /// 提交反馈，返回回执号（FB-...）；失败抛 [FeedbackException]。
  static Future<String> submit({
    required String title,
    required String description,
    String contact = '',
    String studentId = '',
    String name = '',
    String page = '',
    List<Uint8List> images = const [],
    bool attachLogs = true,
    bool attachIdentity = false,
  }) async {
    try {
      final body = buildPayload(
        title: title,
        description: description,
        contact: contact,
        studentId: studentId,
        name: name,
        page: page,
        images: images,
        attachLogs: attachLogs,
        attachIdentity: attachIdentity,
      );
      final resp = await _dio().post(
        '$baseUrl/api/feedback',
        data: jsonEncode(body),
        options: _jsonOptions,
      );
      var data = resp.data;
      if (data is String) data = jsonDecode(data);
      if (data is Map && data['ok'] == true) {
        final receipt =
            (data['id'] ?? data['receiptNo'] ?? data['receipt'] ?? data['data'] ?? '');
        final r = receipt is Map
            ? (receipt['id'] ?? receipt['receiptNo'] ?? '')
            : receipt;
        if (r.toString().isNotEmpty) return r.toString();
      }
      if (data is Map) {
        throw FeedbackException(
            (data['message'] ?? data['msg'] ?? '提交失败，请稍后重试').toString());
      }
      throw FeedbackException('提交失败，请稍后重试');
    } on FeedbackException {
      rethrow;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final d = e.response?.data;
      if (d is Map && (d['message'] ?? d['msg']) != null) {
        throw FeedbackException('${d['message'] ?? d['msg']}');
      }
      throw FeedbackException(status == null ? '网络不可用，请检查网络后重试' : '提交失败（$status），请稍后重试');
    } catch (_) {
      throw FeedbackException('提交失败，请稍后重试');
    }
  }

  /// 我的反馈列表。
  static Future<List<FeedbackItem>> fetchMine() async {
    final resp = await _dio().get(
      '$baseUrl/api/feedback/mine',
      queryParameters: {'deviceId': AppInfo.deviceId, 'limit': 50},
      options: _jsonOptions,
    );
    var data = resp.data;
    if (data is String) data = jsonDecode(data);
    if (data is! Map || data['ok'] != true) {
      throw FeedbackException('加载失败');
    }
    dynamic list;
    final rawData = data['data'];
    if (rawData is List) {
      list = rawData;
    } else if (rawData is Map) {
      list = rawData['items'] ?? rawData['list'] ?? rawData['feedback'] ?? rawData['records'];
    }
    list ??= data['items'] ?? data['list'] ?? data['feedback'];
    if (list is! List) return const [];
    final items = <FeedbackItem>[];
    for (final raw in list) {
      if (raw is Map) items.add(FeedbackItem.fromJson(Map<String, dynamic>.from(raw)));
    }
    return items;
  }
}

class FeedbackException implements Exception {
  FeedbackException(this.message);
  final String message;
  @override
  String toString() => message;
}

class FeedbackItem {
  FeedbackItem({
    required this.receiptNo,
    required this.createdAt,
    required this.status,
    required this.reply,
  });

  final String receiptNo;
  final String createdAt;
  final String status;
  final String reply;

  String get statusText {
    switch (status) {
      case 'pending':
      case 'new':
        return '待处理';
      case 'processing':
      case 'in_progress':
      case 'inProgress':
        return '处理中';
      case 'resolved':
      case 'fixed':
        return '已修复';
      case 'closed':
        return '已关闭';
      default:
        return status.isEmpty ? '待处理' : status;
    }
  }

  factory FeedbackItem.fromJson(Map<String, dynamic> j) {
    return FeedbackItem(
      receiptNo: (j['id'] ?? j['receiptNo'] ?? j['receipt'] ?? '').toString(),
      createdAt: (j['createdAt'] ?? j['created_at'] ?? '').toString(),
      status: (j['status'] ?? '').toString(),
      reply: (j['reply'] ?? '').toString(),
    );
  }
}
