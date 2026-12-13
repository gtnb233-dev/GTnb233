import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../state/settings.dart';

/// 安卓平板形态判定（sw600dp 且当前宽度 >= 720dp，同时覆盖平板横屏与平板竖屏）。
///
/// 平板在横屏或关闭「竖屏液态玻璃底部导航栏」时采用可折叠左侧导航轨（72dp 图标轨 ↔ 248dp 展开轨）；
/// 平板竖屏开启「竖屏液态玻璃底部导航栏」时与手机竖屏统一切换为底部悬浮玻璃胶囊栏。
bool workspaceIsAndroidTablet(BuildContext context) {
  if (!WorkspaceHost.isAndroid(context)) return false;
  final size = MediaQuery.sizeOf(context);
  return size.shortestSide >= 600 && size.width >= 720;
}

/// 竖屏是否启用悬浮液态玻璃底部导航栏（同时覆盖安卓手机竖屏与安卓平板竖屏）。
bool workspaceUsesPortraitBottomNav(
  BuildContext context,
  AppSettings settings,
) =>
    WorkspaceHost.isAndroid(context) &&
    MediaQuery.orientationOf(context) == Orientation.portrait &&
    settings.portraitGlassNav;

/// 安卓竖屏紧凑导航形态（手机竖屏，或平板竖屏且显式开启了竖屏底部导航栏）。
bool workspaceUsesCompactLayout(BuildContext context) {
  if (!WorkspaceHost.isAndroid(context)) return false;
  if (MediaQuery.orientationOf(context) != Orientation.portrait) return false;
  if (!workspaceIsAndroidTablet(context)) return true;
  final settings = SettingsScope.maybeOf(context);
  return settings?.portraitGlassNav ?? false;
}

/// Android chrome differs from the desktop shell at the same window size.
class WorkspaceHost extends InheritedWidget {
  const WorkspaceHost({super.key, required this.android, required super.child});

  final bool android;

  static bool isAndroid(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceHost>()?.android ??
      (!kIsWeb && Platform.isAndroid);

  @override
  bool updateShouldNotify(WorkspaceHost oldWidget) =>
      android != oldWidget.android;
}
