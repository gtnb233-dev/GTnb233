import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/nav/tools.dart';
import 'support/app_scope.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/live_plot_controller.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/ui/pages/tools/data_intelligence_page.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  for (final header in [true, false]) {
    testWidgets('Repair legacy ZIP draft using ${header ? "header" : "body"} SGT import', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final settings = AppSettings();
      await settings.load();
      final drafts = DraftStore();
      await drafts.load();
      final sample = SurveyDataAnalyzer.sampleDatasets['cass']!.data;
      final archive = StudioProject(sample, source: 'points.dat', options: const {'kind': 'cassDat', 'scope': 'issues', 'order': 'id'}).encode();
      drafts.put('data_hub', 'input', utf8.decode(archive, allowMalformed: true));
      const files = MethodChannel('survey/files');
      final mock = tester.binding.defaultBinaryMessenger;
      mock.setMockMethodCallHandler(files, (call) async {
        if (call.method != 'pickDocument') return null;
        expect((call.arguments as Map)['extensions'], contains('sgt'));
        return {'name': 'download.bin', 'bytes': archive};
      });
      addTearDown(() => mock.setMockMethodCallHandler(files, null));
      final cpStore = ControlPointStore();
      await cpStore.load();

      await tester.pumpWidget(
        ControlPointScope(
          store: cpStore,
          child: LivePlotScope(
            controller: LivePlotController(),
            child: AppScope(
              settings: settings,
              drafts: drafts,
              child: MaterialApp(
                locale: const Locale('zh'),
                supportedLocales: AppLanguage.supportedLocales,
                localizationsDelegates: SurveyStrings.delegates,
                theme: buildAppTheme(Brightness.light),
                home: const DataIntelligencePage(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('旧版把工程包'), findsOneWidget);
      await tester.tap(header ? find.byKey(const ValueKey('header-import-btn')) : find.text('导入').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('旧版把工程包'), findsNothing);
      expect(find.text('G2'), findsWidgets);
      expect(find.text('J3'), findsWidgets);
      expect(find.text('J1'), findsNothing);
      expect(drafts.read('data_hub')['input'], sample);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
  testWidgets('DataIntelligencePage supports sample load, auto-detect, filtering, and tab switch', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settings = AppSettings();
    await settings.load();
    final drafts = DraftStore();
    await drafts.load();
    final cpStore = ControlPointStore();
    await cpStore.load();

    await tester.pumpWidget(
      ControlPointScope(
        store: cpStore,
        child: LivePlotScope(
          controller: LivePlotController(),
          child: AppScope(
            settings: settings,
            drafts: drafts,
            child: MaterialApp(
              locale: const Locale('zh'),
              supportedLocales: AppLanguage.supportedLocales,
              localizationsDelegates: SurveyStrings.delegates,
              theme: buildAppTheme(Brightness.light),
              home: const DataIntelligencePage(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(toolById('data_hub'), isNotNull);
    expect(find.text('数据智能中心'), findsOneWidget);

    await tester.tap(find.text('四等水准'));
    await tester.pumpAndSettle();

    expect(find.textContaining('四等水准双面尺手簿'), findsOneWidget);
    expect(find.text('TP3'), findsOneWidget);

    await tester.tap(find.text('Gemini 智能算绘'));
    await tester.pumpAndSettle();
    expect(find.textContaining('核验当前数据'), findsOneWidget);

    await tester.tap(find.text('模型与 MCP 配置'));
    await tester.pumpAndSettle();
    expect(find.text('Google Gemini'), findsOneWidget);
    expect(find.textContaining('survey_gt_cli.exe'), findsAtLeastNWidgets(1));

    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(390, 844), const Size(915, 412), const Size(1280, 900)]) {
    testWidgets('Data studio English responsive ${size.width}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = AppSettings();
      await settings.load();
      final drafts = DraftStore();
      await drafts.load();
      final cpStore = ControlPointStore();
      await cpStore.load();

      await tester.pumpWidget(
        ControlPointScope(
          store: cpStore,
          child: LivePlotScope(
            controller: LivePlotController(),
            child: AppScope(
              settings: settings,
              drafts: drafts,
              child: MaterialApp(
                locale: const Locale('en'),
                supportedLocales: AppLanguage.supportedLocales,
                localizationsDelegates: SurveyStrings.delegates,
                theme: buildAppTheme(Brightness.light),
                home: const DataIntelligencePage(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('CASS .dat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CASS .dat'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final generated = tester.widgetList<Text>(find.byType(Text)).map((e) => e.data ?? '').join(' ');
      expect(RegExp(r'[\u3400-\u9fff]').firstMatch(generated)?.group(0), isNull, reason: generated);
      final edit = find.byType(TextField).first;
      await tester.enterText(edit, '001,100,200,30\nB,110,210,31');
      await tester.pumpAndSettle();
      expect(find.textContaining('001'), findsWidgets);
      final map = find.byTooltip('Map coordinate columns');
      await tester.ensureVisible(map);
      await tester.pumpAndSettle();
      await tester.tap(map);
      await tester.pumpAndSettle();
      expect(find.text('Northing X'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}
