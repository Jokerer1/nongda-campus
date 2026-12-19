import 'package:flutter/material.dart';
import 'package:nongda/app.dart';

import '../../core/campus_controller.dart';
import '../../core/telemetry.dart';
import 'home_page.dart';
import '../profile/profile_page.dart';
import '../services/services_page.dart';
import '../timetable/timetable_page.dart';
import '../todo/todo_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  /// 只构建点开过的 tab：IndexedStack 会把所有孩子一次性挂载，
  /// 课表页一挂载就逐周拉教务，冷启动会被它拖慢。
  final Set<int> _visited = {0};
  CampusController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = CampusScope.read(context);
    if (!identical(c, _controller)) {
      _controller?.openTabNotifier.removeListener(_onOpenTabRequest);
      _controller = c;
      c.openTabNotifier.addListener(_onOpenTabRequest);
      // 冷启动时挂起的深链目标可能早于本页挂载，挂载后再消费一次。
      WidgetsBinding.instance.addPostFrameCallback((_) => _onOpenTabRequest());
    }
  }

  @override
  void dispose() {
    _controller?.openTabNotifier.removeListener(_onOpenTabRequest);
    super.dispose();
  }

  /// 通知点击等深链请求的 tab：切过去并消费掉（值清空，避免重复跳）。
  void _onOpenTabRequest() {
    final c = _controller;
    final tab = c?.openTabNotifier.value;
    if (c == null || tab == null) return;
    c.openTabNotifier.value = null;
    if (!mounted) return;
    const tabIndex = <String, int>{
      'home': 0,
      'timetable': 1,
      'todo': 2,
      'services': 3,
      'profile': 4,
    };
    final i = tabIndex[tab];
    if (i != null) _select(i);
  }

  void _select(int i) {
    setState(() {
      if (i != _index) {
        const keys = <String>[
          'home',
          'timetable',
          'todo',
          'services',
          'profile',
        ];
        Telemetry.track('page_open', page: keys[i]);
      }
      _index = i;
      _visited.add(i);
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      HomePage(onOpenTimetable: () => _select(1)),
      const TimetablePage(),
      const TodoPage(),
      const ServicesPage(),
      const ProfilePage(),
    ];
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          for (var i = 0; i < pages.length; i++)
            if (_visited.contains(i)) pages[i] else const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.cottage_outlined),
            selectedIcon: Icon(Icons.cottage),
            label: '首页',
          ),
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month),
            label: '课表',
          ),
          NavigationDestination(
            icon: Icon(Icons.checklist_outlined),
            selectedIcon: Icon(Icons.checklist),
            label: '待办',
          ),
          NavigationDestination(
            icon: Icon(Icons.grid_view_outlined),
            selectedIcon: Icon(Icons.grid_view),
            label: '服务',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: '我的',
          ),
        ],
      ),
    );
  }
}
