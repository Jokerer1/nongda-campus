import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/app_info.dart';
import 'package:nongda/core/update_service.dart';

Map<String, dynamic> _gh({int code = 999999}) => <String, dynamic>{
      'versionName': '9.9.9',
      'versionCode': code,
      'size': 123,
      'sha256': 'AB',
      'downloadUrl':
          'https://github.com/Jokerer1/nongda-downloads/releases/download/v9.9.9/x.apk',
      'notes': ['改了 A', '修了 B'],
      'publishedAt': '2026-12-15T13:18:00Z',
    };

void main() {
  test('GitHub latest.json：版本更高则提示更新，下载地址走 downloadUrl', () {
    final info = UpdateService.versionInfoFromGithub(_gh());
    expect(info.hasUpdate, true);
    expect(info.versionName, '9.9.9');
    expect(info.apkUrl, contains('github.com/Jokerer1/nongda-downloads'));
    expect(info.changelog, ['改了 A', '修了 B']);
    expect(info.sha256, 'ab');
    expect(info.mandatory, false);
  });

  test('GitHub latest.json：版本相同不提示更新', () {
    final info = UpdateService.versionInfoFromGithub(
      _gh(code: AppInfo.versionCode),
    );
    expect(info.hasUpdate, false);
  });

  test('GitHub latest.json：缺 downloadUrl 时回退 latestUrl', () {
    final m = _gh()
      ..remove('downloadUrl')
      ..['latestUrl'] = 'https://x/y.apk';
    expect(UpdateService.versionInfoFromGithub(m).apkUrl, 'https://x/y.apk');
  });
}
