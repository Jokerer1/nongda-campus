import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'todo_store.dart';

/// 待办提醒的原生桥接：通知权限、精确闹钟、AlarmManager 排程与通知点击深链。
///
/// 从 [CampusController] 拆出后，控制器只负责持有并转发，不再直接操作
/// MethodChannel；频道可通过构造函数注入，便于 widget/unit 测试替身。
class TodoReminderService {
  TodoReminderService({
    required this.openTabNotifier,
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('nongda/alarm');

  final ValueNotifier<String?> openTabNotifier;
  final MethodChannel _channel;

  /// 待办提醒的原生状态缓存（通知权限 / 精确闹钟 / 通知总开关 / 渠道开关）。
  /// 默认全 true，未查到前不打扰。
  final ValueNotifier<Map<String, bool>> statusNotifier =
      ValueNotifier<Map<String, bool>>(const {
    'permission': true,
    'exactAlarm': true,
    'notificationsEnabled': true,
    'channelEnabled': true,
  });

  /// 本次进程内是否已经弹过通知权限申请（避免每条待办都弹一次）。
  bool _permissionRequested = false;

  Future<Map<String, bool>> status() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('status');
      if (raw is Map) {
        return {
          'permission': raw['permission'] == true,
          'exactAlarm': raw['exactAlarm'] == true,
          'notificationsEnabled': raw['notificationsEnabled'] == true,
          'channelEnabled': raw['channelEnabled'] == true,
        };
      }
    } catch (_) {
      // 非 Android 平台没有原生通道。
    }
    return const {
      'permission': false,
      'exactAlarm': false,
      'notificationsEnabled': false,
      'channelEnabled': false,
    };
  }

  /// 主动申请通知权限（Android 13+ POST_NOTIFICATIONS），返回是否已授权。
  Future<bool> requestNotificationPermission() async {
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      return granted == true;
    } catch (_) {
      return false;
    }
  }

  /// 让原生按落盘的 atMillis 重排全部待办提醒，返回重排条数。
  Future<int> rescheduleAll() async {
    try {
      final n = await _channel.invokeMethod<int>('rescheduleAll');
      return n ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 订阅原生推来的「打开某个 tab」（通知点击深链），并取走冷启动时挂起的目标。
  Future<void> initDeepLinks() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openTab') {
        final tab = call.arguments;
        if (tab is String && tab.isNotEmpty) openTabNotifier.value = tab;
      }
      return null;
    });
    try {
      final tab = await _channel.invokeMethod<String>('consumeOpenTab');
      if (tab != null && tab.isNotEmpty) openTabNotifier.value = tab;
    } catch (_) {
      // 非 Android 平台没有原生通道。
    }
  }

  /// 打开系统「精确闹钟」授权页（Android 12+）；返回是否已拉起或本来就不需要。
  Future<bool> requestExactAlarmPermission() async {
    try {
      final ok =
          await _channel.invokeMethod<bool>('requestExactAlarmPermission');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 重新查询原生状态并更新 [statusNotifier]。
  Future<Map<String, bool>> refreshStatus() async {
    final value = await status();
    statusNotifier.value = value;
    return value;
  }

  Future<void> _ensureNotificationPermission() async {
    final value = await status();
    if (value['permission'] == true) return;
    if (_permissionRequested) return;
    _permissionRequested = true;
    await requestNotificationPermission();
  }

  Future<void> schedule(TodoItem item) async {
    // 关闭提醒 / 已完成 / 已过期：撤掉旧的待办提醒，避免残留闹钟继续弹。
    if (item.remindMinutes <= 0 || item.done) {
      await cancel(item.id);
      return;
    }
    final at = item.remindAt;
    if (at.isBefore(DateTime.now())) {
      await cancel(item.id);
      return;
    }
    // 首次登记时按需申请通知权限；被拒绝也继续排闹钟，授权后即可正常弹。
    await _ensureNotificationPermission();
    try {
      await _channel.invokeMethod<bool>('schedule', {
        'id': item.id.hashCode & 0x7fffffff,
        'atMillis': at.millisecondsSinceEpoch,
        'title': item.title,
        'body': '截止 ${formatTodoDue(item.due)}',
      });
    } catch (_) {
      // 通知权限被拒等情况下静默失败，不影响待办本身。
    }
    // 设完再查一次：精确闹钟未授权时通知 UI 提示，不悄悄退化成不精确闹钟。
    await refreshStatus();
  }

  Future<void> cancel(String todoId) async {
    try {
      await _channel.invokeMethod<void>('cancel', {
        'id': todoId.hashCode & 0x7fffffff,
      });
    } catch (_) {}
  }

  void dispose() {
    statusNotifier.dispose();
  }
}
