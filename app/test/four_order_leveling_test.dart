import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/ui/pages/tools/four_order_leveling.dart';
import 'package:survey_pro/ui/widgets/survey_charts.dart';
import 'support/app_scope.dart';

/// 四等水准测量页（整条路线）：规范算例、超限、草稿恢复。
Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  DraftStore? drafts,
  Size size = const Size(420, 1000),
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScope(
      settings: AppSettings(),
      drafts: drafts,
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
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), '1611');
    await tester.pumpAndSettle();
    final issue =
        find.byKey(const ValueKey('leveling4-issue-0'), skipOffstage: false);
    expect(issue, findsNothing);
    await tester.ensureVisible(find.text('3 m'));
    await tester.tap(find.text('3 m'));
    await tester.pumpAndSettle();
    expect(issue, findsOneWidget);
    expect(store.read('leveling4')['stationLimit'], '3.0');
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester, const FourOrderLevelingPage(), drafts: store);
    expect(issue, findsOneWidget);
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

    // 只改第 4 站的「后尺黑面中丝」为 1900：
    // 后尺 K+黑−红 = 4687 + 1900 − 6387 = +200 mm → 该站检核超限，
    // 同时该站高差中数被拉大 → 整条路线 fh 也超限。
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(3 * _fieldsPerRow + 5), '1900');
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
    expect(textFields, 2 * _fieldsPerRow + 2,
        reason: '应有 2 站 × 9 格 + 起点名 + 起点高程（闭合模式没有终点高程）');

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
    // 成果表末行标示闭合回起点
    expect(find.text('P4 (闭合→BM1)'), findsOneWidget);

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

    // 3) 切换为「附合」模式：副标更新为附合水准路线、隐藏闭合环示意切换、同步更新成果表与理论高差
    await tester.tap(find.text('附合'));
    await tester.pumpAndSettle();
    final connectingSub = tester.widget<Text>(subtitleFinder).data!;
    expect(connectingSub, contains('附合水准路线'));
    expect(connectingSub, isNot(contains('→ BM1')));
    expect(viewToggle, findsNothing);
    expect(find.byKey(const ValueKey('leveling-profile-canvas')), findsOneWidget);
    expect(find.text('P4 (闭合→BM1)'), findsNothing);

    // 修改终点高程为 50.010 m：理论高差变为 10.0 mm，闭合差 fh 变为 -2.0 mm
    final endHeightField = find.widgetWithText(TextField, '50.000').last;
    await tester.enterText(endHeightField, '50.010');
    await tester.pumpAndSettle();
    expect(find.textContaining('理论 10.0 mm'), findsOneWidget);
    expect(find.text('-2.0'), findsWidgets);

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
}
