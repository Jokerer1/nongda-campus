import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/webvpn_convert.dart';

const _prefix = '77777776706e69737468656265737421';

void main() {
  group('wengineHostHex 与离线常量对照', () {
    const vectors = <String, String>{
      'sso.hunau.edu.cn': '0e03473ff678aae237e91e44aaddcc6d',
      'sam.hunau.edu.cn': '0e11453ff678aae237e91e44aaddcc6d',
      'portal.hunau.edu.cn': '0d1f5a65ff61eaeb37a91a55f196cb76ec58c7',
      'ehall.hunau.edu.cn': '1818497df223acf62ca60e0eba97da2dbbf6',
      'jwxt.hunau.edu.cn': '17075065b065b1ed23b25545bb868160e0',
      '10.0.0.11': '4c400621b03deab273',
      '10.0.0.11:8080': '4c400621b03deab273fd4310e7c3',
    };
    vectors.forEach((host, expectHex) {
      test(host, () {
        expect(wengineHostHex(host), _prefix + expectHex);
      });
    });
  });

  group('webvpnConvertUrl', () {
    test('https 链接保留路径与查询串', () {
      final hex = wengineHostHex('sam.hunau.edu.cn');
      expect(
        webvpnConvertUrl('https://sam.hunau.edu.cn/selfservice/?a=1'),
        'https://webvpn.hunau.edu.cn/https/$hex/selfservice/?a=1',
      );
    });

    test('http 链接用 http 回源', () {
      final hex = wengineHostHex('10.0.0.11:8080');
      expect(
        webvpnConvertUrl('http://10.0.0.11:8080/login'),
        'https://webvpn.hunau.edu.cn/http/$hex/login',
      );
    });

    test('裸域名按 https 处理', () {
      expect(
        webvpnConvertUrl('portal.hunau.edu.cn/index'),
        contains('/https/${wengineHostHex('portal.hunau.edu.cn')}/index'),
      );
    });

    test('已经是 webvpn 链接原样返回', () {
      const u = 'https://webvpn.hunau.edu.cn/https/abc/x';
      expect(webvpnConvertUrl(u), u);
    });

    test('空串返回 null', () {
      expect(webvpnConvertUrl('  '), isNull);
    });
  });

  test('isHunauHost', () {
    expect(isHunauHost('https://portal.hunau.edu.cn/x'), isTrue);
    expect(isHunauHost('portal.hunau.edu.cn'), isTrue);
    expect(isHunauHost('https://example.com'), isFalse);
  });
}
