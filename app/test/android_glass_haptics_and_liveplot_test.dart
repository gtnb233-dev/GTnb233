import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/main.dart';
import 'package:survey_pro/platform/native_bridge_contract.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/live_plot_controller.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/theme/workspace_layout.dart';
import 'package:survey_pro/ui/pages/settings_page.dart';
import 'package:survey_pro/ui/pages/tools_page.dart';
import 'package:survey_pro/ui/pages/tools/control_points_page.dart';
import 'package:survey_pro/ui/pages/tools/csms_pro_tools.dart';
import 'package:survey_pro/ui/pages/tools/elevation_calc_page.dart';
import 'package:survey_pro/ui/pages/tools/four_order_leveling.dart';
import 'package:survey_pro/ui/widgets/apple_icons.dart';
import 'package:survey_pro/ui/widgets/compact_controls.dart';
import 'package:survey_pro/ui/widgets/foundation.dart';
import 'package:survey_pro/ui/widgets/fps_monitor.dart';
import 'package:survey_pro/ui/widgets/glass_nav.dart';
import 'package:survey_pro/ui/widgets/haptics.dart';
import 'package:survey_pro/ui/widgets/liquid_glass.dart';
import 'package:survey_pro/ui/widgets/measurement_units_button.dart';
import 'package:survey_pro/ui/widgets/outline_symbol.dart';
import 'package:survey_pro/ui/widgets/overlays.dart';
import 'package:survey_pro/ui/widgets/sliding_bottom_nav.dart';
import 'package:survey_pro/ui/widgets/survey_charts.dart';
import 'package:survey_pro/ui/widgets/workspace_popover.dart';
import 'package:survey_pro/ui/windows/windows_desktop_environment.dart';
import 'package:survey_pro/ui/windows/windows_settings_dialog.dart';

import 'support/app_scope.dart';

Widget _wrapPage(
  Widget child, {
  AppSettings? settings,
  LivePlotController? livePlot,
  ControlPointStore? controlPoints,
}) {
  final s = settings ?? AppSettings();
  Widget body = MaterialApp(
    locale: s.language.locale,
    localizationsDelegates: SurveyStrings.delegates,
    supportedLocales: AppLanguage.supportedLocales,
    home: Scaffold(body: child),
  );
  if (livePlot != null) {
    body = LivePlotScope(controller: livePlot, child: body);
  }
  return AppScope(
    settings: s,
    controlPoints: controlPoints,
    child: body,
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('液态玻璃与平板竖屏底栏', () {
    testWidgets('Android 开启/关闭液态玻璃开关真实切换 BackdropFilter', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      await settings.setPortraitGlassNav(true);
      await settings.setGlassNav(true);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: SurveyApp(settings: settings, drafts: DraftStore()),
        ),
      );
      await tester.pumpAndSettle();

      final bottomNav =
          find.byKey(const ValueKey('android-portrait-bottom-nav'));
      expect(bottomNav, findsOneWidget);
      expect(
        find.descendant(of: bottomNav, matching: find.byType(BackdropFilter)),
        findsOneWidget,
      );

      // 关闭液态玻璃后立即切换为纯实色无模糊
      await settings.setGlassNav(false);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: bottomNav, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Android 平板竖屏开启竖屏玻璃底栏显示胶囊底栏并隐藏左侧轨，横屏保持侧轨',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1280);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      await settings.setPortraitGlassNav(true);
      await settings.setGlassNav(true);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: SurveyApp(settings: settings, drafts: DraftStore()),
        ),
      );
      await tester.pumpAndSettle();

      final bottomNav =
          find.byKey(const ValueKey('android-portrait-bottom-nav'));
      expect(bottomNav, findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-compact-rail')), findsNothing);
      expect(
        find.descendant(of: bottomNav, matching: find.byType(BackdropFilter)),
        findsOneWidget,
      );

      // 旋转至平板横屏：自动隐藏底部胶囊栏并恢复常驻侧轨
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(bottomNav, findsNothing);
      expect(
        find.byKey(const ValueKey('workspace-compact-rail')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('LiquidGlassSurface 切换模糊状态时不重建子状态', (tester) async {
      var initCount = 0;
      double sigma = 0;
      late StateSetter setOuterState;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              setOuterState = setState;
              return LiquidGlassSurface(
                blurSigma: sigma,
                child: _CountingChild(onInit: () => initCount++),
              );
            },
          ),
        ),
      );
      expect(initCount, 1);
      expect(find.byType(BackdropFilter), findsNothing);

      setOuterState(() => sigma = 14);
      await tester.pump();
      expect(initCount, 1);
      expect(find.byType(BackdropFilter), findsOneWidget);

      setOuterState(() => sigma = 0);
      await tester.pump();
      expect(initCount, 1);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  group('侧边栏自动收起设置与三级触感反馈', () {
    test('sidebarAutoCollapse 默认关闭并支持持久化恢复', () async {
      final s1 = AppSettings();
      await s1.load();
      expect(s1.sidebarAutoCollapse, isFalse);

      await s1.setSidebarAutoCollapse(true);
      expect(s1.sidebarAutoCollapse, isTrue);

      final s2 = AppSettings();
      await s2.load();
      expect(s2.sidebarAutoCollapse, isTrue);
    });

    testWidgets('平板侧栏点击工具在 sidebarAutoCollapse=false 时保持展开', (tester) async {
      tester.view.physicalSize = const Size(1024, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      await settings.setSidebarCollapsed(false);
      await settings.setSidebarAutoCollapse(false);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: SurveyApp(settings: settings, drafts: DraftStore()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('workspace-sidebar')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sidebar-tool-leveling4')));
      await tester.pumpAndSettle();

      // 保持展开状态不自动收回
      expect(settings.sidebarCollapsed, isFalse);
      expect(find.byKey(const ValueKey('workspace-sidebar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SurveyHaptics 遵循 settings.haptic 开关并按轻/中/选择三级派发',
        (tester) async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          calls.add(call.arguments.toString());
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final settings = AppSettings();
      await settings.setHaptic(true);
      late BuildContext captured;

      await tester.pumpWidget(
        SettingsScope(
          settings: settings,
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            home: Builder(
              builder: (context) {
                captured = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      SurveyHaptics.selection(captured);
      SurveyHaptics.light(captured);
      SurveyHaptics.medium(captured);
      await tester.pump();
      expect(calls, [
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.lightImpact',
        'HapticFeedbackType.mediumImpact',
      ]);

      calls.clear();
      await settings.setHaptic(false);
      await tester.pump();
      SurveyHaptics.selection(captured);
      SurveyHaptics.light(captured);
      SurveyHaptics.medium(captured);
      await tester.pump();
      expect(calls, isEmpty);
    });
  });

  group('正圆闭环示意图与 LivePlot 实时同步', () {
    test('buildLevelingLivePlotSnapshot 闭合环生成严格等半径正圆轨道与虚线闭合弧', () {
      final closedSnap = buildLevelingLivePlotSnapshot(
        title: '四等水准测量',
        sourceToolId: 'leveling4',
        sourceLabel: '闭合水准环',
        pointNames: const ['BM1', 'TP1', 'TP2', 'TP3', 'TP4'],
        heightsM: const [50.0, 50.001, 50.001, 50.003, 50.0],
        distancesM: const [100, 100, 100, 100],
        stationDiffsMm: const [3.0, 2.0, 4.0, -1.0],
        isClosed: true,
        misclosureMm: 8.0,
      );

      expect(closedSnap.surveyNorthUp, isTrue);
      expect(closedSnap.points.length, 5);
      // 4 条实线测站圆弧 + 1 条虚线闭合回起点圆弧
      expect(closedSnap.paths.length, 5);
      expect(closedSnap.paths.last.dashed, isTrue);

      // 所有节点与采样圆弧点严格落在圆心 (100, 100) 半径 80 的正圆上
      for (final p in closedSnap.points) {
        final r = math.sqrt(
          (p.x - 100.0) * (p.x - 100.0) + (p.y - 100.0) * (p.y - 100.0),
        );
        expect(r, closeTo(80.0, 1e-6));
      }
      for (final path in closedSnap.paths) {
        expect(path.points.length, greaterThanOrEqualTo(10));
        for (final p in path.points) {
          final r = math.sqrt(
            (p.x - 100.0) * (p.x - 100.0) + (p.y - 100.0) * (p.y - 100.0),
          );
          expect(r, closeTo(80.0, 1e-6));
        }
      }

      // 附合路线生成里程–高程纵断面
      final openSnap = buildLevelingLivePlotSnapshot(
        title: '四等水准测量',
        sourceToolId: 'leveling4',
        sourceLabel: '四等水准测量',
        pointNames: const ['BM1', 'TP1', 'BM2'],
        heightsM: const [50.0, 50.5, 51.0],
        distancesM: const [80, 120],
        isClosed: false,
      );
      expect(openSnap.surveyNorthUp, isFalse);
      expect(openSnap.points.first.x, 0.0);
      expect(openSnap.points.last.x, 200.0);
      expect(openSnap.lines.length, 2);
    });

    testWidgets('LevelingProfileChart 闭合环示意采用正圆轨道并支持按圆弧象限点击选站',
        (tester) async {
      int? selected;
      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);

      await tester.pumpWidget(
        _wrapPage(
          SizedBox(
            width: 420,
            child: LevelingProfileChart(
              pointNames: const ['BM1', 'TP1', 'TP2', 'TP3', 'BM1'],
              heightsM: const [50.0, 50.1, 50.2, 50.15, 50.0],
              distancesM: const [100, 100, 100, 100],
              stationDiffsMm: const [100, 100, -50, -150],
              correctionsMm: const [-2, -2, -2, -2],
              isClosed: true,
              misclosureMm: 8.0,
              onStationSelected: (i) => selected = i,
            ),
          ),
          settings: settings,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('闭合环示意'));
      await tester.pumpAndSettle();

      final canvasFinder =
          find.byKey(const ValueKey('leveling-closed-loop-canvas'));
      expect(canvasFinder, findsOneWidget);
      final rect = tester.getRect(canvasFinder);
      final r = math.max(
        34.0,
        math.min(
              math.max(56.0, rect.width - 136.0),
              math.max(56.0, rect.height - 96.0),
            ) /
            2,
      );
      // 点击第 1 站圆弧中点（1:30 方向，即 -pi/4）
      final tap1 = Offset(
        rect.center.dx + r * math.cos(-math.pi / 4),
        rect.center.dy + r * math.sin(-math.pi / 4),
      );
      await tester.tapAt(tap1);
      await tester.pump();
      expect(selected, 0);

      // 点击第 3 站圆弧中点（7:30 方向，即 3*pi/4）
      final tap3 = Offset(
        rect.center.dx + r * math.cos(3 * math.pi / 4),
        rect.center.dy + r * math.sin(3 * math.pi / 4),
      );
      await tester.tapAt(tap3);
      await tester.pump();
      expect(selected, 2);
    });

    testWidgets('四等水准页无平面点时仍实时推送正圆闭环快照到 LivePlotScope', (tester) async {
      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      final livePlot = LivePlotController();
      addTearDown(livePlot.dispose);

      await tester.pumpWidget(
        _wrapPage(
          const FourOrderLevelingPage(),
          settings: settings,
          livePlot: livePlot,
        ),
      );
      await tester.pumpAndSettle();

      await loadPageSample(tester);
      await tester.pumpAndSettle();

      expect(livePlot.current, isNotNull);
      expect(livePlot.current!.sourceToolId, 'leveling4');
      expect(livePlot.current!.surveyNorthUp, isTrue);
      expect(livePlot.current!.paths.length, greaterThanOrEqualTo(4));
      for (final p in livePlot.current!.points) {
        final r = math.sqrt(
          (p.x - 100.0) * (p.x - 100.0) + (p.y - 100.0) * (p.y - 100.0),
        );
        expect(r, closeTo(80.0, 1e-6));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('英文环境下 SettingsPage 新设置项零中文残留（Zero-CJK）', (tester) async {
      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.english);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: _wrapPage(
            const SettingsPage(),
            settings: settings,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cjk = RegExp(r'[\u4e00-\u9fff]');
      for (final w in tester.allWidgets) {
        if (w is Text) {
          final s = w.data ?? w.textSpan?.toPlainText() ?? '';
          // 语言切换器允许保留「中文（简体）」语言自称
          if (s == '中文（简体）') continue;
          expect(cjk.hasMatch(s), isFalse, reason: 'Found CJK text: $s');
        }
      }
    });
  });

  group('底栏计算器全屏与高刷性能优化回归', () {
    testWidgets('平板竖屏底栏包含计算器，点入自动隐藏底栏并由左上角按钮回首页', (tester) async {
      tester.view.physicalSize = const Size(800, 1280);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      await settings.setPortraitGlassNav(true);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: SurveyApp(settings: settings, drafts: DraftStore()),
        ),
      );
      await tester.pumpAndSettle();

      final nav = find.byKey(const ValueKey('android-portrait-bottom-nav'));
      expect(nav, findsOneWidget);
      expect(find.descendant(of: nav, matching: find.text('首页')), findsOneWidget);
      expect(find.descendant(of: nav, matching: find.text('计算器')), findsOneWidget);
      expect(find.descendant(of: nav, matching: find.text('LivePlot')), findsOneWidget);
      expect(find.descendant(of: nav, matching: find.text('设置')), findsOneWidget);
      expect(find.descendant(of: nav, matching: find.text('工具库')), findsNothing);
      // 首页零 IntrinsicHeight，消除双遍布局卡顿
      expect(find.byType(IntrinsicHeight), findsNothing);

      await tester.tap(find.descendant(of: nav, matching: find.text('计算器')));
      await tester.pumpAndSettle();
      expect(find.byType(ElevationCalcPage), findsOneWidget);
      expect(nav, findsNothing);

      final backHome = find.byKey(const ValueKey('calc-exit-to-home'));
      expect(backHome, findsOneWidget);
      await tester.tap(backHome);
      await tester.pumpAndSettle();
      expect(nav, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('工具库网格零 IntrinsicHeight 并在 320x640 @ 1.3x 下无溢出',
        (tester) async {
      tester.view.physicalSize = const Size(320 * 3, 640 * 3);
      tester.view.devicePixelRatio = 3.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: _wrapPage(const ToolsPage(), settings: settings),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(IntrinsicHeight), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Android 设置页支持切换原生最高刷与跟随系统并向原生桥传递 forceMax',
        (tester) async {
      NativeWindowBridge.resetRefreshRateForTest();
      const channel = MethodChannel(kSurveyThemeChannel);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final forceMaxCalls = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'syncDisplayRefreshRate') {
          forceMaxCalls.add(call.arguments);
          final map = call.arguments as Map?;
          return (map?['forceMax'] == false) ? 60.0 : 120.0;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        NativeWindowBridge.resetRefreshRateForTest();
      });

      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      expect(settings.highRefreshRate, isTrue);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: _wrapPage(const SettingsPage(), settings: settings),
        ),
      );
      await tester.pumpAndSettle();

      final seg = find.byKey(const ValueKey('android-refresh-rate-mode'));
      await tester.scrollUntilVisible(seg, 240);
      await tester.pumpAndSettle();
      expect(seg, findsOneWidget);

      await tester.tap(find.descendant(of: seg, matching: find.text('跟随系统')));
      await tester.pumpAndSettle();
      expect(settings.highRefreshRate, isFalse);
      expect(forceMaxCalls.last, {'forceMax': false});
      expect(find.text('跟随系统 · 60 Hz'), findsOneWidget);

      await tester.tap(find.descendant(of: seg, matching: find.text('原生最高刷')));
      await tester.pumpAndSettle();
      expect(settings.highRefreshRate, isTrue);
      expect(forceMaxCalls.last, {'forceMax': true});
      expect(find.text('原生最高刷 · 120 Hz'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('开启实测帧率监测开关挂载 FPS 浮标，进入控制点库自动切换 LivePlot 来源',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);
      final livePlot = LivePlotController();
      addTearDown(livePlot.dispose);
      livePlot.updateSnapshot(
        LivePlotSnapshot(
          title: '旧水准草稿',
          sourceToolId: 'leveling4',
          sourceLabel: '四等水准',
          sourceKind: LivePlotSourceKind.activeDraft,
        ),
        sourceKind: LivePlotSourceKind.activeDraft,
      );

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: SurveyApp(
            settings: settings,
            drafts: DraftStore(),
            livePlot: livePlot,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fps-monitor-overlay')), findsNothing);

      await settings.setShowFpsOverlay(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fps-monitor-overlay')), findsOneWidget);

      await settings.setShowFpsOverlay(false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fps-monitor-overlay')), findsNothing);

      final controlPoints = ControlPointStore();
      addTearDown(controlPoints.dispose);
      await tester.pumpWidget(
        _wrapPage(
          const ControlPointsPage(),
          settings: settings,
          livePlot: livePlot,
          controlPoints: controlPoints,
        ),
      );
      await tester.pumpAndSettle();
      expect(livePlot.current?.sourceToolId, 'control_points');
      expect(livePlot.sourceKind, LivePlotSourceKind.controlPoints);
      expect(tester.takeException(), isNull);
    });

    test('SurveyFpsMonitor 剔除静止空档准确还原 165Hz 活跃帧率且孤立帧不报 1 FPS', () {
      // 两段 165Hz 滑动（间隔 6060us）中间夹 650ms 静止空档，FPS 仍应接近 165 而非 30。
      final samples = <({int vsyncUs, double buildMs, double rasterMs})>[
        for (var i = 0; i < 6; i++)
          (vsyncUs: 1000000 + i * 6061, buildMs: 0.8, rasterMs: 3.2),
        for (var i = 0; i < 6; i++)
          (vsyncUs: 1680000 + i * 6061, buildMs: 0.9, rasterMs: 3.1),
      ];
      final active = SurveyFpsMonitor.computeStatsFromRaw(samples);
      expect(active, isNotNull);
      expect(active!.fps, closeTo(165.0, 1.5));
      expect(active.avgIntervalMs, closeTo(6.06, 0.1));
      expect(active.avgTotalMs, closeTo(3.15, 0.1));

      // 仅两帧且相距 900ms（静止误触发场景）应返回 null，绝不误报 1 FPS。
      final idleOnly = SurveyFpsMonitor.computeStatsFromRaw(const [
        (vsyncUs: 1000000, buildMs: 0.5, rasterMs: 2.0),
        (vsyncUs: 1900000, buildMs: 0.5, rasterMs: 2.0),
      ]);
      expect(idleOnly, isNull);
    });

    testWidgets('冷态 SurfaceCard 首次单击即刻触发 onTap（SpringPress 绝不吞触或延迟）',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: _wrapPage(
            Center(
              child: SurfaceCard(
                key: const ValueKey('cold-surface-card'),
                onTap: () => taps++,
                child: const Text('测试工具卡'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 模拟真实手指按压停留 40ms 后抬起（跨帧）：必须一次触发，不可因重挂载丢失手势。
      final center = tester.getCenter(find.byKey(const ValueKey('cold-surface-card')));
      final g = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      await g.up();
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('切换 SurveyFpsOverlay 开关不重挂载子树（不把用户从设置页踢回首页）',
        (tester) async {
      var initCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: SurveyFpsOverlay(
            enabled: false,
            child: _CountingChild(onInit: () => initCount++),
          ),
        ),
      );
      expect(initCount, 1);
      expect(find.byKey(const ValueKey('fps-monitor-overlay')), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: SurveyFpsOverlay(
            enabled: true,
            child: _CountingChild(onInit: () => initCount++),
          ),
        ),
      );
      await tester.pump();
      expect(initCount, 1);
      expect(find.byKey(const ValueKey('fps-monitor-overlay')), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: SurveyFpsOverlay(
            enabled: false,
            child: _CountingChild(onInit: () => initCount++),
          ),
        ),
      );
      await tester.pump();
      expect(initCount, 1);
      expect(find.byKey(const ValueKey('fps-monitor-overlay')), findsNothing);
    });

    test('SurveyFpsMonitor 剔除 65ms 非连续操作空档避免 165Hz 被误拉低至 80 FPS', () {
      const stepUs = 6061;
      final samples = <({int vsyncUs, double buildMs, double rasterMs})>[
        for (var i = 0; i < 6; i++)
          (vsyncUs: 1000000 + i * stepUs, buildMs: 0.7, rasterMs: 1.8),
        // 两次连续滑动间的 65ms 停顿（应被剔除，而非拉低平均帧率）
        for (var i = 0; i < 6; i++)
          (vsyncUs: 1000000 + 5 * stepUs + 65000 + i * stepUs, buildMs: 0.7, rasterMs: 1.8),
      ];
      final res = SurveyFpsMonitor.computeStatsFromRaw(samples);
      expect(res, isNotNull);
      expect(res!.fps, greaterThan(160));
    });

    testWidgets('液态玻璃开启时 Popover 与 Modal 打开第 0 帧即带 BackdropFilter 无实底闪变',
        (tester) async {
      final settings = AppSettings();
      await settings.load();
      await settings.setGlassNav(true);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: _wrapPage(
            settings: settings,
            Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Builder(
                      builder: (btnCtx) => ElevatedButton(
                        key: const ValueKey('open-glass-popover'),
                        onPressed: () {
                          showWorkspacePopover<void>(
                            anchor: btnCtx,
                            label: '测试弹层',
                            builder: (_) => const SizedBox(
                              width: 180,
                              height: 60,
                              child: Text('弹层内容'),
                            ),
                          );
                        },
                        child: const Text('Popover'),
                      ),
                    ),
                    Builder(
                      builder: (btnCtx) => ElevatedButton(
                        key: const ValueKey('open-glass-modal'),
                        onPressed: () {
                          SurveyModal.show<void>(
                            btnCtx,
                            title: '测试模态框',
                            child: const Text('模态内容'),
                          );
                        },
                        child: const Text('Modal'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1) Popover 刚触发 20ms（仍在展开动画中）即应已挂载 BackdropFilter，
      //    且外层绝无 Opacity/FadeTransition 包裹 BackdropFilter（防 Skia saveLayer 末帧跳变）。
      await tester.tap(find.byKey(const ValueKey('open-glass-popover')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      final popBackdrop = find.descendant(
        of: find.byKey(const ValueKey('workspace-popover')),
        matching: find.byType(BackdropFilter),
      );
      expect(popBackdrop, findsOneWidget);
      for (final op in tester.widgetList<Opacity>(
        find.ancestor(of: popBackdrop, matching: find.byType(Opacity)),
      )) {
        expect(op.opacity, 1.0);
      }
      for (final fade in tester.widgetList<FadeTransition>(
        find.ancestor(of: popBackdrop, matching: find.byType(FadeTransition)),
      )) {
        expect(fade.opacity.value, 1.0);
      }
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      // 2) Modal 刚触发 20ms（仍在入场动画中）即应已挂载 BackdropFilter，且外层无 FadeTransition 隔断模糊。
      await tester.tap(find.byKey(const ValueKey('open-glass-modal')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      final modalBackdrop = find.byType(BackdropFilter);
      expect(modalBackdrop, findsOneWidget);
      for (final fade in tester.widgetList<FadeTransition>(
        find.ancestor(of: modalBackdrop, matching: find.byType(FadeTransition)),
      )) {
        expect(fade.opacity.value, 1.0);
      }
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Android 液态玻璃双设计语言（Apple Liquid Glass HIG vs Google Material 3）与 SpringPress 零重建',
        (tester) async {
      final settings = AppSettings();
      await settings.load();
      await settings.setGlassNav(true);
      var tapped = 0;
      var cardBuilds = 0;

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: _wrapPage(
            settings: settings,
            Scaffold(
              body: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SurfaceCard(
                    onTap: () => tapped++,
                    child: Builder(
                      builder: (ctx) {
                        cardBuilds++;
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const OutlineSymbol(Icons.dashboard_outlined),
                            Icon(surveyIcon(ctx, Icons.ios_share)),
                            const Text('双设计语言卡片'),
                          ],
                        );
                      },
                    ),
                  ),
                  SurveySwitchTile(
                    value: true,
                    onChanged: (_) {},
                    title: const Text('示例开关'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Container cardContainer() => tester.widget<Container>(
            find
                .ancestor(
                  of: find.text('双设计语言卡片'),
                  matching: find.byType(Container),
                )
                .first,
          );
      // 1) 液态玻璃开启：遵循 Apple HIG（内容层克制分组卡 #FFFFFF + 0.5pt 发丝线无玻璃叠玻璃，
      //    图标切为 CupertinoIcons，开关为 CupertinoSwitch）。
      final onDeco = cardContainer().decoration! as BoxDecoration;
      expect(onDeco.color, const Color(0xFFFFFFFF));
      expect(onDeco.gradient, isNull);
      expect(find.byIcon(CupertinoIcons.square_grid_2x2), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.share), findsOneWidget);
      expect(find.byType(CupertinoSwitch), findsOneWidget);

      final buildsBeforeTap = cardBuilds;
      await tester.tap(find.text('双设计语言卡片'));
      await tester.pumpAndSettle();
      expect(tapped, 1);
      expect(cardBuilds, buildsBeforeTap);

      // 2) 液态玻璃关闭：自动切换为 Google 官方 Material Design 3（Material 图标 + Material Switch）。
      await settings.setGlassNav(false);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.dashboard_outlined), findsOneWidget);
      expect(find.byIcon(Icons.ios_share), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
      expect(find.byType(CupertinoSwitch), findsNothing);
    });

    testWidgets('Windows 桌面端彻底移除液态玻璃开关与模糊并保留满帧监测入口',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setGlassNav(true);
      final prefs = WindowsDesktopPreferences();

      await tester.pumpWidget(
        AppScope(
          settings: settings,
          child: MaterialApp(
            theme: buildAppTheme(Brightness.dark, windowsDesktop: true).copyWith(
              platform: TargetPlatform.windows,
            ),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Column(
                  children: [
                    const LiquidGlassSurface(
                      blurSigma: 14,
                      child: Text('Windows 桌面容器'),
                    ),
                    ElevatedButton(
                      key: const ValueKey('open-win-settings'),
                      onPressed: () {
                        showWindowsSettingsDialog(
                          ctx,
                          preferences: prefs,
                          onCheckUpdates: () {},
                        );
                      },
                      child: const Text('Open Settings'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Windows 端即便传入 blurSigma > 0 也绝不挂载 BackdropFilter。
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.tap(find.byKey(const ValueKey('open-win-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('windows-settings-nav-appearance')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('windows-settings-glass-nav')), findsNothing);
      expect(find.byKey(const ValueKey('windows-settings-refresh-rate')), findsOneWidget);
      expect(find.byKey(const ValueKey('windows-settings-fps-overlay')), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  group('Apple Liquid Glass 光学交互物理与全胶囊覆盖回归', () {
    test('liquidGlassRubberBand 满足奇函数单调阻尼与严格上界约束', () {
      expect(liquidGlassRubberBand(0), 0.0);
      final p1 = liquidGlassRubberBand(24, maxPull: 8.0, stiffness: 68.0);
      final p2 = liquidGlassRubberBand(96, maxPull: 8.0, stiffness: 68.0);
      final p3 = liquidGlassRubberBand(800, maxPull: 8.0, stiffness: 68.0);
      expect(p1, greaterThan(0.0));
      expect(p2, greaterThan(p1));
      expect(p3, greaterThan(p2));
      expect(p3, lessThanOrEqualTo(8.0));
      expect(
        liquidGlassRubberBand(-48, maxPull: 8.0, stiffness: 68.0),
        closeTo(-liquidGlassRubberBand(48, maxPull: 8.0, stiffness: 68.0), 1e-9),
      );
    });

    testWidgets('LiquidGlassInteractive 按住外拉触发弹性位移与触摸点光影且子组件零重建',
        (tester) async {
      var childBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark, appleLiquidGlass: true)
              .copyWith(platform: TargetPlatform.android),
          home: Scaffold(
            body: Center(
              child: LiquidGlassSurface(
                width: 140,
                height: 44,
                borderRadius: BorderRadius.circular(999),
                blurSigma: 8,
                interactive: true,
                maxPull: 8.0,
                child: Builder(
                  builder: (_) {
                    childBuilds++;
                    return const Center(child: Text('光学胶囊'));
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final buildsBefore = childBuilds;

      final pillCenter = tester.getCenter(find.text('光学胶囊'));
      final gesture = await tester.startGesture(pillCenter);
      await tester.pump();

      // 按住即亮起触摸点光影，且不触发子组件重建。
      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is TouchIlluminationPainter,
        ),
        findsOneWidget,
      );
      expect(childBuilds, buildsBefore);

      // 向右下方外拉 60dp：胶囊发生阻尼弹性位移，幅度受 maxPull 约束。
      await gesture.moveTo(pillCenter + const Offset(60, 24));
      await tester.pump();
      final movedCenter = tester.getCenter(find.text('光学胶囊'));
      expect(movedCenter.dx, greaterThan(pillCenter.dx + 1.0));
      expect(movedCenter.dx, lessThan(pillCenter.dx + 9.0));
      expect(movedCenter.dy, greaterThan(pillCenter.dy + 0.5));
      expect(childBuilds, buildsBefore);

      // 松手弹簧回弹复位，光影淡出，依然零子组件重建。
      await gesture.up();
      await tester.pumpAndSettle();
      final restoredCenter = tester.getCenter(find.text('光学胶囊'));
      expect(restoredCenter.dx, closeTo(pillCenter.dx, 0.5));
      expect(restoredCenter.dy, closeTo(pillCenter.dy, 0.5));
      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is TouchIlluminationPainter,
        ),
        findsNothing,
      );
      expect(childBuilds, buildsBefore);
    });

    testWidgets('GlassNavBar 拖动触发放大棱镜水滴与越界回拉弹性复位', (tester) async {
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark, appleLiquidGlass: true)
              .copyWith(platform: TargetPlatform.android),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: GlassNavBar(
                index: selected,
                items: const [
                  GlassNavItem(
                    label: '首页',
                    icon: Icons.dashboard_outlined,
                    selectedIcon: Icons.dashboard,
                  ),
                  GlassNavItem(
                    label: '工具库',
                    icon: Icons.apps_outlined,
                    selectedIcon: Icons.apps,
                  ),
                  GlassNavItem(
                    label: '设置',
                    icon: Icons.settings_outlined,
                    selectedIcon: Icons.settings,
                  ),
                ],
                onSelect: (i) => selected = i,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final dockFinder = find.descendant(
        of: find.byType(GlassNavBar),
        matching: find.byType(ClipRRect),
      );
      final indicatorFinder = find.byKey(SlidingBottomNav.indicatorKey);
      final restDock = tester.getRect(dockFinder);
      final restIndW = tester.getSize(indicatorFinder).width;

      // 从左侧向外拖过左边界，触发棱镜放大水滴 + 整条浮栏向左弹性回拉。
      final drag = await tester.startGesture(
        Offset(restDock.left + restDock.width / 6, restDock.center.dy),
      );
      await drag.moveTo(Offset(restDock.left - 48, restDock.center.dy - 16));
      await tester.pump();
      expect(tester.getSize(indicatorFinder).width, greaterThan(restIndW));
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter is OpticalGlassRimPainter &&
              (w.painter! as OpticalGlassRimPainter).prismatic,
        ),
        findsOneWidget,
      );
      expect(tester.getRect(dockFinder).left, lessThan(restDock.left - 1.0));

      await drag.up();
      await tester.pumpAndSettle();
      expect(tester.getRect(dockFinder).left, closeTo(restDock.left, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('全量胶囊控件在苹果液态玻璃开启时挂载互动玻璃，关闭后切回 Material 3 零模糊',
        (tester) async {
      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      await settings.setGlassNav(true);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: AppScope(
            settings: settings,
            child: ListenableBuilder(
              listenable: settings,
              builder: (context, _) => MaterialApp(
                theme: buildAppTheme(
                  Brightness.light,
                  appleLiquidGlass: settings.floatingGlassNav,
                ).copyWith(platform: TargetPlatform.android),
                home: Scaffold(
                  body: Column(
                    children: [
                      SurveySegmentedControl<int>(
                        segments: const [
                          ButtonSegment(value: 0, label: Text('附合')),
                          ButtonSegment(value: 1, label: Text('闭合')),
                        ],
                        selected: const {0},
                        onSelectionChanged: (_) {},
                      ),
                      const InlineLengthUnitChip(),
                      const InlineAngleModeChip(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 开启 Apple Liquid Glass：三个胶囊均挂载交互玻璃与光学模糊。
      expect(find.byType(LiquidGlassInteractive), findsNWidgets(3));
      expect(find.byType(BackdropFilter), findsNWidgets(3));

      // 关闭液态玻璃：三个胶囊全部退回官方 Material 3，零交互玻璃与零 BackdropFilter。
      await settings.setGlassNav(false);
      await tester.pumpAndSettle();
      expect(find.byType(LiquidGlassInteractive), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  group('图表滚轮缩放、卡片输入、安卓无长按提示、滑选胶囊与计算器防偏移回归', () {
    testWidgets('InteractiveAxisViewport 鼠标滚轮放大与缩小均独占事件不被父滚动截胡',
        (tester) async {
      final scrollCtrl = ScrollController();
      addTearDown(scrollCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scrollCtrl,
              child: const Column(
                children: [
                  SizedBox(
                    width: 400,
                    height: 240,
                    child: InteractiveAxisViewport(
                      canvasKey: ValueKey('wheel-chart'),
                      child: ColoredBox(color: Colors.blueGrey),
                    ),
                  ),
                  SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final center = tester.getCenter(find.byKey(const ValueKey('wheel-chart')));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: center);
      addTearDown(mouse.removePointer);

      // 滚轮向上放大 -> 出现重置视图按钮
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chart-zoom-reset')), findsOneWidget);
      expect(scrollCtrl.offset, 0.0);

      // 滚轮向下缩小 -> 顺利缩回 1.0（重置按钮消失）且页面未滚动
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chart-zoom-reset')), findsNothing);
      expect(scrollCtrl.offset, 0.0);
    });

    testWidgets('SettlementMonitorPage 默认渲染四等水准同款卡片输入并保留文本切换',
        (tester) async {
      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      await tester.pumpWidget(
        _wrapPage(const SettlementMonitorPage(), settings: settings),
      );
      await tester.pumpAndSettle();

      expect(find.text('监测点三期高程卡片'), findsOneWidget);
      expect(find.text('添加监测点'), findsOneWidget);
      expect(find.text('卡片'), findsOneWidget);
      expect(find.text('文本'), findsOneWidget);
    });

    testWidgets('安卓端主题禁用长按文字 Tooltip，长按侧栏设置直接打开设置页且侧栏不显示冗余工具库',
        (tester) async {
      final androidTheme = buildAppTheme(
        Brightness.dark,
        windowsDesktop: false,
        appleLiquidGlass: true,
      );
      expect(androidTheme.tooltipTheme.triggerMode, TooltipTriggerMode.manual);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);
      await settings.setSidebarCollapsed(false);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: SurveyApp(settings: settings, drafts: DraftStore()),
        ),
      );
      await tester.pumpAndSettle();

      // 安卓侧边栏隐藏冗余“工具库”项
      expect(find.byKey(const ValueKey('sidebar-tool-library')), findsNothing);

      // 长按设置按钮直接打开设置页，不弹文字提示框
      await tester.longPress(find.byKey(const ValueKey('sidebar-settings')));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
    });

    testWidgets('并列胶囊支持手指滑选：SurveySegmentedControl 与 InlineLengthUnitChip',
        (tester) async {
      var selectedSeg = 0;
      final settings = AppSettings();
      await settings.setLanguage(AppLanguage.chinese);
      await settings.setLengthUnit(LengthUnit.meter);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: AppScope(
            settings: settings,
            child: StatefulBuilder(
              builder: (context, setLocal) => MaterialApp(
                theme: buildAppTheme(Brightness.dark, appleLiquidGlass: true)
                    .copyWith(platform: TargetPlatform.android),
                home: Scaffold(
                  body: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SurveySegmentedControl<int>(
                          key: const ValueKey('slide-seg'),
                          alwaysSlide: true,
                          segments: const [
                            ButtonSegment(value: 0, label: Text('基础')),
                            ButtonSegment(value: 1, label: Text('科学')),
                            ButtonSegment(value: 2, label: Text('换算')),
                          ],
                          selected: {selectedSeg},
                          onSelectionChanged: (v) =>
                              setLocal(() => selectedSeg = v.first),
                        ),
                        const SizedBox(height: 16),
                        const InlineLengthUnitChip(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final segRect = tester.getRect(find.byKey(const ValueKey('slide-seg')));
      await tester.dragFrom(
        Offset(segRect.left + segRect.width * 0.16, segRect.center.dy),
        Offset(segRect.width * 0.70, 0),
      );
      await tester.pumpAndSettle();
      expect(selectedSeg, 2);

      final unitRect =
          tester.getRect(find.byKey(const ValueKey('inline-length-unit-chip')));
      await tester.dragFrom(
        Offset(unitRect.left + unitRect.width * 0.16, unitRect.center.dy),
        Offset(unitRect.width * 0.72, 0),
      );
      await tester.pumpAndSettle();
      expect(settings.lengthUnit, LengthUnit.millimeter);
    });

    testWidgets('安卓计算器点击换算时顶部模式胶囊水平位置零偏移', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: _wrapPage(
            ElevationCalcPage(onExitToHome: () {}),
            settings: settings,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final modeFinder = find.byKey(const ValueKey('elevation-calc-mode'));
      final beforeCenterX = tester.getCenter(modeFinder).dx;

      await tester.tap(find.descendant(of: modeFinder, matching: find.text('换算')));
      await tester.pumpAndSettle();

      final afterCenterX = tester.getCenter(modeFinder).dx;
      expect(afterCenterX, closeTo(beforeCenterX, 0.5));
    });

    testWidgets('竖屏首页上方展开侧栏隐藏重复搜索按钮，切入工具页后再展开则恢复显示', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);
      await settings.setSidebarCollapsed(true);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: SurveyApp(settings: settings, drafts: DraftStore()),
        ),
      );
      await tester.pumpAndSettle();

      // 首页展开侧栏：主页顶栏已有搜索，侧栏不重复显示搜索按钮
      await tester.tap(find.byKey(const ValueKey('sidebar-toggle-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sidebar-search-btn')), findsNothing);

      // 点开四等水准后再展开侧栏：此时恢复显示侧栏搜索按钮
      await tester.tap(find.byKey(const ValueKey('sidebar-tool-leveling4')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sidebar-toggle-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sidebar-search-btn')), findsOneWidget);
    });

    testWidgets('底部导航栏静止态无突兀悬浮玻璃层，手指按住任意页签立即浮现液态玻璃水滴与触摸点光影',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark, appleLiquidGlass: true)
              .copyWith(platform: TargetPlatform.android),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: GlassNavBar(
                index: 0,
                items: const [
                  GlassNavItem(
                    label: '首页',
                    icon: Icons.dashboard_outlined,
                    selectedIcon: Icons.dashboard,
                  ),
                  GlassNavItem(
                    label: '计算器',
                    icon: Icons.calculate_outlined,
                    selectedIcon: Icons.calculate,
                  ),
                  GlassNavItem(
                    label: '设置',
                    icon: Icons.settings_outlined,
                    selectedIcon: Icons.settings,
                  ),
                ],
                onSelect: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 静止态：无棱镜液态玻璃边框层、无触摸点光影
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter is OpticalGlassRimPainter &&
              (w.painter! as OpticalGlassRimPainter).prismatic,
        ),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is TouchIlluminationPainter,
        ),
        findsNothing,
      );

      // 手指点按「计算器」第 0 帧：立刻在「计算器」处浮现棱镜液态玻璃水滴 + 触摸点光影照射
      final calcCenter = tester.getCenter(find.text('计算器'));
      final press = await tester.startGesture(calcCenter);
      await tester.pump();
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter is OpticalGlassRimPainter &&
              (w.painter! as OpticalGlassRimPainter).prismatic,
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is TouchIlluminationPainter,
        ),
        findsOneWidget,
      );
      await press.up();
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter is OpticalGlassRimPainter &&
              (w.painter! as OpticalGlassRimPainter).prismatic,
        ),
        findsNothing,
      );
    });
  });
}

class _CountingChild extends StatefulWidget {
  const _CountingChild({required this.onInit});
  final VoidCallback onInit;

  @override
  State<_CountingChild> createState() => _CountingChildState();
}

class _CountingChildState extends State<_CountingChild> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 120, height: 48);
}
