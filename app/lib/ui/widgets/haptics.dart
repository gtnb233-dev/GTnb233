import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/settings.dart';

/// 全应用统一分级触感引擎：严格遵循设置页「触感反馈」总开关，桌面端静默跳过。
abstract final class SurveyHaptics {
  static bool _shouldVibrate(BuildContext context) {
    final settings = SettingsScope.maybeRead(context);
    if (settings != null && !settings.haptic) return false;
    final platform = Theme.of(context).platform;
    return platform == TargetPlatform.android || platform == TargetPlatform.iOS;
  }

  /// 轻点选择反馈：分段控件、Chip、底栏、侧边栏、手风琴、卡片与点位复制。
  static void selection(BuildContext context) {
    if (!_shouldVibrate(context)) return;
    unawaited(HapticFeedback.selectionClick());
  }

  /// 轻振操作反馈：开关切换、计算完成、新增测站、保存与导出。
  static void light(BuildContext context) {
    if (!_shouldVibrate(context)) return;
    unawaited(HapticFeedback.lightImpact());
  }

  /// 中振警示反馈：删除行、清空草稿、输入报错与超限提醒。
  static void medium(BuildContext context) {
    if (!_shouldVibrate(context)) return;
    unawaited(HapticFeedback.mediumImpact());
  }
}
