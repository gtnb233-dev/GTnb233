import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/export/export_service.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/ui/windows/windows_desktop_environment.dart';
import 'package:survey_pro/ui/windows/windows_settings_dialog.dart';

import 'support/app_scope.dart';

Future<
    ({
      AppSettings settings,
      WindowsDesktopPreferences prefs,
      BuildContext hostContext,
    })> _pumpHost(
  WidgetTester tester, {
  Locale? locale,
  AppSettings? settings,
  WindowsDesktopPreferences? prefs,
  VoidCallback? onCheckUpdates,
  String? activeDraftId,
  VoidCallback? onSaveSnapshot,
  VoidCallback? onDiffSnapshot,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final s = settings ?? AppSettings();
  final p = prefs ?? WindowsDesktopPreferences();
  late BuildContext capturedContext;

  await tester.pumpWidget(
    AppScope(
      settings: s,
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: SurveyStrings.delegates,
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              capturedContext = context;
              return Center(
                child: ElevatedButton(
                  key: const ValueKey('open-settings-btn'),
                  onPressed: () => showWindowsSettingsDialog(
                    context,
                    preferences: p,
                    onCheckUpdates: onCheckUpdates ?? () {},
                    activeDraftId: activeDraftId,
                    onSaveSnapshot: onSaveSnapshot,
                    onDiffSnapshot: onDiffSnapshot,
                  ),
                  child: const Text('Open'),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (settings: s, prefs: p, hostContext: capturedContext);
}

Future<void> _openDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('open-settings-btn')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('windows-settings-dialog')), findsOneWidget);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('new AppSettings fields have backwards-compatible defaults and persist',
      () async {
    final settings = AppSettings();
    await settings.load();
    expect(settings.defaultFourOrderDistanceLimitM, 5.0);
    expect(settings.defaultExportFormat, ExportFormat.xlsx);
    expect(settings.defaultImportOverwrite, isFalse);

    await settings.setDefaultFourOrderDistanceLimitM(3.0);
    await settings.setDefaultExportFormat(ExportFormat.dxf);
    await settings.setDefaultImportOverwrite(true);

    final reloaded = AppSettings();
    await reloaded.load();
    expect(reloaded.defaultFourOrderDistanceLimitM, 3.0);
    expect(reloaded.defaultExportFormat, ExportFormat.dxf);
    expect(reloaded.defaultImportOverwrite, isTrue);
  });

  testWidgets('switches all 6 categories and updates settings/preferences',
      (tester) async {
    final env = await _pumpHost(
      tester,
      locale: const Locale('zh', 'CN'),
      activeDraftId: 'leveling4/1',
    );
    env.prefs.resize(40); // 252 -> 292
    await _openDialog(tester);

    // 1. General: change language
    await tester.tap(find.byKey(const ValueKey('windows-settings-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    expect(env.settings.language, AppLanguage.english);

    // Switch back to Chinese for Chinese label assertions below.
    await tester.tap(find.byKey(const ValueKey('windows-settings-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('中文（简体）').last);
    await tester.pumpAndSettle();

    // 2. Appearance: theme, scale, sidebar width reset, Monet absent
    await tester.tap(find.byKey(const ValueKey('windows-settings-nav-appearance')));
    await tester.pumpAndSettle();
    expect(find.textContaining('莫奈'), findsNothing);

    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(env.settings.themeMode, ThemeMode.dark);

    final scaleUp = find.byKey(const ValueKey('windows-settings-scale-up'));
    await tester.ensureVisible(scaleUp);
    await tester.pumpAndSettle();
    await tester.tap(scaleUp);
    await tester.pumpAndSettle();
    expect(env.prefs.scale, closeTo(1.1, 0.001));

    final scaleReset =
        find.byKey(const ValueKey('windows-settings-scale-reset'));
    await tester.ensureVisible(scaleReset);
    await tester.pumpAndSettle();
    await tester.tap(scaleReset);
    await tester.pumpAndSettle();
    expect(env.prefs.scale, closeTo(1.0, 0.001));

    final sidebarReset =
        find.byKey(const ValueKey('windows-settings-sidebar-width-reset'));
    await tester.ensureVisible(sidebarReset);
    await tester.pumpAndSettle();
    expect(find.text('292 dp'), findsOneWidget);
    await tester.tap(sidebarReset);
    await tester.pumpAndSettle();
    expect(env.prefs.width, closeTo(252.0, 0.001));

    // 3. Standards: 4th-order 3 m limit
    await tester.tap(find.byKey(const ValueKey('windows-settings-nav-standards')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 m'));
    await tester.pumpAndSettle();
    expect(env.settings.defaultFourOrderDistanceLimitM, 3.0);

    // 4. Import & Export: default export format + import mode
    await tester.tap(find.byKey(const ValueKey('windows-settings-nav-io')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('windows-settings-export-format')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DXF').last);
    await tester.pumpAndSettle();
    expect(env.settings.defaultExportFormat, ExportFormat.dxf);

    await tester.tap(find.text('覆盖'));
    await tester.pumpAndSettle();
    expect(env.settings.defaultImportOverwrite, isTrue);

    // 5. Shortcuts
    await tester.tap(find.byKey(const ValueKey('windows-settings-nav-shortcuts')));
    await tester.pumpAndSettle();
    expect(find.text('Ctrl+,'), findsOneWidget);
    expect(find.text('Ctrl+K'), findsOneWidget);
    expect(find.text('Esc'), findsOneWidget);

    // 6. About
    await tester.tap(find.byKey(const ValueKey('windows-settings-nav-about')));
    await tester.pumpAndSettle();
    expect(find.text('SurveyCore · Rust FFI'), findsOneWidget);
    expect(find.byKey(const ValueKey('windows-settings-check-updates')),
        findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('closes cleanly via close button, Esc, and barrier tap',
      (tester) async {
    await _pumpHost(tester, locale: const Locale('zh', 'CN'));

    // Close via × button
    await _openDialog(tester);
    await tester.tap(find.byKey(const ValueKey('windows-settings-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('windows-settings-dialog')), findsNothing);

    // Close via Esc
    await _openDialog(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('windows-settings-dialog')), findsNothing);

    // Close via barrier tap
    await _openDialog(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('windows-settings-dialog')), findsNothing);
  });

  testWidgets('Locale(en) has zero CJK characters across all 6 tabs',
      (tester) async {
    final cjk = RegExp(r'[\u4e00-\u9fff]');
    await _pumpHost(
      tester,
      locale: const Locale('en'),
      activeDraftId: 'leveling4/1',
    );
    await _openDialog(tester);

    const navIds = [
      'general',
      'appearance',
      'standards',
      'io',
      'shortcuts',
      'about',
    ];

    for (final id in navIds) {
      await tester.tap(find.byKey(ValueKey('windows-settings-nav-$id')));
      await tester.pumpAndSettle();

      final dialogFinder = find.byKey(const ValueKey('windows-settings-dialog'));
      final texts = tester.widgetList<Text>(
        find.descendant(of: dialogFinder, matching: find.byType(Text)),
      );
      for (final textWidget in texts) {
        final content = textWidget.data ?? textWidget.textSpan?.toPlainText() ?? '';
        expect(
          cjk.hasMatch(content),
          isFalse,
          reason: 'Found CJK in tab "$id": $content',
        );
      }
    }
  });
}
