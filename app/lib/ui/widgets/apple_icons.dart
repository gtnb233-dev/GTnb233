import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../state/settings.dart';
import '../../theme/workspace_layout.dart';
import '../windows/windows_desktop_scope.dart';

/// 当前上下文是否处于 Windows 桌面端（Windows 端严格无液态玻璃）。
bool isWindowsDesktopContext(BuildContext context) => WindowsNavigationScope.read(context) != null || Theme.of(context).platform == TargetPlatform.windows;

/// 安卓端且开启「液态玻璃」时，采用官方 Apple Liquid Glass（iOS 26/27 HIG）与 SF Symbols 风格图标。
bool usesAppleLiquidGlass(BuildContext context) =>
    !isWindowsDesktopContext(context) && WorkspaceHost.isAndroid(context) && (SettingsScope.maybeOf(context)?.floatingGlassNav ?? false);

/// 安卓端且关闭「液态玻璃」时，采用官方 Google Material Design 3 设计语言与 Material 图标。
bool usesGoogleMaterial3(BuildContext context) =>
    !isWindowsDesktopContext(context) && WorkspaceHost.isAndroid(context) && !(SettingsScope.maybeOf(context)?.floatingGlassNav ?? true);

/// 按当前设计语言映射图标：
/// - Android + 液态玻璃开启 -> 对应 Apple CupertinoIcons（SF Symbols 几何语义）
/// - Android + 液态玻璃关闭 / Windows 桌面端 -> 原生 Google Material Icons
IconData surveyIcon(BuildContext context, IconData materialIcon) {
  if (!usesAppleLiquidGlass(context)) return materialIcon;
  return appleIconFor(materialIcon);
}

/// 将应用内常用 Material 图标无损映射到官方 `CupertinoIcons`（SF Symbols 对应字形）。
IconData appleIconFor(IconData icon) {
  if (icon == Icons.arrow_back_ios_new_rounded || icon == Icons.arrow_back_rounded || icon == Icons.arrow_back) {
    return CupertinoIcons.chevron_back;
  }
  if (icon == Icons.chevron_right || icon == Icons.chevron_right_rounded) {
    return CupertinoIcons.chevron_right;
  }
  if (icon == Icons.arrow_forward || icon == Icons.arrow_forward_rounded) {
    return CupertinoIcons.arrow_right;
  }
  if (icon == Icons.close || icon == Icons.close_rounded) {
    return CupertinoIcons.xmark;
  }
  if (icon == Icons.more_horiz || icon == Icons.more_horiz_rounded) {
    return CupertinoIcons.ellipsis;
  }
  if (icon == Icons.search || icon == Icons.search_rounded) {
    return CupertinoIcons.search;
  }
  if (icon == Icons.settings_outlined) {
    return CupertinoIcons.gear;
  }
  if (icon == Icons.settings || icon == Icons.settings_rounded) {
    return CupertinoIcons.gear_solid;
  }
  if (icon == Icons.dashboard_outlined) {
    return CupertinoIcons.square_grid_2x2;
  }
  if (icon == Icons.dashboard) {
    return CupertinoIcons.square_grid_2x2_fill;
  }
  if (icon == Icons.widgets_outlined) {
    return CupertinoIcons.square_stack_3d_up;
  }
  if (icon == Icons.widgets) {
    return CupertinoIcons.square_stack_3d_up_fill;
  }
  if (icon == Icons.calculate_outlined || icon == Icons.calculate) {
    return CupertinoIcons.plus_slash_minus;
  }
  if (icon == Icons.polyline_outlined || icon == Icons.polyline) {
    return CupertinoIcons.graph_circle;
  }
  if (icon == Icons.add || icon == Icons.add_rounded) {
    return CupertinoIcons.plus;
  }
  if (icon == Icons.remove || icon == Icons.remove_rounded) {
    return CupertinoIcons.minus;
  }
  if (icon == Icons.check || icon == Icons.check_rounded) {
    return CupertinoIcons.checkmark;
  }
  if (icon == Icons.menu || icon == Icons.menu_rounded) {
    return CupertinoIcons.line_horizontal_3;
  }
  if (icon == Icons.menu_open || icon == Icons.menu_open_rounded || icon == Icons.first_page) {
    return CupertinoIcons.sidebar_left;
  }
  if (icon == Icons.file_download_outlined) {
    return CupertinoIcons.square_arrow_down;
  }
  if (icon == Icons.file_upload_outlined) {
    return CupertinoIcons.square_arrow_up;
  }
  if (icon == Icons.ios_share) {
    return CupertinoIcons.share;
  }
  if (icon == Icons.restart_alt) {
    return CupertinoIcons.arrow_counterclockwise;
  }
  if (icon == Icons.edit_note_rounded) {
    return CupertinoIcons.pencil_ellipsis_rectangle;
  }
  if (icon == Icons.auto_fix_high_outlined) {
    return CupertinoIcons.sparkles;
  }
  if (icon == Icons.bookmark_add_outlined) {
    return CupertinoIcons.bookmark;
  }
  if (icon == Icons.compare_arrows_rounded) {
    return CupertinoIcons.arrow_left_right;
  }
  if (icon == Icons.tune_rounded || icon == Icons.tune) {
    return CupertinoIcons.slider_horizontal_3;
  }
  if (icon == Icons.sort_rounded) {
    return CupertinoIcons.arrow_up_arrow_down;
  }
  if (icon == Icons.star_rounded || icon == Icons.star) {
    return CupertinoIcons.star_fill;
  }
  if (icon == Icons.star_outline_rounded || icon == Icons.star_border || icon == Icons.star_border_rounded) {
    return CupertinoIcons.star;
  }
  if (icon == Icons.apps_rounded || icon == Icons.apps) {
    return CupertinoIcons.square_grid_2x2;
  }
  if (icon == Icons.push_pin || icon == Icons.push_pin_outlined) {
    return CupertinoIcons.pin;
  }
  if (icon == Icons.assignment_outlined) {
    return CupertinoIcons.doc_text;
  }
  if (icon == Icons.grid_on_outlined) {
    return CupertinoIcons.table;
  }
  if (icon == Icons.image_outlined) {
    return CupertinoIcons.photo;
  }
  if (icon == Icons.table_chart_outlined) {
    return CupertinoIcons.list_bullet_below_rectangle;
  }
  if (icon == Icons.description_outlined) {
    return CupertinoIcons.doc_plaintext;
  }
  if (icon == Icons.layers_outlined) {
    return CupertinoIcons.layers;
  }
  if (icon == Icons.wb_sunny_outlined || icon == Icons.light_mode_outlined) {
    return CupertinoIcons.sun_max;
  }
  if (icon == Icons.history_rounded || icon == Icons.history) {
    return CupertinoIcons.clock;
  }
  if (icon == Icons.delete_outline || icon == Icons.delete_outline_rounded) {
    return CupertinoIcons.trash;
  }
  if (icon == Icons.info_rounded || icon == Icons.info_outline) {
    return CupertinoIcons.info_circle_fill;
  }
  if (icon == Icons.check_circle_rounded) {
    return CupertinoIcons.checkmark_circle_fill;
  }
  if (icon == Icons.warning_rounded) {
    return CupertinoIcons.exclamationmark_triangle_fill;
  }
  if (icon == Icons.error_rounded) {
    return CupertinoIcons.xmark_circle_fill;
  }
  if (icon == Icons.straighten) {
    return CupertinoIcons.compass;
  }
  if (icon == Icons.navigation_outlined || icon == Icons.navigation_rounded) {
    return CupertinoIcons.location_north;
  }
  if (icon == Icons.gps_fixed) {
    return CupertinoIcons.scope;
  }
  if (icon == Icons.place_outlined || icon == Icons.location_on_outlined) {
    return CupertinoIcons.placemark;
  }
  if (icon == Icons.place) {
    return CupertinoIcons.placemark_fill;
  }
  if (icon == Icons.hub_outlined) {
    return CupertinoIcons.circle_grid_hex;
  }
  if (icon == Icons.timeline_outlined) {
    return CupertinoIcons.waveform_path;
  }
  if (icon == Icons.landscape_outlined) {
    return CupertinoIcons.map;
  }
  if (icon == Icons.functions) {
    return CupertinoIcons.function;
  }
  if (icon == Icons.call_merge) {
    return CupertinoIcons.arrow_merge;
  }
  if (icon == Icons.playlist_add_check_circle_outlined) {
    return CupertinoIcons.checkmark_seal;
  }
  if (icon == Icons.swap_horiz || icon == Icons.swap_horiz_rounded) {
    return CupertinoIcons.arrow_right_arrow_left;
  }
  if (icon == Icons.height) {
    return CupertinoIcons.arrow_up_down;
  }
  if (icon == Icons.foundation || icon == Icons.home_outlined || icon == Icons.home_rounded) {
    return CupertinoIcons.house;
  }
  if (icon == Icons.public) {
    return CupertinoIcons.globe;
  }
  if (icon == Icons.show_chart) {
    return CupertinoIcons.chart_bar;
  }
  if (icon == Icons.explore_outlined) {
    return CupertinoIcons.compass;
  }
  if (icon == Icons.architecture) {
    return CupertinoIcons.wrench;
  }
  if (icon == Icons.crop_square || icon == Icons.square_foot) {
    return CupertinoIcons.viewfinder;
  }
  if (icon == Icons.center_focus_strong_outlined) {
    return CupertinoIcons.viewfinder_circle;
  }
  if (icon == Icons.keyboard_arrow_down_rounded || icon == Icons.expand_more_rounded) {
    return CupertinoIcons.chevron_down;
  }
  if (icon == Icons.keyboard_arrow_up_rounded || icon == Icons.expand_less_rounded) {
    return CupertinoIcons.chevron_up;
  }
  if (icon == Icons.arrow_drop_down_rounded) {
    return CupertinoIcons.chevron_down;
  }
  if (icon == Icons.drag_handle_rounded) {
    return CupertinoIcons.line_horizontal_3;
  }
  return icon;
}
