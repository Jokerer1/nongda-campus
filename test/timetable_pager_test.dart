import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/features/timetable/timetable_page.dart';
import 'package:nongda/theme/app_theme.dart';
import 'package:nongda_core/nongda_core.dart';

/// 用内存里的假课表替代网络拉取：不碰平台插件、不发请求。
class _TimetableController extends CampusController {
  _TimetableController(this.result) : super(store: InMemoryKeyValueStore());

  final TimetableFetchResult result;

  @override
  TimetableFetchResult? get timetableCache => result;

  @override
  bool get timetableFresh => true;

  @override
  Future<TimetableFetchResult> loadTimetable({
    bool force = false,
    void Function(String message)? onProgress,
  }) async =>
      result;
}

/// 以「今天是第 5 周」为准构造课表首周周一，避免测试依赖具体日期。
DateTime _firstMondayForWeek5() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final thisMonday = today.subtract(Duration(days: today.weekday - 1));
  return thisMonday.subtract(const Duration(days: 28));
}

const _math = CourseModel(
  id: 'c-math',
  name: '高等数学',
  teacher: '张老师',
  classroom: '一教101',
  weeks: '1-16(周)',
  periods: '01-02',
  dayOfWeek: 1,
  startPeriod: 1,
  endPeriod: 2,
);

Future<_TimetableController> _pumpPage(WidgetTester tester) async {
  final controller = _TimetableController(
    TimetableFetchResult(
      courses: const [_math],
      firstWeekMonday: _firstMondayForWeek5(),
      weeksFetched: 20,
    ),
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    CampusScope(
      controller: controller,
      child: MaterialApp(
        theme: buildLightTheme(),
        home: const TimetablePage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

PageController _pagerOf(WidgetTester tester) =>
    tester.widget<PageView>(find.byType(PageView)).controller!;

void main() {
  testWidgets('周视图：跟手位移露出相邻周，松手平滑落到下一周', (tester) async {
    await _pumpPage(tester);

    expect(find.text('第 5 周'), findsOneWidget);
    expect(find.text('高等数学'), findsOneWidget);
    final controller = _pagerOf(tester);
    expect(controller.page, 4.0);

    // 按住往左拖 120px（分多次移动，先越过拖动阈值）：页面跟着手指走，
    // 右侧下一周的课已经露出来。
    final gesture =
        await tester.startGesture(tester.getCenter(find.byType(PageView)));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-15, 0));
      await tester.pump();
    }
    final mid = controller.page!;
    expect(mid, greaterThan(4.0));
    expect(mid, lessThan(5.0));
    expect(find.text('高等数学'), findsNWidgets(2));

    // 继续拖过半页再松手（总位移含起始拖动阈值约 440px，超过半页 400px）：
    // 按阈值落到第 6 周，而不是瞬间跳变。
    for (var i = 0; i < 18; i++) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.page, 5.0);
    expect(find.text('第 6 周'), findsOneWidget);
  });

  testWidgets('周视图：顶栏箭头走同一段翻页动画', (tester) async {
    await _pumpPage(tester);
    final controller = _pagerOf(tester);
    expect(controller.page, 4.0);

    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final mid = controller.page!;
    expect(mid, greaterThan(4.0));
    expect(mid, lessThan(5.0));

    await tester.pumpAndSettle();
    expect(controller.page, 5.0);
    expect(find.text('第 6 周'), findsOneWidget);

    // 向左箭头同样平滑回到第 5 周。
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final back = controller.page!;
    expect(back, greaterThan(4.0));
    expect(back, lessThan(5.0));
    await tester.pumpAndSettle();
    expect(controller.page, 4.0);
    expect(find.text('第 5 周'), findsOneWidget);
  });

  testWidgets('日视图：滑过周日/周一自动跨周，回到今天平滑回位', (tester) async {
    await _pumpPage(tester);
    final now = DateTime.now();
    final todayWeek = 5;
    final todayIndex = (todayWeek - 1) * 7 + (now.weekday - 1);

    // 先在周视图往前滑一周（第 6 周），这样切到日视图会落在该周周一。
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('第 6 周'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.view_day_outlined));
    await tester.pumpAndSettle();
    var controller = _pagerOf(tester);
    expect(controller.page, 35.0); // 第 6 周周一
    expect(find.text('周一'), findsOneWidget);
    expect(find.text('第 6 周'), findsOneWidget);

    // 从周一往右滑：回到第 5 周周日，周次/星期/日期同步更新。
    await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    expect(controller.page, 34.0);
    expect(find.text('周日'), findsOneWidget);
    expect(find.text('第 5 周'), findsOneWidget);

    // 点「回到今天」：先看到中间帧（动画中），再落到今天那一页。
    await tester.tap(find.text('回到今天').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    final moving = controller.page!;
    expect(moving, isNot(closeTo(34.0, 0.01)));
    expect(moving, isNot(closeTo(todayIndex.toDouble(), 0.01)));
    await tester.pumpAndSettle();
    expect(controller.page, todayIndex.toDouble());
    expect(find.text('回到今天'), findsNothing);

    // 切回周视图：应该停在第 5 周，而不是跳回第 6 周或第 1 周。
    await tester.tap(find.byIcon(Icons.view_week_outlined));
    await tester.pumpAndSettle();
    controller = _pagerOf(tester);
    expect(controller.page, 4.0);
    expect(find.text('第 5 周'), findsOneWidget);
  });

  testWidgets('点击课程块仍能打开课程详情（原有交互不受影响）', (tester) async {
    await _pumpPage(tester);
    await tester.tap(find.text('高等数学'));
    await tester.pumpAndSettle();
    expect(find.text('课程颜色'), findsOneWidget);
  });
}
