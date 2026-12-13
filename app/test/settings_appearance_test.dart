import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/app_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/ui/pages/settings_page.dart';

/// 设置页「视觉风格」与「外观与导航」分区：双端统一外观定制、移除旧高级外观。
Future<AppSettings> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 900) * 3;
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final settings = AppSettings();
  await tester.pumpWidget(
    AppScope(
      settings: settings,
      child: MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: const SettingsPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return settings;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('首次使用跟随系统，视觉风格定制项在重启后仍完整保留', () async {
    final settings = AppSettings();
    await settings.load();
    expect(settings.themeMode, ThemeMode.system);
    expect(settings.themePreset, AppThemePreset.surveyDefault);

    await settings.setThemeMode(ThemeMode.dark);
    await settings.setCustomAccentArgb(0xFF10B981);
    await settings.setCustomBackgroundArgb(0xFF181818);
    await settings.setCustomForegroundArgb(0xFFFFFFFF);
    await settings.setFontChoice(AppFontChoice.mono);

    final reloaded = AppSettings();
    await reloaded.load();
    expect(reloaded.themeMode, ThemeMode.dark);
    expect(reloaded.customAccentArgb, 0xFF10B981);
    expect(reloaded.customBackgroundArgb, 0xFF181818);
    expect(reloaded.customForegroundArgb, 0xFFFFFFFF);
    expect(reloaded.fontChoice, AppFontChoice.mono);

    // JSON 导出/导入闭环
    final jsonText = reloaded.exportAppearanceJson();
    final imported = AppSettings();
    expect(await imported.importAppearanceJson(jsonText), isTrue);
    expect(imported.customAccentArgb, 0xFF10B981);
    expect(imported.fontChoice, AppFontChoice.mono);
  });

  testWidgets('安卓视觉风格面板展示颜色模式/主题/强调色/背景/前景/字体，且已移除高级外观与弹出层规范',
      (tester) async {
    final settings = await _pump(tester);

    expect(find.byKey(const ValueKey('appearance-color-mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('appearance-theme-preset')), findsOneWidget);
    expect(find.byKey(const ValueKey('appearance-accent-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('appearance-bg-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('appearance-fg-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('appearance-font-choice')), findsOneWidget);

    // 已移除高级外观与弹出层与提示规范
    expect(find.byKey(const ValueKey('settings-advanced-appearance')), findsNothing);
    expect(find.text('高级外观'), findsNothing);
    expect(find.text('弹出层与提示规范'), findsNothing);

    // 切换颜色模式缩略卡
    await _tap(tester, find.byKey(const ValueKey('appearance-mode-dark')));
    expect(settings.themeMode, ThemeMode.dark);

    // 液态玻璃默认开启并可关闭持久化
    expect(settings.floatingGlassNav, isTrue);
    await _tap(tester, find.text('液态玻璃'));
    expect(settings.floatingGlassNav, isFalse);
    final reloaded = AppSettings();
    await reloaded.load();
    expect(reloaded.floatingGlassNav, isFalse);
    expect(tester.takeException(), isNull);
  });
}
