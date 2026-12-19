import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/foundation.dart';

import 'campus_data_source.dart';
import 'cache_box.dart';
import 'credential_store.dart';
import 'error_text.dart';
import 'local_cache.dart';
import 'secure_store.dart';
import 'single_flight.dart';
import 'telemetry.dart';
import 'todo_board.dart';
import 'todo_reminders.dart';
import 'todo_store.dart';
import 'widget_bridge.dart';

export 'error_text.dart' show humanize;

part 'campus_controller_impl.dart';

/// 登录所处阶段，驱动根组件的页面切换。
enum AuthStage { booting, signedOut, signingIn, signedIn }

/// 一键匹配单个电表槽位的结果状态。
enum ElectricityBindState { bound, ambiguous, notFound, failed }

/// 一键匹配单个槽位（照明 slot 0 / 空调 slot 1）的详细结果。
class ElectricityBindOutcome {
  const ElectricityBindOutcome({
    required this.slot,
    required this.label,
    required this.state,
    required this.message,
    this.candidates = const [],
  });

  final int slot;
  final String label;
  final ElectricityBindState state;

  /// 已绑定时是房间位置；失败时是原因。
  final String message;

  /// 多候选时列出候选名，供界面提示用户手动选择。
  final List<String> candidates;

  String get summary => state == ElectricityBindState.bound
      ? '$label：已绑定（$message）'
      : '$label：$message';
}

/// 匹配结果：保留全部命中项，只有恰好一个时才算可自动绑定。
class _Match<T> {
  const _Match(this.hits);

  final List<T> hits;

  bool get isEmpty => hits.isEmpty;
  bool get isUnique => hits.length == 1;
  T? get single => hits.length == 1 ? hits.first : null;
}

const _kProfileUser = 'nongda.profile.username';
const _kProfileName = 'nongda.profile.realName';
