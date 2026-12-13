import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_core/survey_core.dart';
import 'package:survey_pro/export/export_service.dart';
import 'package:survey_pro/nav/tools.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/theme/compact_workspace_theme.dart';
import 'package:survey_pro/theme/tokens.dart';
import 'package:survey_pro/ui/pages/tools/coord_tools.dart';
import 'package:survey_pro/ui/pages/tools/csms_pro_tools.dart';
import 'package:survey_pro/ui/widgets/survey_export_header_modal.dart';
import 'package:survey_pro/ui/windows/windows_caption.dart';

import 'support/app_scope.dart';

void main() {
  test('GB/T 8170 四舍六入五成双（奇进偶不进）精确修约与常规四舍五入切换', () {
    addTearDown(() => useSurveyRoundHalfToEven = true);
    useSurveyRoundHalfToEven = true;

    // 五后皆零看奇偶：2 为偶舍去，3 为奇进一
    expect(fmtHalfToEven(1.025, 2), '1.02');
    expect(fmtHalfToEven(1.035, 2), '1.04');
    expect(fmtHalfToEven(1.005, 2), '1.00');
    expect(fmtHalfToEven(1.015, 2), '1.02');
    expect(fmtHalfToEven(-1.025, 2), '-1.02');
    expect(fmtHalfToEven(-1.035, 2), '-1.04');
    // 五后非零必进一
    expect(fmtHalfToEven(1.0251, 2), '1.03');
    // 连续进位
    expect(fmtHalfToEven(9.995, 2), '10.00');
    expect(fmt(1.025, 2), '1.02');

    useSurveyRoundHalfToEven = false;
    expect(fmt(1.025, 2), (1.025).toStringAsFixed(2));
  });

  test('双端自适应控件造型：Windows 6px 纯平微圆角 vs Android 胶囊 StadiumBorder，顶栏默认 44px',
      () {
    const caption = WindowsCaption(menu: SizedBox.shrink());
    expect(caption.height, 44);

    final winTheme = buildAppTheme(Brightness.dark, windowsDesktop: true);
    final winShape = winTheme.filledButtonTheme.style?.shape?.resolve(const {});
    expect(winShape, isA<RoundedRectangleBorder>());
    final winRadius =
        (winShape! as RoundedRectangleBorder).borderRadius as BorderRadius;
    expect(winRadius.topLeft.x, Radii.chip);

    final androidTheme =
        workspaceTheme(buildAppTheme(Brightness.dark, windowsDesktop: false));
    final androidShape =
        androidTheme.filledButtonTheme.style?.shape?.resolve(const {});
    expect(androidShape, isA<StadiumBorder>());
  });

  test('四大新增专业测量工具关键词检索与核心数学计算准确', () {
    // 1) 全关键词搜索命中
    expect(
      searchTools('CASS').map((m) => m.id),
      contains('cass_dat'),
    );
    expect(
      searchTools('桩号反算').map((m) => m.id),
      contains('curve_inverse'),
    );
    expect(
      searchTools('沉降').map((m) => m.id),
      contains('settlement_monitor'),
    );
    expect(
      searchTools('测回法').map((m) => m.id),
      contains('direction_book'),
    );

    // 2) 南方 CASS dat 东Y/北X 防颠倒解析
    final cassPts = parseCassOrStandardPoints(
      'K1,JZD,542130.258,3068412.640,865.320',
      fromCassDat: true,
    );
    expect(cassPts.length, 1);
    expect(cassPts.first.xNorth, closeTo(3068412.640, 1e-6));
    expect(cassPts.first.yEast, closeTo(542130.258, 1e-6));
    expect(cassPts.first.code, 'JZD');

    // 3) 曲线桩号反算：纯北向直线 + 右偏圆曲线验证（左负右正）
    final straightRes = solveAlignmentInverse(
      startStationM: 1000.0,
      startX: 3000.0,
      startY: 500.0,
      startAzimuthRad: 0.0, // 正北方向：东侧(+Y)为右偏(+)，西侧(-Y)为左偏(-)
      turnRight: true,
      radiusM: 0.0,
      deflectionAngleDeg: 0.0,
      spiralLengthM: 0.0,
      points: const [
        (name: 'R1', x: 3120.5, y: 503.2),
        (name: 'L1', x: 3120.5, y: 497.5),
      ],
    );
    expect(straightRes[0].stationM, closeTo(1120.5, 1e-6));
    expect(straightRes[0].offsetM, closeTo(3.2, 1e-6));
    expect(straightRes[1].offsetM, closeTo(-2.5, 1e-6));

    // 4) 沉降变形监测：本期变化、累计沉降、日速率与报警分级
    final settlement = computeSettlementRows(
      rawLines: 'JC1, 50.0000, 49.9800, 49.9650',
      daysInterval: 5.0,
      cumLimitMm: 30.0,
      rateLimitMmPerDay: 2.0,
    );
    expect(settlement.single.deltaMm, closeTo(-15.0, 1e-6));
    expect(settlement.single.cumulativeMm, closeTo(-35.0, 1e-6));
    expect(settlement.single.rateMmPerDay, closeTo(-3.0, 1e-6));
    expect(settlement.single.alert, SettlementAlertLevel.alarm);

    // 5) 测回法方向手簿：DJ2 两测回 2C、归零差与平均归零方向
    final dirBook = computeDirectionBook(
      rawLines: '1, A, 0.0000, 180.0004\n'
          '1, B, 60.0000, 240.0006\n'
          '1, A, 0.0004, 180.0006\n'
          '2, A, 90.0000, 270.0004\n'
          '2, B, 150.0002, 330.0006\n'
          '2, A, 90.0002, 270.0006',
      grade: TheodoliteGrade.dj2,
      angleMode: AngleInputMode.dmsCompact,
    );
    expect(dirBook, isNotNull);
    expect(dirBook!.allOk, isTrue);
    expect(dirBook.finalDirectionsDeg['A'], closeTo(0.0, 1e-6));
    expect(dirBook.finalDirectionsDeg['B']!, closeTo(60.0, 0.01));
    expect(math.pi, greaterThan(3.0));

    // 5b) GB 50026-2020 半测回归零差：盘左 +12″ 与盘右 -12″ 异号不得在均值中相互抵消
    final oppClosure = computeDirectionBook(
      rawLines: '1, A, 0.0000, 180.0000\n'
          '1, B, 60.0000, 240.0000\n'
          '1, A, 0.0012, 179.5948',
      grade: TheodoliteGrade.dj2,
      angleMode: AngleInputMode.dmsCompact,
    );
    expect(oppClosure, isNotNull);
    expect(oppClosure!.maxLeftClosureArcsec, closeTo(12.0, 0.05));
    expect(oppClosure.maxRightClosureArcsec, closeTo(12.0, 0.05));
    expect(oppClosure.maxClosureArcsec, closeTo(12.0, 0.05));
    expect(oppClosure.closureOk, isFalse);
    expect(oppClosure.allOk, isFalse);

    // 5c) GB 50026-2020 DJ6 对一测回内 2C 互差不作要求，但仍严格检核半测回归零差 (≤ 18″)
    final dj6Pass = computeDirectionBook(
      rawLines: '1, A, 0.0000, 180.0000\n'
          '1, B, 60.0000, 239.5920\n' // 2C = +40″
          '1, A, 0.0010, 180.0008', // L 10″, R 8″ <= 18″
      grade: TheodoliteGrade.dj6,
      angleMode: AngleInputMode.dmsCompact,
    );
    expect(dj6Pass, isNotNull);
    expect(dj6Pass!.maxTwoCDiffArcsec, closeTo(40.0, 0.1));
    expect(dj6Pass.twoCOk, isTrue);
    expect(dj6Pass.closureOk, isTrue);
    expect(dj6Pass.allOk, isTrue);

    final dj6ClosureFail = computeDirectionBook(
      rawLines: '1, A, 0.0000, 180.0000\n'
          '1, B, 60.0000, 240.0000\n'
          '1, A, 0.0020, 180.0000', // L 20″ > 18″
      grade: TheodoliteGrade.dj6,
      angleMode: AngleInputMode.dmsCompact,
    );
    expect(dj6ClosureFail, isNotNull);
    expect(dj6ClosureFail!.closureOk, isFalse);
    expect(dj6ClosureFail.allOk, isFalse);
  });

  testWidgets('DirectionBookPage 在 DJ6 下隐藏 2C 限差表并显示盘左/盘右半测回归零差检核',
      (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    final settings = AppSettings();
    await settings.load();

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      AppScope(
        settings: settings,
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark, windowsDesktop: true),
          home: const DirectionBookPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 加载示例并切至 DJ6
    await tester.tap(find.text('填入示例'));
    await tester.pumpAndSettle();
    expect(find.text('一测回内 2C 互差检核'), findsOneWidget);
    expect(find.text('半测回归零差检核（盘左/盘右）'), findsOneWidget);

    await tester.tap(find.text('DJ6'));
    await tester.pumpAndSettle();
    expect(find.text('一测回内 2C 互差检核'), findsNothing);
    expect(find.text('半测回归零差检核（盘左/盘右）'), findsOneWidget);
    expect(find.text('DJ6 不作要求'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('工具页默认隐藏测绘表头栏，可在导出表头弹窗录入并自动写入导出表头', (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    final settings = AppSettings();
    await settings.load();

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late BuildContext hostCtx;
    await tester.pumpWidget(
      AppScope(
        settings: settings,
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark, windowsDesktop: true),
          home: Builder(
            builder: (ctx) {
              hostCtx = ctx;
              return const InversePage();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 平时不占用工具页顶部空间
    expect(find.byKey(const ValueKey('csms-survey-header-bar')), findsNothing);

    // 打开导出表头设置弹窗录入并保存
    unawaited(showSurveyExportHeaderModal(hostCtx));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('csms-survey-header-bar')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('csms-header-input-project')),
      '遵义市政道路一标',
    );
    await tester.enterText(
      find.byKey(const ValueKey('csms-header-input-observer')),
      '李工',
    );
    await tester.tap(find.byKey(const ValueKey('csms-header-done')));
    await tester.pumpAndSettle();

    expect(settings.surveyProjectName, '遵义市政道路一标');
    expect(settings.surveyObserver, '李工');

    final decorated = settings.decorateExportTable(
      const SheetTable(
        title: '坐标反算',
        rows: [
          ['项目', '结果'],
          ['平距', '100.000'],
        ],
      ),
      (s) => s,
    );
    final txt = ExportService.toText(decorated);
    expect(txt, contains('工程名称: 遵义市政道路一标'));
    expect(txt, contains('观测: 李工'));
    expect(txt, contains('1985 国家高程基准'));
  });
}
