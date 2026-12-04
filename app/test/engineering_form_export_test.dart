import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_core/survey_core.dart';
import 'package:survey_pro/export/export_service.dart';
import 'package:survey_pro/export/leveling_handbook_xlsx.dart';
import 'package:survey_pro/export/survey_form_image.dart';
import 'package:survey_pro/export/survey_forms.dart';
import 'package:survey_pro/export/xlsx_writer.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/ui/pages/tools/coord_tools.dart';
import 'package:survey_pro/ui/pages/tools/four_order_leveling.dart';
import 'package:survey_pro/ui/pages/tools/projection_tools.dart';
import 'package:survey_pro/ui/page_scaffold.dart';
import 'package:survey_pro/ui/widgets/page_actions.dart';

import 'support/app_scope.dart';

Map<String, String> _unzipUtf8(Uint8List bytes) {
  final out = <String, String>{};
  final bd = ByteData.sublistView(bytes);
  var offset = 0;
  while (offset + 30 <= bytes.length) {
    final sig = bd.getUint32(offset, Endian.little);
    if (sig != 0x04034b50) break;
    final compSize = bd.getUint32(offset + 18, Endian.little);
    final nameLen = bd.getUint16(offset + 26, Endian.little);
    final extraLen = bd.getUint16(offset + 28, Endian.little);
    final nameStart = offset + 30;
    final dataStart = nameStart + nameLen + extraLen;
    final name = utf8.decode(bytes.sublist(nameStart, nameStart + nameLen));
    final content = utf8.decode(bytes.sublist(dataStart, dataStart + compSize));
    out[name] = content;
    offset = dataStart + compSize;
  }
  return out;
}

void _expectValidPng(Uint8List bytes) {
  expect(bytes.length, greaterThan(5000));
  expect(
    bytes.sublist(0, 8),
    const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
    reason: '输出字节流必须为合法 PNG 文件头',
  );
}

List<LevelingHandbookStation> _sampleStations() {
  const obsList = <DoubleStaffObservation>[
    DoubleStaffObservation(
      backUpper: 1536,
      backLower: 947,
      frontUpper: 1030,
      frontLower: 442,
      backBlack: 1242,
      backRed: 6030,
      frontBlack: 736,
      frontRed: 5422,
      kBack: 4787,
      kFront: 4687,
    ),
    DoubleStaffObservation(
      backUpper: 1479,
      backLower: 864,
      frontUpper: 1982,
      frontLower: 1373,
      backBlack: 1171,
      backRed: 5859,
      frontBlack: 1678,
      frontRed: 6466,
      kBack: 4687,
      kFront: 4787,
    ),
  ];
  final staff = doubleStaffLeveling(obsList);
  return <LevelingHandbookStation>[
    LevelingHandbookStation(
      stationIndex: 1,
      fromPoint: 'BM0',
      toPoint: 'A',
      observation: obsList[0],
      result: staff.stations[0],
      backRodLabel: '5',
      frontRodLabel: '6',
    ),
    LevelingHandbookStation(
      stationIndex: 2,
      fromPoint: 'A',
      toPoint: 'BM0',
      observation: obsList[1],
      result: staff.stations[1],
      backRodLabel: '6',
      frontRodLabel: '5',
    ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('工程测量双工作表与专表 Excel (.xlsx) 打印样式', () {
    test('水准手簿 + 成果计算表：输出双工作表与 A4 横纵向打印设置及错行合并', () {
      final stations = _sampleStations();
      final route = levelingRoute(
        grade: LevelingGrade.fourth,
        startHeightM: 10.0,
        startName: 'BM0',
        stations: <LevelingRouteStation>[
          LevelingRouteStation(
            pointName: 'A',
            meanDiffMm: stations[0].result.meanDiffMm,
            distanceM: stations[0].result.backDistanceM +
                stations[0].result.frontDistanceM,
          ),
          LevelingRouteStation(
            pointName: 'BM0',
            meanDiffMm: stations[1].result.meanDiffMm,
            distanceM: stations[1].result.backDistanceM +
                stations[1].result.frontDistanceM,
          ),
        ],
      );

      final sheets = LevelingHandbookXlsx.buildSheets(
        stations: stations,
        kBack: 4787,
        kFront: 4687,
        route: route,
        gradeLabel: '四等',
        closed: true,
        byDistance: true,
        backRodLabel: '5',
        frontRodLabel: '6',
      );
      expect(sheets.length, 2);

      final xlsx = XlsxWriter.buildWorkbook(sheets);
      final parts = _unzipUtf8(xlsx);

      expect(
        parts.keys,
        containsAll(<String>[
          'xl/workbook.xml',
          'xl/worksheets/sheet1.xml',
          'xl/worksheets/sheet2.xml',
        ]),
      );

      final wb = parts['xl/workbook.xml']!;
      expect(wb, contains('观测手簿'));
      expect(wb, contains('成果计算表'));

      final s1 = parts['xl/worksheets/sheet1.xml']!;
      expect(s1, contains('orientation="landscape"'));
      expect(s1, contains('fitToWidth="1"'));
      expect(s1, contains('注意事项'));
      expect(s1, contains('三、四等水准测量主要技术限差'));

      final s2 = parts['xl/worksheets/sheet2.xml']!;
      expect(s2, contains('orientation="portrait"'));
      expect(s2, contains('<pageMargins'));
      expect(s2, contains('四等水准测量成果计算表'));
      expect(s2, contains('Σ='));
      expect(s2, contains('绘制水准路线'));
      for (final mergeRef in <String>[
        'A5:A6',
        'B6:B7',
        'C6:C7',
        'D6:D7',
        'E6:E7',
        'F6:F7',
        'G5:G6',
      ]) {
        expect(s2, contains('<mergeCell ref="$mergeRef"/>'));
      }
    });

    test('导线 14 列错行表、交会表、曲线主点表与通用简表均可生成标准打印 Excel', () {
      final trav = traverseAdjust(
        start: const Point2(1000, 2000),
        startAzimuthDeg: 45,
        anglesDeg: const <double>[90, 90, 90, 90],
        distances: const <double>[100, 100, 100, 100],
        closed: true,
        leftAngles: true,
      )!;
      final travPts = traverseAdjustedPoints(
        start: const Point2(1000, 2000),
        result: trav,
      );
      final travSheet = SurveyForms.buildTraverseFormSheet(
        result: trav,
        points: travPts,
        observedAnglesDeg: const <double>[90, 90, 90, 90],
        pointNames: const <String>['BM1', 'J1', 'J2', 'J3', 'BM1'],
        closed: true,
        leftAngles: true,
        distribution: MisclosureDistribution.byLength,
      );
      final travParts = _unzipUtf8(XlsxWriter.buildWorkbook([travSheet]));
      final tsXml = travParts['xl/worksheets/sheet1.xml']!;
      expect(tsXml, contains('orientation="landscape"'));
      expect(tsXml, contains('闭合导线坐标计算表'));
      expect(tsXml, contains('(14)'));
      expect(tsXml, contains('辅助计算与精度检核'));

      final inter = forwardIntersectionTable(
        a: const Point2(1000, 1000),
        b: const Point2(1000, 1200),
        alphaDeg: 48,
        betaDeg: 52,
      )!;
      final interSheet = SurveyForms.buildIntersectionFormSheet(
        table: inter,
        a: const Point2(1000, 1000),
        b: const Point2(1000, 1200),
        coordDigits: 3,
        secDigits: 1,
      );
      final interXml = _unzipUtf8(
        XlsxWriter.buildWorkbook([interSheet]),
      )['xl/worksheets/sheet1.xml']!;
      expect(interXml, contains('前方交会坐标计算表'));
      expect(interXml, contains('交会角'));
      expect(interXml, contains('<pageSetup'));

      final vc = verticalCurve(
        gradeIn: 0.03,
        gradeOut: -0.02,
        radius: 5000,
        vpiStation: 1200,
        vpiElevation: 100,
      );
      final curveSheet = SurveyForms.buildCurveFormSheet(
        title: '竖曲线要素及设计高程计算表',
        paramSummary: 'i₁=+3%  i₂=-2%  R=5000m',
        elements: <(String, String, String)>[
          ('切线长 T', fmt(vc.tangent, 3), 'm'),
          ('曲线长 L', fmt(vc.curveLength, 3), 'm'),
        ],
        chainages: <(String, String, double, String)>[
          ('BVC', 'VPI − T', vc.bvcStation, '起点'),
          ('VPI', '变坡点', vc.vpiStation, '变坡点'),
          ('EVC', 'VPI + T', vc.evcStation, '终点'),
        ],
        checkNotes: const <String>['L = R·|ω|'],
        sketch: GeometryPlotSketch(
          points: <({double x, double y, String label, bool emphasis})>[
            (x: vc.bvcStation, y: vc.bvcElevation, label: 'BVC', emphasis: true),
            (x: vc.vpiStation, y: vc.vpiElevation, label: 'VPI', emphasis: false),
            (x: vc.evcStation, y: vc.evcElevation, label: 'EVC', emphasis: true),
          ],
          lines: const <({int from, int to, bool dashed, String? label})>[
            (from: 0, to: 1, dashed: true, label: 'i1'),
            (from: 1, to: 2, dashed: true, label: 'i2'),
          ],
          curvePath: <({double x, double y})>[
            for (var i = 0; i <= 12; i++)
              () {
                final s = vc.bvcStation + (vc.evcStation - vc.bvcStation) * (i / 12);
                return (x: s, y: verticalElevationAt(curve: vc, station: s));
              }(),
          ],
          showNorthArrow: false,
          uniformScale: false,
        ),
      );
      final curveXml = _unzipUtf8(
        XlsxWriter.buildWorkbook([curveSheet]),
      )['xl/worksheets/sheet1.xml']!;
      expect(curveXml, contains('一、曲线几何要素'));
      expect(curveXml, contains('二、主点桩号明细表'));
      expect(curveXml, contains('K1+'));

      final genericSheet = SurveyForms.fromSheetTable(
        const SheetTable(
          title: '坐标反算',
          rows: <List<String>>[
            <String>['量', '值', '单位'],
            <String>['距离 D', '100.000', 'm'],
          ],
          notes: <String>['ΔX = XB − XA'],
        ),
        sketch: const GeometryPlotSketch(
          points: <({double x, double y, String label, bool emphasis})>[
            (x: 1000, y: 2000, label: 'A', emphasis: false),
            (x: 1080, y: 2060, label: 'B', emphasis: true),
          ],
          lines: <({int from, int to, bool dashed, String? label})>[
            (from: 0, to: 1, dashed: false, label: 'D=100.000m'),
          ],
        ),
      );
      final genericXml = _unzipUtf8(
        XlsxWriter.buildWorkbook([genericSheet]),
      )['xl/worksheets/sheet1.xml']!;
      expect(genericXml, contains('(1)'));
      expect(genericXml, contains('制表日期'));
      expect(genericXml, contains('制表：'));
      expect(genericXml, contains('<pageMargins'));
    });
  });

  group('工程测量表格高清 PNG 图片导出渲染', () {
    test('双页水准、导线、交会、竖曲线及通用表均可离屏生成有效 PNG 字节流', () async {
      final stations = _sampleStations();
      final route = levelingRoute(
        grade: LevelingGrade.fourth,
        startHeightM: 10.0,
        startName: 'BM0',
        stations: <LevelingRouteStation>[
          LevelingRouteStation(
            pointName: 'A',
            meanDiffMm: stations[0].result.meanDiffMm,
            distanceM: stations[0].result.backDistanceM +
                stations[0].result.frontDistanceM,
          ),
          LevelingRouteStation(
            pointName: 'BM0',
            meanDiffMm: stations[1].result.meanDiffMm,
            distanceM: stations[1].result.backDistanceM +
                stations[1].result.frontDistanceM,
          ),
        ],
      );
      final levelingSheets = LevelingHandbookXlsx.buildSheets(
        stations: stations,
        kBack: 4787,
        kFront: 4687,
        route: route,
        gradeLabel: '四等',
        closed: true,
        byDistance: true,
        backRodLabel: '5',
        frontRodLabel: '6',
      );
      _expectValidPng(
        await SurveyFormImageRenderer.renderWorkbook(levelingSheets),
      );

      final trav = traverseAdjust(
        start: const Point2(1000, 2000),
        startAzimuthDeg: 45,
        anglesDeg: const <double>[90, 90, 90, 90],
        distances: const <double>[100, 100, 100, 100],
        closed: true,
        leftAngles: true,
      )!;
      final travPts = traverseAdjustedPoints(
        start: const Point2(1000, 2000),
        result: trav,
      );
      _expectValidPng(
        await SurveyFormImageRenderer.renderWorkbook([
          SurveyForms.buildTraverseFormSheet(
            result: trav,
            points: travPts,
            observedAnglesDeg: const <double>[90, 90, 90, 90],
            pointNames: const <String>['BM1', 'J1', 'J2', 'J3', 'BM1'],
            closed: true,
            leftAngles: true,
            distribution: MisclosureDistribution.byLength,
          ),
        ]),
      );

      final inter = forwardIntersectionTable(
        a: const Point2(1000, 1000),
        b: const Point2(1000, 1200),
        alphaDeg: 48,
        betaDeg: 52,
      )!;
      _expectValidPng(
        await SurveyFormImageRenderer.renderWorkbook([
          SurveyForms.buildIntersectionFormSheet(
            table: inter,
            a: const Point2(1000, 1000),
            b: const Point2(1000, 1200),
            coordDigits: 3,
            secDigits: 1,
          ),
        ]),
      );

      final vc = verticalCurve(
        gradeIn: 0.03,
        gradeOut: -0.02,
        radius: 5000,
        vpiStation: 1200,
        vpiElevation: 100,
      );
      _expectValidPng(
        await SurveyFormImageRenderer.renderWorkbook([
          SurveyForms.buildCurveFormSheet(
            title: '竖曲线要素及设计高程计算表',
            paramSummary: 'i₁=+3%  i₂=-2%  R=5000m',
            elements: <(String, String, String)>[
              ('切线长 T', fmt(vc.tangent, 3), 'm'),
              ('曲线长 L', fmt(vc.curveLength, 3), 'm'),
            ],
            chainages: <(String, String, double, String)>[
              ('BVC', 'VPI − T', vc.bvcStation, '起点'),
              ('VPI', '变坡点', vc.vpiStation, '变坡点'),
              ('EVC', 'VPI + T', vc.evcStation, '终点'),
            ],
            checkNotes: const <String>['L = R·|ω|'],
            sketch: GeometryPlotSketch(
              points: <({double x, double y, String label, bool emphasis})>[
                (x: vc.bvcStation, y: vc.bvcElevation, label: 'BVC', emphasis: true),
                (x: vc.vpiStation, y: vc.vpiElevation, label: 'VPI', emphasis: false),
                (x: vc.evcStation, y: vc.evcElevation, label: 'EVC', emphasis: true),
              ],
              curvePath: <({double x, double y})>[
                for (var i = 0; i <= 12; i++)
                  () {
                    final s = vc.bvcStation + (vc.evcStation - vc.bvcStation) * (i / 12);
                    return (x: s, y: verticalElevationAt(curve: vc, station: s));
                  }(),
              ],
              showNorthArrow: false,
              uniformScale: false,
            ),
          ),
        ]),
      );

      _expectValidPng(
        await SurveyFormImageRenderer.renderWorkbook([
          SurveyForms.fromSheetTable(
            const SheetTable(
              title: '面积计算',
              rows: <List<String>>[
                <String>['点名', 'X', 'Y'],
                <String>['A', '1000.000', '2000.000'],
                <String>['B', '1080.000', '2000.000'],
                <String>['C', '1080.000', '2060.000'],
              ],
              notes: <String>['面积 S = 2400.000 m²'],
            ),
            sketch: const GeometryPlotSketch(
              points: <({double x, double y, String label, bool emphasis})>[
                (x: 1000, y: 2000, label: 'A', emphasis: false),
                (x: 1080, y: 2000, label: 'B', emphasis: false),
                (x: 1080, y: 2060, label: 'C', emphasis: false),
              ],
              closedPolygon: true,
              showNorthArrow: true,
            ),
          ),
        ]),
      );
    });
  });

  group('导出菜单与小屏高字号布局检查', () {
    testWidgets('PageActions 导出菜单包含 Excel / 工程表图片 / CSV / TXT 四项', (tester) async {
      await tester.pumpWidget(
        AppScope(
          settings: AppSettings(),
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: PageActions(
                pageId: 'test_export_menu',
                buildTable: () => const SheetTable(
                  title: '测试表',
                  rows: <List<String>>[
                    <String>['列1', '列2'],
                    <String>['a', '1'],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('导出表格'));
      await tester.pumpAndSettle();

      for (final f in ExportFormat.values) {
        expect(find.text(f.label), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('FourOrderLevelingPage 在 320x640 与 1.3x 字号下无溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        AppScope(
          settings: AppSettings(),
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: const FourOrderLevelingPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('导出表格'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('导出修复与多表/单位一致性回归检查', () {
    test('XlsxWriter 过滤 XML 控制字符、输出 cellStyles 并去重合并单元格', () {
      final bytes = XlsxWriter.buildWorkbook(<XlsxSheetData>[
        const XlsxSheetData(
          sheetName: '控制字符',
          colWidths: <int, double>{0: 18, 1: 18},
          cells: <XlsxCell>[
            XlsxCell(row: 1, col: 0, value: '含\x00非法\x0B字符'),
            XlsxCell(row: 1, col: 1, value: '正常'),
          ],
          merges: <XlsxMerge>[
            XlsxMerge(1, 0, 1, 1),
            XlsxMerge(1, 0, 1, 1),
          ],
        ),
      ]);
      final entries = _unzipUtf8(bytes);
      final sheetXml = entries['xl/worksheets/sheet1.xml']!;
      final stylesXml = entries['xl/styles.xml']!;

      expect(sheetXml.contains('\x00'), isFalse);
      expect(sheetXml.contains('\x0B'), isFalse);
      expect(sheetXml.contains('含非法字符'), isTrue);
      expect(RegExp(r'<mergeCell\s+ref="A1:B1"').allMatches(sheetXml).length, 1);
      expect(stylesXml.contains('<cellStyles count="1">'), isTrue);
    });

    test('SurveyForms.fromSheetTable 不会误把普通含空列数据行整行合并', () {
      final sheet = SurveyForms.fromSheetTable(
        const SheetTable(
          title: '坐标反算',
          rows: <List<String>>[
            <String>['量', '值', '单位'],
            <String>['距离 D', '100.000', 'm'],
            <String>['方位角 α', '90°00′00″', ''],
          ],
        ),
      );
      final bytes = XlsxWriter.buildWorkbook(<XlsxSheetData>[sheet]);
      final sheetXml = _unzipUtf8(bytes)['xl/worksheets/sheet1.xml']!;
      // 数据行位于第 6 行（0-based row=5），仅允许标题/备注跨列合并，不能把数据行 A6:C6 合并。
      expect(sheetXml.contains('ref="A6:C6"'), isFalse);
    });

    testWidgets('StakeoutPage 在 cm 单位下导出值与单位同为 cm', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final settings = AppSettings();
      await settings.setLengthUnit(LengthUnit.centimeter);

      await tester.pumpWidget(
        AppScope(
          settings: settings,
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StakeoutPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await loadPageSample(tester);

      final detail = tester.widget<DetailScaffold>(find.byType(DetailScaffold));
      final actions = detail.toolbar! as PageActions;
      final table = actions.buildTable!();
      final distRow = table.rows.firstWhere((r) => r.first == '平距 D');
      expect(distRow[2], 'cm');
      expect(distRow[1], isNotEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ProjectionPage 四参数模式导出等宽 CSV 行与双工作表 Excel/PNG', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await tester.pumpWidget(
        AppScope(
          settings: AppSettings(),
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const ProjectionPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('四参数'));
      await tester.pumpAndSettle();
      await loadPageSample(tester);

      final detail = tester.widget<DetailScaffold>(find.byType(DetailScaffold));
      final actions = detail.toolbar! as PageActions;
      final table = actions.buildTable!();
      expect(table.rows.every((r) => r.length == table.rows.first.length), isTrue);
      final sheets = table.formSheetsBuilder!();
      expect(sheets.length, 2);
      expect(sheets[1].sheetName, '四参数逐点残差');

      final xlsx = XlsxWriter.buildWorkbook(sheets);
      final entries = _unzipUtf8(xlsx);
      expect(entries.containsKey('xl/worksheets/sheet2.xml'), isTrue);

      final png = await tester.runAsync(
        () => SurveyFormImageRenderer.renderWorkbook(sheets),
      );
      _expectValidPng(png!);
      expect(tester.takeException(), isNull);
    });
  });

  group('XLSX 行高自适应、最大余数法闭合与英文 Zero-CJK', () {
    Map<int, double> parseRowHeights(String xml) {
      final out = <int, double>{};
      for (final m in RegExp(r'<row r="(\d+)"[^>]*\bht="([0-9.]+)"')
          .allMatches(xml)) {
        out[int.parse(m.group(1)!)] = double.parse(m.group(2)!);
      }
      return out;
    }

    Map<String, String> parseCells(String xml) {
      final out = <String, String>{};
      for (final m in RegExp(
        r'<c r="([A-Z]+\d+)"[^>]*>(?:<v>([^<]*)</v>|<is><t[^>]*>([^<]*)</t></is>)</c>',
      ).allMatches(xml)) {
        final ref = m.group(1)!;
        final val = (m.group(2) ?? m.group(3) ?? '')
            .replaceAll('&amp;', '&')
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>')
            .replaceAll('&quot;', '"')
            .replaceAll('&apos;', "'");
        out[ref] = val;
      }
      return out;
    }

    int parseAngleTicks(String s, {int secDigits = 1}) {
      final m = RegExp(r'^(-?)(\d+)°(\d{2})′(\d{2})(?:\.(\d+))?″$').firstMatch(s.trim());
      expect(m, isNotNull, reason: 'Invalid angle format: $s');
      final neg = m!.group(1) == '-';
      final d = int.parse(m.group(2)!);
      final min = int.parse(m.group(3)!);
      final secW = int.parse(m.group(4)!);
      final secF = m.group(5) ?? '0';
      final scale = secDigits == 0 ? 1 : int.parse('1'.padRight(secDigits + 1, '0'));
      final frac = int.parse(secF.padRight(secDigits, '0').substring(0, secDigits));
      final ticks = (d * 3600 + min * 60 + secW) * scale + frac;
      return neg ? -ticks : ticks;
    }

    int parseMm(String s) {
      final cleaned = s.trim().replaceAll('Σ=', '');
      final m = RegExp(r'^([+\-]?)(\d+)\.(\d{3})$').firstMatch(cleaned);
      expect(m, isNotNull, reason: 'Invalid 3-decimal meter format: $s');
      final sign = m!.group(1) == '-' ? -1 : 1;
      final whole = int.parse(m.group(2)!);
      final frac = int.parse(m.group(3)!);
      return sign * (whole * 1000 + frac);
    }

    test('水准成果表行高防截断 + 闭合/附合水准最大余数法整数毫米严格闭合 + Zero-CJK', () {
      // 4 测段闭合水准（非零闭合差）
      final closedSheet = SurveyForms.buildLevelingResultSheet(
        title: '闭合水准测量成果计算表',
        pointNames: const <String>['BM1', 'TP1', 'TP2', 'TP3', 'BM1'],
        segmentLengthsM: const <double>[420, 380, 510, 490],
        observedDiffsM: const <double>[1.234, -0.567, 0.891, -1.551],
        correctionsMm: const <double>[0, 0, 0, 0],
        adjustedDiffsM: const <double>[0, 0, 0, 0],
        elevationsM: const <double>[100.000, 0, 0, 0, 100.000],
        sumObservedM: 0.007,
        theoreticalDiffM: 0.0,
        misclosureMm: 7.0,
        limitMm: 26.8,
        ok: true,
        closed: true,
      );
      final xml = _unzipUtf8(XlsxWriter.buildWorkbook([closedSheet]))[
          'xl/worksheets/sheet1.xml']!;
      final heights = parseRowHeights(xml);
      final cells = parseCells(xml);

      // 已知三处截断修复验证：Row 4 >= 32pt，计算区(16..22) >= 165pt，注意事项(23..24) >= 60pt
      expect(heights[4], greaterThanOrEqualTo(32.0));
      var calcSumH = 0.0;
      for (var r = 16; r <= 22; r++) {
        calcSumH += heights[r]!;
      }
      expect(calcSumH, greaterThanOrEqualTo(165.0));
      final noteSumH = heights[23]! + heights[24]!;
      expect(noteSumH, greaterThanOrEqualTo(60.0));

      // 逐段 obs + v/1000 == adj, H[k+1] == H[k] + adj[k], 闭合终点 == 起点
      var sumObs = 0;
      var sumCorr = 0;
      var sumAdj = 0;
      for (var k = 0; k < 4; k++) {
        final sr = 6 + k * 2;
        final obs = parseMm(cells['D$sr']!);
        final corr = int.parse(cells['E$sr']!);
        final adj = parseMm(cells['F$sr']!);
        expect(obs + corr, equals(adj));
        sumObs += obs;
        sumCorr += corr;
        sumAdj += adj;
      }
      expect(sumObs, equals(7));
      expect(sumCorr, equals(-7));
      expect(sumAdj, equals(0));
      expect(cells['D15'], equals('Σ=+0.007'));
      expect(cells['E15'], equals('Σ=-7'));
      expect(cells['F15'], equals('Σ=+0.000'));
      expect(cells['G5'], equals('100.000'));
      expect(cells['G13'], equals('100.000'));

      // 英文 Zero-CJK 巡检
      final enSheet = closedSheet
          .localizeLabels(const SurveyStrings('en').translate);
      final enXml = _unzipUtf8(XlsxWriter.buildWorkbook([enSheet]))[
          'xl/worksheets/sheet1.xml']!;
      final leaked = RegExp(r'[^\x00-\x7F]*[\u4e00-\u9fff][^\n<]*')
          .allMatches(enXml)
          .map((m) => m.group(0))
          .toSet();
      expect(RegExp(r'[\u4e00-\u9fff]').hasMatch(enXml), isFalse,
          reason: 'English leveling sheet leaked CJK: $leaked');

      // 附合水准（非零闭合差）
      final connSheet = SurveyForms.buildLevelingResultSheet(
        title: '附合水准测量成果计算表',
        pointNames: const <String>['BM1', 'TP1', 'TP2', 'BM2'],
        segmentLengthsM: const <double>[300, 400, 500],
        observedDiffsM: const <double>[1.102, -0.405, 0.808],
        correctionsMm: const <double>[0, 0, 0],
        adjustedDiffsM: const <double>[0, 0, 0],
        elevationsM: const <double>[50.000, 0, 0, 51.500],
        sumObservedM: 1.505,
        theoreticalDiffM: 1.500,
        misclosureMm: 5.0,
        limitMm: 21.9,
        ok: true,
        closed: false,
      );
      final connCells = parseCells(
        _unzipUtf8(XlsxWriter.buildWorkbook([connSheet]))[
            'xl/worksheets/sheet1.xml']!,
      );
      expect(connCells['D13'], equals('Σ=+1.505'));
      expect(connCells['E13'], equals('Σ=-5'));
      expect(connCells['F13'], equals('Σ=+1.500'));
      expect(connCells['G5'], equals('50.000'));
      expect(connCells['G11'], equals('51.500'));
    });

    test('闭合导线（含非零闭合差、自定义起点 K1 与默认起点）及附合导线表内严格闭合', () {
      const obsAngles = <double>[
        90.0005, // 90°00′01.8″
        90.0006, // 90°00′02.2″
        90.0004, // 90°00′01.4″
        90.0005, // 90°00′01.8″
      ];
      const dists = <double>[100.012, 120.015, 100.008, 120.011];
      final trav = traverseAdjust(
        start: const Point2(1000.123, 2000.456),
        startAzimuthDeg: 45.0,
        anglesDeg: obsAngles,
        distances: dists,
        closed: true,
        leftAngles: true,
      )!;
      final pts = traverseAdjustedPoints(
        start: const Point2(1000.123, 2000.456),
        result: trav,
      );

      // 故意传入错误末点名 J4，验证 SurveyForms.buildTraverseFormSheet 防呆覆盖为 K1
      final sheetK1 = SurveyForms.buildTraverseFormSheet(
        result: trav,
        points: pts,
        observedAnglesDeg: obsAngles,
        pointNames: const <String>['K1', 'J1', 'J2', 'J3', 'J4'],
        closed: true,
        leftAngles: true,
        distribution: MisclosureDistribution.byLength,
      );
      final xmlK1 = _unzipUtf8(XlsxWriter.buildWorkbook([sheetK1]))[
          'xl/worksheets/sheet1.xml']!;
      final cellsK1 = parseCells(xmlK1);

      expect(cellsK1['A6'], equals('K1'));
      expect(cellsK1['A14'], equals('K1'));
      expect(cellsK1['M6'], equals(cellsK1['M14']));
      expect(cellsK1['N6'], equals(cellsK1['N14']));

      // 逐行角度 obs + vβ == β_改
      var sumObsT = 0;
      var sumVbT = 0;
      var sumCorT = 0;
      for (var i = 0; i < 4; i++) {
        final r = 6 + i * 2;
        final obsT = parseAngleTicks(cellsK1['B$r']!);
        final vbT = (double.parse(cellsK1['C$r']!) * 10).round();
        final corT = parseAngleTicks(cellsK1['D$r']!);
        expect(obsT + vbT, equals(corT));
        sumObsT += obsT;
        sumVbT += vbT;
        sumCorT += corT;
      }
      expect(parseAngleTicks(cellsK1['B16']!), equals(sumObsT));
      expect((double.parse(cellsK1['C16']!) * 10).round(), equals(sumVbT));
      expect(parseAngleTicks(cellsK1['D16']!), equals(sumCorT));
      expect(sumObsT + sumVbT, equals(sumCorT));

      // 逐行坐标增量 ΔX + vΔX == ΔX', ΔY + vΔY == ΔY', 且闭合总和 == 0.000
      var sumVx = 0;
      var sumVy = 0;
      var sumAdx = 0;
      var sumAdy = 0;
      for (var k = 0; k < 4; k++) {
        final r = 7 + k * 2;
        final dx = parseMm(cellsK1['G$r']!);
        final dy = parseMm(cellsK1['H$r']!);
        final vx = parseMm(cellsK1['I$r']!);
        final vy = parseMm(cellsK1['J$r']!);
        final adx = parseMm(cellsK1['K$r']!);
        final ady = parseMm(cellsK1['L$r']!);
        expect(dx + vx, equals(adx));
        expect(dy + vy, equals(ady));
        sumVx += vx;
        sumVy += vy;
        sumAdx += adx;
        sumAdy += ady;
      }
      expect(sumAdx, equals(0));
      expect(sumAdy, equals(0));
      expect(parseMm(cellsK1['I16']!), equals(sumVx));
      expect(parseMm(cellsK1['J16']!), equals(sumVy));
      expect(cellsK1['K16'], equals('+0.000'));
      expect(cellsK1['L16'], equals('+0.000'));

      // 默认起点名测试
      final sheetDefault = SurveyForms.buildTraverseFormSheet(
        result: trav,
        points: pts,
        observedAnglesDeg: obsAngles,
        pointNames: const <String>['起点', 'J1', 'J2', 'J3', 'J4'],
        closed: true,
        leftAngles: true,
        distribution: MisclosureDistribution.byLength,
      );
      final cellsDef = parseCells(
        _unzipUtf8(XlsxWriter.buildWorkbook([sheetDefault]))[
            'xl/worksheets/sheet1.xml']!,
      );
      expect(cellsDef['A6'], equals('起点'));
      expect(cellsDef['A14'], equals('起点'));

      // 附合导线（非零闭合差，附合导线边数比角数多 1）
      final connTrav = traverseAdjust(
        start: const Point2(100.000, 200.000),
        end: const Point2(400.000, 200.000),
        startAzimuthDeg: 0.0,
        endAzimuthDeg: 0.0,
        anglesDeg: const <double>[180.001, 180.001],
        distances: const <double>[100.010, 100.015, 100.008],
        closed: false,
        leftAngles: true,
      )!;
      final connPts = traverseAdjustedPoints(
        start: const Point2(100.000, 200.000),
        result: connTrav,
      );
      final connSheet = SurveyForms.buildTraverseFormSheet(
        result: connTrav,
        points: connPts,
        observedAnglesDeg: const <double>[180.001, 180.001],
        pointNames: const <String>['BM1', 'J1', 'J2', 'BM2'],
        closed: false,
        leftAngles: true,
        distribution: MisclosureDistribution.byCoordinateComponent,
      );
      final connCells = parseCells(
        _unzipUtf8(XlsxWriter.buildWorkbook([connSheet]))[
            'xl/worksheets/sheet1.xml']!,
      );
      expect(connCells['A6'], equals('BM1'));
      expect(connCells['A12'], equals('BM2'));
      expect(connCells['K14'], equals('+300.000'));
      expect(connCells['L14'], equals('+0.000'));
    });
  });
}
