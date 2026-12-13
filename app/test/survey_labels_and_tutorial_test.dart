import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:survey_pro/content/tutorials.dart';
import 'package:survey_pro/export/export_service.dart';
import 'package:survey_pro/export/leveling_handbook_xlsx.dart';
import 'package:survey_pro/export/survey_forms.dart';
import 'package:survey_pro/export/xlsx_writer.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/ui/pages/tools/tin_workspace.dart';
import 'package:survey_pro/ui/widgets/tutorial_panel.dart';
import 'support/app_scope.dart';

void main() {
  testWidgets('switching locale updates an open guide and its drawer together',
      (tester) async {
    final settings = AppSettings();
    Future<void> render(Locale locale) async {
      await tester.pumpWidget(SettingsScope(
        settings: settings,
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: SurveyStrings.delegates,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: PageTutorial(id: 'inverse', workedSteps: ['ΔN = 80 m']),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    await render(const Locale('en'));
    await tester.tap(find.text('Guide · Coordinate inverse'));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Find the horizontal distance and azimuth between two known points.'),
        findsOneWidget);

    await render(const Locale('zh', 'CN'));
    expect(find.text('教程 · 坐标反算'), findsOneWidget);
    expect(find.text('算例'), findsOneWidget);
    expect(find.text('ΔN = 80 m'), findsOneWidget);

    await tester.tap(find.byTooltip('打开离线教程'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('教程 · 坐标反算'),
        ),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });

  testWidgets('TIN tutorial clears the result when an input changes',
      (tester) async {
    final settings = AppSettings();
    await tester.pumpWidget(SettingsScope(
      settings: settings,
      child: const MaterialApp(home: TinWorkspacePage()),
    ));
    await tester.pumpAndSettle();
    await loadPageSample(tester);
    final calculate = find.text('计算土方');
    await tester.ensureVisible(calculate);
    await tester.tap(calculate);
    await tester.pumpAndSettle();
    await waitForSurveyResults(tester);
    expect(find.text('净方量'), findsOneWidget);
    final height = find.widgetWithText(TextField, '设计高程（m）');
    await tester.ensureVisible(height);
    await tester.enterText(height, '11');
    await tester.pumpAndSettle();
    expect(find.text('净方量'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });

  test(
      'all offline guides have complete English content with English fallback',
      () {
    final chinese = RegExp(r'[\u3400-\u9fff]');
    for (final id in kTutorials.keys) {
      final english = tutorialFor(id, languageCode: 'en')!;
      expect(english.steps, isNotEmpty, reason: id);
      expect(english.example, isNotEmpty, reason: id);
      expect(english.formulas, isNotEmpty, reason: id);
      expect(english.notes, isNotEmpty, reason: id);
      final text = [
        english.title,
        english.summary,
        ...english.steps,
        ...english.formulas,
        ...english.notes,
        for (final (label, value) in english.example) ...[label, value],
      ].join('\n');
      expect(chinese.hasMatch(text), isFalse, reason: id);
      expect(tutorialFor(id, languageCode: 'de'), same(english));
    }
  });

  test('field book exports selected sight and face tolerances in English', () {
    final sheets = LevelingHandbookXlsx.buildSheets(
      stations: [],
      kBack: 4687,
      kFront: 4787,
      distanceToleranceM: 3,
      sightToleranceM: 80,
      faceToleranceMm: 5,
      translateNote: const SurveyStrings('en').translate,
      date: DateTime(2026, 2, 3),
    );
    final labels = sheets.first.cells.map((cell) => cell.value).join('\n');
    expect(
        labels, contains('Station tolerances: |d| ≤ 3 m, |Σd| ≤ 10 m'));
    expect(labels, contains('Sight distance ≤ 80 m.'));
    expect(labels, contains('Date: 2026-02-03'));
    expect(labels, isNot(contains('|d| ≤ 5 m')));
  });

  test(
      'generic forms localize note and signature labels without modifying notes',
      () {
    const english = SurveyStrings('en');
    final table = const SheetTable(
      title: '观测手簿',
      rows: [
        ['点号', '高程'],
        ['BM01', '012.500']
      ],
      notes: ['BM01 见原始记录'],
    ).localizeLabels(english.translate);
    final content =
        SurveyForms.fromSheetTable(table, date: DateTime(2026, 2, 3))
            .cells
            .map((cell) => cell.value)
            .join('\n');
    expect(content, contains('Field book results'));
    expect(content, contains('Calculation and check notes:\nBM01 见原始记录'));
    expect(content, contains('Prepared by: ________'));
    expect(content, contains('012.500'));
  });
  test('localizes export labels while keeping point IDs and cell layout', () {
    const table = SheetTable(
      title: '观测手簿',
      rows: [
        ['点号', '高程'],
        ['点号', '001.020']
      ],
      notes: ['点号'],
      formSheetsBuilder: _fieldBook,
    );
    final english = table.localizeLabels(const SurveyStrings('en').translate);
    expect(english.title, 'Field book');
    expect(english.rows.first, ['Point ID', 'Elevation']);
    expect(english.rows.last, ['Point ID', '001.020']);
    expect(english.notes, ['Point ID']);
    final sheet = english.formSheetsBuilder!().single;
    expect(sheet.sheetName, 'Field book');
    expect(sheet.cells.map((c) => c.value), ['Point ID', 'Point ID', '001.020']);
    expect(sheet.cells.last.forceString, isTrue);
    expect(sheet.colWidths[0], 15.0);
    expect(sheet.colWidths[1], 10.0);
    expect(sheet.landscape, isTrue);
    expect(ExportService.toCsv(english), contains('Point ID,Elevation'));
    expect(const SurveyStrings('en').translate('闭合差'), 'Misclosure');
  });

  testWidgets('tutorial keeps its expanded state and updates the worked values',
      (tester) async {
    final settings = AppSettings();
    Future<void> render(String equation) async {
      await tester.pumpWidget(
        SettingsScope(
          settings: settings,
          child: MaterialApp(
            home: Scaffold(
                body: SingleChildScrollView(
              child: PageTutorial(id: 'inverse', workedSteps: [equation]),
            )),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await render('ΔX = 12 m');
    await tester.tap(find.textContaining('教程 ·'));
    await tester.pumpAndSettle();
    expect(find.text('ΔX = 12 m'), findsOneWidget);
    await render('ΔX = 19 m');
    expect(find.text('ΔX = 12 m'), findsNothing);
    expect(find.text('ΔX = 19 m'), findsOneWidget);
    await tester.tap(find.byTooltip('打开离线教程'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('ΔX = 19 m'),
        ),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });
}

List<XlsxSheetData> _fieldBook() => const [
      XlsxSheetData(
        sheetName: '观测手簿',
        cells: [
          XlsxCell(
              row: 1, col: 0, value: '点号', style: XlsxCellStyle.headerCenter),
          XlsxCell(row: 2, col: 0, value: '点号'),
          XlsxCell(row: 2, col: 1, value: '001.020', forceString: true),
        ],
        colWidths: {0: 15, 1: 10},
        landscape: true,
      ),
    ];
