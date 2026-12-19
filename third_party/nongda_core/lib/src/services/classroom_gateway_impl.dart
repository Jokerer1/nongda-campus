import 'package:dio/dio.dart';
import '../contracts/academic_gateways.dart';
import '../contracts/campus_exception.dart';
import '../contracts/host_ports.dart';
import '../models/classroom_models.dart';
import '../parsers/classroom_parser.dart';

/// Pure-Dart implementation of [ClassroomGateway] talking to YDJWXT.
class ClassroomGatewayImpl implements ClassroomGateway {
  ClassroomGatewayImpl({
    required Dio dio,
    required YdjwxtTokenDelegate tokenDelegate,
    CampusLogger? logger,
    String baseUrl = defaultBaseUrl,
    String userAgent = defaultUserAgent,
  })  : _dio = dio,
        _tokenDelegate = tokenDelegate,
        _logger = logger,
        _baseUrl = baseUrl,
        _userAgent = userAgent;

  static const String defaultBaseUrl = 'https://ydjwxt.hunau.edu.cn/njwhd';
  static const String defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 16; MEIZU 20 Build/BQ2A.251110.001-BP2A.250605.031.A3; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/147.0.7727.55 Mobile Safari/537.36 (device:MEIZU 20) Language/zh_CN com.chaoxing.mobile.hunannongyedaxue/ChaoXingStudy_1000257_5.3_android_phone_53_234 (Kalimdor)';

  final Dio _dio;
  final YdjwxtTokenDelegate _tokenDelegate;
  final CampusLogger? _logger;
  final String _baseUrl;
  final String _userAgent;

  void _log(CampusLogLevel level, String message) {
    _logger?.call(level, message);
  }

  Map<String, String> _buildHeaders(
    String token, {
    String? contentType = 'application/json',
  }) =>
      {
        'token': token,
        'User-Agent': _userAgent,
        'Referer': 'https://ydjwxt.hunau.edu.cn/hnnydx/',
        'Accept': 'application/json, text/plain, */*',
        'Origin': 'https://ydjwxt.hunau.edu.cn',
        if (contentType != null) 'Content-Type': contentType,
      };

  Future<Map<String, dynamic>> _postJson(
    String path, {
    required String token,
    Map<String, dynamic>? queryParameters,
    Object? data,
    String? contentType = 'application/json',
    required String actionLabel,
  }) async {
    final response = await _dio.post<dynamic>(
      '$_baseUrl$path',
      queryParameters: queryParameters,
      data: data,
      options: Options(headers: _buildHeaders(token, contentType: contentType)),
    );

    if (response.statusCode != 200 || response.data == null) {
      throw NetworkFailureException(
        '$actionLabel失败: HTTP ${response.statusCode}',
        response.statusCode?.toString(),
      );
    }

    final payload = response.data;
    if (payload is Map<String, dynamic>) {
      return payload;
    }
    if (payload is Map) {
      return payload.cast<String, dynamic>();
    }
    throw UpstreamChangedException('Unexpected $actionLabel response payload');
  }

  Future<T> _withTokenRetry<T>(
    Future<T> Function(String token) action, {
    required String actionLabel,
  }) async {
    return _runWithRetry(action, actionLabel: actionLabel, isRetry: false);
  }

  Future<T> _runWithRetry<T>(
    Future<T> Function(String token) action, {
    required String actionLabel,
    required bool isRetry,
  }) async {
    try {
      final token = await _tokenDelegate.getToken(forceRefresh: isRetry);
      return await action(token);
    } on _AuthRetryRequiredException catch (e) {
      if (!isRetry) {
        _log(
          CampusLogLevel.warning,
          '$actionLabel auth expired (${e.message}), retrying with fresh token...',
        );
        return _runWithRetry(action, actionLabel: actionLabel, isRetry: true);
      }
      throw CampusException(e.message, code: e.code);
    } on DioException catch (e, st) {
      if (!isRetry &&
          (e.response?.statusCode == 401 || e.response?.statusCode == 403)) {
        _log(
          CampusLogLevel.warning,
          'HTTP ${e.response?.statusCode} in $actionLabel, retrying...',
        );
        return _runWithRetry(action, actionLabel: actionLabel, isRetry: true);
      }
      _log(CampusLogLevel.error, '$actionLabel failed: $e');
      throw NetworkFailureException(
        '$actionLabel失败: ${e.message}',
        e.response?.statusCode?.toString(),
        e,
        st,
      );
    }
  }

  void _ensureSuccess(Map<String, dynamic> map, String actionLabel) {
    if (ClassroomParser.isSuccess(map)) return;
    final msg = ClassroomParser.extractMessage(map) ?? '$actionLabel失败';
    final code = map['code']?.toString();
    if (ClassroomParser.isAuthError(map)) {
      throw _AuthRetryRequiredException(msg, code: code);
    }
    throw CampusException(msg, code: code);
  }

  @override
  Future<ClassroomInquiryOptions> fetchOptions({String campusId = ''}) {
    return _withTokenRetry(
      (token) async {
        final results = await Future.wait([
          _postJson(
            '/getGgjxzlDate',
            token: token,
            actionLabel: '获取教学周历范围',
          ),
          _postJson(
            '/nodeLIst',
            token: token,
            actionLabel: '获取节次列表',
          ),
          _postJson(
            '/campusList',
            token: token,
            actionLabel: '获取校区列表',
          ),
          _postJson(
            '/tchBuildingList',
            token: token,
            queryParameters: {'xqid': campusId},
            actionLabel: '获取教学楼列表',
          ),
          _postJson(
            '/getzzdzdb',
            token: token,
            queryParameters: {'table': 'zzdjslx'},
            actionLabel: '获取教室类型列表',
          ),
        ]);

        _ensureSuccess(results[0], '获取教学周历范围');
        _ensureSuccess(results[1], '获取节次列表');
        _ensureSuccess(results[2], '获取校区列表');
        _ensureSuccess(results[3], '获取教学楼列表');
        _ensureSuccess(results[4], '获取教室类型列表');

        return ClassroomInquiryOptions(
          dateRange: ClassroomParser.parseDateRange(results[0]),
          nodes: ClassroomParser.parseNodes(results[1]),
          campuses: ClassroomParser.parseCampuses(results[2]),
          buildings: ClassroomParser.parseBuildings(results[3]),
          roomTypes: ClassroomParser.parseRoomTypes(results[4]),
        );
      },
      actionLabel: '获取空教室筛选条件',
    );
  }

  @override
  Future<List<ClassroomBuilding>> fetchBuildings({String campusId = ''}) {
    return _withTokenRetry(
      (token) async {
        final map = await _postJson(
          '/tchBuildingList',
          token: token,
          queryParameters: {'xqid': campusId},
          actionLabel: '获取教学楼列表',
        );
        _ensureSuccess(map, '获取教学楼列表');
        return ClassroomParser.parseBuildings(map);
      },
      actionLabel: '获取教学楼列表',
    );
  }

  @override
  Future<List<ClassroomModel>> queryClassrooms({
    required String date,
    required String nodeId,
    String buildingId = '',
    String campusId = '',
    String roomTypeCode = '',
  }) {
    return _withTokenRetry(
      (token) async {
        final map = await _postJson(
          '/student/getIdleClassroom',
          token: token,
          queryParameters: {
            'date': date,
            'nodeId': nodeId,
            'buildingId': buildingId,
            'campusId': campusId,
            'jslx': roomTypeCode,
          },
          actionLabel: '查询空教室',
        );
        _ensureSuccess(map, '查询空教室');
        return ClassroomParser.parseClassroomsJson(map);
      },
      actionLabel: '查询空教室',
    );
  }

  @override
  Future<ClassroomBorrowConfig> fetchBorrowConfig() {
    return _withTokenRetry(
      (token) async {
        final map = await _postJson(
          '/jiaoshijieyong/queryJsjyKz',
          token: token,
          data: const <String, dynamic>{},
          actionLabel: '获取借教室配置',
        );
        _ensureSuccess(map, '获取借教室配置');
        return ClassroomParser.parseBorrowConfig(map);
      },
      actionLabel: '获取借教室配置',
    );
  }

  @override
  Future<List<ClassroomReviewer>> fetchBorrowReviewers({
    required String classroomId,
    String ywcode = '007',
  }) {
    return _withTokenRetry(
      (token) async {
        final map = await _postJson(
          '/selectReviewer',
          token: token,
          queryParameters: {
            'jsbh': classroomId,
            'ywcode': ywcode,
            'ywid': '',
          },
          actionLabel: '获取审核人列表',
        );
        _ensureSuccess(map, '获取审核人列表');
        return ClassroomParser.parseBorrowReviewers(map);
      },
      actionLabel: '获取审核人列表',
    );
  }

  @override
  Future<void> uploadBorrowAttachment({
    required List<int> bytes,
    required String filename,
  }) {
    return _withTokenRetry(
      (token) async {
        final formData = FormData.fromMap({
          'file': MultipartFile.fromBytes(bytes, filename: filename),
          'filename': filename,
        });
        final map = await _postJson(
          '/jsjysq/upload',
          token: token,
          data: formData,
          contentType: null,
          actionLabel: '上传借教室附件',
        );
        _ensureSuccess(map, '上传借教室附件');
      },
      actionLabel: '上传借教室附件',
    );
  }

  @override
  Future<void> submitBorrowApplication(ClassroomBorrowRequest request) {
    return _withTokenRetry(
      (token) async {
        final map = await _postJson(
          '/teacher/saveborrowingClassrooms',
          token: token,
          data: request.toJson(),
          actionLabel: '提交借教室申请',
        );
        _ensureSuccess(map, '提交借教室申请');
      },
      actionLabel: '提交借教室申请',
    );
  }

  @override
  Future<List<ClassroomBorrowRecord>> fetchBorrowRecords() {
    return _withTokenRetry(
      (token) async {
        final map = await _postJson(
          '/teacher/myBorrowingClassrooms',
          token: token,
          actionLabel: '获取借教室记录',
        );
        _ensureSuccess(map, '获取借教室记录');
        return ClassroomParser.parseBorrowRecords(map);
      },
      actionLabel: '获取借教室记录',
    );
  }

  @override
  Future<void> revokeBorrowApplication({
    required String shid,
    required String jyid,
  }) {
    return _withTokenRetry(
      (token) async {
        final map = await _postJson(
          '/examine/jsjy_cs',
          token: token,
          queryParameters: {
            'shid': shid,
            'jyid': jyid,
          },
          actionLabel: '撤销借教室申请',
        );
        _ensureSuccess(map, '撤销借教室申请');
      },
      actionLabel: '撤销借教室申请',
    );
  }
}

class _AuthRetryRequiredException implements Exception {
  const _AuthRetryRequiredException(this.message, {this.code});
  final String message;
  final String? code;
}
