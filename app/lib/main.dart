import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui';

import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_info.dart';
import 'l10n/survey_strings.dart';
import 'platform/native_bridge_contract.dart';
import 'state/activity_tracker.dart';
import 'state/control_points.dart';
import 'state/drafts.dart';
import 'state/live_plot_controller.dart';
import 'state/recent_results.dart';
import 'state/settings.dart';
import 'theme/app_theme.dart';
import 'theme/compact_workspace_theme.dart';
import 'theme/monet.dart';
import 'theme/tokens.dart';
import 'theme/ui_style.dart';
import 'ui/shell.dart';
import 'ui/windows/windows_desktop_environment.dart';
import 'ui/windows/windows_desktop_shell.dart';
import 'ui/widgets/fps_monitor.dart';
import 'ui/widgets/mini_survey_companion.dart';
import 'ui/widgets/startup_reveal.dart';
import 'ui/widgets/workspace_commands.dart';

/// 允许 Windows 鼠标左键拖拽横向表格/手簿（与触屏行为一致）。
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.stylus, PointerDeviceKind.trackpad};
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid || Platform.isWindows) {
    // 开启触控与高刷指针重采样，将输入事件平滑对齐到 120/144/165/240Hz 显示器 VSync 节拍。
    GestureBinding.instance.resamplingEnabled = true;
  }
  LicenseRegistry.addLicense(() async* {
    for (final (name, licenseFile) in [('Noto Sans SC', 'NotoSansSC-OFL.txt'), ('JetBrains Mono', 'JetBrainsMono-OFL.txt')]) {
      final license = await rootBundle.loadString('assets/fonts/survey/$licenseFile');
      yield LicenseEntryWithLineBreaks([name], license);
    }
  });
  final settings = AppSettings();
  await settings.load();
  final drafts = DraftStore();
  final controlPoints = ControlPointStore();
  final livePlot = LivePlotController();
  runApp(SurveyApp(
      settings: settings,
      drafts: drafts,
      controlPoints: controlPoints,
      livePlot: livePlot,
      windowsDesktop: Platform.isWindows,
      coldStart: Future.wait<void>([drafts.load(), controlPoints.load(), SurveyActivityTracker.instance.load()])));
}

class SurveyApp extends StatefulWidget {
  const SurveyApp({super.key, required this.settings, required this.drafts, this.controlPoints, this.livePlot, this.coldStart, this.windowsDesktop = false});

  final AppSettings settings;
  final DraftStore drafts;
  final ControlPointStore? controlPoints;
  final LivePlotController? livePlot;
  final Future<void>? coldStart;
  final bool windowsDesktop;

  @override
  State<SurveyApp> createState() => _SurveyAppState();
}

class _SurveyAppState extends State<SurveyApp> with WidgetsBindingObserver {
  /// Android 12+ / Windows 的系统强调色；取不到时为 null。
  Color? _systemAccent;
  bool? _lastWindowDark;
  late (ThemeMode, UiStyle, bool, MonetSeed, AppLanguage, bool, AppThemePreset, int?, int?, int?, AppFontChoice) _appearance;
  (ThemeMode, UiStyle, bool, MonetSeed, AppLanguage, bool, AppThemePreset, int?, int?, int?, AppFontChoice) get _currentAppearance {
    final settings = widget.settings;
    return (
      settings.themeMode,
      settings.uiStyle,
      settings.monet,
      settings.monetSeed,
      settings.language,
      !widget.windowsDesktop && settings.floatingGlassNav,
      settings.themePreset,
      settings.customAccentArgb,
      settings.customBackgroundArgb,
      settings.customForegroundArgb,
      settings.fontChoice
    );
  }

  late final AppLifecycleListener _lifecycle;
  late final ControlPointStore _controlPoints = widget.controlPoints ?? ControlPointStore();
  late final LivePlotController _livePlot = widget.livePlot ?? LivePlotController();
  final RecentResultBus _recentResults = RecentResultBus();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.controlPoints == null) {
      unawaited(_controlPoints.load());
    }
    _lifecycle = AppLifecycleListener(
        onResume: () => unawaited(NativeWindowBridge.syncDisplayRefreshRate(forceMax: widget.settings.highRefreshRate)),
        onInactive: () => unawaited(widget.drafts.flushAll()),
        onHide: () => unawaited(widget.drafts.flushAll()),
        onPause: () => unawaited(widget.drafts.flushAll()),
        onDetach: () => unawaited(widget.drafts.flushAll()),
        onExitRequested: () async {
          await widget.drafts.flushAll();
          return AppExitResponse.exit;
        });
    _appearance = _currentAppearance;
    widget.settings.addListener(_onSettingsChanged);
    NativeWindowBridge.bindDisplayRefreshRateListener();
    unawaited(NativeWindowBridge.syncDisplayRefreshRate(forceMax: widget.settings.highRefreshRate));
    unawaited(NativeWindowBridge.setStartupTheme(_appearance.$1.name));
    _syncAccent();
    _syncWindowBrightness();
    unawaited(NativeWindowBridge.setWindowTitle(kAppName));
  }

  @override
  void didUpdateWidget(covariant SurveyApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings == widget.settings) return;
    oldWidget.settings.removeListener(_onSettingsChanged);
    widget.settings.addListener(_onSettingsChanged);
    _onSettingsChanged();
  }

  @override
  void dispose() {
    widget.settings.removeListener(_onSettingsChanged);
    _lifecycle.dispose();
    WidgetsBinding.instance.removeObserver(this);
    if (widget.controlPoints == null) _controlPoints.dispose();
    if (widget.livePlot == null) _livePlot.dispose();
    _recentResults.dispose();
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    _syncWindowBrightness();
  }

  void _onSettingsChanged() {
    final next = _currentAppearance;
    if (_appearance == next) return;
    final themeChanged = _appearance.$1 != next.$1;
    final accentChanged = _appearance.$3 != next.$3 || _appearance.$4 != next.$4;
    setState(() => _appearance = next);
    if (themeChanged) {
      unawaited(NativeWindowBridge.setStartupTheme(next.$1.name));
    }
    if (accentChanged) _syncAccent();
    _syncWindowBrightness();
  }

  void _syncWindowBrightness() {
    final mode = widget.settings.themeMode;
    final isDark = switch (mode) { ThemeMode.dark => true, ThemeMode.light => false, ThemeMode.system => PlatformDispatcher.instance.platformBrightness == Brightness.dark };
    if (_lastWindowDark == isDark) return;
    _lastWindowDark = isDark;
    unawaited(Monet.setWindowBrightness(isDark));
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
        statusBarColor: const Color(0x00000000),
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        systemNavigationBarColor: Color(isDark ? 0xFF0B0C0E : 0xFFFAFAFB),
        systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark));
  }

  /// 开了莫奈且种子选「自动」时，去读一次系统强调色；其余情况不用读。
  Future<void> _syncAccent() async {
    final s = widget.settings;
    final wantSystem = s.monet && s.monetSeed == MonetSeed.auto;
    if (!wantSystem) {
      if (_systemAccent != null) setState(() => _systemAccent = null);
      return;
    }
    final accent = await Monet.systemAccent();
    if (!mounted || accent == _systemAccent) return;
    setState(() => _systemAccent = accent);
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final style = settings.uiStyle;
    final appleGlass = !widget.windowsDesktop && settings.floatingGlassNav;
    // 安卓关闭液态玻璃时自动切回 Google 官方 Material 3 设计语言；开启时采用 Apple Liquid Glass HIG；
    // Windows 端完全不使用液态玻璃，保持纯平桌面 Graphite 风格。
    final effectiveStyle = (!widget.windowsDesktop && !appleGlass && style == UiStyle.classic) ? UiStyle.material : style;
    final seed = settings.monet ? Monet.resolveSeed(settings.monetSeed, _systemAccent) : kSeed;
    final customFont = switch (settings.fontChoice) {
      AppFontChoice.system => null,
      AppFontChoice.notoSans => 'Noto Sans SC',
      AppFontChoice.mono => kSurveyMono,
      AppFontChoice.serif => 'Georgia'
    };
    ThemeData resolveTheme(Brightness brightness) {
      final raw = buildAppTheme(brightness,
          seed: seed,
          style: effectiveStyle,
          windowsDesktop: widget.windowsDesktop,
          appleLiquidGlass: appleGlass,
          customAccent: settings.effectiveAccentColor(brightness),
          customBackground: settings.effectiveBackgroundColor(brightness),
          customForeground: settings.effectiveForegroundColor(brightness),
          customFontFamily: customFont);
      return appleGlass ? raw : workspaceTheme(raw, style: effectiveStyle, monet: settings.monet);
    }

    return DraftScope(
      store: widget.drafts,
      child: ControlPointScope(
        store: _controlPoints,
        child: RecentResultScope(
          bus: _recentResults,
          child: LivePlotScope(
            controller: _livePlot,
            child: SettingsScope(
              settings: settings,
              child: MaterialApp(
                title: kAppName,
                debugShowCheckedModeBanner: false,
                scrollBehavior: const _AppScrollBehavior(),
                theme: resolveTheme(Brightness.light),
                darkTheme: resolveTheme(Brightness.dark),
                themeMode: settings.themeMode,
                locale: settings.language.locale,
                localeListResolutionCallback: (locales, _) => AppLanguage.resolve(locales),
                supportedLocales: AppLanguage.supportedLocales,
                localizationsDelegates: SurveyStrings.delegates,
                home: widget.windowsDesktop ? const WindowsDesktopShell() : const AppShell(),
                builder: (context, child) {
                  // 统一限制系统字体缩放范围（0.85x–1.35x），并结合用户设定的界面字号与减少动效偏好。
                  final mq = MediaQuery.of(context);
                  final s = SettingsScope.of(context);
                  final fontFactor = (s.uiFontSizePx / 14.0).clamp(0.85, 1.30);
                  final disableAnim = switch (s.reduceMotionMode) { ReduceMotionMode.on => true, ReduceMotionMode.off => false, ReduceMotionMode.system => mq.disableAnimations };
                  return MediaQuery(
                      data: mq.copyWith(textScaler: TextScaler.linear((mq.textScaler.scale(1.0) * fontFactor).clamp(0.85, 1.35)), disableAnimations: disableAnim),
                      child: DefaultTextHeightBehavior(
                          textHeightBehavior: kSurveyTextHeightBehavior,
                          child: Builder(
                              builder: (overlayContext) => SurveyFpsOverlay(
                                  enabled: SettingsScope.of(overlayContext).showFpsOverlay,
                                  child: SurveyCompanionOverlay(
                                      child: _desktopEnvironment(WorkspaceCommandsEnabled(
                                          child: widget.coldStart == null
                                              ? child ?? const SizedBox.shrink()
                                              : StartupReveal(
                                                  ready: widget.coldStart!,
                                                  skip: settings.skipStartupAnimation,
                                                  scaleWorkspace: !widget.windowsDesktop,
                                                  child: child ?? const SizedBox.shrink()))))))));
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _desktopEnvironment(Widget child) => widget.windowsDesktop ? WindowsDesktopEnvironment(child: child) : child;
}
