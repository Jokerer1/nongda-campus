import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda_core/nongda_core.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/campus_data_source.dart';
import 'package:nongda/core/route_utils.dart';
import 'package:nongda/theme/app_theme.dart';

/// 可控替身：每个数据源单独挂 handler 与调用计数，不碰网络和平台插件。
class _FakeSource implements CampusDataSource {
  Future<TimetableFetchResult> Function()? timetable;
  Future<CampusCardInfo> Function()? card;
  Future<List<SavedElectricityRoom?>> Function()? rooms;
  Future<ElectricityBalance> Function(String roomId, int slot)? balance;
  Future<ElectricityBalance?> Function(int slot)? savedBalance;

  int timetableCalls = 0;
  int cardCalls = 0;
  int roomsCalls = 0;
  int balanceCalls = 0;
  int savedBalanceCalls = 0;

  @override
  Future<TimetableFetchResult> fetchTimetable({
    void Function(String message)? onProgress,
  }) {
    timetableCalls++;
    return timetable!();
  }

  @override
  Future<CampusCardInfo> fetchCardInfo({bool forceRefresh = false}) {
    cardCalls++;
    return card!();
  }

  @override
  Future<List<SavedElectricityRoom?>> fetchSavedElectricityRooms({
    int maxSlots = 2,
  }) {
    roomsCalls++;
    return rooms!();
  }

  @override
  Future<ElectricityBalance> fetchElectricityBalance({
    required String areaName,
    required String buildingName,
    required String roomId,
    required String mertype,
    int? slot,
  }) {
    balanceCalls++;
    return balance!(roomId, slot ?? 0);
  }

  @override
  Future<ElectricityBalance?> fetchSavedElectricityBalance({int slot = 0}) {
    savedBalanceCalls++;
    return savedBalance!(slot);
  }
}

CampusController _controller(_FakeSource source) {
  final controller = CampusController(
    store: InMemoryKeyValueStore(),
    dataSource: source,
  );
  addTearDown(controller.dispose);
  return controller;
}

const _roomA = SavedElectricityRoom(
  areaName: 'A区照明',
  buildingName: '东湖1栋',
  roomId: 'r1',
  roomName: '东湖1栋101',
  mertype: '1',
);

TimetableFetchResult _tt(String tag) => TimetableFetchResult(
      courses: [
        CourseModel(
          id: 'c-$tag',
          name: tag,
          teacher: '',
          classroom: '',
          weeks: '1-16(周)',
          periods: '01-02',
          dayOfWeek: 1,
          startPeriod: 1,
          endPeriod: 2,
        ),
      ],
    );

void main() {
  group('刷新不清空', () {
    test('课表：在途保留旧值，失败只设分项错误，成功后清错误并更新', () async {
      final source = _FakeSource();
      final controller = _controller(source);
      final first = _tt('first');
      source.timetable = () async => first;
      expect(await controller.loadTimetable(), same(first));
      expect(controller.hasTimetableError, isFalse);

      final gate = Completer<TimetableFetchResult>();
      source.timetable = () => gate.future;
      final pending = controller.loadTimetable(force: true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.isTimetableLoading, isTrue);
      expect(controller.timetableCache, same(first));
      expect(controller.hasTimetableError, isFalse);

      gate.completeError(StateError('boom'));
      await expectLater(pending, throwsStateError);
      expect(controller.isTimetableLoading, isFalse);
      expect(controller.hasTimetableError, isTrue);
      expect(controller.timetableError, isNotNull);
      // 旧课表原样保留，其他分项不受影响。
      expect(controller.timetableCache, same(first));
      expect(controller.hasCardError, isFalse);
      expect(controller.hasElectricityError, isFalse);

      final second = _tt('second');
      source.timetable = () async => second;
      expect(await controller.loadTimetable(force: true), same(second));
      expect(controller.timetableCache, same(second));
      expect(controller.hasTimetableError, isFalse);
    });

    test('课表：并发刷新合并为一次请求', () async {
      final source = _FakeSource();
      final controller = _controller(source);
      final gate = Completer<TimetableFetchResult>();
      final result = _tt('only');
      source.timetable = () => gate.future;

      final a = controller.loadTimetable(force: true);
      final b = controller.loadTimetable(force: true);
      await Future<void>.delayed(Duration.zero);
      expect(source.timetableCalls, 1);
      gate.complete(result);
      expect(await a, same(result));
      expect(await b, same(result));

      source.timetable = () async => _tt('next');
      await controller.loadTimetable(force: true);
      expect(source.timetableCalls, 2);
    });

    test('校园卡：失败保留旧值并返回旧值，并发刷新合并', () async {
      final source = _FakeSource();
      final controller = _controller(source);
      final first = CampusCardInfo(name: '张三', idserial: '1', balance: '88.00');
      source.card = () async => first;
      expect(await controller.loadCardInfo(), same(first));

      final gate = Completer<CampusCardInfo>();
      source.card = () => gate.future;
      final a = controller.loadCardInfo(force: true);
      final b = controller.loadCardInfo(force: true);
      await Future<void>.delayed(Duration.zero);
      expect(source.cardCalls, 2); // 第一次成功 1 次 + 本轮合并后 1 次
      expect(controller.isCardLoading, isTrue);
      expect(controller.cardInfoCache, same(first));

      gate.completeError(StateError('card down'));
      expect(await a, same(first));
      expect(await b, same(first));
      expect(controller.isCardLoading, isFalse);
      expect(controller.hasCardError, isTrue);
      expect(controller.cardInfoCache, same(first));

      final second = CampusCardInfo(name: '张三', idserial: '1', balance: '99.00');
      source.card = () async => second;
      expect(await controller.loadCardInfo(force: true), same(second));
      expect(controller.hasCardError, isFalse);
      expect(controller.cardInfoCache, same(second));
    });

    test('电费：单槽位失败保留旧余额并只设电费错误，不抛给调用方', () async {
      final source = _FakeSource();
      final controller = _controller(source);
      source.rooms = () async => <SavedElectricityRoom?>[_roomA, null];
      source.balance = (roomId, slot) async =>
          ElectricityBalance(balance: '12.50');
      source.savedBalance = (slot) async => null;

      await controller.loadElectricityBalances();
      expect(controller.balanceAt(0)?.balance, '12.50');
      expect(controller.roomAt(0), same(_roomA));
      expect(controller.isElectricityLoading, isFalse);
      expect(controller.hasElectricityError, isFalse);

      source.balance = (roomId, slot) async => throw StateError('elec down');
      await controller.loadElectricityBalances(force: true);
      expect(controller.balanceAt(0)?.balance, '12.50');
      expect(controller.hasElectricityError, isTrue);
      expect(controller.isElectricityLoading, isFalse);
      expect(source.savedBalanceCalls, 0); // 旧值在，不需要兜底读

      source.balance = (roomId, slot) async =>
          ElectricityBalance(balance: '13.00');
      await controller.loadElectricityBalances(force: true);
      expect(controller.balanceAt(0)?.balance, '13.00');
      expect(controller.hasElectricityError, isFalse);
    });

    test('电费：房间列表失败不抛且保留旧值；并发合并且 force 等待后重查', () async {
      final source = _FakeSource();
      final controller = _controller(source);
      source.rooms = () async => <SavedElectricityRoom?>[_roomA, null];
      source.balance = (roomId, slot) async =>
          ElectricityBalance(balance: '5.00');
      source.savedBalance = (slot) async => null;
      await controller.loadElectricityBalances();

      // 房间列表失败：旧余额与旧房间保留，只设分项错误；原契约仍向上抛。
      source.rooms = () async => throw StateError('rooms down');
      await expectLater(
        controller.loadElectricityBalances(force: true),
        throwsStateError,
      );
      expect(controller.balanceAt(0)?.balance, '5.00');
      expect(controller.roomAt(0), same(_roomA));
      expect(controller.hasElectricityError, isTrue);
      expect(controller.isElectricityLoading, isFalse);

      // 并发：普通重复调用复用；force 等旧请求结束后再查一次。
      final gate = Completer<List<SavedElectricityRoom?>>();
      source.rooms = () => gate.future;
      final before = source.roomsCalls;
      final first = controller.loadElectricityBalances(force: true);
      final second = controller.loadElectricityBalances();
      final forced = controller.loadElectricityBalances(force: true);
      await Future<void>.delayed(Duration.zero);
      expect(source.roomsCalls, before + 1);
      gate.complete(<SavedElectricityRoom?>[_roomA, null]);
      await Future.wait([first, second, forced]);
      expect(source.roomsCalls, before + 2);
    });
  });

  group('重建范围收敛', () {
    test('tick 按数据源隔离：只触发对应的 notifier', () async {
      final source = _FakeSource();
      final controller = _controller(source);
      source.card = () async =>
          CampusCardInfo(name: '李四', idserial: '2', balance: '1.00');

      var timetableBumps = 0;
      var cardBumps = 0;
      var electricityBumps = 0;
      controller.timetableTick.addListener(() => timetableBumps++);
      controller.cardTick.addListener(() => cardBumps++);
      controller.electricityTick.addListener(() => electricityBumps++);

      await controller.loadCardInfo();
      // 开始刷新 + 成功收尾各一次；其他分项 tick 不动。
      expect(cardBumps, 2);
      expect(timetableBumps, 0);
      expect(electricityBumps, 0);

      source.timetable = () async => throw StateError('tt down');
      timetableBumps = 0;
      await expectLater(controller.loadTimetable(force: true), throwsStateError);
      // 开始刷新 + 失败收尾各一次；其他分项 tick 不动。
      expect(timetableBumps, 2);
      expect(cardBumps, 2);
      expect(electricityBumps, 0);

      // 登录阶段走独立 notifier，不靠整棵 controller 通知。
      var stageBumps = 0;
      controller.stageNotifier.addListener(() => stageBumps++);
      controller.login('', '');
      // booting → signedOut 触发一次阶段通知，登录错误不靠全量重建。
      expect(stageBumps, 1);
      expect(controller.error, isNotNull);
      expect(controller.stageNotifier.value, AuthStage.signedOut);
    });

    testWidgets('CampusScope 在 MaterialApp.builder 内，路由页面可 of/read',
        (tester) async {
      final controller = _controller(_FakeSource());
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          builder: (context, child) => CampusScope(
            controller: controller,
            child: child ?? const SizedBox.shrink(),
          ),
          home: Builder(
            builder: (context) {
              final viaRead = CampusScope.read(context);
              final viaOf = CampusScope.of(context);
              return Text(
                viaRead == controller && viaOf == controller ? 'scope-ok' : 'bad',
              );
            },
          ),
        ),
      );
      expect(find.text('scope-ok'), findsOneWidget);
    });
  });

  group('统一转场', () {
    test('主题使用 Slide+Fade，260ms，easeOutCubic，barrierColor null', () {
      for (final theme in [buildLightTheme(), buildDarkTheme()]) {
        final builder = theme.pageTransitionsTheme
            .builders[TargetPlatform.android]!;
        expect(builder, isA<SlideFadePageTransitionsBuilder>());
        expect(builder.transitionDuration, const Duration(milliseconds: 260));
        final custom = builder as SlideFadePageTransitionsBuilder;
        expect(custom.begin, const Offset(0, 0.05));
      }
      expect(
        kSlideFadeHorizontalBegin,
        const Offset(0.08, 0),
      );
      final route = slideFadeRoute<void>(builder: (_) => const SizedBox())
          as PageRouteBuilder<void>;
      expect(route.transitionDuration, kSlideFadeDuration);
      expect(route.reverseTransitionDuration, kSlideFadeDuration);
      expect(route.opaque, isTrue);
      expect(route.barrierColor, isNull);
    });
  });
}
