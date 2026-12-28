import 'dart:async';

import 'package:flutter/material.dart';

import 'core/app_info.dart';
import 'core/campus_controller.dart';
import 'core/crash_reporter.dart';
import 'core/remote_config.dart';
import 'core/telemetry.dart';
import 'core/update_service.dart';
import 'features/home/home_shell.dart';
import 'features/login/login_page.dart';
import 'theme/app_theme.dart';

/// 把 [CampusController] 挂到 widget 树上，任何页面都能直接取用。
class CampusScope extends InheritedNotifier<CampusController> {
  const CampusScope({
    super.key,
    required CampusController controller,
    required super.child,
  }) : super(notifier: controller);

  static CampusController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<CampusScope>();
    assert(scope != null, 'CampusScope missing from the widget tree');
    return scope!.notifier!;
  }

  /// 只取实例，不建立依赖 —— 给已有局部订阅（ValueListenableBuilder/AnimatedBuilder）
  /// 或在异步回调里用的页面；不会因 notifyListeners 整页重建。
  static CampusController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<CampusScope>();
    assert(scope != null, 'CampusScope missing from the widget tree');
    return scope!.notifier!;
  }
}

class NongdaApp extends StatefulWidget {
  const NongdaApp({super.key});

  @override
  State<NongdaApp> createState() => _NongdaAppState();
}

class _NongdaAppState extends State<NongdaApp> with WidgetsBindingObserver {
  final _controller = CampusController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.loadUiPreferences();
    _controller.bootstrap();
    // 通知点击深链：订阅原生推来的 tab 请求，并取走冷启动挂起的目标。
    unawaited(_controller.initDeepLinks());
    // app_open：main() 开始到首帧回调的耗时。不依赖服务初始化完成，先入内存队列。
    // 统计/崩溃/公告/更新等服务放到首帧之后再初始化，避免它们的插件通道和
    // 磁盘读取跟 bootstrap 的本地缓存读取抢首帧时间。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Telemetry.track('app_open', props: {
        'coldMs': DateTime.now().difference(AppStart.startedAt).inMilliseconds,
      });
      unawaited(_initServices());
    });
  }

  /// 统计/崩溃/公告/更新服务初始化（异步，不阻塞首屏）。
  Future<void> _initServices() async {
    try {
      await AppInfo.init(_controller.store);
      final telemetryEnabled = await Telemetry.loadEnabled(_controller.store);
      await CrashReporter.setReportingEnabled(telemetryEnabled);
      await CrashReporter.init();
      await Telemetry.init(_controller.store);
      await RemoteConfig.instance.init(_controller.store);
      UpdateService.init(_controller.store);
    } catch (_) {
      // 启动辅助能力失败不影响主流程。
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(Telemetry.flush());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Telemetry.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '农大校园',
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      // CampusScope 放在 MaterialApp 之内、Navigator 之上：controller 的任何
      // notifyListeners 只重建依赖它的页面区域，不再带着 MaterialApp 整棵重建。
      // 用 MaterialApp.builder 包裹的是 Navigator，路由内页面仍能 of/read 到。
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return CampusScope(
          controller: _controller,
          // 尊重系统字号放大，但封顶 1.6 倍：固定字号的小标签在 2 倍以上会溢出，
          // 1.6 倍仍能完整阅读，也不会把首页卡片挤爆。
          child: MediaQuery(
            data: media.copyWith(
              textScaler: media.textScaler.clamp(
                minScaleFactor: 1.0,
                maxScaleFactor: 1.6,
              ),
            ),
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: const _Root(),
    );
  }
}

class _Splash extends StatefulWidget {
  const _Splash({super.key});

  @override
  State<_Splash> createState() => _SplashState();
}

class _SplashState extends State<_Splash> with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1900),
  )..forward();

  late final AnimationController _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2100),
  )..repeat();

  @override
  void dispose() {
    _intro.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = CampusScope.read(context);
    final fade = CurvedAnimation(
      parent: _intro,
      curve: const Interval(0, 0.5, curve: Curves.easeOut),
    );
    final rise = Tween<double>(begin: 24, end: 0).animate(
      CurvedAnimation(
        parent: _intro,
        curve: const Interval(0, 0.75, curve: Curves.easeOutCubic),
      ),
    );
    final reveal = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _intro,
        curve: const Interval(0.08, 0.9, curve: Curves.easeInOutCubic),
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0xFFFEF9ED),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: _intro,
              builder: (_, __) => Opacity(
                opacity: fade.value,
                child: Transform.translate(
                  offset: Offset(0, rise.value),
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: const [
                        Colors.black,
                        Colors.black,
                        Colors.transparent,
                      ],
                      stops: [
                        0,
                        reveal.value.clamp(0.0, 0.82),
                        (reveal.value + 0.18).clamp(0.0, 1.0),
                      ],
                    ).createShader(rect),
                    child: Image.asset(
                      'assets/brand/logo_leaf_512.png',
                      width: 134,
                      height: 134,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 30),
            ValueListenableBuilder<String>(
              valueListenable: controller.bootMessageNotifier,
              builder: (context, message, _) => AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: Text(
                  message.isEmpty ? '正在启动' : message,
                  key: ValueKey(message),
                  style: const TextStyle(
                    fontSize: 13,
                    letterSpacing: 1.6,
                    color: Color(0xFF6E6B63),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: 92,
              height: 2,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: ColoredBox(
                  color: const Color(0xFF1F5C43).withValues(alpha: 0.12),
                  child: AnimatedBuilder(
                    animation: _slide,
                    builder: (_, __) {
                      final t = _slide.value;
                      final left = (t * 1.6 - 0.3).clamp(0.0, 1.0);
                      final width = 0.34 - (left * 0.12);
                      return Align(
                        alignment: Alignment(-1 + left * 2, 0),
                        child: FractionallySizedBox(
                          widthFactor: width.clamp(0.06, 1.0),
                          child: Container(
                            height: 2,
                            color: const Color(0xFF1F5C43),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final controller = CampusScope.read(context);
    // 只订阅登录阶段：首页/登录页内部的数据刷新不再穿透到根节点重建。
    return ValueListenableBuilder<AuthStage>(
      valueListenable: controller.stageNotifier,
      builder: (context, stage, _) {
        final child = switch (stage) {
          AuthStage.booting => const _Splash(key: ValueKey('splash')),
          AuthStage.signedIn => const HomeShell(key: ValueKey('home')),
          _ => LoginPage(key: const ValueKey('login')),
        };
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeIn,
          child: child,
        );
      },
    );
  }
}
