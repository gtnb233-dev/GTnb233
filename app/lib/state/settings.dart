import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_core/survey_core.dart';

import '../export/export_service.dart';
import '../l10n/survey_strings.dart';
import '../platform/native_bridge_contract.dart';
import '../theme/ui_style.dart';

/// 长度 / 坐标输入输出量级：米、厘米、毫米。
///
/// `survey_core` 内部统一按米计算；选定厘米或毫米时，界面录入按 [toMeters]
/// 自动折算为米，推算结果与坐标图按 [fromMeters] 回显对应量级。
enum LengthUnit {
  meter(
    symbol: 'm',
    label: '米',
    metersPerUnit: 1.0,
    unitsPerMeter: 1.0,
    areaSymbol: 'm²',
    volumeSymbol: 'm³',
  ),
  centimeter(
    symbol: 'cm',
    label: '厘米',
    metersPerUnit: 0.01,
    unitsPerMeter: 100.0,
    areaSymbol: 'cm²',
    volumeSymbol: 'cm³',
  ),
  millimeter(
    symbol: 'mm',
    label: '毫米',
    metersPerUnit: 0.001,
    unitsPerMeter: 1000.0,
    areaSymbol: 'mm²',
    volumeSymbol: 'mm³',
  );

  const LengthUnit({
    required this.symbol,
    required this.label,
    required this.metersPerUnit,
    required this.unitsPerMeter,
    required this.areaSymbol,
    required this.volumeSymbol,
  });

  final String symbol;
  final String label;
  final double metersPerUnit;
  final double unitsPerMeter;
  final String areaSymbol;
  final String volumeSymbol;

  double toMeters(double value) => value * metersPerUnit;
  double fromMeters(double meters) => meters * unitsPerMeter;
  double areaFromSqMeters(double sqm) => sqm * unitsPerMeter * unitsPerMeter;
  double volumeFromCubicMeters(double cum) =>
      cum * unitsPerMeter * unitsPerMeter * unitsPerMeter;

  int displayDigits(int baseCoordDigits) => switch (this) {
        LengthUnit.meter => baseCoordDigits,
        LengthUnit.centimeter => (baseCoordDigits - 1).clamp(0, 4),
        LengthUnit.millimeter => (baseCoordDigits - 2).clamp(0, 3),
      };

  static LengthUnit parse(String? raw) => switch (raw) {
        'centimeter' || 'cm' => LengthUnit.centimeter,
        'millimeter' || 'mm' => LengthUnit.millimeter,
        _ => LengthUnit.meter,
      };
}

/// 全局设置：主题、角度输入格式、长度量级、小数位与触感反馈。
enum WorkspaceCoordinatePreset {
  cgcs2000ThreeDegree('CGCS2000 · 3°带', 3),
  cgcs2000SixDegree('CGCS2000 · 6°带', 6),
  wgs84('WGS84', 3),
  local('地方独立坐标系', 3);

  const WorkspaceCoordinatePreset(this.label, this.zoneWidth);

  final String label;
  final int zoneWidth;
}

class AppSettings extends ChangeNotifier {
  static const _kTheme = 'theme_mode';
  static const _kLanguage = 'app_language';
  static const _kAngle = 'angle_mode';
  static const _kLengthUnit = 'length_unit';
  static const _kCoordDigits = 'coord_digits';
  static const _kAngleDigits = 'angle_digits';
  static const _kHaptic = 'haptic';
  static const _kLastTool = 'last_tool';
  static const _kLastDraft = 'last_draft';
  static const _kSidebar = 'sidebar_collapsed';
  static const _kWorkspaceEllipsoid = 'workspace_ellipsoid';
  static const _kWorkspaceCoordinatePreset = 'workspace_coordinate_preset';
  static const _kPortraitGlassNav = 'android_portrait_glass_nav';
  static const _kSkipStartupAnimation = 'skip_startup_animation';
  static const _kUiStyle = 'ui_style';
  static const _kGlassNav = 'glass_nav';
  static const _kMonet = 'monet';
  static const _kMonetSeed = 'monet_seed';
  static const _kPinnedTools = 'pinned_tools';
  static const _kKeepScreenOn = 'keep_screen_on';
  static const _kPinnedHeaderActions = 'pinned_header_actions';
  static const _kDefaultFourOrderDistanceLimitM =
      'default_four_order_distance_limit_m';
  static const _kDefaultExportFormat = 'default_export_format';
  static const _kDefaultImportOverwrite = 'default_import_overwrite';

  static const List<String> kDefaultPinnedTools = [
    'elevation_calc',
    'leveling4',
    'traverse',
    'projection',
    'earthwork',
  ];

  static const List<String> kValidHeaderActions = [
    'import',
    'export',
    'point_names',
    'sample',
    'clear',
  ];

  static const List<String> kDefaultPinnedHeaderActions = [
    'import',
    'export',
    'clear',
  ];

  ThemeMode _themeMode = ThemeMode.system;
  AppLanguage _language = AppLanguage.system;
  AngleInputMode _angleMode = AngleInputMode.dmsCompact;
  LengthUnit _lengthUnit = LengthUnit.meter;
  int _coordDigits = 3;
  int _angleSecDigits = 1;
  bool _haptic = true;
  final _recentTool = ValueNotifier<(String?, String?)>((null, null));
  bool _sidebarCollapsed = true;
  WorkspaceCoordinatePreset _workspaceCoordinatePreset =
      WorkspaceCoordinatePreset.cgcs2000ThreeDegree;
  bool _portraitGlassNav = false;
  bool _skipStartupAnimation = false;

  UiStyle _uiStyle = UiStyle.classic;

  bool? _glassNav;

  /// 是否启用莫奈取色（用种子色生成整套 tonal 调色板）。
  bool _monet = false;
  MonetSeed _monetSeed = MonetSeed.auto;
  List<String> _pinnedTools = List<String>.of(kDefaultPinnedTools);
  bool _keepScreenOn = false;
  List<String> _pinnedHeaderActions =
      List<String>.of(kDefaultPinnedHeaderActions);
  double _defaultFourOrderDistanceLimitM = 5.0;
  ExportFormat _defaultExportFormat = ExportFormat.xlsx;
  bool _defaultImportOverwrite = false;

  ThemeMode get themeMode => _themeMode;
  AppLanguage get language => _language;
  AngleInputMode get angleMode => _angleMode;

  /// 角度输入方式的中文标签，供界面直接显示。
  String get angleModeLabel => switch (_angleMode) {
        AngleInputMode.dmsCompact => '度分秒 (度/分/秒)',
        AngleInputMode.decimalDegrees => '十进制度',
        AngleInputMode.radians => '弧度',
      };

  /// 角度输入方式的短标签（胶囊/徽标用，避免窄屏被长标签撑爆）。
  String get angleModeShortLabel => switch (_angleMode) {
        AngleInputMode.dmsCompact => '度分秒',
        AngleInputMode.decimalDegrees => '十进制',
        AngleInputMode.radians => '弧度',
      };

  /// 当前长度/坐标输入量级。
  LengthUnit get lengthUnit => _lengthUnit;
  String get lengthUnitLabel => '${_lengthUnit.label} (${_lengthUnit.symbol})';
  String get lengthUnitShortLabel =>
      '${_lengthUnit.label} ${_lengthUnit.symbol}';

  /// 坐标与长度的显示小数位。
  int get coordDigits => _coordDigits;

  /// 角度秒的显示小数位。
  int get angleSecDigits => _angleSecDigits;

  bool get haptic => _haptic;
  String? get lastTool => _recentTool.value.$1;
  String? get lastDraftId => _recentTool.value.$2;
  ValueListenable<(String?, String?)> get recentTool => _recentTool;
  bool get sidebarCollapsed => _sidebarCollapsed;
  WorkspaceCoordinatePreset get workspaceCoordinatePreset =>
      _workspaceCoordinatePreset;
  bool get portraitGlassNav => _portraitGlassNav;
  bool get skipStartupAnimation => _skipStartupAnimation;

  /// 当前界面风格。
  UiStyle get uiStyle => _uiStyle;

  /// 宽屏侧栏默认使用实色，窄屏默认使用悬浮液态玻璃。
  bool get glassNav => _glassNav ?? false;
  bool get floatingGlassNav => _glassNav ?? true;

  /// 莫奈取色开关与种子来源。
  bool get monet => _monet;
  MonetSeed get monetSeed => _monetSeed;

  /// 首页「常用工具」固定列表。
  List<String> get pinnedTools => List.unmodifiable(_pinnedTools);
  List<String> get pinnedToolIds => pinnedTools;
  bool isPinned(String toolId) => _pinnedTools.contains(toolId);

  /// 外业保持屏幕常亮。
  bool get keepScreenOn => _keepScreenOn;

  /// 顶栏快捷动作（1–3 个）。
  List<String> get pinnedHeaderActions =>
      List.unmodifiable(_pinnedHeaderActions);

  /// 新建四等水准草稿时的默认单站视距差限差（5 m 或 3 m）。
  double get defaultFourOrderDistanceLimitM => _defaultFourOrderDistanceLimitM;

  /// 默认导出格式。
  ExportFormat get defaultExportFormat => _defaultExportFormat;

  /// 智能导入默认写入方式（false = 追加，true = 覆盖）。
  bool get defaultImportOverwrite => _defaultImportOverwrite;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final t = p.getString(_kTheme);
    _language = AppLanguage.fromPreference(p.getString(_kLanguage));
    _themeMode = switch (t) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => ThemeMode.system,
    };
    _angleMode = switch (p.getString(_kAngle)) {
      'decimal' => AngleInputMode.decimalDegrees,
      'rad' => AngleInputMode.radians,
      _ => AngleInputMode.dmsCompact,
    };
    _lengthUnit = LengthUnit.parse(p.getString(_kLengthUnit));
    _coordDigits = p.getInt(_kCoordDigits) ?? 3;
    _angleSecDigits = p.getInt(_kAngleDigits) ?? 1;
    _haptic = p.getBool(_kHaptic) ?? true;
    _recentTool.value = (p.getString(_kLastTool), p.getString(_kLastDraft));
    _sidebarCollapsed = p.getBool(_kSidebar) ?? true;
    final preset = p.getString(_kWorkspaceCoordinatePreset);
    _workspaceCoordinatePreset = WorkspaceCoordinatePreset.values
            .where((value) => value.name == preset)
            .firstOrNull ??
        (p.getString(_kWorkspaceEllipsoid) == 'WGS84'
            ? WorkspaceCoordinatePreset.wgs84
            : WorkspaceCoordinatePreset.cgcs2000ThreeDegree);
    _portraitGlassNav = p.getBool(_kPortraitGlassNav) ?? false;
    _skipStartupAnimation = p.getBool(_kSkipStartupAnimation) ?? false;
    _uiStyle = UiStyle.parse(p.getString(_kUiStyle));
    _glassNav = p.getBool(_kGlassNav);
    _monet = p.getBool(_kMonet) ?? false;
    _monetSeed = MonetSeed.parse(p.getString(_kMonetSeed));
    final pinned = p.getStringList(_kPinnedTools);
    _pinnedTools = List<String>.of(pinned ?? kDefaultPinnedTools);
    _keepScreenOn = p.getBool(_kKeepScreenOn) ?? false;
    _pinnedHeaderActions =
        _sanitizePinnedHeaderActions(p.getStringList(_kPinnedHeaderActions));
    _defaultFourOrderDistanceLimitM =
        p.getDouble(_kDefaultFourOrderDistanceLimitM) == 3.0 ? 3.0 : 5.0;
    final rawFormat = p.getString(_kDefaultExportFormat);
    _defaultExportFormat = ExportFormat.values
            .where((v) => v.name == rawFormat)
            .firstOrNull ??
        ExportFormat.xlsx;
    _defaultImportOverwrite = p.getBool(_kDefaultImportOverwrite) ?? false;
    notifyListeners();
    if (_keepScreenOn) {
      unawaited(NativeWindowBridge.setKeepScreenOn(true));
    }
  }

  Future<void> _persist(Future<void> Function(SharedPreferences) fn) async {
    final p = await SharedPreferences.getInstance();
    await fn(p);
  }

  Future<void> setSkipStartupAnimation(bool value) async {
    if (_skipStartupAnimation == value) return;
    _skipStartupAnimation = value;
    notifyListeners();
    await _persist((p) => p.setBool(_kSkipStartupAnimation, value));
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    await _persist((p) => p.setString(_kTheme, mode.name));
  }

  Future<void> setAngleMode(AngleInputMode mode) async {
    if (_angleMode == mode) return;
    _angleMode = mode;
    notifyListeners();
    await _persist(
      (p) => p.setString(
        _kAngle,
        switch (mode) {
          AngleInputMode.dmsCompact => 'dms',
          AngleInputMode.decimalDegrees => 'decimal',
          AngleInputMode.radians => 'rad',
        },
      ),
    );
  }

  Future<void> setLengthUnit(LengthUnit unit) async {
    if (_lengthUnit == unit) return;
    _lengthUnit = unit;
    notifyListeners();
    await _persist((p) => p.setString(_kLengthUnit, unit.symbol));
  }

  Future<void> setCoordDigits(int digits) async {
    if (_coordDigits == digits) return;
    _coordDigits = digits.clamp(0, 6);
    notifyListeners();
    await _persist((p) => p.setInt(_kCoordDigits, _coordDigits));
  }

  Future<void> setAngleSecDigits(int digits) async {
    if (_angleSecDigits == digits) return;
    _angleSecDigits = digits.clamp(0, 3);
    notifyListeners();
    await _persist((p) => p.setInt(_kAngleDigits, _angleSecDigits));
  }

  Future<void> setHaptic(bool value) async {
    if (_haptic == value) return;
    _haptic = value;
    notifyListeners();
    await _persist((p) => p.setBool(_kHaptic, value));
  }

  Future<void> setUiStyle(UiStyle style) async {
    if (_uiStyle == style) return;
    _uiStyle = style;
    notifyListeners();
    await _persist((p) => p.setString(_kUiStyle, style.name));
  }

  Future<void> setLanguage(AppLanguage value) async {
    if (_language == value) return;
    _language = value;
    notifyListeners();
    await _persist((p) => p.setString(_kLanguage, value.name));
  }

  Future<void> setGlassNav(bool value) async {
    if (_glassNav == value) return;
    _glassNav = value;
    notifyListeners();
    await _persist((p) => p.setBool(_kGlassNav, value));
  }

  Future<void> setMonet(bool value) async {
    if (_monet == value) return;
    _monet = value;
    notifyListeners();
    await _persist((p) => p.setBool(_kMonet, value));
  }

  Future<void> setMonetSeed(MonetSeed seed) async {
    if (_monetSeed == seed) return;
    _monetSeed = seed;
    notifyListeners();
    await _persist((p) => p.setString(_kMonetSeed, seed.name));
  }

  Future<void> setLastTool(String key, {String? draftId}) async {
    if (_recentTool.value == (key, draftId)) return;
    _recentTool.value = (key, draftId);
    await _persist((p) async {
      await p.setString(_kLastTool, key);
      if (draftId == null) {
        await p.remove(_kLastDraft);
      } else {
        await p.setString(_kLastDraft, draftId);
      }
    });
  }

  @override
  void dispose() {
    _recentTool.dispose();
    super.dispose();
  }

  Future<void> setSidebarCollapsed(bool collapsed) async {
    _sidebarCollapsed = collapsed;
    notifyListeners();
    await _persist((p) => p.setBool(_kSidebar, collapsed));
  }

  Future<void> setWorkspaceCoordinatePreset(
      WorkspaceCoordinatePreset preset) async {
    if (_workspaceCoordinatePreset == preset) return;
    _workspaceCoordinatePreset = preset;
    notifyListeners();
    await _persist(
        (p) => p.setString(_kWorkspaceCoordinatePreset, preset.name));
  }

  Future<void> setPortraitGlassNav(bool enabled) async {
    if (_portraitGlassNav == enabled) return;
    _portraitGlassNav = enabled;
    notifyListeners();
    await _persist((p) => p.setBool(_kPortraitGlassNav, enabled));
  }

  /// 切换首页「常用工具」固定状态（至少保留 1 个工具）。
  Future<void> togglePinnedTool(String toolId) => setPinnedToolIds([
        for (final id in _pinnedTools)
          if (id != toolId) id,
        if (!isPinned(toolId)) toolId,
      ]);

  Future<void> setPinnedToolIds(List<String> ids) async {
    final next = ids.where((id) => id.isNotEmpty).toSet().toList();
    _pinnedTools = next;
    notifyListeners();
    await _persist((p) => p.setStringList(_kPinnedTools, next));
  }

  /// 恢复默认「常用工具」列表。
  Future<void> resetPinnedTools() => setPinnedToolIds(kDefaultPinnedTools);

  static List<String> _sanitizePinnedHeaderActions(List<String>? raw) {
    if (raw == null || raw.isEmpty) {
      return List<String>.of(kDefaultPinnedHeaderActions);
    }
    final valid = <String>[];
    for (final id in raw) {
      if (kValidHeaderActions.contains(id) && !valid.contains(id)) {
        valid.add(id);
        if (valid.length == 3) break;
      }
    }
    if (valid.isEmpty) {
      return List<String>.of(kDefaultPinnedHeaderActions);
    }
    return valid;
  }

  /// 设置外业保持屏幕常亮并通知原生窗口。
  Future<void> setKeepScreenOn(bool value) async {
    if (_keepScreenOn == value) return;
    _keepScreenOn = value;
    notifyListeners();
    await NativeWindowBridge.setKeepScreenOn(value);
    await _persist((p) => p.setBool(_kKeepScreenOn, value));
  }

  /// 设置顶栏快捷动作（1–3 个去重有效 ID）。
  Future<void> setPinnedHeaderActions(List<String> ids) async {
    final next = _sanitizePinnedHeaderActions(ids);
    if (_pinnedHeaderActions.length == next.length &&
        List.generate(next.length, (i) => _pinnedHeaderActions[i] == next[i])
            .every((e) => e)) {
      return;
    }
    _pinnedHeaderActions = next;
    notifyListeners();
    await _persist((p) => p.setStringList(_kPinnedHeaderActions, next));
  }

  /// 恢复默认顶栏快捷动作。
  Future<void> resetPinnedHeaderActions() =>
      setPinnedHeaderActions(kDefaultPinnedHeaderActions);

  /// 恢复默认录入与显示参数（米制 · 度分秒 · 坐标 3 位 · 秒 1 位）。
  Future<void> resetInputDefaults() async {
    _angleMode = AngleInputMode.dmsCompact;
    _lengthUnit = LengthUnit.meter;
    _coordDigits = 3;
    _angleSecDigits = 1;
    notifyListeners();
    await _persist((p) async {
      await p.setString(_kAngle, 'dms');
      await p.setString(_kLengthUnit, LengthUnit.meter.symbol);
      await p.setInt(_kCoordDigits, _coordDigits);
      await p.setInt(_kAngleDigits, _angleSecDigits);
    });
  }

  /// 设置默认四等水准单站视距差限差（仅允许 5.0 m 或 3.0 m）。
  Future<void> setDefaultFourOrderDistanceLimitM(double value) async {
    final normalized = value == 3.0 ? 3.0 : 5.0;
    if (_defaultFourOrderDistanceLimitM == normalized) return;
    _defaultFourOrderDistanceLimitM = normalized;
    notifyListeners();
    await _persist(
        (p) => p.setDouble(_kDefaultFourOrderDistanceLimitM, normalized));
  }

  /// 设置默认导出格式。
  Future<void> setDefaultExportFormat(ExportFormat format) async {
    if (_defaultExportFormat == format) return;
    _defaultExportFormat = format;
    notifyListeners();
    await _persist((p) => p.setString(_kDefaultExportFormat, format.name));
  }

  /// 设置智能导入默认写入方式（true 为覆盖，false 为追加）。
  Future<void> setDefaultImportOverwrite(bool value) async {
    if (_defaultImportOverwrite == value) return;
    _defaultImportOverwrite = value;
    notifyListeners();
    await _persist((p) => p.setBool(_kDefaultImportOverwrite, value));
  }
}

/// 把 [AppSettings] 注入 widget 树。
class SettingsScope extends InheritedNotifier<AppSettings> {
  const SettingsScope({
    super.key,
    required AppSettings settings,
    required super.child,
  }) : super(notifier: settings);

  static AppSettings of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<SettingsScope>();
    assert(scope != null, 'SettingsScope 未挂载');
    return scope!.notifier!;
  }

  /// 可选订阅：未挂载 [SettingsScope] 时返回 null。
  static AppSettings? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsScope>()?.notifier;

  /// 不订阅变更（放在 initState / 回调里用）。
  static AppSettings read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<SettingsScope>();
    assert(scope != null, 'SettingsScope 未挂载');
    return scope!.notifier!;
  }
}
