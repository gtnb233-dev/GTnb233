import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_core/survey_core.dart';
import 'package:survey_pro/engine/rust_bridge.dart';
import 'package:survey_pro/export/export_service.dart';
import 'package:survey_pro/export/leveling_handbook_xlsx.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/main.dart';
import 'package:survey_pro/nav/tools.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/live_plot_controller.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/theme/compact_workspace_theme.dart';
import 'package:survey_pro/theme/ui_style.dart';
import 'package:survey_pro/theme/workspace_layout.dart';
import 'package:survey_pro/ui/pages/home_page.dart';
import 'package:survey_pro/ui/pages/tools_page.dart';
import 'package:survey_pro/ui/tool_router.dart';
import 'package:survey_pro/ui/pages/tools/convert_tools.dart';
import 'package:survey_pro/ui/pages/tools/coord_tools.dart';
import 'package:survey_pro/ui/pages/tools/elevation_calc_page.dart';
import 'package:survey_pro/ui/pages/tools/four_order_leveling.dart';
import 'package:survey_pro/ui/pages/tools/quadrant_tools.dart';
import 'package:survey_pro/ui/widgets/input_focus_traversal.dart';
import 'package:survey_pro/ui/widgets/overlays.dart';
import 'package:survey_pro/ui/widgets/results.dart';
import 'package:survey_pro/ui/widgets/smart_import.dart';
import 'package:survey_pro/ui/windows/windows_desktop_environment.dart';
import 'package:survey_pro/ui/windows/windows_desktop_shell.dart';

import 'support/app_scope.dart';

Widget _wrapFullApp({
  required AppSettings settings,
  required DraftStore drafts,
  required ControlPointStore controlPoints,
  required LivePlotController livePlot,
  required Widget home,
  Locale locale = const Locale('zh', 'CN'),
}) {
  return DraftScope(
    store: drafts,
    child: ControlPointScope(
      store: controlPoints,
      child: LivePlotScope(
        controller: livePlot,
        child: SettingsScope(
          settings: settings,
          child: MaterialApp(
            locale: locale,
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: SurveyStrings.delegates,
            theme: buildAppTheme(Brightness.light),
            darkTheme: buildAppTheme(Brightness.dark),
            home: home,
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('模块一：全关键词搜索增强 + 高程测量计算器 + 首页入口', () {
    test('常见测量关键词、同义词、英文简称与拼音/首字母均可命中对应工具', () {
      final expectedHits = <String, List<String>>{
        '三角测量': ['intersection', 'elevation_calc'],
        '三角高程': ['elevation_calc'],
        'sanjiao': ['intersection', 'elevation_calc'],
        'sjcl': ['intersection', 'elevation_calc'],
        '高程': ['elevation_calc', 'leveling4', 'leveling'],
        '水准': ['leveling4', 'leveling', 'elevation_calc'],
        '导线': ['traverse'],
        '交会': ['intersection'],
        '前方交会': ['intersection'],
        '后方交会': ['intersection'],
        '测边交会': ['intersection'],
        '放样': ['polar', 'stakeout', 'batch_stakeout'],
        '面积': ['area'],
        '土方': ['earthwork'],
      };
      for (final entry in expectedHits.entries) {
        final hits = searchTools(entry.key).map((t) => t.id).toList();
        for (final expectedId in entry.value) {
          expect(
            hits,
            contains(expectedId),
            reason: '搜索「${entry.key}」应命中 $expectedId，实际命中: $hits',
          );
        }
      }

      // 标题命中排序高于仅关键词命中
      final elevHits = searchTools('高程测量计算器');
      expect(elevHits.first.id, 'elevation_calc');

      // 分词多关键词查询
      final multiHits = searchTools('水准 球气差');
      expect(multiHits.map((t) => t.id), contains('elevation_calc'));

      // 控制点搜索支持点号、分组与坐标关键字
      final cpMatches = searchControlPoints(
        'BM1 控制网',
        const [
          ControlPoint(
            id: '1',
            name: 'BM1',
            x: 1000,
            y: 2000,
            h: 50.123,
            group: '控制网',
          ),
          ControlPoint(
            id: '2',
            name: 'TP2',
            x: 1100,
            y: 2100,
            h: 51.0,
            group: '碎部点',
          ),
        ],
      );
      expect(cpMatches.length, 1);
      expect(cpMatches.single.name, 'BM1');
    });

    testWidgets('高程测量计算器：水准连续推算、三角高程球气差与清空回空白正常工作', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);
      final drafts = DraftStore();
      final cpStore = ControlPointStore();
      final livePlot = LivePlotController();

      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: drafts,
          controlPoints: cpStore,
          livePlot: livePlot,
          home: const ElevationCalcPage(),
        ),
      );
      await tester.pumpAndSettle();

      // 默认空白态：无红色报错，纯科学计算模式不拼接 m
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('elev-display'))).data,
        '0',
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is SurveyAlert && w.tone == AlertTone.error,
        ),
        findsNothing,
      );

      // 切到换算 -> 水准单站高程并载入示例：BM1(50.000) + 1.428 - 1.242 -> 50.186
      await tester.tap(find.text('换算'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('convert-item-levelingStation')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('load-sample-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('empty-result-card')), findsNothing);
      final levHb = tester
          .widgetList<ResultTile>(find.byType(ResultTile))
          .singleWhere((t) => t.label == '前视高程 H_B');
      expect(levHb.value, '50.186');
      expect(levHb.unit, 'm');

      // 返回换算列表并切到三角高程模式，载入示例并切换球气差开关
      await settings.setLengthUnit(LengthUnit.millimeter);
      await tester.tap(find.byKey(const ValueKey('calc-sub-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('convert-item-trigElevation')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('load-sample-btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('球气差改正'), findsWidgets);
      final height = tester
          .widgetList<ResultTile>(find.byType(ResultTile))
          .singleWhere((t) => t.label == '待定点高程 H_B');
      expect(height.unit, 'm');
      expect(double.parse(height.value), closeTo(123.885, 0.02));
      final tilesBefore = tester
          .widgetList<ResultTile>(find.byType(ResultTile))
          .map((t) => '${t.label}:${t.value}')
          .toList();
      expect(tilesBefore, isNotEmpty);

      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      final tilesAfter = tester
          .widgetList<ResultTile>(find.byType(ResultTile))
          .map((t) => '${t.label}:${t.value}')
          .toList();
      expect(tilesAfter, isNot(equals(tilesBefore)));
      expect(tester.takeException(), isNull);
    });

    testWidgets('桌面端首页与安卓端首页均直接展示「高程测量计算器」入口', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);

      // 1) 安卓首页
      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: _wrapFullApp(
            settings: settings,
            drafts: DraftStore(),
            controlPoints: ControlPointStore(),
            livePlot: LivePlotController(),
            home: HomePage(onNavigate: (_) {}, onOpenSettings: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-elevation-calc')), findsOneWidget);
      expect(find.byKey(const ValueKey('android-quick-elevation')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('home-elevation-calc')));
      await tester.pumpAndSettle();
      expect(find.byType(ElevationCalcPage), findsOneWidget);
      final modeSeg = find.byKey(const ValueKey('elevation-calc-mode'));
      await tester.tap(find.descendant(of: modeSeg, matching: find.text('换算')));
      await tester.pumpAndSettle();
      expect(find.text('测量公式'), findsOneWidget);
      await tester.tap(find.text('测量公式'));
      await tester.pumpAndSettle();
      expect(find.byType(FormulaPage), findsOneWidget);
      // 2) Windows 桌面首页
      await tester.pumpWidget(
        AppScope(
          settings: settings,
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: SurveyStrings.delegates,
            builder: (_, child) => WindowsDesktopEnvironment(child: child!),
            home: const WindowsDesktopShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('windows-home-elevation-calc')),
        findsOneWidget,
      );
    });
  });

  group('模块二：页面独立且仅限输入框的 Tab / Shift+Tab 键盘焦点隔离', () {
    testWidgets('Tab 与 Shift+Tab 仅在可见 TextField 间循环，绝不聚焦按钮/Chip/删除图标',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);
      final drafts = DraftStore();
      final cpStore = ControlPointStore();
      final livePlot = LivePlotController();

      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: drafts,
          controlPoints: cpStore,
          livePlot: livePlot,
          home: const ElevationCalcPage(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('换算'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('三角高程'));
      await tester.pumpAndSettle();
      final textFields = find.byType(TextField);
      final count = textFields.evaluate().length;
      expect(count, greaterThanOrEqualTo(4));

      // 聚焦第一个输入框
      await tester.tap(textFields.first);
      await tester.pumpAndSettle();
      final visited = <FocusNode>[];
      final initial = FocusManager.instance.primaryFocus;
      expect(initial, isNotNull);
      expect(
        initial!.context?.widget is EditableText ||
            initial.context?.findAncestorWidgetOfExactType<EditableText>() !=
                null,
        isTrue,
      );
      visited.add(initial);

      // 连续按 Tab 遍历全部输入框 + 环回
      for (var i = 0; i < count + 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final current = FocusManager.instance.primaryFocus;
        expect(current, isNotNull);
        final isEditable = current!.context?.widget is EditableText ||
            current.context?.findAncestorWidgetOfExactType<EditableText>() !=
                null;
        expect(
          isEditable,
          isTrue,
          reason: '第 ${i + 1} 次 Tab 焦点必须仍在 EditableText 上，实际: $current',
        );
        visited.add(current);
      }

      // Shift+Tab 反向退回仍停留在 EditableText 上
      final beforeBack = FocusManager.instance.primaryFocus;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      final afterBack = FocusManager.instance.primaryFocus;
      expect(afterBack, isNotNull);
      expect(afterBack, isNot(equals(beforeBack)));
      expect(
        afterBack!.context?.widget is EditableText ||
            afterBack.context?.findAncestorWidgetOfExactType<EditableText>() !=
                null,
        isTrue,
      );

      final beforeCount = find.byType(TextField).evaluate().length;
      await tester
          .ensureVisible(find.byKey(const ValueKey('elev-trig-cr-switch')));
      await tester.tap(find.byKey(const ValueKey('elev-trig-cr-switch')));
      await tester.pumpAndSettle();
      expect(find.byType(TextField).evaluate().length, lessThan(beforeCount));
      expect(tester.takeException(), isNull);
    });

    testWidgets('多页面独立 FocusScope 严格隔离，Tab 绝不串跳到其他页面或侧栏', (tester) async {
      final pageA1 = TextEditingController();
      final pageA2 = TextEditingController();
      final pageB1 = TextEditingController();
      addTearDown(() {
        pageA1.dispose();
        pageA2.dispose();
        pageB1.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SkipFocusTraversal(
                  child: TextButton(
                    key: const ValueKey('sidebar-btn'),
                    onPressed: () {},
                    child: const Text('Sidebar'),
                  ),
                ),
                Expanded(
                  child: InputOnlyFocusTraversalGroup(
                    debugLabel: 'PageA',
                    child: Column(
                      children: [
                        TextField(
                          key: const ValueKey('page-a-1'),
                          controller: pageA1,
                        ),
                        IconButton(
                          key: const ValueKey('page-a-delete'),
                          onPressed: () {},
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        TextField(
                          key: const ValueKey('page-a-2'),
                          controller: pageA2,
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: InputOnlyFocusTraversalGroup(
                    debugLabel: 'PageB',
                    child: TextField(
                      key: const ValueKey('page-b-1'),
                      controller: pageB1,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('page-a-1')));
      await tester.pumpAndSettle();
      final nodeA1 = FocusManager.instance.primaryFocus;
      expect(nodeA1, isNotNull);

      // Tab -> page-a-2（跳过 delete 图标）
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final nodeA2 = FocusManager.instance.primaryFocus;
      expect(nodeA2, isNot(equals(nodeA1)));

      // 再按 Tab -> 环回 page-a-1，绝不跳到 page-b-1 或 sidebar-btn
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, equals(nodeA1));

      // Shift+Tab -> 环回 page-a-2
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, equals(nodeA2));
    });
  });

  group('模块三：三/四等水准测量规范对齐（GB/T 12898—2009）与排版优化', () {
    testWidgets('永久启用自动轮换双尺、隐藏芯片、参数栏无横向滚动且三等限差生效', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);

      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: DraftStore(),
          controlPoints: ControlPointStore(),
          livePlot: LivePlotController(),
          home: const FourOrderLevelingPage(),
        ),
      );
      await tester.pumpAndSettle();

      // 1) 不再显示「自动轮换双尺」FilterChip
      expect(find.text('自动轮换双尺'), findsNothing);

      // 2) 参数栏内部不存在横向 SingleChildScrollView
      final settingBar = find.byKey(const ValueKey('leveling4-setting-bar'));
      expect(settingBar, findsOneWidget);
      final horizScroll = find.descendant(
        of: settingBar,
        matching: find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        ),
      );
      expect(horizScroll, findsNothing);

      // 3) 载入算例后自动轮换双尺仍生效：fh = +8.0 mm、合格（修复 208 mm 误超限 Bug）
      await loadPageSample(tester);
      expect(find.text('合格'), findsWidgets);
      expect(find.text('8.0'), findsWidgets);
      expect(find.text('208.0'), findsNothing);

      // 4) 切换到三等水准 + 展开限差抽屉选山地，限差变为 ±15√L（±9.5 mm for L=0.4 km）且展示三等视距限差
      await tester.tap(find.text('三等'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('leveling4-spec-toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('≤ 2.0 m / Σd ≤ 5.0 m'), findsOneWidget);
      expect(find.text('山地 ±15√L'), findsOneWidget);
      await tester.tap(find.text('山地 ±15√L'));
      await tester.pumpAndSettle();
      expect(find.textContaining('±9.5'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    test('Rust 桥接在非默认限差参数下自动回退 Dart 完整检核', () {
      const obs = DoubleStaffObservation(
        backUpper: 1500,
        backLower: 1000,
        frontUpper: 1500,
        frontLower: 1000,
        backBlack: 1250,
        backRed: 5934.5, // |K+黑-红| = 2.5 mm: 四等(3.0)合格，三等(2.0)超限
        frontBlack: 1250,
        frontRed: 6037,
        kBack: 4687,
        kFront: 4787,
      );
      final fourth = SurveyHybridEngine.instance.checkLeveling(
        const [obs],
        distanceLimit: 5.0,
        sightLimit: 100.0,
        heightLimit: 5.0,
        constantToleranceMm: 3.0,
        cumulativeToleranceM: 10.0,
      );
      expect(fourth.single.ok, isTrue);

      final third = SurveyHybridEngine.instance.checkLeveling(
        const [obs],
        distanceLimit: 2.0,
        sightLimit: 75.0,
        heightLimit: 3.0,
        constantToleranceMm: 2.0,
        cumulativeToleranceM: 5.0,
      );
      expect(third.single.backConstantOk, isFalse);
      expect(third.single.ok, isFalse);
    });
  });

  group('模块四：TXT 导出列对齐 + 水准手簿智能识别 + 可勾选导入', () {
    test('ExportService.toText 单列标题行不拉宽数据列且东亚宽字符严格对齐', () {
      const table = SheetTable(
        title: '四等水准测量',
        rows: [
          ['观测手簿（读数 mm，后尺 K=4687，前尺 K=4787，这是一段很长的单列标题说明）'],
          ['测站', '点号', '后距(m)', '前距(m)'],
          ['1', 'P1', '50.0', '50.0'],
          ['2', 'P2', '49.8', '50.2'],
        ],
      );
      final txt = ExportService.toText(table);
      final lines = txt.split('\n');
      final headerLine = lines.firstWhere((l) => l.startsWith('测站'));
      final row1Line = lines.firstWhere((l) => l.startsWith('1 '));
      // 单列标题不应让「测站」后面出现 40 个空格
      expect(headerLine.indexOf('点号'), lessThan(12));
      expect(row1Line.indexOf('P1'), lessThan(12));
      // 视觉宽度对齐：两行「点号」与「P1」之前的显示宽度相同
      int displayWidth(String s) {
        var w = 0;
        for (final r in s.runes) {
          w += (r >= 0x1100) ? 2 : 1;
        }
        return w;
      }

      expect(
        displayWidth(headerLine.substring(0, headerLine.indexOf('点号'))),
        equals(displayWidth(row1Line.substring(0, row1Line.indexOf('P1')))),
      );
      expect(
        displayWidth(headerLine.substring(0, headerLine.indexOf('后距(m)'))),
        equals(displayWidth(row1Line.substring(0, row1Line.indexOf('50.0')))),
      );
    });

    test('SmartImportParser 准确识别导出的水准手簿 TXT/CSV/JSON 且不误判 P1 成果行为坐标点', () {
      const handbookTxt = '''
四等水准测量
========================================
观测手簿（读数 mm，后尺 K=4687，前尺 K=4787）
测站  点号  后上/下丝  前上/下丝  后距(m)  前距(m)  视距差d(m)  Σd(m)  后黑  后红  前黑  前红  K+黑-红(后)  K+黑-红(前)  黑差  红差  高差中数(mm)  状态
1  P1  1550/1050  1548/1048  50.0  50.0  0.0  0.0  1300  5987  1298  6085  0.0  0.0  2.0  -98.0  2.0  合格
2  P2  1560/1060  1558/1058  50.0  50.0  0.0  0.0  1310  6097  1308  5995  0.0  0.0  2.0  102.0  2.0  合格

路线成果（四等 · 闭合路线 · 按距离分配）
点名  高程(m)  本站改正数(mm)  改正后高差(mm)
BM1  50.000
P1  50.001  -2.0  1.0
P2  50.000  -2.0  0.0
''';

      final parsedTxt = SmartImportParser.parse(handbookTxt);
      expect(parsedTxt.hasLeveling, isTrue);
      expect(parsedTxt.points, isEmpty,
          reason: '禁止把水准成果表 P1 50.001 -2.0 1.0 误判为 X/Y/Z 坐标点');
      final lv = parsedTxt.levelingData!;
      expect(lv.stations.length, 2);
      expect(lv.stations[0].pointName, 'P1');
      expect(lv.stations[0].backUpper, '1550');
      expect(lv.stations[0].backLower, '1050');
      expect(lv.stations[0].backBlack, '1300');
      expect(lv.stations[0].frontRed, '6085');
      expect(lv.startName, 'BM1');
      expect(lv.startHeightM, closeTo(50.0, 1e-6));
      expect(lv.kBack, 4687);
      expect(lv.kFront, 4787);
      expect(lv.closed, isTrue);
      expect(lv.resultPoints.length, 3);
      expect(lv.resultPoints[0].name, 'BM1');
      expect(lv.resultPoints[1].name, 'P1');
      expect(lv.resultPoints[1].elevationM, closeTo(50.001, 1e-6));

      // JSON 水准手簿也能识别
      const handbookJson = '''
{
  "type": "leveling_handbook",
  "grade": "third",
  "closed": true,
  "startPointName": "BM0",
  "startHeightM": 100.0,
  "kBack": 4687,
  "kFront": 4787,
  "stations": [
    {"stationIndex": 1, "pointName": "TP1", "backUpper": "1550", "backLower": "1050", "frontUpper": "1548", "frontLower": "1048", "backBlack": "1300", "backRed": "5987", "frontBlack": "1298", "frontRed": "6085"}
  ],
  "resultPoints": [
    {"pointName": "TP1", "elevationM": 100.002}
  ]
}
''';
      final parsedJson = SmartImportParser.parse(handbookJson);
      expect(parsedJson.hasLeveling, isTrue);
      expect(parsedJson.points, isEmpty);
      expect(parsedJson.levelingData!.stations.length, 1);
      expect(parsedJson.levelingData!.grade, 'third');
      expect(parsedJson.levelingData!.startName, 'BM0');
      expect(parsedJson.levelingData!.startHeightM, closeTo(100.0, 1e-6));
      expect(parsedJson.levelingData!.resultPoints.length, 1);
      expect(parsedJson.levelingData!.resultPoints.single.name, 'TP1');
      expect(parsedJson.levelingData!.resultPoints.single.isStart, isFalse);
    });

    testWidgets('可勾选导入预览：逐行取消勾选 + 仅勾选选中项回填四等水准页并立刻重算', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.reset();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      const sampleHandbook = '''
观测手簿（读数 mm，后尺 K=4687，前尺 K=4787）
测站  点号  后上/下丝  前上/下丝  后距(m)  前距(m)  视距差d(m)  Σd(m)  后黑  后红  前黑  前红  K+黑-红(后)  K+黑-红(前)  黑差  红差  高差中数(mm)  状态
1  P1  1550/1050  1548/1048  50.0  50.0  0.0  0.0  1300  5987  1298  6085  0.0  0.0  2.0  -98.0  2.0  合格
2  P2  1560/1060  1558/1058  50.0  50.0  0.0  0.0  1310  6097  1308  5995  0.0  0.0  2.0  102.0  2.0  合格

路线成果（四等 · 闭合路线 · 按距离分配）
点名  高程(m)  本站改正数(mm)  改正后高差(mm)
BM1  50.000
P1  50.001  -2.0  1.0
P2  50.000  -2.0  0.0
''';

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': sampleHandbook};
        }
        return null;
      });

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);
      final drafts = DraftStore();
      await drafts.load();
      final cpStore = ControlPointStore();
      await cpStore.load();
      final livePlot = LivePlotController();

      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: drafts,
          controlPoints: cpStore,
          livePlot: livePlot,
          home: const FourOrderLevelingPage(),
        ),
      );
      await tester.pumpAndSettle();

      // 点击顶栏导入按钮 -> 剪贴板解析
      await tester.tap(find.byKey(const ValueKey('header-import-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('smart-import-clipboard')));
      await tester.pumpAndSettle();

      // 预览弹窗展示区块勾选、全选/反选与已选数量
      expect(
          find.byKey(const ValueKey('smart-import-opt-obs')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('smart-import-opt-start')), findsOneWidget);
      expect(find.byKey(const ValueKey('smart-import-opt-params')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('smart-import-opt-cp-elev')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('smart-import-select-all')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('smart-import-invert')), findsOneWidget);

      // 取消勾选第 2 站（只导入第 1 站 P1）
      final row1Check = find.byKey(const ValueKey('smart-import-row-1'));
      await tester.ensureVisible(row1Check);
      await tester.pumpAndSettle();
      await tester.tap(row1Check);
      await tester.pumpAndSettle();

      // 确认导入按钮显示已选 3 项（1 站手簿 + 起算点 + 路线参数；默认未勾选写入控制点库）
      expect(find.text('确认导入（已选 3 项）'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('smart-import-confirm-btn')));
      await tester.pumpAndSettle();

      // 四等水准页已实时回填 1 站 P1 且控制点库未被写入
      expect(drafts.read('leveling4')['rowCount'], '1');
      expect(drafts.read('leveling4')['r0_name'], 'P1');
      expect(drafts.read('leveling4')['startHeight'], '50.000');
      expect(cpStore.points, isEmpty);
      expect(find.byKey(const ValueKey('leveling4-row-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('leveling4-row-1')), findsNothing);
      expect(find.text('路线成果'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('坐标点可勾选导入：反选/取消行与不勾选高程 Z 时严格不写入未勾选项', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.reset();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{
            'text':
                'P1,100.0,200.0,10.5\nP2,110.0,210.0,11.5\nP3,120.0,220.0,12.5',
          };
        }
        return null;
      });

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);
      final drafts = DraftStore();
      await drafts.load();
      final cpStore = ControlPointStore();
      await cpStore.load();
      final livePlot = LivePlotController();

      late BuildContext rootCtx;
      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: drafts,
          controlPoints: cpStore,
          livePlot: livePlot,
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                rootCtx = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final future = showSmartImportFlow(rootCtx);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('smart-import-clipboard')));
      await tester.pumpAndSettle();

      // 取消勾选 P2（第 1 行）与不导入高程 Z
      await tester.tap(find.byKey(const ValueKey('smart-import-row-1')));
      await tester.pumpAndSettle();
      final zOpt = find.byKey(const ValueKey('smart-import-opt-z'));
      if (zOpt.evaluate().isNotEmpty) {
        await tester.tap(zOpt);
        await tester.pumpAndSettle();
      }
      expect(find.text('确认导入（已选 2 项）'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('smart-import-confirm-btn')));
      await tester.pumpAndSettle();
      expect(await future, isTrue);
      expect(cpStore.points.map((p) => p.name), orderedEquals(['P1', 'P3']));
      expect(cpStore.points.every((p) => p.h == null), isTrue);
    });
  });

  group('模块五：所有功能页面默认初始化为空白数据', () {
    testWidgets('核心工具页首次打开均为空白无报错，填入示例后出成果，清空后恢复空白', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);

      final pages = kTools.map((tool) => toolPage(tool));
      final violations = <String>[];
      for (final page in pages) {
        final drafts = DraftStore();
        await tester.pumpWidget(
          _wrapFullApp(
            settings: settings,
            drafts: drafts,
            controlPoints: ControlPointStore(),
            livePlot: LivePlotController(),
            home: page,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byWidgetPredicate(
            (w) => w is SurveyAlert && w.tone == AlertTone.error,
          ),
          findsNothing,
          reason: '${page.runtimeType} 默认空白态不应弹出红色报错',
        );
        final values = tester
            .widgetList<EditableText>(find.byType(EditableText))
            .where((e) => !e.readOnly)
            .map((e) => e.controller.text)
            .where((v) => v.isNotEmpty);
        if (values.isNotEmpty) violations.add('${page.runtimeType}: $values');
        if (drafts.recentIds.isNotEmpty) {
          violations.add('${page.runtimeType} draft ${drafts.recentIds}');
        }
        expect(tester.takeException(), isNull);
      }

      expect(violations, isEmpty);
      // 验证坐标反算：填入示例 -> 出结果 -> 清空 -> 恢复空白态且不回填示例
      final drafts = DraftStore();
      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: drafts,
          controlPoints: ControlPointStore(),
          livePlot: LivePlotController(),
          home: const InversePage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('empty-result-card')), findsOneWidget);

      await loadPageSample(tester);
      expect(find.byKey(const ValueKey('empty-result-card')), findsNothing);
      expect(find.text('100.000'), findsWidgets);

      final clearBtn = find.byTooltip('清空');
      await tester.tap(clearBtn.first);
      await tester.pumpAndSettle();
      final confirmClear = find.widgetWithText(FilledButton, '清空');
      if (confirmClear.evaluate().isNotEmpty) {
        await tester.tap(confirmClear.first);
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey('empty-result-card')), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        isEmpty,
      );
    });
  });

  group('模块六：安卓端同步桌面端中性石墨色域 + 顶栏快捷搜索/导入入口', () {
    test('compact_workspace_theme 在经典非莫奈模式下同步桌面端中性石墨阶梯色域，且保留 Miuix/Monet', () {
      final dark = workspaceTheme(
        buildAppTheme(Brightness.dark),
        style: UiStyle.classic,
        monet: false,
      );
      expect(dark.scaffoldBackgroundColor, const Color(0xFF0B0C0E));
      expect(dark.colorScheme.surfaceContainerLowest, const Color(0xFF141517));
      expect(dark.colorScheme.surface, const Color(0xFF1C1C1E));
      expect(dark.colorScheme.surfaceContainer, const Color(0xFF232325));
      expect(dark.colorScheme.outlineVariant, const Color(0xFF2B2C30));

      final light = workspaceTheme(
        buildAppTheme(Brightness.light),
        style: UiStyle.classic,
        monet: false,
      );
      expect(light.scaffoldBackgroundColor, const Color(0xFFFAFAFB));
      expect(light.colorScheme.surfaceContainerLowest, const Color(0xFFF1F2F4));
      expect(light.colorScheme.surface, const Color(0xFFFFFFFF));
      expect(light.colorScheme.surfaceContainer, const Color(0xFFF4F4F5));
      expect(light.colorScheme.outlineVariant, const Color(0xFFDADCE1));

      // 莫奈或非 classic 模式保留原主题色板
      final baseDark = buildAppTheme(Brightness.dark, style: UiStyle.miuix);
      final miuixResult =
          workspaceTheme(baseDark, style: UiStyle.miuix, monet: false);
      expect(miuixResult.colorScheme.surface, baseDark.colorScheme.surface);
    });

    testWidgets('安卓横屏宽屏保留框架圆角画布，竖屏保留底部导航与顶栏搜索/导入入口', (tester) async {
      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);
      await settings.setPortraitGlassNav(true);

      // 1) 安卓竖屏：底部导航 + 顶栏搜索/导入入口
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        WorkspaceHost(
          android: true,
          child: SurveyApp(settings: settings, drafts: DraftStore()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('android-portrait-bottom-nav')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('android-home-search')), findsOneWidget);
      expect(find.byKey(const ValueKey('android-home-import')), findsOneWidget);

      // 点击首页搜索弹出命令面板
      await tester.tap(find.byKey(const ValueKey('android-home-search')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // 2) 安卓横屏宽屏展开侧栏：框架 + 12px 圆角画布，且右侧切为「首页工作台」消除双标题割裂
      tester.view.physicalSize = const Size(1024, 640);
      await tester.pumpAndSettle();
      final expandSidebar = find.byTooltip('展开侧边栏');
      if (expandSidebar.evaluate().isNotEmpty) {
        await tester.tap(expandSidebar.first);
        await tester.pumpAndSettle();
      }
      expect(
        find.byKey(const ValueKey('workspace-framed-canvas')),
        findsOneWidget,
      );
      expect(find.text('首页工作台'), findsOneWidget);
      expect(find.text('Survey GT'), findsOneWidget);

      // 3) 安卓平板竖屏（800×1280）：开启「竖屏启用液态玻璃底部导航栏」时显示底部胶囊栏，关闭时恢复可折叠左侧导航轨与圆角画布
      tester.view.physicalSize = const Size(800, 1280);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('android-portrait-bottom-nav')),
          findsOneWidget);
      await settings.setPortraitGlassNav(false);
      await tester.pumpAndSettle();
      final sidebar = find.byKey(const ValueKey('workspace-sidebar'));
      final toggleInRail = find.descendant(
        of: sidebar,
        matching: find.byKey(const ValueKey('sidebar-toggle-btn')),
      );
      expect(toggleInRail, findsOneWidget);
      expect(find.byKey(const ValueKey('android-portrait-bottom-nav')),
          findsNothing);
      expect(find.byKey(const ValueKey('workspace-framed-canvas')),
          findsOneWidget);
      // 默认 sidebarAutoCollapse=false 保持展开方便连切；开启后进入工具自动收起为 72dp 图标轨
      await settings.setSidebarAutoCollapse(true);
      await tester.tap(find.byKey(const ValueKey('home-elevation-calc')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace-compact-rail')),
          findsOneWidget);
      expect(tester.getSize(find.byKey(const ValueKey('workspace-compact-rail'))).width,
          72);
      expect(tester.takeException(), isNull);
    });

    testWidgets('英文环境下高程测量计算器与三等水准模式无残留中文（Zero-CJK）', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final cjk = RegExp(r'[\u4e00-\u9fff]');
      List<String> findCjk() {
        final hits = <String>[];
        for (final w in tester.allWidgets) {
          if (w is Text) {
            final s = w.data ?? w.textSpan?.toPlainText() ?? '';
            if (cjk.hasMatch(s)) hits.add('Text:$s');
          } else if (w is Tooltip && w.message != null) {
            if (cjk.hasMatch(w.message!)) hits.add('Tooltip:${w.message}');
          }
        }
        return hits;
      }

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.english);

      // 1) 高程测量计算器（计算器主屏 + 换算卡片 + 水准单站 + 三角高程）
      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: DraftStore(),
          controlPoints: ControlPointStore(),
          livePlot: LivePlotController(),
          locale: const Locale('en'),
          home: const ElevationCalcPage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(findCjk(), isEmpty);

      await tester.tap(find.text('Convert'));
      await tester.pumpAndSettle();
      expect(findCjk(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('convert-item-levelingStation')));
      await tester.pumpAndSettle();
      await loadPageSample(tester);
      expect(findCjk(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('calc-sub-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trigonometric'));
      await tester.pumpAndSettle();
      await loadPageSample(tester);
      expect(findCjk(), isEmpty);

      // 2) 四等/三等水准测量页（切三等并展示测微法与限差胶囊）
      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: DraftStore(),
          controlPoints: ControlPointStore(),
          livePlot: LivePlotController(),
          locale: const Locale('en'),
          home: const FourOrderLevelingPage(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Order III'));
      await tester.pumpAndSettle();
      expect(findCjk(), isEmpty);
      expect(tester.takeException(), isNull);
    });

    test('审计回归：英文电子直读水准手簿完整识别、无起算点行不误设起点、三等测微限差精确输出', () {
      const enElectronicTxt = '''
Field Book (mm, BS K=4687, FS K=4787)
Station  Point ID  Backsight distance (m)  Foresight distance (m)  BS Black  BS Red  FS Black  FS Red
1  P1  42.5  43.0  1300  5987  1298  6085
2  P2  44.0  43.5  1310  6097  1308  5995

Route Summary
Item  Value  Unit
Order  Order III
Route type  Closed
Weighting  By stations

Point  Elevation(m)  Corr(mm)  Adj ΔH(mm)
P1  50.001  -2.0  1.0
P2  50.000  -2.0  0.0
''';
      final parsed = SmartImportParser.parse(enElectronicTxt);
      expect(parsed.hasLeveling, isTrue);
      final lev = parsed.levelingData!;
      expect(lev.electronic, isTrue);
      expect(lev.stations.length, 2);
      expect(lev.stations.first.backDirect, '42.5');
      expect(lev.grade, 'third');
      expect(lev.closed, isTrue);
      expect(lev.byDistance, isFalse);
      // 首条成果点含改正数（非起算点），绝不误当作起算点。
      expect(lev.startName, isNull);
      expect(lev.startHeightM, isNull);

      // JSON 无显式 startName 且首条成果点含 correctionMm 时同样不误设起算点。
      const jsonNoStart =
          '{"resultPoints":[{"name":"P1","elevationM":50.001,"correctionMm":-2.0}]}';
      final parsedJson = SmartImportParser.parse(jsonNoStart);
      expect(parsedJson.hasLeveling, isTrue);
      expect(parsedJson.levelingData!.startName, isNull);
      expect(parsedJson.levelingData!.startHeightM, isNull);

      // 三等光学测微法导出手簿：验证累计视距差 5 m、尺常数差 1 mm、红黑面高差差 1.5 mm 未被取整或写死四等值。
      const obs = DoubleStaffObservation(
        backUpper: 1550,
        backLower: 1050,
        frontUpper: 1548,
        frontLower: 1048,
        backBlack: 1300,
        backRed: 5987,
        frontBlack: 1298,
        frontRed: 6085,
        kBack: 4687,
        kFront: 4787,
      );
      final batch = doubleStaffLeveling(
        const [obs],
        distanceDiffToleranceM: 2.0,
        cumulativeToleranceM: 5.0,
        constantToleranceMm: 1.0,
        sightLimitM: 75.0,
        heightDifferenceLimitMm: 1.5,
      );
      final sheets = LevelingHandbookXlsx.buildSheets(
        stations: [
          LevelingHandbookStation(
            stationIndex: 1,
            fromPoint: 'BM1',
            toPoint: 'P1',
            observation: obs,
            result: batch.stations.first,
          ),
        ],
        kBack: 4687,
        kFront: 4787,
        distanceToleranceM: 2.0,
        cumulativeToleranceM: 5.0,
        constantToleranceMm: 1.0,
        sightToleranceM: 75.0,
        faceToleranceMm: 1.5,
      );
      final allText = sheets.first.cells.map((c) => c.value).join('\n');
      expect(allText, contains('|d| ≤ 2 m'));
      expect(allText, contains('|Σd| ≤ 5 m'));
      expect(allText, contains('|K+黑−红| ≤ 1 mm'));
      expect(allText, contains('≤ 1.5 mm'));
    });

    testWidgets('审计回归：象限角页填入示例后点击清空彻底重置输入框文本', (tester) async {
      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);
      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: DraftStore(),
          controlPoints: ControlPointStore(),
          livePlot: LivePlotController(),
          home: const QuadrantPage(),
        ),
      );
      await tester.pumpAndSettle();
      await loadPageSample(tester);
      expect(find.byType(EmptyResultCard), findsNothing);
      final filledTexts = tester
          .widgetList<EditableText>(find.byType(EditableText))
          .map((e) => e.controller.text)
          .join();
      expect(filledTexts.trim(), isNotEmpty);

      final clearBtn = find.byTooltip('清空');
      await tester.tap(clearBtn.first);
      await tester.pumpAndSettle();
      final confirmClear = find.widgetWithText(FilledButton, '清空');
      if (confirmClear.evaluate().isNotEmpty) {
        await tester.tap(confirmClear.first);
        await tester.pumpAndSettle();
      }
      expect(find.byType(EmptyResultCard), findsOneWidget);
      final clearedTexts = tester
          .widgetList<EditableText>(find.byType(EditableText))
          .map((e) => e.controller.text.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      expect(clearedTexts, isEmpty);
    });

    testWidgets('复核回归：坐标正算与单位换算默认空白无预填且不渲染假成果卡', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);

      // 1) PolarPage 首次打开所有输入格空白（不再预填 0°00′00″）
      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: DraftStore(),
          controlPoints: ControlPointStore(),
          livePlot: LivePlotController(),
          home: const PolarPage(),
        ),
      );
      await tester.pumpAndSettle();
      final polarNonEmpty = tester
          .widgetList<TextField>(find.byType(TextField))
          .map((tf) => tf.controller?.text.trim() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
      expect(polarNonEmpty, isEmpty);
      expect(find.byType(ResultTile), findsNothing);

      // 2) ConvertPage 首次打开无任何默认 0 值 ResultTile，展示空态卡；填入示例后出成果，清空后恢复空态
      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: DraftStore(),
          controlPoints: ControlPointStore(),
          livePlot: LivePlotController(),
          home: const ConvertPage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ResultTile), findsNothing);
      expect(find.byKey(const ValueKey('empty-result-card')), findsOneWidget);

      await loadPageSample(tester);
      expect(find.byType(ResultTile), findsWidgets);
      expect(find.byKey(const ValueKey('empty-result-card')), findsNothing);

      await tester.tap(find.byTooltip('清空').first);
      await tester.pumpAndSettle();
      expect(find.byType(ResultTile), findsNothing);
      expect(find.byKey(const ValueKey('empty-result-card')), findsOneWidget);
    });

    testWidgets('复核回归：高程计算器可选参数输入非法字符不静默按默认值误算', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);

      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: DraftStore(),
          controlPoints: ControlPointStore(),
          livePlot: LivePlotController(),
          home: const ElevationCalcPage(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('换算'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('三角高程'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('load-sample-btn')));
      await tester.pumpAndSettle();
      expect(find.byType(ResultTile), findsWidgets);

      final instField = find.descendant(
        of: find.byKey(const ValueKey('elev-trig-inst-h')),
        matching: find.byType(TextField),
      );
      await tester.enterText(instField, '-');
      await tester.pumpAndSettle();
      expect(find.byType(ResultTile), findsNothing);
      expect(find.textContaining('请输入有效数值'), findsOneWidget);
    });

    testWidgets('复核回归：四等水准逐站卡片模式英文 Zero-CJK 与手簿/卡片双模 Tab 隔离', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.english);

      await tester.pumpWidget(
        _wrapFullApp(
          settings: settings,
          drafts: DraftStore(),
          controlPoints: ControlPointStore(),
          livePlot: LivePlotController(),
          locale: const Locale('en'),
          home: const FourOrderLevelingPage(),
        ),
      );
      await tester.pumpAndSettle();
      await loadPageSample(tester);
      expect(find.byKey(const ValueKey<String>('leveling4-card-0')),
          findsOneWidget);

      final cjk = RegExp(r'[\u4e00-\u9fff]');
      final violations = <String>[];
      for (final w in tester.allWidgets) {
        if (w is Text) {
          final s = w.data ?? w.textSpan?.toPlainText() ?? '';
          if (cjk.hasMatch(s)) violations.add('Text:$s');
        } else if (w is Tooltip && w.message != null) {
          if (cjk.hasMatch(w.message!)) violations.add('Tooltip:${w.message}');
        }
      }
      expect(violations, isEmpty);

      // 逐站卡片模式下连续 Tab 与 Shift+Tab 严格停留在 EditableText
      await tester.tap(find.byType(TextField).first);
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final f = FocusManager.instance.primaryFocus;
        final isEditable = f?.context?.widget is EditableText ||
            f?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
        expect(isEditable, isTrue,
            reason: 'Card mode Tab #$i left EditableText');
      }
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        final f = FocusManager.instance.primaryFocus;
        final isEditable = f?.context?.widget is EditableText ||
            f?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
        expect(isEditable, isTrue,
            reason: 'Card mode Shift+Tab #$i left EditableText');
      }
    });

    testWidgets('复核回归：Windows 桌面切页后直接按 Tab 进入新页输入框且不串跳侧栏', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = AppSettings();
      await settings.load();
      await settings.setLanguage(AppLanguage.chinese);

      await tester.pumpWidget(
        AppScope(
          settings: settings,
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: SurveyStrings.delegates,
            builder: (_, child) => WindowsDesktopEnvironment(child: child!),
            home: const WindowsDesktopShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(const ValueKey('windows-home-elevation-calc')));
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('elev-display'))).data,
        '7',
      );
      await tester.tap(find.text('换算'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('三角高程'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus;
      final isEditable = focused?.context?.widget is EditableText ||
          focused?.context?.findAncestorWidgetOfExactType<EditableText>() !=
              null;
      expect(isEditable, isTrue);
    });
  });
}
