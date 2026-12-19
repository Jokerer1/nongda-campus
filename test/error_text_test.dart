import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/error_text.dart';
import 'package:nongda_core/nongda_core.dart';

void main() {
  test('AuthException 按 code 翻译成可操作提示', () {
    expect(
      humanize(const AuthException('x', 'cims_init_missing')),
      '学校 SSO 登录页结构变了，SDK 的解析规则需要更新',
    );
    expect(
      humanize(const AuthException('x', 'cims_mfa_required')),
      '这个账号触发了二次验证，暂不支持',
    );
    expect(
      humanize(const AuthException('账号或密码错误', 'bad_credential')),
      '登录失败：账号或密码错误',
    );
  });

  test('SessionExpiredException 空消息使用兜底文案', () {
    expect(
      humanize(const SessionExpiredException('  ')),
      '登录状态已失效，请重新登录',
    );
    expect(
      humanize(const SessionExpiredException('会话过期了')),
      '会话过期了',
    );
  });

  test('网络与上游格式异常', () {
    expect(
      humanize(const NetworkFailureException()),
      '网络不通，检查是否连上了校园网',
    );
    expect(
      humanize(const UpstreamChangedException('x', 'score_shape')),
      '学校接口返回格式变了（score_shape）',
    );
    expect(
      humanize(const UpstreamChangedException()),
      '学校接口返回格式变了（未知）',
    );
  });

  test('CampusException 原文透传，空消息兜底', () {
    expect(humanize(const CampusException('教务系统维护中')), '教务系统维护中');
    expect(humanize(const CampusException('')), '出错了');
  });

  test('未知异常折叠空白并截断到 90 字符', () {
    expect(humanize(StateError('boom\n  here')), 'Bad state: boom here');
    final long = humanize(Exception('x' * 200));
    expect(long.length, 91);
    expect(long.endsWith('…'), true);
  });
}
