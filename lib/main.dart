import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import 'app.dart';
import 'core/app_info.dart';
import 'core/crash_reporter.dart';

void main() {
  AppStart.startedAt = DateTime.now();
  WidgetsFlutterBinding.ensureInitialized();
  runZonedGuarded(
    () {
      // 保留 Flutter 原有错误呈现，同时写日志/入崩溃队列。
      FlutterError.onError = (details) {
        FlutterError.presentError(details);
        CrashReporter.record(
          details.exceptionAsString(),
          details.stack?.toString() ?? '',
          context: 'flutter_error',
        );
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        CrashReporter.record(
          error.toString(),
          stack.toString(),
          context: 'platform',
        );
        return true;
      };
      runApp(const NongdaApp());
    },
    (error, stack) {
      CrashReporter.record(
        error.toString(),
        stack.toString(),
        context: 'zone',
      );
    },
  );
}
