import 'dart:async';

/// 同一数据源的并发请求合并（single-flight）。
///
/// 在途期间重复调用复用同一个 [Future]，失败结果也一并复用；
/// 任务结束后清空，下一次调用重新发起。
class SingleFlight<T> {
  Future<T>? _inFlight;

  /// 当前是否有在途任务。
  bool get busy => _inFlight != null;

  /// 执行 [task]。已有在途任务时直接返回它；[afterCurrent] 为 true 时
  /// （例如绑定成功后必须按新状态重查），先等旧任务结束（失败也继续），
  /// 再启动一次新任务。
  Future<T> run(
    Future<T> Function() task, {
    bool afterCurrent = false,
  }) async {
    final current = _inFlight;
    if (current != null) {
      if (!afterCurrent) return current;
      try {
        await current;
      } catch (_) {
        // 旧请求失败不影响这次重查。
      }
    }
    final future = Future<T>.sync(task);
    _inFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight, future)) _inFlight = null;
    }
  }
}
