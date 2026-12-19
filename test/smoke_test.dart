import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/features/login/login_page.dart';
import 'package:nongda/features/timetable/timetable_page.dart';
import 'package:nongda/theme/app_theme.dart';

/// 冒烟测试：不联网、不碰平台插件，只确认 UI 树和纯逻辑能立住。
/// 真机行为（RSA 登录、课表解析）在设备上验证，这里不做假网络。
void main() {
  testWidgets('登录页渲染品牌、两个输入框和登录按钮', (tester) async {
    final controller = CampusController(store: InMemoryKeyValueStore());
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      CampusScope(
        controller: controller,
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const LoginPage(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('湖南农业大学'), findsOneWidget);
    expect(find.text('校园助手 · 个人版'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('登录'), findsOneWidget);
  });

  testWidgets('空表单点登录只给提示，不发请求', (tester) async {
    final controller = CampusController(store: InMemoryKeyValueStore());
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      CampusScope(
        controller: controller,
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const LoginPage(),
        ),
      ),
    );
    await tester.pump();

    // 未勾选协议时登录按钮不可用，点击不触发任何校验。
    await tester.tap(find.text('登录'));
    await tester.pump();
    expect(controller.error, isNull);

    // 勾选协议后再点登录，才走原有空表单校验。
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('登录'));
    await tester.pump();

    expect(controller.error, '学号和密码都要填');
    expect(controller.stage, AuthStage.signedOut);
  });

  testWidgets('登录页协议弹窗与忘记密码弹窗', (tester) async {
    final controller = CampusController(store: InMemoryKeyValueStore());
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      CampusScope(
        controller: controller,
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const LoginPage(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('我已阅读并同意'), findsOneWidget);
    expect(find.text('《用户协议》'), findsOneWidget);
    expect(find.text('《隐私政策》'), findsOneWidget);

    await tester.tap(find.text('《用户协议》'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('非官方'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.text('《隐私政策》'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('fufubot.xyz'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('忘记密码？'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('sso.hunau.edu.cn'), findsWidgets);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  test('课表周次解析支持区间、枚举与越界', () {
    expect(weekMatches('1-16(周)', 1), isTrue);
    expect(weekMatches('1-16(周)', 16), isTrue);
    expect(weekMatches('1-16(周)', 17), isFalse);
    expect(weekMatches('1-8,10-16(周)', 9), isFalse);
    expect(weekMatches('1-8,10-16(周)', 10), isTrue);
    expect(weekMatches('3(周)', 3), isTrue);
    expect(weekMatches('3(周)', 4), isFalse);
  });
}
