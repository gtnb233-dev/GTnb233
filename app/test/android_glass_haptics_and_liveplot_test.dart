import 'dart:math' as math;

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
import 'package:survey_pro/theme/workspace_layout.dart';
import 'package:survey_pro/ui/pages/settings_page.dart';
import 'package:survey_pro/ui/pages/tools_page.dart';
import 'package:survey_pro/ui/pages/tools/control_points_page.dart';
import 'package:survey_pro/ui/pages/tools/elevation_calc_page.dart';
import 'package:survey_pro/ui/pages/tools/four_order_leveling.dart';
import 'package:survey_pro/ui/widgets/foundation.dart';
import 'package:survey_pro/ui/widgets/fps_monitor.dart';
import 'package:survey_pro/ui/widgets/haptics.dart';
import 'package:survey_pro/ui/widgets/liquid_glass.dart';
import 'package:survey_pro/ui/widgets/survey_charts.dart';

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
