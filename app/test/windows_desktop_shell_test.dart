import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/main.dart';
import 'package:survey_pro/nav/tools.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/ui/pages/tools/coord_tools.dart';
import 'package:survey_pro/ui/tool_router.dart';
import 'package:survey_pro/ui/windows/windows_desktop_environment.dart';
import 'package:survey_pro/ui/windows/windows_desktop_shell.dart';
import 'package:survey_pro/ui/windows/windows_release_check.dart';
import 'package:survey_pro/ui/widgets/overlays.dart';

import 'support/app_scope.dart';

Finder k(String id) => find.byKey(ValueKey(id));

Future<void> mount(WidgetTester tester,
    {bool reset = true, Size? size, DraftStore? drafts}) async {
  if (reset) SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size ?? const Size(1120, 780);
  addTearDown(tester.view.reset);
  final settings = AppSettings();
  await settings.setLanguage(AppLanguage.english);
  await settings.setThemeMode(ThemeMode.light);
  final points = ControlPointStore();
  await points.load();
  await points.addAll(const [
    ControlPoint(id: 'BM88', name: 'BM88', x: 123, y: 234),
  ]);
  await tester.pumpWidget(SurveyApp(
    settings: settings,
    drafts: drafts ?? DraftStore(),
    controlPoints: points,
    windowsDesktop: true,
  ));
  await tester.pumpAndSettle();
}

Future<void> shortcut(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyEvent(key);
  await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Windows sidebar collapses, resizes and restores across mounts',
      (t) async {
    await mount(t);
    final canvas = k('windows-work-canvas');
    expect(t.getSize(k('windows-sidebar')).width, 252);
    final canvasRect = t.getRect(canvas);
    final resizeRect = t.getRect(k('windows-sidebar-resize'));
    expect(resizeRect.width, lessThanOrEqualTo(8));
    expect((resizeRect.left - canvasRect.left).abs(), lessThanOrEqualTo(2));

    // Hovering left edge activates neutral border highlight (no primary-blue divider).
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(resizeRect.center);
    await t.pumpAndSettle();
    final highlightOpacity = t.widget<AnimatedOpacity>(find.ancestor(
        of: k('windows-canvas-left-highlight'),
        matching: find.byType(AnimatedOpacity)));
    expect(highlightOpacity.opacity, 1.0);
    final shell = t.element(find.byType(WindowsDesktopShell));
    final primary = Theme.of(shell).colorScheme.primary;
    final sidebarBoxes = t.widgetList<ColoredBox>(find.descendant(
        of: k('windows-sidebar'), matching: find.byType(ColoredBox)));
    expect(sidebarBoxes.where((b) => b.color == primary), isEmpty);

    final measurement = t.getRect(k('windows-new-measurement'));
    final settings = t.getRect(k('windows-settings'));
    expect(measurement.center.dy, lessThan(settings.center.dy));
    final original = t.getSize(canvas).width;
    await t.drag(k('windows-sidebar-resize'), const Offset(90, 0));
    await t.pumpAndSettle();
    final resized = t.getSize(k('windows-sidebar')).width;
    expect(resized, greaterThan(252));
    expect(
        (await SharedPreferences.getInstance())
            .getDouble(WindowsDesktopPreferences.widthKey),
        resized);
    await t.pumpWidget(const SizedBox.shrink());
    await mount(t, reset: false);
    expect(t.getSize(k('windows-sidebar')).width, resized);
    await t.tap(k('windows-sidebar-toggle'));
    await t.pumpAndSettle();
    expect(t.getSize(canvas).width, greaterThan(original));
    expect(k('windows-primary-menu'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('history shortcuts and search reach tools and control points',
      (t) async {
    await mount(t);
    expect(t.widget<IconButton>(k('windows-back')).onPressed, isNull);
    await t.tap(k('windows-tool-inverse'));
    await t.pumpAndSettle();
    expect(find.byType(InversePage), findsOneWidget);
    await shortcut(t, LogicalKeyboardKey.bracketLeft);
    expect(find.byType(InversePage), findsNothing);
    await shortcut(t, LogicalKeyboardKey.bracketRight);
    expect(find.byType(InversePage), findsOneWidget);
    await shortcut(t, LogicalKeyboardKey.keyK);
    await t.enterText(k('windows-search-input'), 'BM88');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ListTile, 'BM88'));
    await t.pumpAndSettle();
    expect(find.textContaining('X  123.000 m'), findsOneWidget);
    expect(find.byType(InversePage), findsNothing);
    await t.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(TextButton)));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'View zoom reflows text and chrome without changing viewport or DPR',
      (t) async {
    await mount(t);
    final shell = t.element(find.byType(WindowsDesktopShell));
    final prefs = WindowsDesktopEnvironmentScope.read(shell)!.preferences;
    final original = MediaQuery.sizeOf(shell).width;
    final dpr = MediaQuery.devicePixelRatioOf(shell);
    final originalTextSize = MediaQuery.textScalerOf(shell).scale(14);
    final sideWidth = t.getSize(k('windows-sidebar')).width;
    await t.tap(k('windows-menu-视图'));
    await t.pumpAndSettle();
    await t.tap(find.text('Zoom in'));
    await t.pumpAndSettle();
    expect(prefs.scale, 1.1);
    expect(MediaQuery.sizeOf(shell).width, original);
    expect(MediaQuery.devicePixelRatioOf(shell), dpr);
    expect(MediaQuery.textScalerOf(shell).scale(14),
        closeTo(originalTextSize * 1.1, .001));
    expect(t.getSize(k('windows-sidebar')).width, greaterThan(sideWidth));
    await prefs.setScale(1.4);
    t.view.physicalSize = const Size(700, 520);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(
        (await SharedPreferences.getInstance())
            .getDouble(WindowsDesktopPreferences.scaleKey),
        1.4);
    await shortcut(t, LogicalKeyboardKey.digit0);
    expect(prefs.scale, 1);
  });

  testWidgets('caption controls are in the first of exactly two rows',
      (t) async {
    await mount(t);
    final title = t.getRect(k('windows-primary-menu'));
    final toolbar = t.getRect(k('windows-secondary-toolbar'));
    expect(title.height, 34);
    expect(title.bottom, toolbar.top);
    expect(toolbar.bottom, t.getRect(k('windows-work-canvas')).top);
    expect(t.getRect(k('windows-caption-drag')).width, greaterThan(0));
    expect(t.getRect(k('windows-caption-close')).right, 1120);
    for (final key in ['minimize', 'maximize', 'close']) {
      expect(t.getRect(k('windows-caption-$key')).center.dy, title.center.dy);
    }
    final shell = t.element(find.byType(WindowsDesktopShell));
    final text = Theme.of(shell).textTheme.bodyMedium!;
    expect(text.fontFamily, 'Segoe UI');
    expect(text.fontFamilyFallback, contains('Microsoft YaHei UI'));
  });

  testWidgets('all Windows tools fit the minimum window at 140% zoom',
      (t) async {
    await mount(t, size: const Size(420, 600));
    final shell = t.element(find.byType(WindowsDesktopShell));
    await WindowsDesktopEnvironmentScope.read(shell)!.preferences.setScale(1.4);
    await t.pumpAndSettle();
    for (final tool in kTools) {
      final workspace = t.element(k('windows-work-canvas'));
      unawaited(openTool(workspace, tool));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: tool.id);
    }
  });

  testWidgets('right bottom toast stacks, closes and expires', (t) async {
    await mount(t);
    final shell = t.element(find.byType(WindowsDesktopShell));
    SurveyToast.success(shell, '计算成功', duration: const Duration(seconds: 5));
    SurveyToast.info(shell, '草稿已保存', duration: const Duration(seconds: 5));
    await t.pumpAndSettle();
    final stack = t.getRect(k('windows-toast-stack'));
    expect(stack.right, 1104);
    expect(stack.bottom, 764);
    expect(k('windows-toast-close'), findsNWidgets(2));
    await t.tap(k('windows-toast-close').last);
    await t.pumpAndSettle();
    expect(k('windows-toast-close'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    expect(k('windows-toast-stack'), findsNothing);
  });

  testWidgets('English Windows shell, menus, and import are Zero-CJK',
      (t) async {
    await mount(t);
    void verify() {
      final cjk = RegExp(r'[\u4e00-\u9fff]');
      final strings =
          t.widgetList<Text>(find.byType(Text)).map((w) => w.data ?? '');
      final tips = t
          .widgetList<Tooltip>(find.byType(Tooltip))
          .map((w) => w.message ?? '');
      expect([...strings, ...tips].where(cjk.hasMatch), isEmpty);
    }

    verify();
    await t.tap(k('windows-menu-视图'));
    await t.pumpAndSettle();
    verify();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.tap(k('windows-menu-import'));
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('smart-import-clipboard')), findsOneWidget);
    verify();
  });

  test('release comparison handles published tags and semantic versions', () {
    expect(isNewerWindowsRelease('v1.10', '1.9.9'), isTrue);
    expect(isNewerWindowsRelease('v1.1', '1.1.0'), isFalse);
    expect(isNewerWindowsRelease('v1.2.0-beta', '1.1.0'), isFalse);
    expect(isNewerWindowsRelease('v1.1.1', '1.1.0+23142'), isTrue);
    expect(const WindowsRelease('v1.2', '').downloadPage.host, 'github.com');
  });

  testWidgets('update menu reports offline and shows newer release notes',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    final settings = AppSettings();
    var offline = true;
    await t.pumpWidget(AppScope(
      settings: settings,
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: SurveyStrings.delegates,
        builder: (_, child) => WindowsDesktopEnvironment(child: child!),
        home: WindowsDesktopShell(fetchRelease: () async {
          if (offline) throw const SocketException('offline');
          return const WindowsRelease('v99.2', 'Reference changelog');
        }),
      ),
    ));
    await t.pumpAndSettle();
    Future<void> check() async {
      await t.tap(k('windows-menu-Survey GT'));
      await t.pumpAndSettle();
      await t.tap(find.text('Check for updates'));
      await t.pumpAndSettle();
    }

    await check();
    expect(find.text('Offline. Unable to check for updates.'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    offline = false;
    await check();
    expect(find.text('Version v99.2 is available'), findsOneWidget);
    expect(find.text('Reference changelog'), findsOneWidget);
    expect(find.text('Open download page'), findsOneWidget);
  });

  testWidgets('Export and snapshot actions follow the active page', (t) async {
    await mount(t);
    expect(t.widget<PopupMenuButton>(k('windows-menu-导出')).enabled, isFalse);
    await t.tap(k('windows-tool-traverse'));
    await t.pumpAndSettle();
    await loadPageSample(t);
    await t.tap(k('windows-menu-导出'));
    await t.pumpAndSettle();
    expect(find.text('Export as standard DXF'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.tap(k('windows-more'));
    await t.pumpAndSettle();
    expect(find.text('Compare snapshots'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.tap(k('windows-home'));
    await t.pumpAndSettle();
    expect(t.widget<PopupMenuButton>(k('windows-menu-导出')).enabled, isFalse);
  });

  testWidgets(
      'Settings modal via sidebar and Ctrl+, preserves active tool and input',
      (t) async {
    await mount(t);
    await t.tap(k('windows-tool-inverse'));
    await t.pumpAndSettle();
    expect(find.byType(InversePage), findsOneWidget);

    final field = find
        .descendant(
            of: find.byType(InversePage), matching: find.byType(TextField))
        .first;
    await t.enterText(field, '123.456');
    await t.pumpAndSettle();

    // Open via sidebar ⚙ 设置
    await t.tap(k('windows-settings'));
    await t.pumpAndSettle();
    expect(find.byType(InversePage), findsOneWidget);
    expect(k('windows-settings-nav-appearance'), findsOneWidget);

    await t.tap(k('windows-settings-nav-appearance'));
    await t.pumpAndSettle();

    // Close via Esc
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(k('windows-settings-nav-appearance'), findsNothing);
    expect(find.byType(InversePage), findsOneWidget);
    expect(find.text('123.456'), findsOneWidget);

    // Open via Ctrl+, (and repeated Ctrl+, should not stack duplicate dialogs)
    await shortcut(t, LogicalKeyboardKey.comma);
    expect(k('windows-settings-nav-general'), findsOneWidget);
    await shortcut(t, LogicalKeyboardKey.comma);
    expect(k('windows-settings-nav-general'), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(k('windows-settings-nav-general'), findsNothing);
    expect(find.byType(InversePage), findsOneWidget);
    expect(find.text('123.456'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Sidebar keeps many recent drafts in single ListView with only settings pinned below',
      (t) async {
    final initial = <String, Object>{};
    for (var i = 0; i < 12; i++) {
      initial['draft.inverse/d$i'] = '{"ax":"$i"}';
      initial['draft_at.inverse/d$i'] =
          DateTime(2026, 1, 1, 12, i).toIso8601String();
      initial['draft_name.inverse/d$i'] = 'Draft Item $i';
    }
    SharedPreferences.setMockInitialValues(initial);
    final drafts = DraftStore();
    await drafts.load();
    await mount(t, reset: false, drafts: drafts);

    final sidebarList = find.descendant(
        of: k('windows-sidebar'), matching: find.byType(ListView));
    expect(sidebarList, findsOneWidget);
    final listWidget = t.widget<ListView>(sidebarList);
    expect(listWidget.padding, const EdgeInsets.fromLTRB(0, 0, 10, 12));

    // Recent drafts are inside the single ListView, while ⚙ 设置 is pinned below Divider.
    final settingsRect = t.getRect(k('windows-settings'));
    final listRect = t.getRect(sidebarList);
    expect(settingsRect.top, greaterThanOrEqualTo(listRect.bottom));
    expect(
        find.descendant(
            of: sidebarList, matching: find.text('Draft Item 11')),
        findsOneWidget);
    expect(
        find.descendant(of: sidebarList, matching: k('windows-settings')),
        findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Sidebar renders matching group icons, aligned padding and preserves windows-tool-* keys',
      (t) async {
    await mount(t);
    final sidebar = k('windows-sidebar');
    final tiles = t
        .widgetList<ExpansionTile>(
          find.descendant(of: sidebar, matching: find.byType(ExpansionTile)),
        )
        .toList();
    expect(tiles.length, ToolGroup.values.length);

    for (var i = 0; i < ToolGroup.values.length; i++) {
      final group = ToolGroup.values[i];
      final tile = tiles[i];
      expect(tile.tilePadding, const EdgeInsets.symmetric(horizontal: 9));
      expect(tile.childrenPadding, const EdgeInsets.only(left: 12));
      expect(tile.leading, isA<Icon>());
      final icon = tile.leading! as Icon;
      expect(icon.icon, group.icon);
      expect(icon.size, 16);
    }

    // 展开态分组内工具 Key 完整保留
    expect(k('windows-tool-inverse'), findsOneWidget);
    expect(k('windows-tool-elevation_calc'), findsOneWidget);
    expect(k('windows-tool-leveling4'), findsOneWidget);

    // 图标左对齐（分组图标与底部设置图标对齐，展开子工具向右缩进 12px）
    final settingsIconRect = t.getRect(
      find.descendant(
        of: k('windows-settings'),
        matching: find.byIcon(Icons.settings_outlined),
      ),
    );
    final firstGroupIconRect = t.getRect(
      find.descendant(
        of: sidebar,
        matching: find.byIcon(ToolGroup.coordinates.icon),
      ).first,
    );
    final childToolIconRect = t.getRect(
      find.descendant(
        of: k('windows-tool-inverse'),
        matching: find.byType(Icon),
      ),
    );
    expect((firstGroupIconRect.left - settingsIconRect.left).abs(), lessThanOrEqualTo(1.0));
    expect(
      (childToolIconRect.left - firstGroupIconRect.left - 12.0).abs(),
      lessThanOrEqualTo(1.0),
    );

    // 先折叠前两个默认展开分组，再逐一展开其余 3 个分组验证其子项 Key 完整保留
    for (final group in [ToolGroup.coordinates, ToolGroup.network]) {
      await t.tap(
        find.descendant(of: sidebar, matching: find.byIcon(group.icon)).first,
      );
      await t.pumpAndSettle();
    }
    for (final (group, sampleToolId) in [
      (ToolGroup.route, 'circular_curve'),
      (ToolGroup.earthwork, 'area'),
      (ToolGroup.formula, 'formula'),
    ]) {
      final groupIcon =
          find.descendant(of: sidebar, matching: find.byIcon(group.icon)).first;
      await t.tap(groupIcon);
      await t.pumpAndSettle();
      expect(k('windows-tool-$sampleToolId'), findsOneWidget);
      await t.tap(groupIcon);
      await t.pumpAndSettle();
    }
    expect(t.takeException(), isNull);
  });
}
