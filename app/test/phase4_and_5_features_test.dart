import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_core/survey_core.dart';
import 'package:survey_pro/engine/rust_bridge.dart';
import 'package:survey_pro/export/export_service.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/state/activity_tracker.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/ui/pages/surveyor_profile_page.dart';
import 'package:survey_pro/ui/widgets/mini_survey_companion.dart';
import 'package:survey_pro/ui/widgets/storage_and_export_panel.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    await SurveyActivityTracker.instance.clearAll();
  });

  test('Phase 4: Advanced Appearance, Profile, Export History & Companion settings persist', () async {
    final s = AppSettings();
    await s.setUiFontSizePx(16);
    await s.setDataFontSizePx(15);
    await s.setReduceMotionMode(ReduceMotionMode.on);
    await s.setSeparateLightDarkThemes(true);
    await s.setContrastLevel(80);
    await s.setFullWidthCanvas(true);
    await s.setUsePointerCursor(false);
    await s.setAutoAdvanceInput(false);
    await s.setCompanionBadge(SurveyCompanionBadge.totalStation);
    await s.setDefaultExportDir(r'D:\SurveyExports');
    await s.setAskBeforeExport(true);
    await s.setSurveyorTeam('26测量3班');
    await s.updateSurveyHeader(projectName: '遵义高程网', observer: '朱恩毅', instrument: 'TS09');
    await s.recordExportHistory(ExportHistoryEntry(
      fileName: 'leveling_01.xlsx',
      path: r'D:\SurveyExports\leveling_01.xlsx',
      format: 'xlsx',
      toolTitle: '四等水准',
      bytes: 14200,
      exportedAt: DateTime(2026, 12, 13, 10, 0),
    ));

    final reloaded = AppSettings();
    await reloaded.load();
    expect(reloaded.uiFontSizePx, 16);
    expect(reloaded.dataFontSizePx, 15);
    expect(reloaded.reduceMotionMode, ReduceMotionMode.on);
    expect(reloaded.separateLightDarkThemes, isTrue);
    expect(reloaded.contrastLevel, 80);
    expect(reloaded.fullWidthCanvas, isTrue);
    expect(reloaded.usePointerCursor, isFalse);
    expect(reloaded.autoAdvanceInput, isFalse);
    expect(reloaded.companionBadge, SurveyCompanionBadge.totalStation);
    expect(reloaded.defaultExportDir, r'D:\SurveyExports');
    expect(reloaded.askBeforeExport, isTrue);
    expect(reloaded.surveyorTeam, '26测量3班');
    expect(reloaded.exportHistory.length, 1);
    expect(reloaded.exportHistory.first.fileName, 'leveling_01.xlsx');

    // Phase 5 #4: Surveyor profile auto-populates exported SheetTable header & notes
    final decorated = reloaded.decorateExportTable(
      const SheetTable(title: '四等水准', rows: [['点号', '高程'], ['BM1', '50.000']]),
      const SurveyStrings('zh').translate,
    );
    expect(decorated.rows.first.first, contains('遵义高程网'));
    expect(decorated.rows.first.first, contains('26测量3班'));
    expect(decorated.rows.first.first, contains('朱恩毅'));
  });

  test('Phase 4: DraftStore non-destructive archive, restore, storage metrics & backup roundtrip', () async {
    final drafts = DraftStore();
    drafts.put('leveling4', 'startHeight', '50.000');
    await drafts.flushAll();
    expect(drafts.savedCount, 1);
    expect(drafts.archivedCount, 0);

    await drafts.archiveDraft('leveling4');
    expect(drafts.savedCount, 0);
    expect(drafts.archivedCount, 1);
    expect(drafts.estimateStorageBytes().archivedBytes, greaterThan(0));

    final backup = drafts.exportBackupData();
    await drafts.deleteArchived('leveling4');
    expect(drafts.archivedCount, 0);

    final restoredCount = await drafts.importBackupData(backup);
    expect(restoredCount, 1);
    expect(drafts.archivedCount, 1);

    await drafts.restoreArchived('leveling4');
    expect(drafts.savedCount, 1);
    expect(drafts.value('leveling4', 'startHeight'), '50.000');
  });

  test('Phase 4: SurveyActivityTracker records streaks, top tools, and tolerance pass rate', () async {
    final tracker = SurveyActivityTracker.instance;
    final today = DateTime(2026, 12, 13);
    await tracker.recordCalculation(toolId: 'leveling4', stations: 4, toleranceOk: true, at: today.subtract(const Duration(days: 2)));
    await tracker.recordCalculation(toolId: 'traverse', stations: 5, toleranceOk: true, at: today.subtract(const Duration(days: 1)));
    await tracker.recordCalculation(toolId: 'leveling4', stations: 6, toleranceOk: false, at: today);

    expect(tracker.totalCalculations, 3);
    expect(tracker.totalStationsProcessed, 15);
    expect(tracker.exploredToolCount, 2);
    expect(tracker.currentStreakDays(today), 3);
    expect(tracker.longestStreakDays(), 3);
    expect(tracker.tolerancePassRate, closeTo(2 / 3, 1e-9));
    expect(tracker.topTools().first.key, 'leveling4');
    expect(tracker.liveToleranceOk.value, isFalse);
  });

  test('Phase 5: Blunder diagnosis locates leveling & traverse blunders accurately', () {
    final engine = SurveyHybridEngine.instance;
    final lb = engine.diagnoseLevelingBlunder(
      blackDiffsMm: const [300.0, 264.0, -150.0],
      redDiffsMm: const [400.0, 400.0, -50.0],
      kDiffsMm: const [100.0, 100.0, 100.0],
      misclosureMm: -18.0,
    );
    expect(lb.hasSuspect, isTrue);
    expect(lb.stationIndex, 1);
    expect(lb.estimatedBlunderMm, closeTo(-18.0, 1e-6));

    final tr = traverseAdjust(
      start: const Point2(0, 0),
      startAzimuthDeg: 0,
      anglesDeg: const [90, 90, 90, 90],
      distances: const [100.0, 100.42, 100.0, 100.0],
      leftAngles: true,
      closed: true,
    )!;
    final tb = engine.diagnoseTraverseBlunder(tr, leftAngles: true);
    expect(tb.hasSuspect, isTrue);
    expect(tb.kind, 1);
    expect(tb.index, 1);
    expect(tb.estimatedError.abs(), closeTo(0.42, 1e-4));
  });

  testWidgets('Phase 4 UI: SurveyorProfilePage, StorageAndExportPanel & MiniCompanion render cleanly', (tester) async {
    final settings = AppSettings();
    final drafts = DraftStore();
    final cp = ControlPointStore();
    await cp.add(name: 'BM1', x: 3068100, y: 512300, h: 850.25);

    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: DraftScope(
          store: drafts,
          child: ControlPointScope(
            store: cp,
            child: MaterialApp(
              localizationsDelegates: SurveyStrings.delegates,
              supportedLocales: AppLanguage.supportedLocales,
              locale: const Locale('zh', 'CN'),
              home: Scaffold(
                body: ListView(
                  children: const [
                    SurveyorProfilePage(embedded: true),
                    Padding(padding: EdgeInsets.all(16), child: StorageAndExportPanel(desktop: false)),
                    Center(child: PixelInstrumentBadge(badge: SurveyCompanionBadge.rtk, toleranceOk: true)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('测绘作业活动热力图'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('全量工程备份与恢复'), 300);
    expect(find.text('全量工程备份与恢复'), findsOneWidget);
    await tester.scrollUntilVisible(find.byType(PixelInstrumentBadge), 300);
    expect(find.byType(PixelInstrumentBadge), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
