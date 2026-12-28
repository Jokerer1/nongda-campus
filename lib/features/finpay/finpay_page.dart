import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'package:nongda/app.dart';
import 'package:nongda/core/log_redactor.dart';
import 'package:nongda/core/ui.dart';
import 'package:nongda/features/webapp/webapp_page.dart';

/// 校验缴费大厅 OAuth 授权地址：必须为 HTTPS 且限定在超星或农大域名。
bool isAllowedFinpayAuthorizeUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return false;
  return host == 'auth.chaoxing.com' ||
      host.endsWith('.chaoxing.com') ||
      host == 'hunau.edu.cn' ||
      host.endsWith('.hunau.edu.cn');
}

/// 校验换票后的缴费大厅目标地址：必须为 HTTPS、农大域名且含 middle_page 与 token。
bool isAllowedFinpayTargetUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
  final host = uri.host.toLowerCase();
  if (host != 'fin-serv1.hunau.edu.cn' && !host.endsWith('.hunau.edu.cn')) {
    return false;
  }
  return raw.contains('middle_page') && raw.contains('token=');
}

/// 校园网充值（智慧湘农同款：缴费大厅 → 学生网费）。
///
/// 打开方式与智慧湘农一致：
///   auth.chaoxing.com 的 OAuth 授权（带 App 已登录的超星 cookie）
///   → 302 回 fin-serv1.hunau.edu.cn/cx/casLogin?code=…&state=…
///   → 302 到 /mobile/#/middle_page?token=<新 JWT>&idserial=<学号>
/// 然后在 WebView 里打开 middle_page，移动端把 token 换成
/// datalook_reimbursement_token cookie 并进缴费大厅首页。
///
/// 不再手工抓 token：每次进页面现换一张，24 小时内有效。
class FinPayPage extends StatefulWidget {
  const FinPayPage({super.key});

  @override
  State<FinPayPage> createState() => _FinPayPageState();
}

class _FinPayPageState extends State<FinPayPage> {
  /// 不再硬编码闭源第三方后端 fufubot.xyz；如需自建可编译时传入：
  /// `--dart-define=FINPAY_AUTHORIZE_URL=https://your-host/api/finpay/authorize`
  static const _authorizeEndpoint = String.fromEnvironment(
    'FINPAY_AUTHORIZE_URL',
  );
  static const _unconfiguredMessage =
      '已移除默认闭源第三方授权服务（fufubot.xyz）。\n'
      '请通过智慧湘农或官方缴费大厅充值，或在构建时配置 --dart-define=FINPAY_AUTHORIZE_URL=...。';
  static const _authorizeFailedMessage = '授权地址获取失败或域名未通过校验，请检查网络与配置后重试';

  String? _target;
  String? _error;

  /// 向自建服务端请求 OAuth 授权地址；未配置、网络错误、非 200、ok!=true 或域名非法都返回 null。
  Future<String?> _fetchAuthorizeUrl(Dio dio, List<String> trail) async {
    if (_authorizeEndpoint.trim().isEmpty) {
      trail.add('authorize api: unconfigured');
      return null;
    }
    try {
      final r = await dio
          .get<dynamic>(
            _authorizeEndpoint.trim(),
            options: Options(
              receiveTimeout: const Duration(seconds: 10),
              sendTimeout: const Duration(seconds: 10),
              responseType: ResponseType.json,
            ),
          )
          .timeout(const Duration(seconds: 10));
      final data = r.data;
      if (r.statusCode != 200 || data is! Map) {
        trail.add('authorize api: invalid response (${r.statusCode})');
        return null;
      }
      if (data['ok'] != true) {
        trail.add('authorize api: ok=false');
        return null;
      }
      final url = data['url'];
      if (url is! String || url.trim().isEmpty) {
        trail.add('authorize api: empty url');
        return null;
      }
      final trimmed = url.trim();
      if (!isAllowedFinpayAuthorizeUrl(trimmed)) {
        trail.add('authorize api: disallowed host');
        return null;
      }
      return trimmed;
    } catch (e) {
      trail.add('authorize api error: $e');
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _exchange());
  }

  Future<void> _exchange() async {
    if (!mounted) return;
    setState(() {
      _target = null;
      _error = null;
    });
    final api = CampusScope.of(context).api;
    final dio = api.sessionDio.dio;
    final trail = <String>[];
    try {
      if (_authorizeEndpoint.trim().isEmpty) {
        if (mounted) {
          setState(() => _error = _unconfiguredMessage);
        }
        return;
      }
      // 乐观登录进来时 cookie jar 可能还没恢复，先确保登录态到位。
      await CampusScope.of(context).ensureAuthenticated();
      if (!mounted) return;
      final authorizeUrl = await _fetchAuthorizeUrl(dio, trail);
      if (!mounted) return;
      if (authorizeUrl == null) {
        await _log(trail.join('\n'));
        if (mounted) {
          setState(() => _error = _authorizeFailedMessage);
        }
        return;
      }
      trail.add('authorize api: ok');
      final ck = api.sessionDio.cookieJar.cookieHeaderFor(
        Uri.parse(authorizeUrl),
      );
      if (ck != null) {
        final names = ck
            .split(';')
            .map((e) => e.split('=').first.trim())
            .where((e) => e.isNotEmpty)
            .join(',');
        trail.add('cookie for auth.chaoxing.com: $names');
      } else {
        trail.add('cookie for auth.chaoxing.com: none');
      }
      final allCk = api.sessionDio.cookieJar.allCookies;
      trail.add(
        'jar: ${allCk.length} 条，chaoxing 域 '
        '${allCk.where((c) => c.domain.toLowerCase().contains('chaoxing')).length} 条',
      );
      var url = authorizeUrl;
      String? target;
      for (var hop = 0; hop < 12; hop++) {
        final r = await dio.get<dynamic>(
          url,
          options: Options(
            followRedirects: false,
            responseType: ResponseType.plain,
            validateStatus: (s) => s != null && s < 500,
          ),
        );
        final loc = r.headers.value('location') ?? '';
        final u = Uri.tryParse(url);
        trail.add(
          '$hop ${r.statusCode} ${u?.host ?? ''}${u?.path ?? ''} -> '
          '${loc.contains('token=') ? '…token=…' : loc}',
        );
        if (loc.isEmpty) {
          final body = '${r.data}';
          trail.add(
            '  body[${body.length}]: '
            '${body.length > 1200 ? body.substring(0, 1200) : body}',
          );
          break;
        }
        final next = Uri.parse(url).resolve(loc).toString();
        if (isAllowedFinpayTargetUrl(next)) {
          target = next;
          break;
        }
        url = next;
      }
      await _log(trail.join('\n'));
      if (!mounted) return;
      if (target != null) {
        setState(() => _target = target);
      } else {
        setState(() => _error = '自动换票没拿到 token（超星登录态可能过期）。\n重试一次，或退出后重新登录。');
      }
    } catch (e) {
      await _log('换取异常: $e');
      if (mounted) setState(() => _error = '自动换票失败：$e');
    }
  }

  Future<void> _log(String line) async {
    // 发布版不落盘：日志里带换取过程的 URL，只给调试构建用。
    if (!kDebugMode) return;
    try {
      final dir = await getExternalStorageDirectory();
      if (dir == null) return;
      await File('${dir.path}/finpay_debug.txt').writeAsString(
        '${DateTime.now().toIso8601String()} $_logText\n${redactSensitiveText(line)}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // 日志失败不影响使用。
    }
  }

  String get _logText => '';

  @override
  Widget build(BuildContext context) {
    final target = _target;
    if (target != null) {
      // 标题、casCookie、自动点「学生网费」等参数集中在 SiteRegistry('finpay')，
      // 入口地址是换票得到的，运行时传入。
      return WebAppPage.site('finpay', url: target);
    }
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: const Text('校园网充值')),
      body: error != null
          ? AsyncErrorView(message: error, onRetry: _exchange)
          : const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 14),
                  Text('正在换取校园网缴费链接…'),
                ],
              ),
            ),
    );
  }
}
