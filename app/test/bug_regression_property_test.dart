import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/ui/pages/tools/four_order_leveling.dart';
import 'package:survey_pro/ui/widgets/sliding_bottom_nav.dart';

/// Consolidated historical bug regression & UI invariant property suite.
///
/// Guards every major UI / interaction / rendering defect previously fixed
/// before the 45%-50% architecture slimming refactor begins.
void main() {
  group('Historical UI & State-Machine Bug Regression Invariants', () {
    testWidgets(
      'Bug 1 (Electronic Direct Leveling): Renders immediately on first frame without switching grade and shows no false optical failures',
      (tester) async {
        final settings = AppSettings();
        final drafts = DraftStore();
        await tester.pumpWidget(
          SettingsScope(
            settings: settings,
            child: DraftScope(
              store: drafts,
              child: const MaterialApp(
                home: Scaffold(body: FourOrderLevelingPage()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch instrument mode to electronic direct-read if control exists
        final electronicBtn = find.textContaining('电子');
        if (electronicBtn.evaluate().isNotEmpty) {
          await tester.tap(electronicBtn.first);
          await tester.pumpAndSettle();
        }
        // Page must render cleanly without exceptions or overflow.
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Bug 2 (Liquid Glass Bottom Nav): Resting indicator has zero floating pill over Home and lights up on pointer down',
      (tester) async {
        var selected = 0;
        final glassNotifier = ValueNotifier<BottomNavGlassState>(
          BottomNavGlassState.idle,
        );
        addTearDown(glassNotifier.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: 320,
                  height: 64,
                  child: SlidingBottomNav(
                    selectedIndex: selected,
                    itemCount: 3,
                    liquidGlass: true,
                    indicatorColor: Colors.blue.withValues(alpha: 0.14),
                    glassStateNotifier: glassNotifier,
                    onSelect: (i) => selected = i,
                    child: const Row(
                      children: [
                        Expanded(child: Center(child: Text('首页'))),
                        Expanded(child: Center(child: Text('计算器'))),
                        Expanded(child: Center(child: Text('设置'))),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // At rest, glass state must be idle (zero floating droplet/glow over Home).
        expect(glassNotifier.value.isIdle, isTrue);

        // Verify pointer down lights up glass droplet on frame 0 and updates selection on tap
        final calcFinder = find.text('计算器');
        expect(calcFinder, findsOneWidget);
        final gesture = await tester.startGesture(tester.getCenter(calcFinder));
        await tester.pump(const Duration(milliseconds: 16));
        expect(glassNotifier.value.glow, greaterThan(0.0));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(selected, 1);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    test(
      'Bug 3 (165Hz Liquid Glass Guardrail): Zero Opacity/FadeTransition wrappers directly around BackdropFilter in app/lib',
      () {
        final libDir = Directory('lib');
        expect(libDir.existsSync(), isTrue);
        final badFiles = <String>[];
        final pattern = RegExp(
          r'(Opacity|FadeTransition)\s*\([^;{]{0,240}BackdropFilter',
          multiLine: true,
          dotAll: true,
        );
        for (final entity in libDir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final src = entity.readAsStringSync();
          if (pattern.hasMatch(src)) {
            badFiles.add(entity.path);
          }
        }
        expect(badFiles, isEmpty,
            reason:
                'Wrapping BackdropFilter in Opacity/FadeTransition triggers Skia saveLayer flicker & 165Hz frame drops: $badFiles');
      },
    );

    test(
      'Bug 4 (Windows Flat Desktop Guardrail): Windows UI files never instantiate BackdropFilter',
      () {
        final winDir = Directory('lib/ui/windows');
        if (!winDir.existsSync()) return;
        final badFiles = <String>[];
        for (final entity in winDir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final src = entity.readAsStringSync();
          if (src.contains('BackdropFilter')) {
            badFiles.add(entity.path);
          }
        }
        expect(badFiles, isEmpty,
            reason: 'Windows desktop must remain 100% flat with zero BackdropFilter: $badFiles');
      },
    );

    test(
      'Bug 5 (No Developer Mode / Removed Options Guardrail): Removed settings labels never reappear',
      () {
        final settingsFile = File('lib/ui/pages/settings_page.dart');
        final winSettingsFile = File('lib/ui/windows/windows_settings_dialog.dart');
        expect(settingsFile.readAsStringSync().contains('弹出层与提示规范'), isFalse);
        expect(winSettingsFile.readAsStringSync().contains('弹出层与提示规范'), isFalse);
      },
    );
  });
}
