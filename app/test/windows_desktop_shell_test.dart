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
import 'package:survey_pro/ui/widgets/workspace_points.dart';

import 'support/app_scope.dart';
import 'support/toolbox_scroll.dart';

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
  if (!points.points.any((p) => p.id == 'BM88')) {
    await points.addAll(const [
      ControlPoint(id: 'BM88', name: 'BM88', x: 123, y: 234),
    ]);
  }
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
    await shortcut(t, LogicalKeyboardKey.keyK);
    await t.enterText(k('windows-search-input'), 'Coordinate inverse');
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.byType(InversePage), findsOneWidget);
    await shortcut(t, LogicalKeyboardKey.bracketLeft);
    expect(find.byType(InversePage), findsNothing);
    await shortcut(t, LogicalKeyboardKey.bracketRight);
    expect(find.byType(InversePage), findsOneWidget);
    await shortcut(t, LogicalKeyboardKey.keyK);
    await t.enterText(k('windows-search-input'), 'BM88');
    await t.pumpAndSettle();
    await t.tap(
      find
          .descendant(of: find.byType(ListView), matching: find.text('BM88'))
          .first,
    );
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
    await t.tap(k('windows-app-menu'));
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

  testWidgets(
      'single-row 44px Antigravity titlebar hosts app icon menu, actions, drag region and captions',
      (t) async {
    await mount(t);
    final title = t.getRect(k('windows-primary-menu'));
    expect(title.height, 44);
    expect(title.bottom, t.getRect(k('windows-work-canvas')).top);
    expect(k('windows-secondary-toolbar'), findsNothing);
    expect(k('windows-app-menu'), findsOneWidget);
    expect(k('windows-menu-导入'), findsOneWidget);
    expect(k('windows-menu-导出'), findsOneWidget);
    expect(k('windows-more'), findsNothing);
    expect(k('windows-liveplot-toggle'), findsOneWidget);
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
    await t.tap(k('windows-app-menu'));
    await t.pumpAndSettle();
    verify();
    // Smart Import is no longer duplicated inside the top-left app menu.
    expect(find.text('Smart Import'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();

    // Right accordion sidebar and all three sections are Zero-CJK in English.
    await t.tap(k('windows-liveplot-toggle'));
    await t.pumpAndSettle();
    expect(k('windows-right-accordion-sidebar'), findsOneWidget);
    verify();
    await t.tap(k('accordion-toggle-control-points'));
    await t.pumpAndSettle();
    verify();
    await t.tap(k('windows-liveplot-toggle'));
    await t.pumpAndSettle();

    await t.tap(k('windows-menu-导入'));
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
      await t.tap(k('windows-app-menu'));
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
    await t.tap(find.byTooltip('More actions'));
    await t.pumpAndSettle();
    expect(find.text('Compare snapshots'), findsOneWidget);
    expect(find.text('Field display'), findsNothing);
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
    await shortcut(t, LogicalKeyboardKey.keyK);
    await t.enterText(k('windows-search-input'), 'Coordinate inverse');
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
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
      'Minimal Antigravity sidebar shows fixed nav, synced pinned tools and single-active highlight',
      (t) async {
    final initial = <String, Object>{
      'draft.leveling4/d1': '{"startName":"BM1"}',
      'draft_at.leveling4/d1': DateTime.now().toIso8601String(),
      'draft_name.leveling4/d1': 'Zunyi Leveling',
    };
    SharedPreferences.setMockInitialValues(initial);
    final drafts = DraftStore();
    await drafts.load();
    await mount(t, reset: false, drafts: drafts);

    final sidebar = k('windows-sidebar');
    // 顶部固定导航项与底部设置
    expect(k('windows-nav-home'), findsOneWidget);
    expect(k('windows-nav-library'), findsOneWidget);
    expect(k('windows-nav-control-points'), findsOneWidget);
    expect(k('windows-settings'), findsOneWidget);

    // 侧边栏精简：不再堆叠 5 组折叠手风琴，仅展示已置顶高频工具
    expect(
      find.descendant(of: sidebar, matching: find.byType(ExpansionTile)),
      findsNothing,
    );
    expect(k('windows-tool-elevation_calc'), findsOneWidget);
    expect(k('windows-tool-leveling4'), findsOneWidget);
    expect(k('windows-tool-traverse'), findsOneWidget);
    expect(k('windows-tool-intersection'), findsOneWidget);

    // 打开已保存草稿时严格单选高亮：仅高亮草稿行，不与上方置顶工具重复高亮
    await t.tap(find.text('Zunyi Leveling').first);
    await t.pumpAndSettle();
    final selectedContainers = t
        .widgetList<AnimatedContainer>(
          find.descendant(
            of: sidebar,
            matching: find.byType(AnimatedContainer),
          ),
        )
        .where((c) {
          final dec = c.decoration;
          return dec is BoxDecoration &&
              dec.color != null &&
              dec.color != Colors.transparent;
        })
        .toList();
    expect(selectedContainers.length, 1);

    // 点击「工具库」进入零折叠 19 工具视图
    await t.tap(k('windows-nav-library'));
    await t.pumpAndSettle();
    await revealToolboxItem(t, k('toolbox-tool-circular_curve'));
    expect(k('toolbox-tool-circular_curve'), findsOneWidget);
    await revealToolboxItem(t, k('toolbox-tool-area'));
    expect(k('toolbox-tool-area'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Right accordion sidebar toggles, resizes, persists across remount, copies points and falls back on narrow width',
      (t) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await mount(t, size: const Size(1280, 820));
    expect(k('windows-right-accordion-sidebar'), findsNothing);

    await t.tap(k('windows-liveplot-toggle'));
    await t.pumpAndSettle();
    final drawer = k('windows-right-accordion-sidebar');
    final canvas = k('windows-work-canvas');
    expect(drawer, findsOneWidget);
    // Flush docked inside windows-work-canvas with zero outer gap.
    expect(find.ancestor(of: drawer, matching: canvas), findsOneWidget);
    expect(k('accordion-section-plot'), findsOneWidget);
    expect(k('accordion-section-points'), findsOneWidget);
    expect(k('accordion-section-control-points'), findsOneWidget);

    // Tapping a point row copies coordinates and highlights the point.
    await t.tap(k('accordion-point-row-0'));
    await t.pumpAndSettle();
    expect(copiedText, contains('X='));
    expect(copiedText, contains('Y='));

    final initialWidth = t.getSize(drawer).width;
    await t.drag(k('windows-right-sidebar-resize'), const Offset(-70, 0));
    await t.pumpAndSettle();
    final widened = t.getSize(drawer).width;
    expect(widened, greaterThan(initialWidth));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(WindowsDesktopPreferences.rightOpenKey), isTrue);
    expect(
      prefs.getDouble(WindowsDesktopPreferences.rightWidthKey),
      closeTo(widened, 1.0),
    );

    // Remount restores persisted rightOpen & rightWidth cleanly.
    await t.pumpWidget(const SizedBox.shrink());
    await mount(t, reset: false, size: const Size(1280, 820));
    expect(drawer, findsOneWidget);
    expect(t.getSize(drawer).width, closeTo(widened, 1.0));

    // Collapse plot section actually hides WorkspaceLivePlotPanel.
    await t.tap(k('accordion-toggle-plot'));
    await t.pumpAndSettle();
    expect(find.byType(WorkspaceLivePlotPanel), findsNothing);

    // Expand control points quick lookup, filter BM88, and copy its coordinates.
    await t.tap(k('accordion-toggle-control-points'));
    await t.pumpAndSettle();
    await t.enterText(k('accordion-cp-search'), 'BM88');
    await t.pumpAndSettle();
    expect(k('accordion-cp-row-BM88-0'), findsOneWidget);
    await t.tap(k('accordion-cp-row-BM88-0'));
    await t.pumpAndSettle();
    expect(copiedText, contains('BM88'));

    // Close via drawer close button and verify mid-narrow window (760px with left sidebar open)
    // opens modal LivePlot cleanly instead of hitting a dead zone.
    await t.tap(k('accordion-sidebar-close'));
    await t.pumpAndSettle();
    expect(drawer, findsNothing);

    t.view.physicalSize = const Size(760, 780);
    await t.pumpAndSettle();
    await t.tap(k('windows-liveplot-toggle'));
    await t.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(WorkspaceLivePlotPanel), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Desktop header action customizer filters out title-bar import/export, enforces 1-3 bounds and syncs 1:1',
      (t) async {
    await mount(t, size: const Size(1280, 820));
    await t.tap(k('windows-tool-traverse'));
    await t.pumpAndSettle();

    final capsule = k('detail-action-capsule');
    expect(capsule, findsOneWidget);
    // Desktop defaults: load sample + clear (no hidden import/export stealing slots).
    expect(
      find.descendant(of: capsule, matching: k('header-action-sample')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: capsule, matching: k('header-action-clear')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: capsule, matching: k('header-import-btn')),
      findsNothing,
    );

    // Open More Actions popover: no mobile keep-screen-on toggle on desktop.
    await t.tap(find.byTooltip('More actions'));
    await t.pumpAndSettle();
    expect(find.text('Field display'), findsNothing);
    expect(k('more-action-save-snapshot'), findsOneWidget);

    // Open customizer: no import/export options on desktop.
    await t.tap(k('more-action-customize-pinned'));
    await t.pumpAndSettle();
    expect(k('pin-action-import'), findsNothing);
    expect(k('pin-action-export'), findsNothing);
    expect(k('pin-action-save_snapshot'), findsOneWidget);

    // Pin 'save_snapshot' (3rd item) -> appears immediately in capsule.
    await t.tap(
      find.descendant(
        of: k('pin-action-save_snapshot'),
        matching: find.byType(Checkbox),
      ),
    );
    await t.pumpAndSettle();
    expect(
      find.descendant(of: capsule, matching: k('header-action-save_snapshot')),
      findsOneWidget,
    );

    // Attempting to pin a 4th item is blocked with an English Zero-CJK toast.
    await t.tap(
      find.descendant(
        of: k('pin-action-point_names'),
        matching: find.byType(Checkbox),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Up to 3 quick actions can be pinned'), findsOneWidget);

    await t.tap(k('pin-actions-done'));
    await t.pumpAndSettle();

    await t.tap(find.byTooltip('More actions'));
    await t.pumpAndSettle();
    expect(k('more-action-save-snapshot'), findsNothing);

    // Restore defaults resets desktop pinned actions back to ['sample', 'clear'].
    await t.tap(k('more-action-customize-pinned'));
    await t.pumpAndSettle();
    await t.tap(k('pin-actions-reset'));
    await t.pumpAndSettle();
    await t.tap(k('pin-actions-done'));
    await t.pumpAndSettle();
    expect(
      find.descendant(of: capsule, matching: k('header-action-save_snapshot')),
      findsNothing,
    );
    expect(
      find.descendant(of: capsule, matching: k('header-action-sample')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: capsule, matching: k('header-action-clear')),
      findsOneWidget,
    );

    // Navigating to a page without onPointNames (InversePage) stays clean.
    await shortcut(t, LogicalKeyboardKey.keyK);
    await t.enterText(k('windows-search-input'), 'Coordinate inverse');
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.byType(InversePage), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
