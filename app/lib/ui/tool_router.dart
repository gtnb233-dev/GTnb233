import 'dart:async';

import 'package:flutter/material.dart';
import 'workspace_page_route.dart';
import 'windows/windows_desktop_scope.dart';

import '../nav/tools.dart';
import '../state/live_plot_controller.dart';
import '../state/settings.dart';
import '../l10n/survey_strings.dart';
import '../theme/workspace_layout.dart';
import 'widgets/liquid_glass.dart';
import 'pages/tools/batch_tools.dart';
import 'pages/tools/control_points_page.dart';
import 'pages/tools/control_tools.dart';
import 'pages/tools/convert_tools.dart';
import 'pages/tools/coord_tools.dart';
import 'pages/tools/csms_pro_tools.dart';
import 'pages/tools/four_order_leveling.dart';
import 'pages/tools/curve_tools.dart';
import 'pages/tools/elevation_calc_page.dart';
import 'pages/tools/projection_tools.dart';
import 'pages/tools/quadrant_tools.dart';
import 'pages/tools/resection_page.dart';
import 'pages/tools/earthwork_tools.dart';

/// 按工具 id 打开对应页面。
Future<void> openTool(
  BuildContext context,
  ToolDef tool, {
  String? draftId,
  bool fromSidebar = false,
  bool replaceExistingTool = false,
}) async {
  final navigator = Navigator.of(context);
  final settings = SettingsScope.read(context);
  final requested = draftId ??
      (tool.id == 'leveling4' &&
              settings.lastDraftId?.startsWith('leveling4/') == true
          ? settings.lastDraftId
          : null);
  final resume = requested == tool.id ? null : requested;
  final name = 'tool/${tool.id}';
  final desktop = WindowsNavigationScope.read(context);
  if (desktop != null) {
    // 将频次计数与 SharedPreferences 落盘延后至首帧之后，避免点击瞬间同步触发首页与侧栏重绘。
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(settings.setLastTool(tool.id, draftId: resume));
  });
    desktop.open(name, resume, (_) => toolPage(tool, draftId: resume));
    return;
  }
  final observer = navigator.widget.observers
      .whereType<WorkspaceNavigatorObserver>()
      .firstOrNull;
  final current = observer?.topRoute ?? ModalRoute.of(context);
  if ((observer != null || replaceExistingTool) &&
      (observer?.activeName ?? current?.settings.name) == name &&
      (observer == null
              ? current?.settings.arguments
              : observer.activeArgument) ==
          resume) {
    return;
  }

  // 将频次计数与 SharedPreferences 落盘延后至首帧之后，避免点击瞬间同步触发首页与侧栏重绘。
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(settings.setLastTool(tool.id, draftId: resume));
  });
  // 遵循「选择工具后自动收起侧边栏」开关（默认关闭，方便连续切换工具）。
  if (workspaceIsAndroidTablet(context) &&
      settings.sidebarAutoCollapse &&
      !settings.sidebarCollapsed) {
    unawaited(settings.setSidebarCollapsed(true));
  }
  LivePlotScope.maybeRead(context)?.activateRecentForTool(tool.id);
  final wide = observer != null && !workspaceUsesCompactLayout(context);
  Widget buildTool(BuildContext _) => toolPage(tool, draftId: resume);
  if (wide) {
    if (current is WorkspaceToolRoute) {
      if (current.select((name, resume), buildTool)) {
        LivePlotScope.maybeRead(context)?.activateRecentForTool(tool.id);
      }
      observer.onChanged();
      return;
    }
    final route = WorkspaceToolRoute((name, resume), buildTool,
        fromSidebar: fromSidebar,
        reduceMotion: MediaQuery.disableAnimationsOf(context));
    if (navigator.canPop()) {
      await navigator.pushAndRemoveUntil(route, (route) => route.isFirst);
    } else {
      await navigator.push(route);
    }
    return;
  }
  final defer = observer != null && WorkspaceHost.isAndroid(context);
  await openWorkspacePage(
    context,
    name: name,
    argument: resume,
    builder: (context) => ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: defer
          ? DeferredTransitionChild(
              afterFrame: true,
              fadeIn: true,
              placeholder: _ToolTransitionSkeleton(title: tool.title),
              child: buildTool(context),
            )
          : buildTool(context),
    ),
    replaceExistingTool: replaceExistingTool,
  );
}

Future<void> openWorkspacePage(
  BuildContext context, {
  required String name,
  required WidgetBuilder builder,
  Object? argument,
  bool replaceExistingTool = false,
}) async {
  final desktop = WindowsNavigationScope.read(context);
  if (desktop != null) {
    desktop.open(name, argument, builder);
    return;
  }
  final navigator = Navigator.of(context);
  final observer = navigator.widget.observers
      .whereType<WorkspaceNavigatorObserver>()
      .firstOrNull;
  final shallow = replaceExistingTool || observer != null;
  final current = observer?.topRoute ?? ModalRoute.of(context);
  if (shallow &&
      (observer?.activeName ?? current?.settings.name) == name &&
      (observer == null
              ? current?.settings.arguments
              : observer.activeArgument) ==
          argument) {
    return;
  }
  final route = WorkspacePageRoute<void>(
    settings: RouteSettings(name: name, arguments: argument),
    reduceMotion: MediaQuery.disableAnimationsOf(context),
    builder: builder,
  );
  if (shallow && navigator.canPop()) {
    await navigator.pushAndRemoveUntil(route, (route) => route.isFirst);
  } else {
    await navigator.push(route);
  }
}

/// 工具 id → 页面组件。
Widget toolPage(ToolDef tool, {String? draftId}) {
  return switch (tool.id) {
    // 坐标与放样
    'inverse' => const InversePage(),
    'polar' => const PolarPage(),
    'stakeout' => const StakeoutPage(),
    'batch_stakeout' => const BatchStakeoutPage(),
    'intersection' => draftId == 'intersection/resection'
        ? const ResectionPage()
        : const IntersectionPage(),
    'cass_dat' => const CassDatPage(),
    // 控制测量
    'elevation_calc' => const ElevationCalcPage(),
    'traverse' => const TraversePage(),
    'leveling' => const LevelingPage(),
    'leveling4' => FourOrderLevelingPage(draftId: draftId),
    'precision' => const PrecisionPage(),
    'control_points' => const ControlPointsPage(),
    'settlement_monitor' => const SettlementMonitorPage(),
    'direction_book' => const DirectionBookPage(),
    // 线路与曲线
    'circular_curve' => const CircularCurvePage(),
    'clothoid' => const ClothoidPage(),
    'vertical_curve' => const VerticalCurvePage(),
    'route_stake' => const RouteStakePage(),
    'curve_inverse' => const CurveInversePage(),
    // 面积与土方
    'area' => const AreaPage(),
    'earthwork' => const EarthworkPage(),
    // 计算与换算
    'formula' => const ElevationCalcPage(initialTab: 'formula'),
    'projection' => const ProjectionPage(),
    'convert' => const ConvertPage(),
    'quadrant' => const QuadrantPage(),
    _ => _MissingToolPage(tool: tool),
  };
}

class _ToolTransitionSkeleton extends StatelessWidget {
  const _ToolTransitionSkeleton({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cardColor = colors.surfaceContainerHighest.withValues(alpha: 0.45);
    final borderColor = colors.outlineVariant.withValues(alpha: 0.45);
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: cardColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.tr(title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                height: 112,
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderColor, width: 0.8),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                height: 168,
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderColor, width: 0.8),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MissingToolPage extends StatelessWidget {
  const _MissingToolPage({required this.tool});

  final ToolDef tool;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tool.title)),
      body: Center(child: Text('工具「${tool.id}」尚未实现')),
    );
  }
}
