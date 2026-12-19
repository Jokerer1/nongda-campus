import 'package:nongda_core/nongda_core.dart';

/// 把 SDK 异常翻译成用户读得懂的一句话。
/// 这里的每个分支都对应源码里一条明确写死的失败路径，不是猜的。
String humanize(Object error) {
  if (error is AuthException) {
    return switch (error.code) {
      'cims_init_missing' => '学校 SSO 登录页结构变了，SDK 的解析规则需要更新',
      'cims_sm2_unsupported' => '学校启用了国密（SM2）登录算法，当前只实现了 RSA',
      'cims_mfa_required' => '这个账号触发了二次验证，暂不支持',
      'cims_policy_rejected' => '学校登录策略校验未通过，请先在浏览器登录一次',
      'redirect_resubmit_blocked' => '门户跳转被拦截，稍后重试或先在浏览器进入一次',
      _ => error.message.isEmpty ? '登录失败' : '登录失败：${error.message}',
    };
  }
  if (error is SessionExpiredException) {
    final detail = error.message.trim();
    return detail.isEmpty ? '登录状态已失效，请重新登录' : detail;
  }
  if (error is NetworkFailureException) return '网络不通，检查是否连上了校园网';
  if (error is UpstreamChangedException) return '学校接口返回格式变了（${error.code ?? '未知'}）';
  if (error is CampusException) {
    return error.message.isEmpty ? '出错了' : error.message;
  }
  // 兜底：任何没被上面的分支翻译掉的异常（典型是 Dio 的原文），
  // 截断到一句话，别把整屏英文堆栈糊到用户脸上。
  final raw = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (raw.isEmpty) return '出错了，请稍后重试';
  return raw.length <= 90 ? raw : '${raw.substring(0, 90)}…';
}
