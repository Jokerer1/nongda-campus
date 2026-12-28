import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/features/finpay/finpay_page.dart';

void main() {
  group('isAllowedFinpayAuthorizeUrl', () {
    test('allows HTTPS chaoxing and hunau hosts', () {
      expect(
        isAllowedFinpayAuthorizeUrl(
          'https://auth.chaoxing.com/connect/oauth2/authorize?appid=123',
        ),
        isTrue,
      );
      expect(
        isAllowedFinpayAuthorizeUrl(kFinpayAuthorizeUrl),
        isTrue,
      );
      expect(
        isAllowedFinpayAuthorizeUrl(
          'https://fin-serv1.hunau.edu.cn/cx/casLogin?code=abc',
        ),
        isTrue,
      );
    });

    test('rejects HTTP, lookalike domains, and empty strings', () {
      expect(
        isAllowedFinpayAuthorizeUrl(
          'http://auth.chaoxing.com/connect/oauth2/authorize',
        ),
        isFalse,
      );
      expect(
        isAllowedFinpayAuthorizeUrl('https://evil-chaoxing.com/phish'),
        isFalse,
      );
      expect(
        isAllowedFinpayAuthorizeUrl('https://fufubot.xyz/nongda/api/finpay'),
        isFalse,
      );
      expect(isAllowedFinpayAuthorizeUrl(''), isFalse);
    });
  });

  group('isAllowedFinpayTargetUrl', () {
    test('allows HTTPS hunau middle_page URL with token', () {
      expect(
        isAllowedFinpayTargetUrl(
          'https://fin-serv1.hunau.edu.cn/mobile/#/middle_page?token=abc&idserial=1',
        ),
        isTrue,
      );
    });

    test('rejects non-hunau host or missing token', () {
      expect(
        isAllowedFinpayTargetUrl(
          'https://example.com/mobile/#/middle_page?token=abc',
        ),
        isFalse,
      );
      expect(
        isAllowedFinpayTargetUrl(
          'http://fin-serv1.hunau.edu.cn/mobile/#/middle_page?token=abc',
        ),
        isFalse,
      );
      expect(
        isAllowedFinpayTargetUrl(
          'https://fin-serv1.hunau.edu.cn/mobile/#/home',
        ),
        isFalse,
      );
    });
  });
}
