import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tools/arch_rules.dart';
import '../tools/architecture_allow.dart';

void main() {
  group('arch_rules 假文件单测', () {
    test('同 feature 内 import 不违规', () {
      final v = analyzeAll({
        'lib/features/home/home_page.dart':
            "import 'home_page_state.dart';\nimport 'package:nongda/features/home/home_shell.dart';\n",
      });
      expect(v, isEmpty);
    });

    test('import core/theme/widgets/app 与外部包不违规', () {
      final v = analyzeAll({
        'lib/features/home/home_page.dart': '''
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/theme/app_theme.dart';
import 'package:nongda/widgets/x.dart';
import '../../core/telemetry.dart';
''',
      });
      expect(v, isEmpty);
    });

    test('跨 feature import 未登记 → 报 cross-feature，行号准确', () {
      final v = analyzeAll({
        'lib/features/home/home_page.dart': '''
// 注释不算
import 'package:flutter/material.dart';
import 'package:nongda/features/todo/todo_page.dart';
''',
      });
      expect(v, hasLength(1));
      expect(v.single.kind, 'cross-feature');
      expect(v.single.file, 'lib/features/home/home_page.dart');
      expect(v.single.line, 3);
      expect(v.single.message, contains('features/home -> features/todo'));
    });

    test('跨 feature import 已登记白名单 → 通过', () {
      final files = {
        'lib/features/home/home_page.dart':
            "import 'package:nongda/features/todo/todo_page.dart';\n",
      };
      expect(analyzeAll(files), hasLength(1));
      expect(analyzeAll(files, allow: {'home -> todo'}), isEmpty);
      // 白名单只放行登记的那一对，方向相反不放行
      expect(analyzeAll({
        'lib/features/todo/todo_page.dart':
            "import 'package:nongda/features/home/home_page.dart';\n",
      }, allow: {'home -> todo'}), hasLength(1));
    });

    test('相对路径跨 feature import → 报违规', () {
      final v = analyzeAll({
        'lib/features/home/home_shell.dart':
            "import '../todo/todo_page.dart';\nimport '../../core/ui.dart';\n",
      });
      expect(v, hasLength(1));
      expect(v.single.line, 1);
      expect(v.single.message, contains('features/home -> features/todo'));
    });

    test('export 跨 feature 同样计入', () {
      final v = analyzeAll({
        'lib/features/home/home_page.dart':
            "export '../todo/todo_page.dart';\n",
      });
      expect(v, hasLength(1));
      expect(v.single.kind, 'cross-feature');
    });

    test('package:nongda_core/src/ 直接 import → 报 core-src', () {
      final v = analyzeAll({
        'lib/features/scores/scores_page.dart': '''
import 'package:nongda_core/nongda_core.dart';
import 'package:nongda_core/src/models/score_model.dart';
''',
      });
      expect(v, hasLength(1));
      expect(v.single.kind, 'core-src');
      expect(v.single.line, 2);
    });

    test('相对路径落入 nongda_core lib/src 也报 core-src', () {
      final v = analyzeAll({
        'lib/core/campus_controller.dart':
            "import '../../third_party/nongda_core/lib/src/bootstrap/campus_api.dart';\n",
      });
      expect(v, hasLength(1));
      expect(v.single.kind, 'core-src');
    });

    test('nongda_core 顶层导出不违规', () {
      final v = analyzeAll({
        'lib/features/scores/scores_page.dart':
            "import 'package:nongda_core/nongda_core.dart';\n",
      });
      expect(v, isEmpty);
    });

    test('条件 import 的备选 URI 也检查，行号取指令起始行', () {
      final v = analyzeAll({
        'lib/core/campus_controller.dart': '''
import 'stub.dart'
    if (dart.library.io) 'package:nongda_core/src/bootstrap/campus_api.dart';
''',
      });
      expect(v, hasLength(1));
      expect(v.single.kind, 'core-src');
      expect(v.single.line, 1);
    });
  });

  group('真实仓库边界', () {
    test('白名单 key 格式合法且不重复', () {
      final re = RegExp(r'^[a-z0-9_]+ -> [a-z0-9_]+$');
      expect(kCrossFeatureAllow, isNotEmpty);
      for (final entry in kCrossFeatureAllow) {
        expect(re.hasMatch(entry), isTrue, reason: '非法白名单 key：$entry');
      }
      expect(kCrossFeatureAllow.length, kCrossFeatureAllow.toSet().length);
    });

    test('lib/**/*.dart 无未登记违规', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue, reason: '请在仓库根目录运行 flutter test');
      final files = <String, String>{};
      for (final e in libDir.listSync(recursive: true, followLinks: false)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        files[e.path.replaceAll('\\', '/')] = e.readAsStringSync();
      }
      expect(files.length, greaterThan(80));
      final violations = analyzeAll(files, allow: kCrossFeatureAllow);
      expect(violations, isEmpty, reason: violations.join('\n'));
    });
  });
}
