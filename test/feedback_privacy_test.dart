import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/feedback_service.dart';

void main() {
  group('FeedbackService.buildPayload', () {
    test('omits studentId and name by default', () {
      final payload = FeedbackService.buildPayload(
        title: '课表报错',
        description: '加载失败',
        studentId: '20230001',
        name: '张三',
        rawLog: 'GET /test?token=secret123',
      );
      expect(payload['studentId'], isEmpty);
      expect(payload['name'], isEmpty);
      expect(payload['log'], isNot(contains('secret123')));
      expect(payload['log'], contains('token=[REDACTED]'));
    });

    test('includes studentId and name only when attachIdentity is true', () {
      final payload = FeedbackService.buildPayload(
        title: '课表报错',
        description: '加载失败',
        studentId: '20230001',
        name: '张三',
        attachIdentity: true,
        attachLogs: false,
      );
      expect(payload['studentId'], '20230001');
      expect(payload['name'], '张三');
      expect(payload['log'], isEmpty);
    });
  });
}
