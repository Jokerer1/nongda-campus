import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/log_redactor.dart';

void main() {
  group('redactSensitiveText', () {
    test('redacts sensitive query parameters', () {
      const raw =
          'GET https://fin-serv1.hunau.edu.cn/mobile/#/middle_page?token=abc123&idserial=20230001&ok=1';
      final cleaned = redactSensitiveText(raw);
      expect(cleaned, contains('token=[REDACTED]'));
      expect(cleaned, contains('idserial=[REDACTED]'));
      expect(cleaned, contains('ok=1'));
      expect(cleaned, isNot(contains('abc123')));
      expect(cleaned, isNot(contains('20230001')));
    });

    test('redacts Authorization and Cookie headers', () {
      const raw =
          'Authorization: Bearer supersecretvalue\nCookie: TGC=TGT-999-xyz; JSESSIONID=abc\nstatus=500';
      final cleaned = redactSensitiveText(raw);
      expect(cleaned, contains('Authorization: [REDACTED]'));
      expect(cleaned, contains('Cookie: [REDACTED]'));
      expect(cleaned, contains('status=500'));
      expect(cleaned, isNot(contains('supersecretvalue')));
      expect(cleaned, isNot(contains('TGT-999-xyz')));
    });

    test('redacts TGC, JSESSIONID, JWT, and password key-value pairs', () {
      const jwt = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.'
          'eyJzdWIiOiIxMjM0NTY3ODkwIn0.'
          'dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U';
      final raw = 'login failed password=MySecret123 jwt=$jwt TGC=TGT-12345';
      final cleaned = redactSensitiveText(raw);
      expect(cleaned, isNot(contains('MySecret123')));
      expect(cleaned, isNot(contains('eyJhbGci')));
      expect(cleaned, isNot(contains('TGT-12345')));
      expect(cleaned, contains('[REDACTED]'));
      expect(cleaned, contains('[REDACTED_JWT]'));
    });

    test('preserves normal error text', () {
      const raw = 'DioException [connection timeout]: https://jwxt.hunau.edu.cn/';
      expect(redactSensitiveText(raw), equals(raw));
    });
  });
}
