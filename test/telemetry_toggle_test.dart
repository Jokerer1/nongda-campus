import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/crash_reporter.dart';
import 'package:nongda/core/telemetry.dart';
import 'package:nongda_core/nongda_core.dart';

class _MemStore implements KeyValueStore {
  final Map<String, String> data = {};

  @override
  Future<void> remove(String key) async {
    data.remove(key);
  }

  @override
  Future<String?> getString(String key) async => data[key];

  @override
  Future<void> setString(String key, String value) async {
    data[key] = value;
  }
}

void main() {
  setUp(() {
    Telemetry.resetForTest();
    CrashReporter.resetForTest();
  });

  group('Telemetry opt-in toggle', () {
    test('defaults to disabled and ignores track() calls', () async {
      final store = _MemStore();
      expect(await Telemetry.loadEnabled(store), isFalse);
      expect(Telemetry.enabled, isFalse);

      Telemetry.track('app_open');
      expect(Telemetry.pendingCount, 0);
    });

    test('enabling persists preference and allows tracking; disabling clears queue', () async {
      final store = _MemStore();
      await Telemetry.setEnabled(true, store: store);
      expect(store.data[Telemetry.enabledKey], 'true');
      expect(Telemetry.enabled, isTrue);

      Telemetry.track('action', page: 'home', props: {'name': 'tap'});
      expect(Telemetry.pendingCount, 1);

      await Telemetry.setEnabled(false, store: store);
      expect(store.data[Telemetry.enabledKey], 'false');
      expect(Telemetry.enabled, isFalse);
      expect(Telemetry.pendingCount, 0);
    });
  });

  group('CrashReporter opt-in toggle', () {
    test('defaults to disabled and skips queuing crashes while still logging redacted text', () {
      expect(CrashReporter.reportingEnabled, isFalse);
      CrashReporter.record(
        'boom password=secret123',
        'trace TGC=TGT-999',
        context: 'test',
      );
      expect(CrashReporter.pendingCrashCount, 0);
      final logs = CrashReporter.recentLogs();
      expect(logs, isNot(contains('secret123')));
      expect(logs, isNot(contains('TGT-999')));
      expect(logs, contains('[REDACTED]'));
    });

    test('queues redacted crashes when enabled and clears queue when disabled', () async {
      await CrashReporter.setReportingEnabled(true);
      CrashReporter.record('fail token=abc', 'stack', context: 'test');
      expect(CrashReporter.pendingCrashCount, 1);

      await CrashReporter.setReportingEnabled(false);
      expect(CrashReporter.pendingCrashCount, 0);
    });
  });
}
