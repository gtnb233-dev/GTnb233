import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_core/survey_core.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/recent_results.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/ui/pages/tools/control_tools.dart';
import 'package:survey_pro/ui/pages/tools/coord_tools.dart';
import 'package:survey_pro/ui/widgets/widgets.dart';

Widget _wrapApp(
  Widget child, {
  AppSettings? settings,
  DraftStore? drafts,
  ControlPointStore? controlPoints,
  RecentResultBus? recentBus,
  FieldEntryController? fieldEntry,
}) {
  final s = settings ?? AppSettings();
  final d = drafts ?? DraftStore();
  final cp = controlPoints ?? ControlPointStore();
  final bus = recentBus ?? RecentResultBus();
  final entry = fieldEntry ?? FieldEntryController();
  return SettingsScope(
    settings: s,
    child: DraftScope(
      store: d,
      child: ControlPointScope(
        store: cp,
        child: RecentResultScope(
          bus: bus,
          child: FieldEntryScope(
            controller: entry,
            child: MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: Scaffold(body: child),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('坐标单行智能粘贴与 X/Y 颠倒检测', () {
    test('parsePastedCoordinate 解析 X,Y、点号 X Y 与南方 CASS 格式', () {
      final p1 = parsePastedCoordinate('3500123.456, 512345.678');
      expect(p1, isNotNull);
      expect(p1!.name, isNull);
      expect(p1.x, '3500123.456');
      expect(p1.y, '512345.678');
      expect(p1.swappedFromCass, isFalse);

      final p2 = parsePastedCoordinate('K1 1080.500 2060.250 52.340');
      expect(p2, isNotNull);
      expect(p2!.name, 'K1');
      expect(p2.x, '1080.500');
      expect(p2.y, '2060.250');
      expect(p2.h, '52.340');

      final cass = parsePastedCoordinate('D1,,512345.678,3500123.456,120.5');
      expect(cass, isNotNull);
      expect(cass!.name, 'D1');
      expect(cass.x, '3500123.456');
      expect(cass.y, '512345.678');
      expect(cass.h, '120.5');
      expect(cass.swappedFromCass, isTrue);

      expect(parsePastedCoordinate('1234.5'), isNull);
    });

    test('detectPossibleXySwap 仅在疑似东/北量级颠倒时温和提醒', () {
      expect(detectPossibleXySwap(512345.6, 3500123.4), isTrue);
      expect(detectPossibleXySwap(39512345.6, 3500123.4), isTrue);
      expect(detectPossibleXySwap(3500123.4, 512345.6), isFalse);
      expect(detectPossibleXySwap(3500123.4, 39512345.6), isFalse);
      expect(detectPossibleXySwap(1000.0, 2000.0), isFalse);
    });
  });

  group('自由角度规范化与最近成果总线', () {
    test('smartNormalizeAngleText 统一规整常见自由角度输入', () {
      expect(
        smartNormalizeAngleText(
          '48 43 18',
          mode: AngleInputMode.dmsCompact,
          secDigits: 0,
        ),
        '48°43′18″',
      );
      expect(
        smartNormalizeAngleText('48:43:18', mode: AngleInputMode.dmsCompact),
        '48°43′18.0″',
      );
      expect(
        smartNormalizeAngleText('48度43分18秒', mode: AngleInputMode.dmsCompact),
        '48°43′18.0″',
      );
      expect(
        smartNormalizeAngleText('48.4318', mode: AngleInputMode.dmsCompact),
        '48°43′18.0″',
      );
      expect(
        smartNormalizeAngleText('invalid', mode: AngleInputMode.dmsCompact),
        'invalid',
      );
    });

    test('RecentResultBus 上限 3 条去重，且 stageCarry 单次按目标工具消费', () {
      final bus = RecentResultBus();
      for (var i = 1; i <= 4; i++) {
        bus.recordPoint(
          name: 'P$i',
          xMeters: 1000.0 + i,
          yMeters: 2000.0 + i,
          sourceToolId: 'polar',
          sourceLabel: '坐标正算',
        );
      }
      expect(bus.recentPoints.length, 3);
      expect(bus.recentPoints.first.name, 'P4');
      expect(bus.recentPoints.last.name, 'P2');

      bus.stageCarry(bus.recentPoints.first, targetToolId: 'stakeout');
      expect(bus.consumeCarry('inverse'), isNull);
      final carried = bus.consumeCarry('stakeout');
      expect(carried, isNotNull);
      expect(carried!.name, 'P4');
      expect(bus.consumeCarry('stakeout'), isNull);
    });
  });

  group('组件交互回归测试', () {
    testWidgets('CoordinatePairInput 点号联想（最近点+控制点）、单行粘贴拆分与一键对调',
        (tester) async {
      final x = TextEditingController();
      final y = TextEditingController();
      final cp = ControlPointStore();
      await cp.add(name: 'BM1', x: 1111.222, y: 2222.333);
      final bus = RecentResultBus()
        ..recordPoint(
          name: 'P_NEW',
          xMeters: 3333.444,
          yMeters: 4444.555,
          sourceToolId: 'polar',
          sourceLabel: '坐标正算',
        );

      await tester.pumpWidget(
        _wrapApp(
          Padding(
            padding: const EdgeInsets.all(16),
            child: CoordinatePairInput(
              title: '测站',
              xController: x,
              yController: y,
            ),
          ),
          controlPoints: cp,
          recentBus: bus,
        ),
      );
      await tester.pumpAndSettle();

      // 点开联想胶囊：置顶最近计算点 + 控制点库
      await tester.tap(find.byKey(const ValueKey('coord-lookup-测站')));
      await tester.pumpAndSettle();
      expect(find.text('P_NEW'), findsOneWidget);
      expect(find.text('BM1'), findsOneWidget);

      await tester.tap(find.text('P_NEW'));
      await tester.pumpAndSettle();
      expect(x.text, '3333.444');
      expect(y.text, '4444.555');

      // 在 X 框直接粘贴 `X, Y` 自动拆分
      final textFields = find.byType(TextField);
      await tester.enterText(textFields.at(0), '512345.678, 3500123.456');
      await tester.pumpAndSettle();
      expect(x.text, '512345.678');
      expect(y.text, '3500123.456');

      // 触发温和 X/Y 颠倒提示并支持一键对调
      expect(find.byKey(const ValueKey('xy-swap-hint-测站')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('xy-swap-apply-测站')));
      await tester.pumpAndSettle();
      expect(x.text, '3500123.456');
      expect(y.text, '512345.678');
      expect(find.byKey(const ValueKey('xy-swap-hint-测站')), findsNothing);

      x.dispose();
      y.dispose();
    });

    testWidgets('TableInputSheet 末格回车自动增行，角度格失焦自动规整为度分秒',
        (tester) async {
      final angles = TextEditingController();
      final dists = TextEditingController();
      await tester.pumpWidget(
        _wrapApp(
          SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: TableInputSheet(
              label: '导线观测表',
              controllers: [angles, dists],
              minRows: 1,
              columns: const [
                TableInputColumn(
                  title: '转折角',
                  kind: TableCellKind.angle,
                  width: 120,
                  flex: 1,
                ),
                TableInputColumn(
                  title: '边长',
                  kind: TableCellKind.number,
                  width: 120,
                  flex: 1,
                ),
              ],
              parseRows: (texts) {
                final a = texts[0]
                    .split('\n')
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList();
                final d = splitTableTokens(texts[1]);
                final n = a.length > d.length ? a.length : d.length;
                return [
                  for (var i = 0; i < n; i++)
                    [i < a.length ? a[i] : '', i < d.length ? d[i] : ''],
                ];
              },
              serializeRows: (rows) => [
                rows
                    .map((r) => r[0].trim())
                    .where((e) => e.isNotEmpty)
                    .join('\n'),
                rows
                    .map((r) => r[1].trim())
                    .where((e) => e.isNotEmpty)
                    .join('\n'),
              ],
              textFallbackBuilder: (_) => const SizedBox.shrink(),
              onChanged: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(2));

      // 输入自由角度文本并按 Next，自动规整为 °′″ 并跳至边长列
      await tester.tap(find.byType(TextField).at(0));
      await tester.enterText(find.byType(TextField).at(0), '48 43 18');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text,
        '48°43′18.0″',
      );

      // 在末行末格输入边长并按 Next，自动新增第 2 行（TextField 从 2 增至 4）
      await tester.enterText(find.byType(TextField).at(1), '115.10');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(4));

      angles.dispose();
      dists.dispose();
    });

    testWidgets('TouchKeypadAccessoryBar 支持 ±、°′″ 顺序补齐与 +增行 回调',
        (tester) async {
      final ctrl = TextEditingController(text: '48');
      final focus = FocusNode();
      final entry = FieldEntryController();
      var addCount = 0;
      entry.register(onAddRow: () => addCount++);

      await tester.pumpWidget(
        _wrapApp(
          Column(
            children: [
              TextField(controller: ctrl, focusNode: focus),
              const Spacer(),
              const TouchKeypadAccessoryBar(alwaysShowInTests: true),
            ],
          ),
          fieldEntry: entry,
        ),
      );
      await tester.pumpAndSettle();

      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('touch-keypad-accessory-bar')),
          findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('keypad-bar-sign')));
      await tester.pumpAndSettle();
      expect(ctrl.text, '-48');

      await tester.tap(find.byKey(const ValueKey('keypad-bar-sign')));
      await tester.pumpAndSettle();
      expect(ctrl.text, '48');

      await tester.tap(find.byKey(const ValueKey('keypad-bar-dms')));
      await tester.pumpAndSettle();
      expect(ctrl.text, '48°');

      await tester.tap(find.byKey(const ValueKey('keypad-bar-dms')));
      await tester.pumpAndSettle();
      expect(ctrl.text, '48°′');

      await tester.tap(find.byKey(const ValueKey('keypad-bar-add-row')));
      await tester.pumpAndSettle();
      expect(addCount, 1);

      ctrl.dispose();
      focus.dispose();
    });

    testWidgets('EmptyResultCard 缺失必填项标签点击直跳对应输入框', (tester) async {
      final f1 = FocusNode();
      final f2 = FocusNode();
      await tester.pumpWidget(
        _wrapApp(
          Column(
            children: [
              TextField(focusNode: f1),
              TextField(focusNode: f2),
              EmptyResultCard(
                missingFields: [
                  MissingFieldSpec(label: 'A 点 X', focusNode: f1),
                  MissingFieldSpec(label: 'B 点 Y', focusNode: f2),
                ],
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('missing-field-B 点 Y')));
      await tester.pumpAndSettle();
      expect(f2.hasFocus, isTrue);

      f1.dispose();
      f2.dispose();
    });

    testWidgets('TraversePage 附合导线缺失终止方位角时不再静默按 90° 计算',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrapApp(const TraversePage()));
      await tester.pumpAndSettle();

      // 折叠抽屉默认收起，点击后展开平差参数
      final toggle = find.byKey(const ValueKey('traverse-spec-toggle'));
      expect(toggle, findsOneWidget);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('按坐标分量'), findsOneWidget);

      // 切到附合导线并填起点、终点、角、边，刻意留空终止方位角
      final openTab = find.text('附合导线');
      await tester.ensureVisible(openTab);
      await tester.pumpAndSettle();
      await tester.tap(openTab);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('文本'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('文本'));
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), '1000');
      await tester.enterText(fields.at(1), '2000');
      await tester.enterText(fields.at(2), '90');
      await tester.enterText(fields.at(5), '1100');
      await tester.enterText(fields.at(6), '2200');
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(FieldShell, '转折角（每行一个）'),
          matching: find.byType(TextField),
        ),
        '90',
      );
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(FieldShell, '边长（每行一个，m）'),
          matching: find.byType(TextField),
        ),
        '100\n100',
      );
      await tester.pumpAndSettle();

      expect(find.text('附合导线需填写终止方位角'), findsOneWidget);
      expect(find.text('导线成果表'), findsNothing);
    });

    testWidgets('PolarPage 成果点支持一键存入控制点库与带入下一工具', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final cp = ControlPointStore();
      final bus = RecentResultBus();
      await tester.pumpWidget(
        _wrapApp(
          const PolarPage(),
          controlPoints: cp,
          recentBus: bus,
        ),
      );
      await tester.pumpAndSettle();

      // 加载示例并计算，成果点自动写入 RecentResultBus
      final loadSample = find.byKey(const ValueKey('load-sample-btn'));
      await tester.ensureVisible(loadSample);
      await tester.tap(loadSample);
      await tester.pumpAndSettle();

      expect(bus.recentPoints, isNotEmpty);
      expect(bus.recentPoints.first.name, 'P');

      // 一键存入控制点库
      final saveBtn = find.byKey(const ValueKey('result-save-control-point'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(cp.byName('P'), isNotNull);
      expect(cp.byName('P')!.x, closeTo(1070.711, 0.01));

      // 一键带入下一工具 -> 放样数据计算，目标页自动回填测站 X/Y
      final carryBtn = find.byKey(const ValueKey('result-carry-next-tool'));
      await tester.ensureVisible(carryBtn);
      await tester.tap(carryBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('carry-target-stakeout')));
      await tester.pumpAndSettle();
      expect(find.byType(StakeoutPage), findsOneWidget);
      final stakeoutFields = find.descendant(
        of: find.byType(StakeoutPage),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(stakeoutFields.at(0)).controller!.text,
        '1070.711',
      );
      expect(
        tester.widget<TextField>(stakeoutFields.at(1)).controller!.text,
        '2070.711',
      );
    });
  });
}
