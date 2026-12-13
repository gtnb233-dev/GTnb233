import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../app_info.dart';
import '../l10n/survey_strings.dart';
import '../nav/tools.dart';
import '../platform/native_bridge_contract.dart';
import '../state/drafts.dart';
import '../state/live_plot_controller.dart';
import '../state/settings.dart';
import '../theme/tokens.dart';
import '../theme/workspace_layout.dart';
import 'page_scaffold.dart';
import 'pages/home_page.dart';
import 'pages/settings_page.dart';
import 'pages/tools/elevation_calc_page.dart';
import 'pages/tools_page.dart';
import 'tool_router.dart';
import 'widgets/command_palette.dart';
import 'widgets/glass_nav.dart';
import 'widgets/haptics.dart';
import 'widgets/input_focus_traversal.dart';
import 'widgets/liquid_glass.dart';
import 'widgets/outline_symbol.dart';
import 'widgets/overlays.dart';
import 'widgets/workspace_commands.dart';
import 'widgets/workspace_popover.dart';
import 'widgets/workspace_sidebar_control.dart';
import 'workspace_page_route.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _workspaceNavigator = GlobalKey<NavigatorState>();
  final _destination = ValueNotifier((0, true));
  late final _navObserver =
      WorkspaceNavigatorObserver(_refreshSidebarSelection);

  void _refreshSidebarSelection() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  int get _index => _destination.value.$1;
  BuildContext get _workspaceContext =>
      _workspaceNavigator.currentContext ?? context;

  static const _androidCalcPageIndex = 6;
  static const _androidTabs = [0, _androidCalcPageIndex, 5, 4];
  static const _androidGlassItems = [
    GlassNavItem(
        label: '首页',
        icon: Icons.dashboard_outlined,
        selectedIcon: Icons.dashboard),
    GlassNavItem(
        label: '计算器',
        icon: Icons.calculate_outlined,
        selectedIcon: Icons.calculate),
    GlassNavItem(
        label: 'LivePlot',
        icon: Icons.polyline_outlined,
        selectedIcon: Icons.polyline),
    GlassNavItem(
        label: '设置',
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings),
  ];

  void _go(int index) {
    final navigator = _workspaceNavigator.currentState;
    final returning = navigator?.canPop() ?? false;
    final route = _navObserver.topRoute;
    if (returning &&
        route is WorkspacePageRoute &&
        !workspaceUsesCompactLayout(context)) {
      route.prepareSidebarExit();
    }
    if (_index != index) {
      setState(() => _destination.value = (index, !returning));
    }
    if (returning) navigator!.popUntil((route) => route.isFirst);
  }

  static const double _kTabletCompactRailWidth = 72;
  static const double _kTabletExpandedRailWidth = 248;

  void _openSidebarTool(ToolDef tool) {
    openTool(_workspaceContext, tool,
        fromSidebar: true, replaceExistingTool: true);
  }

  Future<void> _openFullscreen(int index) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!reduceMotion) {
      unawaited(NativeWindowBridge.setFullscreenBackGesture(true));
    }
    try {
      await navigator.push(WorkspacePageRoute<void>(
        settings: RouteSettings(
            name: index == 3 ? 'workspace/library' : 'workspace/settings'),
        fullWidth: true,
        reduceMotion: reduceMotion,
        builder: (_) => index == 3
            ? const ToolsPage(fullscreen: true)
            : const SettingsPage(fullscreen: true),
      ));
    } finally {
      if (!reduceMotion) {
        unawaited(NativeWindowBridge.setFullscreenBackGesture(false));
      }
    }
  }

  @override
  void dispose() {
    _destination.dispose();
    super.dispose();
  }

  Widget _workspacePages({required bool overlayOpen}) {
    return NavigatorPopHandler<Object?>(
      enabled: !overlayOpen,
      onPopWithResult: (result) {
        if (!overlayOpen) _workspaceNavigator.currentState?.maybePop(result);
      },
      child: ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Navigator(
          key: _workspaceNavigator,
          observers: [_navObserver],
          onGenerateRoute: (_) => WorkspacePageRoute<void>(
            builder: (_) => WorkspacePanelBackground(
              child: ValueListenableBuilder<(int, bool)>(
                valueListenable: _destination,
                builder: (context, destination, _) => _rootFrame(context,
                    _rootPages(context, destination.$1, destination.$2)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _rootPages(BuildContext context, int index, bool animate) {
    final android = WorkspaceHost.isAndroid(context);
    final pages = <Widget>[
      HomePage(
        onNavigate: _go,
        onOpenSettings: () => _go(4),
        onLivePlot: () => _openLivePlot(context),
      ),
      const CoordPage(),
      const FormulaPage(),
      const ToolsPage(),
      const SettingsPage(),
      if (android) ...[
        const PageScaffold(
          title: '实时坐标图',
          children: [WorkspaceLivePlotPanel()],
        ),
        ElevationCalcPage(
          onExitToHome: () => _go(0),
        ),
      ],
    ];
    return WorkspacePageDeck(
      pages: {for (final (index, page) in pages.indexed) index: page},
      active: index,
      duration: !animate
          ? Duration.zero
          : workspaceUsesCompactLayout(context)
              ? const Duration(milliseconds: 180)
              : workspaceSidebarDuration,
    );
  }

  Widget _rootFrame(BuildContext context, Widget pages) {
    final sidebar = WorkspaceSidebarScope.maybeOf(context);
    final hideBottomNav = (sidebar?.overlay ?? false) && (sidebar?.open ?? false);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final settings = SettingsScope.of(context);
    final inCalculatorTab = _index == _androidCalcPageIndex;
    // 切入计算器根页签时彻底隐藏底栏以释放最大按键面积，由左上角按钮或系统返回一键回首页。
    final showBottomNav =
        workspaceUsesPortraitBottomNav(context, settings) && !inCalculatorTab;
    return Scaffold(
      body: RepaintBoundary(child: pages),
      bottomNavigationBar: showBottomNav
          ? SkipFocusTraversal(
              child: SafeArea(
                top: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  heightFactor: 1,
                  child: IgnorePointer(
                    ignoring: hideBottomNav,
                    child: AnimatedSlide(
                      offset: hideBottomNav
                          ? const Offset(0, 1.35)
                          : Offset.zero,
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 190),
                      curve: Motion.ease,
                      child: AnimatedOpacity(
                        opacity: hideBottomNav ? 0.0 : 1.0,
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 140),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: RepaintBoundary(
                            child: GlassNavBar(
                              key: const ValueKey('android-portrait-bottom-nav'),
                              index: _androidTabs.indexOf(_index).clamp(0, 3),
                              items: _androidGlassItems,
                              onSelect: (tab) => _go(_androidTabs[tab]),
                              blurSigma: settings.floatingGlassNav
                                  ? GlassNavBar.defaultBlurSigma
                                  : 0,
                              liquidGlass: settings.floatingGlassNav,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          : null,
    );
  }

  void _openLivePlot(BuildContext context) {
    final livePlot = LivePlotScope.maybeRead(context);
    if (livePlot == null) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: StateError('LivePlotScope is not mounted in AppShell'),
        library: 'Survey GT shell',
      ));
      SurveyToast.error(context, '实时坐标图暂不可用');
      return;
    }
    final width = MediaQuery.sizeOf(context).width;
    final collapsed = SettingsScope.read(context).sidebarCollapsed;
    final isAndroidTablet = workspaceIsAndroidTablet(context);
    if ((!WorkspaceHost.isAndroid(context) || isAndroidTablet) &&
        width >= kSidebarNavigationMinWidth &&
        (collapsed || width >= 960)) {
      livePlot.toggleSplit();
    } else {
      unawaited(showWorkspacePlot(context));
    }
  }

  void _toggleSidebar() {
    SurveyHaptics.selection(context);
    final settings = SettingsScope.read(context);
    settings.setSidebarCollapsed(!settings.sidebarCollapsed);
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    return ListenableBuilder(
      listenable: settings.sidebarVisibility,
      builder: (context, _) => _buildWorkspace(context, settings),
    );
  }

  Widget _buildWorkspace(BuildContext context, AppSettings settings) {
    final android = WorkspaceHost.isAndroid(context);
    final isAndroidTablet = workspaceIsAndroidTablet(context);
    final portraitBottomNav = workspaceUsesPortraitBottomNav(context, settings);
    final showPersistentTabletRail = isAndroidTablet && !portraitBottomNav;
    final compact = workspaceUsesCompactLayout(context);
    final width = MediaQuery.sizeOf(context).width;
    final overlay = !showPersistentTabletRail &&
        (compact || width < kSidebarNavigationMinWidth);
    final open = !settings.sidebarCollapsed;
    final overlayOpen = overlay && open;
    final livePlot =
        (!android || isAndroidTablet) ? LivePlotScope.maybeOf(context) : null;
    final splitOpen = !overlay &&
        (livePlot?.splitOpen ?? false) &&
        (!open || width >= 960);
    final plotWidth = (width * .30).clamp(248.0, 360.0);
    final expandedWidth = showPersistentTabletRail
        ? _kTabletExpandedRailWidth
        : kSidebarExpandedWidth;

    void closeOverlay() {
      if (overlayOpen) settings.setSidebarCollapsed(true);
    }

    void closeAfterSelect() {
      if (overlayOpen ||
          (settings.sidebarAutoCollapse && !settings.sidebarCollapsed)) {
        settings.setSidebarCollapsed(true);
      }
    }

    final canPopCalcTab =
        _index == _androidCalcPageIndex && !(_workspaceNavigator.currentState?.canPop() ?? false);

    return WorkspacePanelBackground(
      child: PopScope<Object?>(
        canPop: !overlayOpen && !canPopCalcTab,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (overlayOpen) {
            closeOverlay();
          } else if (canPopCalcTab) {
            _go(0);
          }
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
                showCommandPalette(_workspaceContext),
            const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
                showCommandPalette(_workspaceContext),
            if (overlayOpen)
              const SingleActivator(LogicalKeyboardKey.escape): closeOverlay,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: (showPersistentTabletRail || (!overlay && open))
                  ? Theme.of(context).colorScheme.surfaceContainerLowest
                  : Theme.of(context).scaffoldBackgroundColor,
              body: SafeArea(
                top: android && !compact,
                bottom: android && !compact,
                left: android && !compact,
                right: android && !compact,
                child: _WorkspaceColumns(
                  overlay: overlay,
                  open: open,
                  expandedWidth: expandedWidth,
                  compactRailWidth:
                      showPersistentTabletRail ? _kTabletCompactRailWidth : 0,
                  close: _toggleSidebar,
                  compactRail: showPersistentTabletRail
                      ? _TabletCompactRail(
                          index: _index,
                          activeRouteName: _navObserver.activeName,
                          onToggleExpand: _toggleSidebar,
                          onPage: (index) {
                            if (index == 3 || index == 4) {
                              _go(index);
                            } else {
                              _go(index);
                            }
                          },
                          onOpenTool: _openSidebarTool,
                          onLivePlot: () => _openLivePlot(_workspaceContext),
                          onCreate: () =>
                              showWorkspaceCreate(_workspaceContext),
                        )
                      : null,
                  sidebar: _WorkspaceSidebar(
                    index: _index,
                    activeRouteName: _navObserver.activeName,
                    activeArgument: _navObserver.activeArgument,
                    overlayClose: (overlay && open) || showPersistentTabletRail
                        ? _toggleSidebar
                        : null,
                    hideHeaderSearch: showPersistentTabletRail,
                    onPage: (index) {
                      closeAfterSelect();
                      if (index == 3 || index == 4) {
                        _openFullscreen(index);
                      } else {
                        _go(index);
                      }
                    },
                    onOpenTool: (tool) {
                      closeAfterSelect();
                      _openSidebarTool(tool);
                    },
                    beforeOpeningDraft: closeAfterSelect,
                    actionContext: () => _workspaceContext,
                  ),
                  content: WorkspaceSidebarScope(
                    // 常驻导航轨本身管理展开状态，工作区始终有侧栏入口。
                    open: showPersistentTabletRail || open,
                    overlay: overlay,
                    persistentRail: showPersistentTabletRail,
                    onToggle: _toggleSidebar,
                    child: _workspacePages(overlayOpen: overlayOpen),
                  ),
                  trailing: splitOpen
                      ? SizedBox(
                          key: const ValueKey('workspace-liveplot-split'),
                          width: plotWidth,
                          child: RepaintBoundary(
                            child: Builder(
                              builder: (_) {
                                final cpTool = toolById('control_points');
                                return WorkspaceAccordionSidebar(
                                  onClose: () => livePlot!.setSplitOpen(false),
                                  onOpenControlPoints: cpTool == null
                                      ? null
                                      : () => _openSidebarTool(cpTool),
                                );
                              },
                            ),
                          ),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceColumns extends StatefulWidget {
  const _WorkspaceColumns({
    required this.open,
    required this.overlay,
    required this.close,
    required this.sidebar,
    required this.content,
    this.compactRail,
    this.expandedWidth = kSidebarExpandedWidth,
    this.compactRailWidth = 0,
    this.trailing,
  });

  final bool open;
  final bool overlay;
  final VoidCallback close;
  final Widget sidebar;
  final Widget content;
  final Widget? compactRail;
  final double expandedWidth;
  final double compactRailWidth;
  final Widget? trailing;

  @override
  State<_WorkspaceColumns> createState() => _WorkspaceColumnsState();
}

class _WorkspaceColumnsState extends State<_WorkspaceColumns>
    with SingleTickerProviderStateMixin {
  final _canvasSnapshot = SnapshotController();
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: widget.open ? 1 : 0,
  )..addStatusListener((status) {
      _canvasSnapshot.allowSnapshotting =
          status.isAnimating && !widget.overlay && widget.compactRail != null;
    });
  late final _compactCurve = CurvedAnimation(
    parent: _motion,
    curve: const Interval(0.0, 0.55, curve: Curves.easeOut),
  );
  late final _sidebarCurve = CurvedAnimation(
    parent: _motion,
    curve: const Interval(0.18, 1.0, curve: Curves.easeOut),
  );
  late final _compactFade = Tween<double>(begin: 1.0, end: 0.0).animate(
    _compactCurve,
  );
  late final _sidebarFade = Tween<double>(begin: 0.0, end: 1.0).animate(
    _sidebarCurve,
  );

  @override
  void didUpdateWidget(covariant _WorkspaceColumns oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open == oldWidget.open) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.value = widget.open ? 1 : 0;
    } else if (widget.open) {
      _motion.forward();
    } else {
      _motion.reverse();
    }
  }

  @override
  void dispose() {
    _compactCurve.dispose();
    _sidebarCurve.dispose();
    _canvasSnapshot.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final panelWidth =
              (constraints.maxWidth - 56).clamp(0.0, widget.expandedWidth);
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final outlineColor = Theme.of(context).colorScheme.outlineVariant;
          final canvasColor = Theme.of(context).scaffoldBackgroundColor;
          final rtl = Directionality.of(context) == TextDirection.rtl;
          final android = WorkspaceHost.isAndroid(context);
          final hasPersistentRail =
              !widget.overlay && widget.compactRail != null;

          if (hasPersistentRail) {
            return AnimatedBuilder(
              animation: _motion,
              // 分栏端点才切换约束，推拉期间只合成一张静帧；新的触控立即恢复实时画面。
              child: Listener(
                onPointerDown: (_) => _canvasSnapshot.allowSnapshotting = false,
                onPointerSignal: (_) => _canvasSnapshot.allowSnapshotting = false,
                child: SnapshotWidget(
                  controller: _canvasSnapshot,
                  mode: SnapshotMode.permissive,
                  autoresize: true,
                  child: RepaintBoundary(child: widget.content),
                ),
              ),
              builder: (context, child) {
                final progress = workspaceMotionCurve.transform(_motion.value);
                final railW =
                    lerpDouble(widget.compactRailWidth, panelWidth, progress)!;
                final isAnimating = _motion.isAnimating;
                // 保持固定双轨 Stack 拓扑 + FadeTransition：
                // 折叠/展开起止帧绝不重挂载侧边栏或图标轨，消除首帧 15ms 重建尖峰与全高 saveLayer。
                final railBody = ClipRect(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Offstage(
                        offstage: _motion.isCompleted,
                        child: IgnorePointer(
                          ignoring: widget.open,
                          child: FadeTransition(
                            opacity: _compactFade,
                            child: OverflowBox(
                              alignment: AlignmentDirectional.centerStart,
                              minWidth: widget.compactRailWidth,
                              maxWidth: widget.compactRailWidth,
                              child: KeyedSubtree(
                                key: const ValueKey('workspace-compact-rail'),
                                child: RepaintBoundary(
                                  child: widget.compactRail!,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Offstage(
                        offstage: _motion.isDismissed,
                        child: IgnorePointer(
                          ignoring: !widget.open,
                          child: FadeTransition(
                            opacity: _sidebarFade,
                            child: OverflowBox(
                              alignment: AlignmentDirectional.centerStart,
                              minWidth: panelWidth,
                              maxWidth: panelWidth,
                              child: KeyedSubtree(
                                key: const ValueKey('workspace-sidebar'),
                                child: RepaintBoundary(
                                  child: widget.sidebar,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );

                final framedCanvas = Padding(
                  padding: const EdgeInsets.fromLTRB(0, 6, 8, 8),
                  child: Container(
                    key: const ValueKey('workspace-framed-canvas'),
                    // Android 4.65MP 全屏画布免除每帧 4x MSAA 模板缓冲裁剪，高密屏下视觉一致且显著降光栅开销。
                    clipBehavior: android ? Clip.hardEdge : Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: canvasColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: outlineColor.withValues(
                          alpha: isDark ? 0.68 : 0.78,
                        ),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: child!),
                        if (widget.trailing != null) ...[
                          Container(
                            width: 1,
                            color: outlineColor.withValues(
                              alpha: isDark ? 0.68 : 0.78,
                            ),
                          ),
                          widget.trailing!,
                        ],
                      ],
                    ),
                  ),
                );

                // 固定 Stack 结构保证内容与右侧手风琴状态永不因侧栏开关重建；
                // 动画帧采用纯 GPU Transform.translate 合成平移避免每帧全页重排，静止态精准回落目标宽度。
                final reservedWidth =
                    isAnimating ? widget.compactRailWidth : railW;
                final translateDx = isAnimating
                    ? (railW - widget.compactRailWidth) * (rtl ? -1 : 1)
                    : 0.0;

                return GlassBlurSuspensionScope(
                  suspended: _motion.isAnimating ||
                      GlassBlurSuspensionScope.isSuspended(context),
                  child: ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Transform.translate(
                          offset: Offset(translateDx, 0),
                          child: Row(
                            children: [
                              SizedBox(width: reservedWidth),
                              Expanded(
                                key: const ValueKey('workspace-content'),
                                child: framedCanvas,
                              ),
                            ],
                          ),
                        ),
                        PositionedDirectional(
                          start: 0,
                          top: 0,
                          bottom: 0,
                          width: railW,
                          child: SkipFocusTraversal(
                            child: RepaintBoundary(child: railBody),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          }

          return AnimatedBuilder(
            animation: _motion,
            child: RepaintBoundary(child: widget.content),
            builder: (context, child) {
              final progress = workspaceMotionCurve.transform(_motion.value);
              final visible = widget.open || progress > 0;
              final overlay = widget.overlay;
              final framed = !overlay && _motion.isCompleted;
              final framedCanvas = Padding(
                padding: framed
                    ? const EdgeInsets.fromLTRB(4, 0, 8, 8)
                    : EdgeInsets.zero,
                child: Container(
                  key: const ValueKey('workspace-framed-canvas'),
                  clipBehavior: framed
                      ? (android ? Clip.hardEdge : Clip.antiAlias)
                      : Clip.none,
                  decoration: framed
                      ? BoxDecoration(
                          color: canvasColor,
                          borderRadius: BorderRadius.circular(12 * progress),
                          border: Border.all(
                            color: outlineColor.withValues(
                              alpha: (isDark ? 0.68 : 0.78) * progress,
                            ),
                          ),
                        )
                      : null,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: child!),
                      if (widget.trailing != null) ...[
                        Container(
                          width: 1,
                          color: outlineColor.withValues(
                            alpha: isDark ? 0.68 : 0.78,
                          ),
                        ),
                        widget.trailing!,
                      ],
                    ],
                  ),
                ),
              );
              return GlassBlurSuspensionScope(
                suspended: _motion.isAnimating ||
                    GlassBlurSuspensionScope.isSuspended(context),
                child: ClipRect(
                    child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRect(
                        child: Transform.translate(
                            offset: Offset(
                              overlay || framed
                                  ? 0
                                  : panelWidth * progress * (rtl ? -1 : 1),
                              0,
                            ),
                            child: Row(
                              children: [
                                if (framed)
                                  SizedBox(
                                    key: const ValueKey(
                                        'workspace-sidebar-space'),
                                    width: panelWidth,
                                  ),
                                Expanded(
                                  key: const ValueKey('workspace-content'),
                                  child: ExcludeSemantics(
                                    excluding: visible && overlay,
                                    child: ExcludeFocus(
                                      excluding: visible && overlay,
                                      child: IgnorePointer(
                                        ignoring: visible && overlay,
                                        child: framedCanvas,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ))),
                    if (visible && overlay)
                      GestureDetector(
                        key: const ValueKey('workspace-sidebar-scrim'),
                        excludeFromSemantics: true,
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.open ? widget.close : null,
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: .28 * progress),
                        ),
                      ),
                    if (visible)
                      PositionedDirectional(
                        top: 0,
                        bottom: 0,
                        start: 0,
                        width: panelWidth,
                        child: Transform.translate(
                            offset: Offset(
                              (progress - 1) * panelWidth * (rtl ? -1 : 1),
                              0,
                            ),
                            child: DecoratedBox(
                              key: const ValueKey('workspace-sidebar'),
                              decoration: overlay
                                  ? BoxDecoration(
                                      borderRadius:
                                          const BorderRadiusDirectional
                                              .horizontal(
                                        end: Radius.circular(20),
                                      ),
                                      border: Border(
                                        right: BorderSide(
                                          color: outlineColor.withValues(
                                            alpha: isDark ? 0.6 : 0.85,
                                          ),
                                          width: 0.8,
                                        ),
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha:
                                                (isDark ? 0.42 : 0.14) * progress,
                                          ),
                                          blurRadius: 24,
                                          offset: const Offset(4, 0),
                                        ),
                                      ],
                                    )
                                  : const BoxDecoration(),
                              child: ClipRRect(
                                borderRadius: overlay
                                    ? const BorderRadiusDirectional.horizontal(
                                        end: Radius.circular(20),
                                      )
                                    : BorderRadius.zero,
                                child: SkipFocusTraversal(
                                  child: IgnorePointer(
                                    ignoring: !widget.open,
                                    child: ExcludeFocus(
                                      excluding: !widget.open,
                                      child:
                                          RepaintBoundary(child: widget.sidebar),
                                    ),
                                  ),
                                ),
                              ),
                            )),
                      ),
                  ],
                )),
              );
            },
          );
        },
      );
}

class _WorkspaceSidebar extends StatefulWidget {
  const _WorkspaceSidebar({
    required this.index,
    required this.activeRouteName,
    required this.activeArgument,
    this.overlayClose,
    this.hideHeaderSearch = false,
    required this.onPage,
    required this.onOpenTool,
    required this.beforeOpeningDraft,
    required this.actionContext,
  });

  final int index;
  final String? activeRouteName;
  final Object? activeArgument;
  final VoidCallback? overlayClose;
  final bool hideHeaderSearch;
  final ValueChanged<int> onPage;
  final ValueChanged<ToolDef> onOpenTool;
  final VoidCallback beforeOpeningDraft;
  final BuildContext Function() actionContext;

  @override
  State<_WorkspaceSidebar> createState() => _WorkspaceSidebarState();
}

class _WorkspaceSidebarState extends State<_WorkspaceSidebar> {
  final _openProjects = <String>{};
  bool _recentExpanded = true;

  Future<void> _draftMenu(BuildContext anchor, DraftStore store, String id,
      {required bool active}) async {
    final choice = await showWorkspacePopover<String>(
      anchor: anchor,
      label: anchor.tr('草稿操作'),
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (key, label, icon) in [
            (
              'pin',
              store.isPinned(id) ? '取消置顶草稿' : '置顶草稿',
              Icons.push_pin_outlined
            ),
            ('rename', '重命名草稿', Icons.edit_outlined),
            ('delete', '删除草稿', Icons.delete_outline_rounded),
          ])
            ListTile(
              dense: true,
              leading: Icon(icon, size: 19),
              title: Text(context.tr(label)),
              onTap: () => Navigator.of(context).pop(key),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'pin') {
      await store.togglePinned(id);
    } else if (choice == 'rename') {
      final suggested = draftTitle(context, store, id);
      var name = suggested;
      final result = await workspacePanel<String>(
        context,
        '重命名草稿',
        Builder(
            builder: (sheetContext) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      initialValue: suggested,
                      autofocus: true,
                      decoration:
                          InputDecoration(labelText: sheetContext.tr('草稿名称')),
                      onChanged: (value) => name = value,
                      onFieldSubmitted: (value) =>
                          Navigator.of(sheetContext).pop(value),
                    ),
                    const SizedBox(height: Insets.s),
                    FilledButton(
                      onPressed: () => Navigator.of(sheetContext).pop(name),
                      child: const LocalText('保存'),
                    ),
                  ],
                )),
      );
      if (result != null) await store.rename(id, result);
    } else if (await SurveyModal.confirm(
      context,
      title: '删除草稿',
      message: '删除后将移除本机草稿及其版本快照。',
      destructive: true,
    )) {
      if (mounted) {
        final settings = SettingsScope.read(context);
        if (active) widget.onPage(0);
        if (settings.lastDraftId == id) {
          await settings.setLastTool(id.split('/').first);
        }
      }
      await store.delete(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final colors = Theme.of(context).colorScheme;
    final drafts = DraftScope.maybeOf(context);
    final recent = drafts?.recentIds ?? const <String>[];
    Iterable<String> pinnedFirst(List<String> ids) => [
          for (final id in ids)
            if (drafts!.isPinned(id)) id,
          for (final id in ids)
            if (!drafts!.isPinned(id)) id,
        ];
    final pinned = settings.pinnedToolIds.map(toolById).whereType<ToolDef>();
    final route = widget.activeRouteName;
    final argument = widget.activeArgument;
    final activeTool =
        route?.startsWith('tool/') == true ? route!.substring(5) : null;
    final selectedDraft = switch (argument) {
      final String id when recent.contains(id) => id,
      _
          when recent.contains(activeTool) &&
              !settings.pinnedToolIds.contains(activeTool) =>
        activeTool,
      _ => null,
    };
    final scope = widget.actionContext;
    final preset = settings.workspaceCoordinatePreset;

    Widget draftEntry(String id, bool selected) => Builder(builder: (anchor) {
          final store = drafts!;
          return _SidebarEntry(
            key: ValueKey('sidebar-draft-$id'),
            title: draftTitle(context, drafts, id),
            icon: store.isPinned(id)
                ? Icons.push_pin_outlined
                : Icons.description_outlined,
            onTap: () {
              widget.beforeOpeningDraft();
              openWorkspaceDraft(scope(), id, fromSidebar: true);
            },
            selected: selected,
            onOptions: () => _draftMenu(anchor, store, id,
                active: id == selectedDraft || id == activeTool),
            quiet: true,
          );
        });

    return Material(
      color: colors.surfaceContainerLowest,
      child: SafeArea(
        right: false,
        left: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, kTopBarTopInset, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kTopBarHeight),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          key: const ValueKey('sidebar-brand-home'),
                          onPressed: () => widget.onPage(0),
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, kTopBarButtonSize),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            foregroundColor: colors.onSurface,
                          ),
                          child: const Text(
                            kAppName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textHeightBehavior: kSurveyTextHeightBehavior,
                            style: TextStyle(
                                fontSize: 22, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ),
                    if (!widget.hideHeaderSearch) ...[
                      const SizedBox(width: 8),
                      SizedBox.square(
                        dimension: kTopBarButtonSize,
                        child: IconButton(
                          key: const ValueKey('sidebar-search-btn'),
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                            minimumSize: const Size.square(kTopBarButtonSize),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                            shape: const CircleBorder(),
                            foregroundColor: colors.onSurface,
                          ),
                          constraints: const BoxConstraints.tightFor(
                            width: kTopBarButtonSize,
                            height: kTopBarButtonSize,
                          ),
                          tooltip: context.tr('搜索工具与公式'),
                          onPressed: () {
                            widget.beforeOpeningDraft();
                            showCommandPalette(scope());
                          },
                          icon: OutlineSymbol(
                            Icons.search_rounded,
                            size: 19,
                            color: colors.onSurface,
                          ),
                        ),
                      ),
                    ],
                    if (widget.overlayClose != null) ...[
                      const SizedBox(width: 2),
                      WorkspaceSidebarControl(
                        open: true,
                        onToggle: widget.overlayClose!,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Builder(
                  builder: (anchor) => InkWell(
                        key: const ValueKey('sidebar-coordinate-preset'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          final selected = await showWorkspacePopover<
                              WorkspaceCoordinatePreset>(
                            anchor: anchor,
                            label: anchor.tr('坐标系预设'),
                            placeBesideAnchor: true,
                            builder: (menuContext) => Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final choice
                                    in WorkspaceCoordinatePreset.values)
                                  ListTile(
                                    key: ValueKey(
                                        'coordinate-preset-${choice.name}'),
                                    dense: true,
                                    title: Text(menuContext.tr(choice.label)),
                                    trailing: choice == preset
                                        ? Icon(Icons.check_rounded,
                                            size: 18, color: colors.primary)
                                        : null,
                                    onTap: () =>
                                        Navigator.of(menuContext).pop(choice),
                                  ),
                              ],
                            ),
                          );
                          if (selected != null) {
                            await settings
                                .setWorkspaceCoordinatePreset(selected);
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                const SizedBox(
                                  width: kSidebarIconSlotWidth,
                                  child: Center(
                                    child:
                                        OutlineSymbol(Icons.public, size: 20),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(context.tr('坐标系预设'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textHeightBehavior:
                                              kSurveyTextHeightBehavior,
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: colors.onSurfaceVariant)),
                                      Text(context.tr(preset.label),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textHeightBehavior:
                                              kSurveyTextHeightBehavior,
                                          style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w600)),
                                    ],
                                  ),
                                ),
                                const OutlineSymbol(Icons.expand_more_rounded,
                                    size: 18),
                              ],
                            ),
                          ),
                        ),
                      )),
              Divider(height: 16, thickness: .7, color: colors.outlineVariant),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.zero,
                  primary: false,
                  children: [
                    Row(
                      children: [
                        Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: LocalText('常用工具',
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: colors.onSurfaceVariant)),
                            )),
                        IconButton(
                          key: const ValueKey('sidebar-customize-pinned'),
                          tooltip: context.tr('自定义常用工具'),
                          onPressed: () => _showCustomizePinned(context),
                          icon: OutlineSymbol(Icons.tune_rounded,
                              size: 17, color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                    _SidebarEntry(
                      key: const ValueKey('sidebar-tool-library'),
                      title: context.tr('工具库'),
                      icon: Icons.widgets_outlined,
                      onTap: () => widget.onPage(3),
                    ),
                    for (final tool in pinned)
                      _SidebarEntry(
                        key: ValueKey('sidebar-tool-${tool.id}'),
                        title: context.tr(tool.title),
                        icon: tool.icon,
                        onTap: () => widget.onOpenTool(tool),
                        selected:
                            selectedDraft == null && activeTool == tool.id,
                      ),
                    const SizedBox(height: 8),
                    _SidebarEntry(
                      title: context.tr('最近'),
                      icon: _recentExpanded
                          ? Icons.expand_more_rounded
                          : Icons.chevron_right_rounded,
                      onTap: () =>
                          setState(() => _recentExpanded = !_recentExpanded),
                      quiet: true,
                    ),
                    for (final project in drafts?.projects ?? const <String>[])
                      if (drafts!.idsInProject(project) case final ids
                          when ids.isNotEmpty) ...[
                        _SidebarEntry(
                          title: project,
                          icon: _openProjects.contains(project)
                              ? Icons.folder_open_outlined
                              : Icons.folder_outlined,
                          onTap: () => setState(() {
                            if (!_openProjects.remove(project)) {
                              _openProjects.add(project);
                            }
                          }),
                          quiet: true,
                        ),
                        if (_openProjects.contains(project))
                          for (final id in pinnedFirst(ids))
                            draftEntry(
                                id, !_recentExpanded && id == selectedDraft),
                      ],
                    if (_recentExpanded) ...[
                      if (recent.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          child: LocalText('暂无草稿',
                              style: TextStyle(
                                  fontSize: 13,
                                  color: colors.onSurfaceVariant)),
                        ),
                      for (final id in pinnedFirst(recent))
                        draftEntry(id, id == selectedDraft),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('sidebar-new-survey'),
                      onPressed: () {
                        SurveyHaptics.light(context);
                        widget.beforeOpeningDraft();
                        showWorkspaceCreate(scope());
                      },
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: const StadiumBorder()),
                      icon: const Icon(Icons.add_rounded, size: 20),
                      label: const LocalText('新建测量',
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox.square(
                    dimension: 44,
                    child: IconButton.filledTonal(
                      key: const ValueKey('sidebar-settings'),
                      padding: EdgeInsets.zero,
                      tooltip: context.tr('设置'),
                      isSelected: route == null && widget.index == 4,
                      onPressed: () {
                        SurveyHaptics.selection(context);
                        widget.onPage(4);
                      },
                      icon: const OutlineSymbol(Icons.settings_outlined,
                          size: 20),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _showCustomizePinned(BuildContext context) => showDialog<void>(
      context: context,
      builder: (_) => const Dialog(
        backgroundColor: Colors.transparent,
        child: _CustomizePinnedSheet(),
      ),
    );

class _CustomizePinnedSheet extends StatelessWidget {
  const _CustomizePinnedSheet();

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final pinnedIds = settings.pinnedToolIds;
    final orderedTools = <ToolDef>[
      for (final id in pinnedIds)
        if (toolById(id) case final t?) t,
      for (final t in kTools)
        if (!pinnedIds.contains(t.id)) t,
    ];

    return LiquidGlassSurface(
      borderRadius: BorderRadius.circular(Radii.sheet),
      blurSigma: settings.floatingGlassNav ? 14 : 0,
      elevated: settings.floatingGlassNav,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr('编辑常用工具'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          context.tr('拖动调整顺序'),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: settings.resetPinnedTools,
                    child: Text(context.tr('恢复默认')),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(context.tr('完成')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  itemCount: orderedTools.length,
                  onReorder: (oldIndex, newIndex) {
                    if (newIndex > oldIndex) newIndex--;
                    final reordered = List<ToolDef>.of(orderedTools);
                    final moved = reordered.removeAt(oldIndex);
                    reordered.insert(newIndex, moved);
                    final nextPinned = [
                      for (final t in reordered)
                        if (pinnedIds.contains(t.id)) t.id,
                    ];
                    settings.setPinnedToolIds(nextPinned);
                  },
                  itemBuilder: (context, i) {
                    final tool = orderedTools[i];
                    final checked = pinnedIds.contains(tool.id);
                    return ListTile(
                      key: ValueKey('pinned-opt-${tool.id}'),
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: Checkbox(
                        value: checked,
                        onChanged: (_) => settings.togglePinnedTool(tool.id),
                      ),
                      title: Text(
                        context.tr(tool.title),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: ReorderableDragStartListener(
                        index: i,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: OutlineSymbol(
                            Icons.drag_handle_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabletCompactRail extends StatelessWidget {
  const _TabletCompactRail({
    required this.index,
    required this.activeRouteName,
    required this.onToggleExpand,
    required this.onPage,
    required this.onOpenTool,
    required this.onLivePlot,
    required this.onCreate,
  });

  final int index;
  final String? activeRouteName;
  final VoidCallback onToggleExpand;
  final ValueChanged<int> onPage;
  final ValueChanged<ToolDef> onOpenTool;
  final VoidCallback onLivePlot;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final activeTool = activeRouteName?.startsWith('tool/') == true
        ? activeRouteName!.substring(5)
        : null;
    final calcTool = toolById('elevation_calc');
    final levelTool = toolById('leveling4');
    final traverseTool = toolById('traverse');
    final pointsTool = toolById('control_points');

    Widget railItem({
      Key? key,
      required IconData icon,
      required String tooltip,
      required bool selected,
      required VoidCallback onTap,
    }) {
      final fg = selected ? colors.primary : colors.onSurfaceVariant;
      return Tooltip(
        message: context.tr(tooltip),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Material(
            color: selected
                ? colors.primary.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              key: key,
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                SurveyHaptics.selection(context);
                onTap();
              },
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: OutlineSymbol(icon, size: 20, color: fg),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      color: colors.surfaceContainerLowest,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: kTopBarTopInset),
        child: Column(
          children: [
            SizedBox(
              height: kTopBarHeight,
              child: Center(
                child: WorkspaceSidebarControl(
                  open: false,
                  onToggle: onToggleExpand,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Divider(
                height: 1,
                thickness: 0.7,
                color: colors.outlineVariant.withValues(alpha: 0.55),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    railItem(
                      key: const ValueKey('sidebar-brand-home'),
                      icon: Icons.dashboard_outlined,
                      tooltip: '首页工作台',
                      selected: activeTool == null && index == 0,
                      onTap: () => onPage(0),
                    ),
                    if (calcTool != null)
                      railItem(
                        key: const ValueKey('rail-tool-elevation_calc'),
                        icon: calcTool.icon,
                        tooltip: calcTool.title,
                        selected: activeTool == calcTool.id,
                        onTap: () => onOpenTool(calcTool),
                      ),
                    railItem(
                      key: const ValueKey('rail-library'),
                      icon: Icons.widgets_outlined,
                      tooltip: '工具库',
                      selected: activeTool == null && index == 3,
                      onTap: () => onPage(3),
                    ),
                    if (levelTool != null)
                      railItem(
                        key: const ValueKey('rail-tool-leveling4'),
                        icon: levelTool.icon,
                        tooltip: levelTool.title,
                        selected: activeTool == levelTool.id,
                        onTap: () => onOpenTool(levelTool),
                      ),
                    if (traverseTool != null)
                      railItem(
                        key: const ValueKey('rail-tool-traverse'),
                        icon: traverseTool.icon,
                        tooltip: traverseTool.title,
                        selected: activeTool == traverseTool.id,
                        onTap: () => onOpenTool(traverseTool),
                      ),
                    if (pointsTool != null)
                      railItem(
                        key: const ValueKey('rail-tool-control_points'),
                        icon: pointsTool.icon,
                        tooltip: pointsTool.title,
                        selected: activeTool == pointsTool.id,
                        onTap: () => onOpenTool(pointsTool),
                      ),
                    railItem(
                      key: const ValueKey('rail-liveplot'),
                      icon: Icons.polyline_outlined,
                      tooltip: '实时坐标图',
                      selected: activeTool == null && index == 5,
                      onTap: onLivePlot,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Tooltip(
              message: context.tr('新建测量'),
              child: SizedBox.square(
                dimension: 42,
                child: FilledButton(
                  key: const ValueKey('rail-new-survey'),
                  onPressed: () {
                    SurveyHaptics.light(context);
                    onCreate();
                  },
                  style: FilledButton.styleFrom(
                    padding: EdgeInsets.zero,
                    shape: const CircleBorder(),
                    minimumSize: const Size.square(42),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Icon(Icons.add_rounded, size: 21),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox.square(
              dimension: 42,
              child: IconButton.filledTonal(
                key: const ValueKey('sidebar-settings'),
                padding: EdgeInsets.zero,
                tooltip: context.tr('设置'),
                isSelected: activeTool == null && index == 4,
                onPressed: () {
                  SurveyHaptics.selection(context);
                  onPage(4);
                },
                icon: const OutlineSymbol(Icons.settings_outlined, size: 20),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarEntry extends StatelessWidget {
  const _SidebarEntry(
      {super.key,
      required this.title,
      required this.icon,
      required this.onTap,
      this.onOptions,
      this.selected = false,
      this.quiet = false});
  final String title;
  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback? onOptions;
  final bool selected;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = selected
        ? colors.primary
        : quiet
            ? colors.onSurfaceVariant
            : colors.onSurface;
    return Semantics(
      selected: selected,
      child: SpringPress(
        scaleDown: .985,
        duration: const Duration(milliseconds: 80),
        child: Material(
          color: selected
              ? colors.primary.withValues(alpha: .12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              SurveyHaptics.selection(context);
              onTap();
            },
            onLongPress: onOptions,
            onSecondaryTap: onOptions,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: kSidebarIconSlotWidth,
                      child: Center(
                        child: OutlineSymbol(icon, color: foreground, size: 18),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textHeightBehavior: kSurveyTextHeightBehavior,
                            style: TextStyle(
                                color: foreground,
                                fontSize: quiet ? 13.5 : 14.5,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500))),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
