import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/main.dart';
import 'package:survey_pro/platform/native_bridge_contract.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/theme/tokens.dart';
import 'package:survey_pro/ui/pages/settings_page.dart';
import 'package:survey_pro/ui/pages/tools/elevation_pad.dart';
import 'package:survey_pro/ui/windows/windows_desktop_environment.dart';
import 'package:survey_pro/ui/windows/windows_settings_dialog.dart';
import 'package:survey_pro/ui/widgets/compact_controls.dart';
import 'package:survey_pro/ui/widgets/foundation.dart';
import 'package:survey_pro/ui/widgets/liquid_glass.dart';
import 'package:survey_pro/ui/widgets/measurement_units_button.dart';
import 'package:survey_pro/ui/widgets/overlays.dart';
import 'package:survey_pro/ui/widgets/results.dart';
import 'package:survey_pro/ui/widgets/value_reveal.dart';

import 'support/app_scope.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Top SurveyToast slides down from top and honors reduce motion',
      (tester) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      AppScope(
        settings: AppSettings(),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => SurveyToast.info(ctx, '顶部轻提示测试'),
                  child: const Text('Show Toast'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Show Toast'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    final toastFinder = find.byKey(const ValueKey<String>('survey-toast'));
    final earlyTop = tester.getTopLeft(toastFinder).dy;

    await tester.pumpAndSettle();
    final settledTop = tester.getTopLeft(toastFinder).dy;
    expect(
      earlyTop,
      lessThanOrEqualTo(settledTop),
      reason: '顶部 Toast 应从上方轻落到位，而非从下方上推',
    );
    SurveyToast.dismiss();
    await tester.pumpAndSettle();

    // 减少动态效果下立即以不透明度 1.0 呈现。
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await tester.tap(find.text('Show Toast'));
    await tester.pump();
    final innerOpacity = tester.widget<Opacity>(
      find.descendant(of: toastFinder, matching: find.byType(Opacity)).first,
    );
    expect(innerOpacity.opacity, 1.0);
    // 液态玻璃开启时不得在 BackdropFilter 外层包裹 FadeTransition（避免 Skia saveLayer 隔断背景模糊）。
    expect(
      find.ancestor(of: toastFinder, matching: find.byType(FadeTransition)),
      findsNothing,
    );
    SurveyToast.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'SurveySegmentedControl uses 180ms slide and collapses under reduce motion',
      (tester) async {
    var selected = 0;
    Widget buildHost() => MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Center(
                child: SurveySegmentedControl<int>(
                  alwaysSlide: true,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('A')),
                    ButtonSegment(value: 1, label: Text('B')),
                  ],
                  selected: {selected},
                  onSelectionChanged: (v) => setState(() => selected = v.first),
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(buildHost());
    await tester.pumpAndSettle();
    var align = tester.widget<AnimatedAlign>(find.byType(AnimatedAlign));
    expect(align.duration, Motion.base);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(buildHost());
    await tester.pump();
    align = tester.widget<AnimatedAlign>(find.byType(AnimatedAlign));
    expect(align.duration, Duration.zero);
  });

  testWidgets(
      'ResultTile shows temporary check feedback on copy and settles cleanly',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(
      AppScope(
        settings: AppSettings(),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(
            body: Center(
              child: ResultTile(label: '高差 h', value: '1.234', unit: 'm'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.check_rounded), findsNothing);
    await tester.tap(find.text('1.234'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(find.byIcon(Icons.copy_rounded), findsOneWidget);
    SurveyToast.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'MeasurementUnitsButton animates unit label transitions and ElevationKeypad uses SpringPress & ValueReveal',
      (tester) async {
    final settings = AppSettings();
    final pad = ElevationPad();
    await tester.pumpWidget(
      AppScope(
        settings: settings,
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const MeasurementUnitsButton(),
                  StatefulBuilder(
                    builder: (context, setState) => ElevationKeypad(
                      pad: pad,
                      onChanged: () => setState(() {}),
                      digits: 3,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('measurement-units-button')),
        matching: find.byType(AnimatedSwitcher),
      ),
      findsNWidgets(2),
    );

    await tester.tap(find.byKey(const ValueKey('measurement-length-segment')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('measurement-length-segment')),
        matching: find.text('cm'),
      ),
      findsOneWidget,
    );

    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('pad-7')),
        matching: find.byType(SpringPress),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('elev-display')),
        matching: find.byType(ValueReveal),
      ),
      findsOneWidget,
    );
    SurveyToast.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'Windows search supports arrow-key selection, clear button, and Zero-CJK',
      (tester) async {
    tester.view.physicalSize = const Size(1120, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final settings = AppSettings();
    await settings.setLanguage(AppLanguage.english);
    final points = ControlPointStore();
    await points.load();
    await points.addAll(const [
      ControlPoint(id: 'P1', name: 'BM_ALPHA', x: 100, y: 200),
      ControlPoint(id: 'P2', name: 'BM_BETA', x: 300, y: 400),
    ]);

    await tester.pumpWidget(SurveyApp(
      settings: settings,
      drafts: DraftStore(),
      controlPoints: points,
      windowsDesktop: true,
    ));
    await tester.pumpAndSettle();

    // Open search with Ctrl+K
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    final input = find.byKey(const ValueKey('windows-search-input'));
    expect(input, findsOneWidget);
    await tester.enterText(input, 'BM_');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('windows-search-clear')), findsOneWidget);

    // Arrow down selects second match (BM_BETA) and Enter activates it
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('X  300.000 m'), findsOneWidget);

    // Close dialog and test clear button
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(TextButton)));
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    await tester.enterText(input, 'BM_');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('windows-search-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('windows-search-clear')), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('SurfaceCard hover highlights border on desktop mouse hover',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Center(
            child: SurfaceCard(
              onTap: () {},
              child: const Text('Interactive Card'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cardFinder = find.byType(SurfaceCard);
    final before = tester.widget<AnimatedContainer>(
      find.descendant(of: cardFinder, matching: find.byType(AnimatedContainer)),
    );
    final beforeColor =
        ((before.decoration! as BoxDecoration).border! as Border).top.color;

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(cardFinder));
    await tester.pumpAndSettle();

    final after = tester.widget<AnimatedContainer>(
      find.descendant(of: cardFinder, matching: find.byType(AnimatedContainer)),
    );
    final afterColor =
        ((after.decoration! as BoxDecoration).border! as Border).top.color;
    expect(afterColor, isNot(equals(beforeColor)));
  });

  testWidgets(
      'NativeWindowBridge syncs display refresh rate, tracks live native updates, and renders in desktop & mobile settings',
      (tester) async {
    NativeWindowBridge.resetRefreshRateForTest();
    const channel = MethodChannel(kSurveyThemeChannel);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var syncedCount = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'syncDisplayRefreshRate') {
        syncedCount++;
        return 165.0;
      }
      if (call.method == 'displayRefreshRate') {
        return 165.0;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      NativeWindowBridge.resetRefreshRateForTest();
    });

    NativeWindowBridge.bindDisplayRefreshRateListener();
    final initialHz = await NativeWindowBridge.syncDisplayRefreshRate();
    expect(syncedCount, 1);
    expect(initialHz, 165.0);
    expect(NativeWindowBridge.refreshRateListenable.value, 165.0);

    // 1) Android / mobile SettingsPage shows "跟随系统 · 165 Hz" and updates live on push
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      AppScope(
        settings: AppSettings(),
        drafts: DraftStore(),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final mobileRate = find.byKey(const ValueKey('android-settings-refresh-rate'));
    await tester.scrollUntilVisible(mobileRate, 240);
    expect(find.text('跟随系统 · 165 Hz'), findsOneWidget);

    // Simulate OS switching display from 165 Hz to 120 Hz
    final codec = const StandardMethodCodec();
    await messenger.handlePlatformMessage(
      kSurveyThemeChannel,
      codec.encodeMethodCall(
        const MethodCall('displayRefreshRateChanged', 120.0),
      ),
      (_) {},
    );
    await tester.pump();
    expect(NativeWindowBridge.refreshRateListenable.value, 120.0);
    expect(find.text('跟随系统 · 120 Hz'), findsOneWidget);

    // 2) Windows settings modal (Appearance section) shows live system rate and Zero-CJK in English
    tester.view.physicalSize = const Size(1120, 780);
    final enSettings = AppSettings();
    await enSettings.setLanguage(AppLanguage.english);
    final prefs = WindowsDesktopPreferences();
    await tester.pumpWidget(
      AppScope(
        settings: enSettings,
        drafts: DraftStore(),
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: SurveyStrings.delegates,
          theme: buildAppTheme(Brightness.light),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showWindowsSettingsDialog(
                    ctx,
                    preferences: prefs,
                    onCheckUpdates: () {},
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('windows-settings-nav-appearance')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('windows-settings-refresh-rate')),
      findsOneWidget,
    );
    expect(find.text('Display Refresh Rate'), findsOneWidget);
    expect(find.textContaining('120 Hz'), findsOneWidget);
  });
}
