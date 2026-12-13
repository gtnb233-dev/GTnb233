import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/ui/pages/tools/four_order_leveling.dart';
import 'package:survey_pro/ui/widgets/point_names_dialog.dart';
import 'package:survey_pro/ui/widgets/smart_import.dart';
import 'package:survey_pro/ui/widgets/survey_charts.dart';
import 'support/app_scope.dart';

/// 四等水准测量页（整条路线）：规范算例、超限、草稿恢复。
Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  DraftStore? drafts,
  ControlPointStore? controlPoints,
  Size size = const Size(420, 1000),
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScope(
      settings: AppSettings(),
      drafts: drafts,
      controlPoints: controlPoints,
      child: MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 手簿每行 9 个 TextField：点名 + 8 个读数。
const int _fieldsPerRow = 9;

void main() {
  testWidgets(
      '4 m station switches between the default and strict limits and restores its draft',
      (tester) async {
    final store = DraftStore();
    await _pump(tester, const FourOrderLevelingPage(), drafts: store);
    await loadPageSample(tester);
    final backDist0 = find.descendant(
      of: find.byKey(const ValueKey('leveling4-card-0')),
      matching: find.widgetWithText(TextField, '后距 (m)'),
    );
    await tester.enterText(backDist0, '54.0');
    await tester.pumpAndSettle();
    final issue =
        find.byKey(const ValueKey('leveling4-issue-0'), skipOffstage: false);
    expect(issue, findsNothing);
    await tester.tap(find.byKey(const ValueKey('leveling4-spec-toggle')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('3 m'));
    await tester.tap(find.text('3 m'));
    await tester.pumpAndSettle();
    expect(issue, findsOneWidget);
    expect(store.read('leveling4')['stationLimit'], '3.0');
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester, const FourOrderLevelingPage(), drafts: store);
    expect(issue, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leveling4-spec-toggle')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('5 m'));
    await tester.tap(find.text('5 m'));
    await tester.pumpAndSettle();
    expect(issue, findsNothing);
  });
  testWidgets('规范算例：闭合环 Σh=+8 mm、限差 ±12.6 mm、合格且末点闭合', (tester) async {
    await _pump(tester, const FourOrderLevelingPage());
    await loadPageSample(tester);
    expect(tester.takeException(), isNull);

    // 手簿：4 站全部合格
    expect(find.text('合格'), findsWidgets);
    // 成果段：Σh = +8.0 mm、fh = +8.0 mm（闭合环理论高差 0）
    expect(find.text('8.0'), findsWidgets);
    // 限差 ±12.6 mm（四等 20√0.4）
    expect(find.textContaining('12.6'), findsWidgets);
    // 路线总长 400 m
    expect(find.textContaining('400'), findsWidgets);
    // 末点高程闭合回起点：BM1 与末点都是 50.000
    expect(find.text('50.000'), findsWidgets);
  });

  testWidgets('超限数据：后尺 K+黑−红超限时不阻断成果，行标红并给出原因', (tester) async {
    await _pump(tester, const FourOrderLevelingPage());
    await loadPageSample(tester);

    // 只改第 4 站的「后黑面 (mm)」为 1900：
    // 即使在自动识别 K（4687）下，4687 + 1900 − 6487 = +100 mm → 该站检核超限，
    // 同时该站高差中数被拉大 → 整条路线 fh 也超限。
    final backBlack3 = find.descendant(
      of: find.byKey(const ValueKey('leveling4-card-3')),
      matching: find.widgetWithText(TextField, '后黑面 (mm)'),
    );
    await tester.enterText(backBlack3, '1900');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // 先确认 4 站都在树里（行 Key），避免「屏幕外没构建」造成的误判
    for (var i = 0; i < 4; i++) {
      expect(
        find.byKey(ValueKey<String>('leveling4-row-$i')),
        findsOneWidget,
        reason: '第 ${i + 1} 站的行节点应该存在',
      );
    }
    // 行级：后尺 K+黑−红超限（skipOffstage: false —— 手簿在横向滚动里）
    expect(
      find.textContaining('后尺 K+黑−红超限', skipOffstage: false),
      findsWidgets,
    );
    expect(
      find.byKey(
        const ValueKey<String>('leveling4-issue-3'),
        skipOffstage: false,
      ),
      findsOneWidget,
      reason: '第 4 站行下应有超限原因',
    );
    // 路线级：判定超限，但成果照常给出（点名表 + 提示语都在）
    expect(find.text('超限'), findsWidgets, reason: '路线判定应是超限');
    expect(find.text('路线成果'), findsOneWidget);
    expect(
      find.textContaining('路线成果仅供参考', skipOffstage: false),
      findsWidgets,
    );
    expect(find.text('BM1'), findsWidgets, reason: '超限也要出各点高程表');
  });

  testWidgets('草稿：手簿逐格保存，按 rowCount 恢复行数', (tester) async {
    final store = DraftStore();
    // 预置 2 站，其中第 0 站后上丝 = 1234、点号 = ZK1
    store.put('leveling4', 'rowCount', '2');
    store.put('leveling4', 'r0_name', 'ZK1');
    store.put('leveling4', 'r0_backUpper', '1234');
    store.put('leveling4', 'r0_backLower', '1000');

    await _pump(tester, const FourOrderLevelingPage(), drafts: store);
    expect(tester.takeException(), isNull);

    // 行数恢复成 2：先按行 Key 数，再数输入格
    expect(
        find.byKey(const ValueKey<String>('leveling4-row-0')), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('leveling4-row-1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('leveling4-row-2')), findsNothing);
    final textFields = find.byType(TextField).evaluate().length;
    expect(textFields, 2 * _fieldsPerRow + 3,
        reason: '旧版上下丝草稿自动恢复为 8 读数模式：2 站 × 9 格 + 顶部起点名/起点高程/终点高程 3 格');

    // 逐格恢复：点号在输入框里，用 widgetWithText 精确匹配，避免与其它 Text 撞名
    expect(find.widgetWithText(TextField, 'ZK1'), findsOneWidget);
    expect(find.text('1234'), findsOneWidget);
    expect(find.text('1000'), findsOneWidget);
  });

  testWidgets('闭合环与附合切换时右侧图表实时联动，且支持切换闭合环示意视图', (tester) async {
    await _pump(
      tester,
      const FourOrderLevelingPage(),
      size: const Size(1280, 900),
    );
    await loadPageSample(tester);

    // 1) 闭合环模式：副标明确显示闭合水准路线（BM1 → … → BM1）
    final subtitleFinder = find.byKey(const ValueKey('leveling-chart-subtitle'));
    expect(subtitleFinder, findsOneWidget);
    final closedSub = tester.widget<Text>(subtitleFinder).data!;
    expect(closedSub, contains('闭合水准路线'));
    expect(closedSub, contains('BM1'));
    expect(closedSub, contains('→ BM1'));
    // 成果表末行标示闭合回起点（默认点号前缀 TP）
    expect(find.text('TP4 (闭合→BM1)'), findsOneWidget);

    // 2) 一键切换「纵断面」|「闭合环示意」
    final viewToggle = find.byKey(const ValueKey('leveling-chart-view-mode'));
    expect(viewToggle, findsOneWidget);
    expect(find.byKey(const ValueKey('leveling-profile-canvas')), findsOneWidget);

    await tester.tap(find.text('闭合环示意'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('leveling-closed-loop-canvas')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // 3) 展开路线与限差抽屉并切换为「附合」模式：副标更新为附合水准路线、隐藏闭合环示意切换、同步更新成果表与理论高差
    await tester.tap(find.byKey(const ValueKey('leveling4-spec-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('附合'));
    await tester.pumpAndSettle();
    final connectingSub = tester.widget<Text>(subtitleFinder).data!;
    expect(connectingSub, contains('附合水准路线'));
    expect(connectingSub, isNot(contains('→ BM1')));
    expect(viewToggle, findsNothing);
    expect(find.byKey(const ValueKey('leveling-profile-canvas')), findsOneWidget);
    expect(find.text('TP4 (闭合→BM1)'), findsNothing);

    // 修改终点高程为 50.010 m：理论高差变为 10.0 mm，闭合差 fh 变为 -2.0 mm
    final endHeightField = find.descendant(
      of: find.byKey(const ValueKey('leveling4-end-height')),
      matching: find.byType(TextField),
    );
    await tester.enterText(endHeightField, '50.010');
    await tester.pumpAndSettle();
    expect(find.textContaining('理论 10.0 mm'), findsOneWidget);
    expect(find.textContaining('-2.0'), findsWidgets);

    // 4) 切回「闭合环」：副标、闭合差理论值与闭合环示意切换恢复
    await tester.tap(find.text('闭合环'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(subtitleFinder).data, contains('闭合水准路线'));
    expect(find.textContaining('理论 0.0 mm'), findsOneWidget);
    expect(viewToggle, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('闭合环示意支持 2 站弧线防重叠点击选站及窄屏 8 站渲染', (tester) async {
    int? tapped;
    await _pump(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: Column(
            children: [
              // 2 站闭合（末站同名 BM1）：上下弧线可分别点击选站
              LevelingProfileChart(
                pointNames: const ['BM1', 'P1', 'BM1'],
                heightsM: const [50.000, 50.100, 50.000],
                distancesM: const [100, 100],
                stationDiffsMm: const [102.0, -98.0],
                correctionsMm: const [-2.0, -2.0],
                isClosed: true,
                misclosureMm: 4.0,
                onStationSelected: (i) => tapped = i,
              ),
              const SizedBox(height: 12),
              // 8 站闭合（窄屏渲染与裁剪保护）
              LevelingProfileChart(
                pointNames: const [
                  'BM1',
                  'P1',
                  'P2',
                  'P3',
                  'P4',
                  'P5',
                  'P6',
                  'P7',
                  'P8',
                ],
                heightsM: const [
                  50.0,
                  50.2,
                  50.5,
                  50.3,
                  50.8,
                  50.6,
                  50.4,
                  50.1,
                  50.0,
                ],
                distancesM: List<double>.filled(8, 100),
                stationDiffsMm: const [201, 301, -199, 501, -199, -199, -299, -99],
                correctionsMm: List<double>.filled(8, -1.0),
                isClosed: true,
                misclosureMm: 8.0,
              ),
            ],
          ),
        ),
      ),
      size: const Size(320, 900),
    );

    // 切到闭合环示意（两个图表各切一次）
    final loopButtons = find.text('闭合环示意');
    expect(loopButtons, findsNWidgets(2));
    await tester.tap(loopButtons.first);
    await tester.pumpAndSettle();
    await tester.tap(loopButtons.last);
    await tester.pumpAndSettle();

    final canvas = find.byKey(const ValueKey('leveling-closed-loop-canvas')).first;
    final rect = tester.getRect(canvas);
    // 点上弧顶部附近选中第 0 站，点下弧底部附近选中第 1 站
    await tester.tapAt(Offset(rect.center.dx, rect.center.dy - rect.height * 0.2));
    await tester.pump();
    expect(tapped, 0);

    await tester.tapAt(Offset(rect.center.dx, rect.center.dy + rect.height * 0.2));
    await tester.pump();
    expect(tapped, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('二等电子水准模式自动 K=0、展示电子列头并零误报通过实测 20 站闭合环', (tester) async {
    // 2026-07-07 二等数字水准实测闭合环（A3→B2→C3→D2→A3，20 站，L=1472.2 m，fh=+0.835 mm）
    final realStations = <Map<String, dynamic>>[
      {'stationIndex': 1, 'pointName': 'TP1', 'backDirect': '49.1', 'frontDirect': '49.4', 'backBlack': '1293.10', 'backRed': '1293.07', 'frontBlack': '1365.44', 'frontRed': '1365.39'},
      {'stationIndex': 2, 'pointName': 'TP2', 'backDirect': '30.4', 'frontDirect': '29.7', 'backBlack': '1790.84', 'backRed': '1790.92', 'frontBlack': '600.50', 'frontRed': '600.53'},
      {'stationIndex': 3, 'pointName': 'TP3', 'backDirect': '14.0', 'frontDirect': '14.7', 'backBlack': '1771.31', 'backRed': '1771.40', 'frontBlack': '589.98', 'frontRed': '590.04'},
      {'stationIndex': 4, 'pointName': 'TP4', 'backDirect': '38.4', 'frontDirect': '37.3', 'backBlack': '939.38', 'backRed': '939.48', 'frontBlack': '1600.40', 'frontRed': '1600.38'},
      {'stationIndex': 5, 'pointName': 'TP5', 'backDirect': '10.3', 'frontDirect': '9.6', 'backBlack': '549.16', 'backRed': '549.23', 'frontBlack': '1579.00', 'frontRed': '1578.92'},
      {'stationIndex': 6, 'pointName': 'B2', 'backDirect': '6.3', 'frontDirect': '6.5', 'backBlack': '1001.56', 'backRed': '1001.56', 'frontBlack': '1450.66', 'frontRed': '1450.72'},
      {'stationIndex': 7, 'pointName': 'TP7', 'backDirect': '49.7', 'frontDirect': '49.8', 'backBlack': '1184.52', 'backRed': '1184.50', 'frontBlack': '1511.64', 'frontRed': '1511.56'},
      {'stationIndex': 8, 'pointName': 'TP8', 'backDirect': '49.7', 'frontDirect': '49.1', 'backBlack': '1333.03', 'backRed': '1333.02', 'frontBlack': '1470.20', 'frontRed': '1470.34'},
      {'stationIndex': 9, 'pointName': 'TP9', 'backDirect': '49.6', 'frontDirect': '49.6', 'backBlack': '1374.48', 'backRed': '1374.44', 'frontBlack': '1556.14', 'frontRed': '1556.06'},
      {'stationIndex': 10, 'pointName': 'C3', 'backDirect': '48.3', 'frontDirect': '47.1', 'backBlack': '1308.86', 'backRed': '1308.74', 'frontBlack': '1506.68', 'frontRed': '1506.78'},
      {'stationIndex': 11, 'pointName': 'TP11', 'backDirect': '49.3', 'frontDirect': '48.6', 'backBlack': '1402.56', 'backRed': '1402.42', 'frontBlack': '1118.94', 'frontRed': '1118.91'},
      {'stationIndex': 12, 'pointName': 'TP12', 'backDirect': '49.6', 'frontDirect': '49.8', 'backBlack': '1519.19', 'backRed': '1519.16', 'frontBlack': '1137.00', 'frontRed': '1136.94'},
      {'stationIndex': 13, 'pointName': 'TP13', 'backDirect': '49.5', 'frontDirect': '49.6', 'backBlack': '1377.46', 'backRed': '1377.39', 'frontBlack': '1364.72', 'frontRed': '1364.81'},
      {'stationIndex': 14, 'pointName': 'TP14', 'backDirect': '49.0', 'frontDirect': '49.3', 'backBlack': '1227.12', 'backRed': '1227.06', 'frontBlack': '1430.05', 'frontRed': '1430.04'},
      {'stationIndex': 15, 'pointName': 'TP15', 'backDirect': '8.7', 'frontDirect': '9.0', 'backBlack': '1198.32', 'backRed': '1198.33', 'frontBlack': '1387.36', 'frontRed': '1387.35'},
      {'stationIndex': 16, 'pointName': 'D2', 'backDirect': '9.0', 'frontDirect': '9.7', 'backBlack': '1354.43', 'backRed': '1354.40', 'frontBlack': '1345.04', 'frontRed': '1345.10'},
      {'stationIndex': 17, 'pointName': 'TP17', 'backDirect': '49.6', 'frontDirect': '49.3', 'backBlack': '1613.90', 'backRed': '1613.86', 'frontBlack': '1358.89', 'frontRed': '1358.75'},
      {'stationIndex': 18, 'pointName': 'TP18', 'backDirect': '48.8', 'frontDirect': '49.5', 'backBlack': '1460.28', 'backRed': '1460.20', 'frontBlack': '1399.17', 'frontRed': '1399.05'},
      {'stationIndex': 19, 'pointName': 'TP19', 'backDirect': '49.8', 'frontDirect': '49.5', 'backBlack': '1481.80', 'backRed': '1481.70', 'frontBlack': '1479.90', 'frontRed': '1479.86'},
      {'stationIndex': 20, 'pointName': 'A3', 'backDirect': '28.4', 'frontDirect': '27.6', 'backBlack': '1531.40', 'backRed': '1531.40', 'frontBlack': '1460.11', 'frontRed': '1459.96'},
    ];
    final jsonText = jsonEncode({
      'startName': 'A3',
      'startHeightM': 100.0,
      'grade': 'second',
      'closed': true,
      'byDistance': true,
      'electronic': true,
      'kBack': 0,
      'kFront': 0,
      'stations': realStations,
    });
    final parsed = SmartImportParser.parse(jsonText);
    expect(parsed.hasLeveling, isTrue);
    final lev = parsed.levelingData!;
    expect(lev.grade, 'second');
    expect(lev.electronic, isTrue);
    expect(lev.stations.length, 20);

    SharedPreferences.setMockInitialValues(const <String, Object>{});
    final store = DraftStore();
    await store.applyExternalFields('leveling4', {
      'grade': lev.grade!,
      'closed': 'true',
      'byDistance': 'true',
      'electronic': 'true',
      'startName': lev.startName!,
      'startHeight': lev.startHeightM!.toStringAsFixed(3),
      'rowCount': '${lev.stations.length}',
      for (var i = 0; i < lev.stations.length; i++) ...{
        'r${i}_name': lev.stations[i].pointName,
        'r${i}_backDirect': lev.stations[i].backDirect,
        'r${i}_frontDirect': lev.stations[i].frontDirect,
        'r${i}_backBlack': lev.stations[i].backBlack,
        'r${i}_backRed': lev.stations[i].backRed,
        'r${i}_frontBlack': lev.stations[i].frontBlack,
        'r${i}_frontRed': lev.stations[i].frontRed,
      },
    });

    await _pump(
      tester,
      const FourOrderLevelingPage(),
      drafts: store,
      size: const Size(1280, 960),
    );
    expect(tester.takeException(), isNull);

    // 电子二等界面特征：顶栏副标同步切换为电子水准仪、一级栏显示单面条码尺 K=0、卡片显示后尺第1次与读数差；展开高级限差抽屉可检核 ≤ 50 m 与 ≤ 1.5 m / Σd ≤ 6.0 m
    expect(find.text('电子水准仪 · 单面条码尺直读'), findsOneWidget);
    expect(find.text('单面条码尺 K=0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leveling4-spec-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('≤ 50 m'), findsOneWidget);
    expect(find.text('≤ 1.5 m / Σd ≤ 6.0 m'), findsOneWidget);
    expect(find.text('后尺第1次'), findsWidgets);
    expect(find.textContaining('读数差'), findsWidgets);
    expect(find.text('手簿表'), findsNothing);

    // 20 站全部合格（0 个超限行，无 4687 误报），闭合差 0.84 mm，二等限差 ±4.85 mm
    for (var i = 0; i < 20; i++) {
      expect(
        find.byKey(ValueKey<String>('leveling4-issue-$i'), skipOffstage: false),
        findsNothing,
        reason: '第 ${i + 1} 站实测二等数据不应误报超限',
      );
    }
    expect(find.textContaining('0.84'), findsWidgets);
    expect(find.textContaining('4.85'), findsWidgets);
    expect(find.textContaining('二等 ±4√L'), findsOneWidget);
    expect(find.text('合格'), findsWidgets);
    expect(find.text('超限'), findsNothing);
  });

  testWidgets('二等电子水准超限时显示两次读数之差提示且英文界面 Zero-CJK', (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    final store = DraftStore();
    await store.applyExternalFields('leveling4', {
      'grade': 'second',
      'closed': 'true',
      'byDistance': 'true',
      'electronic': 'true',
      'startName': 'A3',
      'startHeight': '100.000',
      'rowCount': '1',
      'r0_name': 'TP5',
      'r0_backDirect': '10.9',
      'r0_frontDirect': '10.5',
      'r0_backBlack': '581.47',
      'r0_backRed': '585.51',
      'r0_frontBlack': '1485.64',
      'r0_frontRed': '1485.69',
    });

    await _pump(
      tester,
      const FourOrderLevelingPage(),
      drafts: store,
      size: const Size(1280, 900),
    );
    expect(
      find.textContaining('后尺两次读数之差超限', skipOffstage: false),
      findsWidgets,
    );
    expect(
      find.textContaining('两次观测高差之差超限', skipOffstage: false),
      findsWidgets,
    );
    expect(
      find.textContaining('K+黑−红', skipOffstage: false),
      findsNothing,
    );

    // 切换英文环境，验证二等电子水准手簿与卡片模式零中文残留
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    final settings = AppSettings();
    await settings.load();
    await settings.setLanguage(AppLanguage.english);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        settings: settings,
        drafts: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: SurveyStrings.delegates,
          supportedLocales: AppLanguage.supportedLocales,
          theme: buildAppTheme(Brightness.light),
          home: const FourOrderLevelingPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cjk = RegExp(r'[\u4e00-\u9fff]');
    for (final expandSpec in [false, true]) {
      if (expandSpec) {
        await tester.tap(find.byKey(const ValueKey('leveling4-spec-toggle')));
        await tester.pumpAndSettle();
      }
      final leaks = <String>[];
      for (final w in tester.allWidgets) {
        if (w is Text) {
          final s = w.data ?? w.textSpan?.toPlainText() ?? '';
          if (cjk.hasMatch(s)) leaks.add('Text:$s');
        } else if (w is Tooltip && w.message != null) {
          if (cjk.hasMatch(w.message!)) leaks.add('Tooltip:${w.message}');
        }
      }
      expect(leaks, isEmpty, reason: 'English 2nd-order electronic CJK leaks: $leaks');
    }
  });

  testWidgets('一级光学/电子双轨独立草稿隔离，且误录电子读数弹出非阻塞智能切模提示',
      (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    await _pump(
      tester,
      const FourOrderLevelingPage(),
      size: const Size(1280, 960),
    );

    // 1) 一级栏无需先切二等即直接展示「光学双面尺 | 电子水准仪」开关
    expect(find.byKey(const ValueKey('leveling4-instrument-mode')),
        findsOneWidget);
    expect(find.text('光学双面尺'), findsOneWidget);
    expect(find.text('电子水准仪'), findsOneWidget);

    // 2) 光学模式下填示例并记住光学首站读数 1384（点名 TP1）
    await loadPageSample(tester);
    expect(find.widgetWithText(TextField, 'TP1'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1384'), findsOneWidget);
    expect(find.text('合格'), findsWidgets);

    // 3) 切换至电子水准仪：隔离草稿，不把 4687 光学数据当电子直读全标超限；填入电子算例全合格
    await tester.tap(find.text('电子水准仪'));
    await tester.pumpAndSettle();
    expect(find.text('单面条码尺 K=0'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1384'), findsNothing);
    await loadPageSample(tester);
    expect(find.widgetWithText(TextField, '1293.10'), findsOneWidget);
    expect(find.text('合格'), findsWidgets);
    expect(find.text('超限'), findsNothing);

    // 4) 切回光学双面尺：光学草稿 1384 完好恢复
    await tester.tap(find.text('光学双面尺'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '1384'), findsOneWidget);
    expect(find.text('合格'), findsWidgets);

    // 5) 在光学 2×3 卡片下误录入电子直读小差值数据（后黑 1524.30 / 后红 1524.28）：弹出非阻塞智能防错条，一键保留数据切电子
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(
      tester,
      const FourOrderLevelingPage(),
      size: const Size(1280, 960),
    );
    final card0 = find.byKey(const ValueKey('leveling4-card-0'));
    final cardFields =
        find.descendant(of: card0, matching: find.byType(TextField));
    // 第 0 站 2×3 紧凑卡片：前点 + 后距/后黑/后红 + 前距/前黑/前红
    await tester.enterText(cardFields.at(0), 'E1');
    await tester.enterText(cardFields.at(1), '40.0');
    await tester.enterText(cardFields.at(2), '1524.30');
    await tester.enterText(cardFields.at(3), '1524.28');
    await tester.enterText(cardFields.at(4), '40.0');
    await tester.enterText(cardFields.at(5), '1410.50');
    await tester.enterText(cardFields.at(6), '1410.54');
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('leveling4-mode-mismatch-banner')),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leveling4-fix-mismatch-btn')));
    await tester.pumpAndSettle();
    expect(find.text('单面条码尺 K=0'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'E1'), findsOneWidget);
    expect(find.byKey(const ValueKey('leveling4-mode-mismatch-banner')),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      '水准 2×3 紧凑卡片全自动外业流：动态标题、隐藏 DMS、尺常数自动识别、回车自动建 TP 站、控制点回填与自动附合',
      (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    final cpStore = ControlPointStore();
    await cpStore.addAll(const [
      ControlPoint(id: 'cp1', name: 'BM1', x: 0, y: 0, h: 50.000),
      ControlPoint(id: 'cp2', name: 'BM2', x: 0, y: 0, h: 50.530),
    ]);

    await _pump(
      tester,
      const FourOrderLevelingPage(),
      controlPoints: cpStore,
      size: const Size(1280, 960),
    );

    // 1) 首屏默认逐站 2×3 紧凑卡片，隐藏顶部 DMS 角度胶囊，页面标题随等级动态切换
    expect(find.byKey(const ValueKey('leveling4-card-0')), findsOneWidget);
    expect(find.text('后距 (m)'), findsOneWidget);
    expect(find.text('后上丝'), findsNothing);
    expect(find.textContaining('DMS'), findsNothing);
    expect(find.text('四等水准测量'), findsWidgets);

    await tester.tap(find.text('三等'));
    await tester.pumpAndSettle();
    expect(find.text('三等水准测量'), findsWidgets);
    await tester.tap(find.text('四等'));
    await tester.pumpAndSettle();

    // 2) 输入已知控制点 BM1 自动带出起点高程 50.000
    final startNameField = find.descendant(
      of: find.byKey(const ValueKey('leveling4-start-name')),
      matching: find.byType(TextField),
    );
    await tester.enterText(startNameField, 'BM1');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '50.000'), findsOneWidget);

    // 3) 尺常数自动识别：故意反拿双尺（后尺 K=4787: 1650/6437，前尺 K=4687: 1120/5807），无需手动选 K 即合格
    final card0 = find.byKey(const ValueKey('leveling4-card-0'));
    final c0 = find.descendant(of: card0, matching: find.byType(TextField));
    await tester.enterText(c0.at(1), '42.0');
    await tester.enterText(c0.at(2), '1650');
    await tester.enterText(c0.at(3), '6437');
    await tester.enterText(c0.at(4), '41.5');
    await tester.enterText(c0.at(5), '1120');
    await tester.tap(c0.at(6));
    await tester.pump();
    await tester.enterText(c0.at(6), '5807');
    await tester.pumpAndSettle();

    expect(find.text('合格'), findsWidgets);
    expect(find.textContaining('高差中数 +530.0 mm'), findsOneWidget);

    // 4) 末格按回车（TextInputAction.next）自动新建第 2 站 TP2
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('leveling4-card-1')), findsOneWidget);
    expect(find.widgetWithText(TextField, 'TP2'), findsOneWidget);

    // 5) 末站输入已知控制点 BM2 自动回填终点高程 50.530 并自动切为附合路线；清空终点高程自动切回闭合环
    final card1 = find.byKey(const ValueKey('leveling4-card-1'));
    final c1 = find.descendant(of: card1, matching: find.byType(TextField));
    await tester.enterText(c1.at(0), 'BM2');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '50.530'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('leveling-chart-subtitle')))
          .data,
      contains('附合水准路线'),
    );

    final endHeightField = find.descendant(
      of: find.byKey(const ValueKey('leveling4-end-height')),
      matching: find.byType(TextField),
    );
    await tester.enterText(endHeightField, '');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('leveling-chart-subtitle')))
          .data,
      contains('闭合水准路线'),
    );
    expect(tester.takeException(), isNull);
  });

  test('纵断面图标签矩形防碰撞：闭合末站长标签与倒数第二点及基准线零重叠', () {
    for (final width in const [320.0, 440.0]) {
      const left = 46.0;
      const right = 22.0;
      const top = 20.0;
      const profileH = 98.0;
      final plotW = width - left - right;
      final bounds = Rect.fromLTRB(left + 2, 2, width - 4, top + profileH - 2);

      // 复现 4 站闭合算例纵断面坐标（BM1=50.000, P1=50.001, P2=50.001, P3=50.003, P4=50.000）
      const heights = [50.000, 50.001, 50.001, 50.003, 50.000];
      const minH = 50.000 - 0.05 * 0.25;
      const maxH = 50.003 + 0.05 * 0.25;
      Offset toPx(int i) => Offset(
            left + (i / (heights.length - 1)) * plotW,
            top + profileH - ((heights[i] - minH) / (maxH - minH)) * profileH,
          );

      final startPt = toPx(0);
      final datumRect = Rect.fromLTWH(left + 4, startPt.dy + 3, 96, 10);
      final items = <ProfileLabelItem>[
        ProfileLabelItem(
          anchor: toPx(0),
          size: const Size(62, 10),
          preferredAlign: -1,
          preferAbove: true,
          priority: 0,
        ),
        ProfileLabelItem(
          anchor: toPx(1),
          size: const Size(54, 10),
          preferredAlign: 0,
          preferAbove: true,
          priority: 1,
        ),
        ProfileLabelItem(
          anchor: toPx(2),
          size: const Size(54, 10),
          preferredAlign: 0,
          preferAbove: false,
          priority: 1,
        ),
        ProfileLabelItem(
          anchor: toPx(3),
          size: const Size(54, 10),
          preferredAlign: 0,
          preferAbove: true,
          priority: 1,
        ),
        // 末站超长闭合标签：P4 (闭合→BM1) (50.000)
        ProfileLabelItem(
          anchor: toPx(4),
          size: const Size(118, 10),
          preferredAlign: 1,
          preferAbove: true,
          priority: 0,
        ),
      ];
      final dotObstacles = [
        for (var i = 0; i < heights.length; i++)
          Rect.fromCircle(center: toPx(i), radius: 5.5),
      ];
      final origins = layoutProfileLabels(
        items: items,
        bounds: bounds,
        fixedObstacles: [datumRect],
        dotObstacles: dotObstacles,
      );
      final rects = <Rect>[
        datumRect,
        for (var i = 0; i < items.length; i++)
          Rect.fromLTWH(
            origins[i].dx,
            origins[i].dy,
            items[i].size.width,
            items[i].size.height,
          ),
      ];

      for (var i = 0; i < rects.length; i++) {
        for (var j = i + 1; j < rects.length; j++) {
          final inter = rects[i].intersect(rects[j]);
          final area = (inter.width > 0 && inter.height > 0)
              ? inter.width * inter.height
              : 0.0;
          expect(
            area,
            0.0,
            reason:
                'Width $width: label #$i (${rects[i]}) overlapped label #$j (${rects[j]})',
          );
        }
      }
    }
  });

  testWidgets('自定义点名弹窗：点快捷预设同步更新顶部前缀输入框，空值按默认 TP 兜底',
      (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    ({
      String startName,
      String backRod,
      String frontRod,
      List<String> names,
      String prefix,
      int step,
    })? result;

    await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                result = await showPointNamesDialog(
                  context,
                  title: '自定义点名（号）与尺号',
                  startName: 'BM1',
                  startLabel: '起点点号',
                  pointNames: const ['P1', 'P2', 'P3', 'P4'],
                  isClosed: true,
                  showRodFields: true,
                  sequencePrefix: 'P',
                  sequenceStep: 1,
                );
              },
              child: const Text('打开点名弹窗'),
            ),
          ),
        ),
      ),
      size: const Size(1000, 900),
    );

    await tester.tap(find.text('打开点名弹窗'));
    await tester.pumpAndSettle();

    // 初始旧前缀 P，点击「转点 TP1, TP2…」应同步把顶部前缀改为 TP 且末点闭合回 BM1
    final prefixField = find.byType(TextField).first;
    expect(tester.widget<TextField>(prefixField).controller!.text, 'P');
    await tester.tap(find.text('转点 TP1, TP2…'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(prefixField).controller!.text, 'TP');
    expect(find.widgetWithText(TextField, 'TP1'), findsWidgets);

    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.prefix, 'TP');
    expect(result!.names, const ['TP1', 'TP2', 'TP3', 'BM1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('四等水准填入示例时会重置旧草稿的 P 前缀为默认 TP', (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    final drafts = DraftStore();
    await drafts.load();
    drafts.putAll('leveling4', const {
      'pointPrefix': 'P',
      'pointStep': '2',
      'rowCount': '1',
      'r0_name': 'P1',
    });

    await _pump(
      tester,
      const FourOrderLevelingPage(),
      drafts: drafts,
      size: const Size(1280, 900),
    );
    await loadPageSample(tester);

    expect(find.text('TP1'), findsWidgets);
    expect(find.text('TP4 (闭合→BM1)'), findsOneWidget);
    expect(drafts.value('leveling4', 'pointPrefix'), 'TP');
    expect(tester.takeException(), isNull);
  });

  testWidgets('水准纵断面与闭合环支持实时交互缩放、复位与坐标读数 HUD', (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    await _pump(
      tester,
      const FourOrderLevelingPage(),
      size: const Size(1280, 900),
    );
    await loadPageSample(tester);

    expect(find.byKey(const ValueKey('chart-zoom-in')), findsOneWidget);
    expect(find.byKey(const ValueKey('chart-zoom-reset')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chart-zoom-in')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chart-zoom-reset')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('leveling-profile-canvas')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chart-coord-hud')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('chart-zoom-reset')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chart-zoom-reset')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
