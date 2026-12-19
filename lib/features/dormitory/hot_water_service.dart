import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:nongda_core/nongda_core.dart';

/// 一条宿舍热水用水记录。
class HotWaterRecord {
  const HotWaterRecord({
    required this.poscode,
    required this.beginTime,
    required this.duration,
    required this.amount,
  });

  /// 6 位设备号。
  final String poscode;

  /// 开始时间字符串（如 `2026-12-13 21:05:12`）。
  final String beginTime;

  /// 使用时长字符串（如 `00:08:32`）。
  final String duration;

  /// 消费金额字符串（如 `1.20`）。
  final String amount;

  factory HotWaterRecord.fromJson(Map<String, dynamic> json) {
    return HotWaterRecord(
      poscode: (json['poscode'] ?? '').toString(),
      beginTime: (json['beginTime'] ?? json['begintimestr'] ?? '').toString(),
      duration: (json['duration'] ?? json['sumtimestr'] ?? '').toString(),
      amount: (json['amount'] ?? json['txamtstr'] ?? '').toString(),
    );
  }
}

/// 开阀成功后的设备信息。
class HotWaterValveResult {
  const HotWaterValveResult({
    required this.poscode,
    required this.posname,
  });

  final String poscode;

  /// 终端名称（如 `10栋412`）。
  final String posname;

  factory HotWaterValveResult.fromJson(Map<String, dynamic> json) {
    return HotWaterValveResult(
      poscode: (json['poscode'] ?? '').toString(),
      posname: (json['posname'] ?? '').toString(),
    );
  }
}

/// 开阀失败类型。
enum HotWaterValveError {
  /// 设备正在被他人使用。
  busy,

  /// 设备掉线 / 学校侧采集服务异常。
  offline,

  /// 其他未知原因。
  unknown,
}

/// 开阀失败异常，携带分类后的原因与后台原始信息。
class HotWaterValveException extends CampusException {
  HotWaterValveException({
    required this.type,
    required String message,
    this.rawMessage = '',
    this.cmdrecno = '',
    super.cause,
    super.stackTrace,
  }) : super(message, code: type.name);

  final HotWaterValveError type;

  /// 后台原始提示，便于排查。
  final String rawMessage;

  /// 后台命令记录号/错误码（如 `-1`、`-`、`9`）。
  final String cmdrecno;
}

/// 宿舍热水接口客户端，直连 `fin-serv.hunau.edu.cn`。
///
/// 接口路径与字段口径：
/// - 开阀 `POST /boiling/termcodeOpenValve`（`poscode`）
/// - 结束用水 `POST /boiling/endUse`（`poscode`）
/// - 用水记录 `POST /bathroom/getUseWaterRecord`
///
/// 会话沿用项目已有的校园卡 `openid` 委托（与电费/校园卡同源），
/// 过期时强制刷新一次再重试。**热水这些路径在我校账号下尚未实测**：
/// 任何网络失败、非 JSON 返回、`returncode != SUCCESS` 都会作为异常抛出，
/// 界面只展示真实错误，不伪造开阀/缺水/记录数据。
class HotWaterService {
  HotWaterService({
    required Dio dio,
    required ElectricitySessionDelegate sessionDelegate,
    String baseUrl = CampusEndpoints.finServBaseUrl,
    String userAgent = CampusEndpoints.chaoxingUserAgent,
  })  : _dio = dio,
        _session = sessionDelegate,
        _baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl,
        _userAgent = userAgent;

  static const String _refererPath = '/waterpage/waterHomePage';
  static const String _openValvePath = '/boiling/termcodeOpenValve';
  static const String _endUsePath = '/boiling/endUse';
  static const String _recordsPath = '/bathroom/getUseWaterRecord';

  static const List<String> _sessionExpiredMarkers = [
    'openid无效',
    '页面丢失',
    '未登录',
    '会话过期',
    '资源受限',
    'cas/login',
    '统一身份认证',
  ];

  final Dio _dio;
  final ElectricitySessionDelegate _session;
  final String _baseUrl;
  final String _userAgent;

  /// 开阀：成功后才返回设备信息；失败抛出 [HotWaterValveException] 等。
  Future<HotWaterValveResult> start(String poscode) async {
    final data = await _postForm(_openValvePath, {'poscode': poscode});
    return _parseOpenValve(data, fallbackPoscode: poscode);
  }

  /// 结束用水：仅当后台 `returncode == SUCCESS` 视为成功。
  Future<void> stop(String poscode) async {
    final data = await _postForm(_endUsePath, {'poscode': poscode});
    _parseEndUse(data);
  }

  /// 用水记录：后台没有返回 `data` 列表时按空列表处理。
  Future<List<HotWaterRecord>> getRecords() async {
    final data = await _postForm(_recordsPath, const {});
    final result = _extractResultData(data);
    final list = result['data'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((item) => HotWaterRecord.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<dynamic> _postForm(String path, Map<String, String> payload) async {
    return _postFormInternal(path, payload, isRetry: false);
  }

  Future<dynamic> _postFormInternal(
    String path,
    Map<String, String> payload, {
    required bool isRetry,
  }) async {
    final openid = await _session.ensureAuthenticated(force: isRetry);
    if (openid == null || openid.isEmpty) {
      throw const AuthorizationException('校园卡授权失败，请重新登录后再试');
    }
    final Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>(
        '$_baseUrl$path',
        data: <String, String>{'openid': openid, ...payload},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: <String, String>{
            'User-Agent': _userAgent,
            'Accept': 'application/json, text/javascript, */*; q=0.01',
            'Accept-Language': 'zh-CN,zh;q=0.9',
            'X-Requested-With': 'XMLHttpRequest',
            'Referer': '$_baseUrl$_refererPath?openid=$openid',
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );
    } on DioException catch (e, st) {
      throw NetworkFailureException(
        '网络请求失败 ($path): ${e.message ?? e.type.name}',
        e.response?.statusCode?.toString(),
        e,
        st,
      );
    }

    dynamic data = response.data;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } catch (_) {
        // 非 JSON 字符串：若命中会话过期标记走重登，否则由解析层统一报格式异常。
      }
    }

    final text = data?.toString() ?? '';
    if (text.isNotEmpty && _sessionExpiredMarkers.any(text.contains)) {
      if (!isRetry) {
        return _postFormInternal(path, payload, isRetry: true);
      }
      throw const SessionExpiredException('校园卡会话已过期，请重新登录后重试');
    }
    return data;
  }

  static Map<String, dynamic> _extractResultData(dynamic data) {
    var payload = data;
    if (payload is String) {
      try {
        payload = jsonDecode(payload);
      } catch (_) {
        // 交由下方类型校验统一报错。
      }
    }
    if (payload is! Map) {
      throw const UpstreamChangedException('服务器返回格式异常，请稍后重试');
    }

    if (payload['success'] == false || payload['success'] == 'false') {
      final message = (payload['message'] ?? payload['msg'] ?? '').toString();
      throw CampusException(
        message.isNotEmpty ? message : '请求失败，请稍后重试',
      );
    }

    final result = payload['resultData'];
    if (result is Map) return Map<String, dynamic>.from(result);
    if (result is String && result.isNotEmpty) {
      try {
        final parsed = jsonDecode(result);
        if (parsed is Map) return Map<String, dynamic>.from(parsed);
      } catch (_) {
        // 非 JSON 字符串时走下方兜底。
      }
    }
    return Map<String, dynamic>.from(payload);
  }

  static HotWaterValveResult _parseOpenValve(
    dynamic data, {
    required String fallbackPoscode,
  }) {
    final result = _extractResultData(data);
    final code = (result['returncode'] ?? '').toString();
    if (code != 'SUCCESS') {
      final message =
          (result['returnmsg'] ?? result['message'] ?? '').toString();
      final cmdrecno = (result['cmdrecno'] ?? '').toString();
      final type = _classifyOpenFailure(cmdrecno, message);
      throw HotWaterValveException(
        type: type,
        message: _failureText(type, message),
        rawMessage: message,
        cmdrecno: cmdrecno,
      );
    }
    final poscode = (result['poscode'] ?? '').toString();
    final posname = (result['posname'] ?? '').toString();
    return HotWaterValveResult(
      poscode: poscode.isNotEmpty ? poscode : fallbackPoscode,
      posname: posname,
    );
  }

  static void _parseEndUse(dynamic data) {
    final result = _extractResultData(data);
    final code = (result['returncode'] ?? '').toString();
    if (code != 'SUCCESS') {
      final message =
          (result['returnmsg'] ?? result['message'] ?? '').toString();
      throw CampusException(
        message.isNotEmpty ? message : '结束使用失败，请稍后重试',
      );
    }
  }

  /// 后台失败码：`-1` = 采集服务未启动；`9` = 设备正在被使用。
  static HotWaterValveError _classifyOpenFailure(
    String cmdrecno,
    String message,
  ) {
    if (cmdrecno == '-1') return HotWaterValveError.offline;
    if (cmdrecno == '9') return HotWaterValveError.busy;

    if (message.contains('使用') ||
        message.contains('占用') ||
        message.contains('有人')) {
      return HotWaterValveError.busy;
    }

    const offlineHints = [
      '离线',
      '掉线',
      '不在线',
      '未启动',
      '采集',
      '故障',
      '超时',
      '连接',
      '无响应',
      '通讯',
    ];
    if (offlineHints.any(message.contains)) {
      return HotWaterValveError.offline;
    }
    return HotWaterValveError.unknown;
  }

  static String _failureText(HotWaterValveError type, String message) {
    switch (type) {
      case HotWaterValveError.busy:
        return '该设备正在被使用，请稍后再试或换一台设备';
      case HotWaterValveError.offline:
        return '设备掉线或学校采集服务异常，与你的操作无关，请稍后重试';
      case HotWaterValveError.unknown:
        return message.isNotEmpty ? message : '开阀失败，请检查设备号后重试';
    }
  }
}

/// 从二维码/链接文本中提取 6 位设备号。
String? extractHotWaterPoscode(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final param = RegExp(r'poscode[=:]\s*([0-9]{6})').firstMatch(text);
  if (param != null) return param.group(1);
  final six = RegExp(r'\b([0-9]{6})\b').firstMatch(text);
  if (six != null) return six.group(1);
  final any = RegExp(r'[0-9]{6}').firstMatch(text);
  return any?.group(0);
}
