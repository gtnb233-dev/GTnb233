import 'dart:async' show unawaited;
import 'dart:convert' show jsonDecode, jsonEncode;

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

/// 国家高程基准预设（对齐测绘地理信息标准网 csms.org.cn 常用工程高程基准）。
enum SurveyHeightDatumPreset {
  national1985('1985 国家高程基准'),
  huanghai1956('1956 黄海高程系'),
  ellipsoidal('CGCS2000 大地高'),
  local('独立假设高程基准');

  const SurveyHeightDatumPreset(this.label);
  final String label;

  static SurveyHeightDatumPreset parse(String? raw) =>
      SurveyHeightDatumPreset.values
          .where((v) => v.name == raw || v.label == raw)
          .firstOrNull ??
      SurveyHeightDatumPreset.national1985;
}

/// 工具库排序模式。
enum ToolSortMode {
  frequency('使用频率', '频率'),
  defaultCategory('默认分类', '分类'),
  recent('最近使用', '最近'),
  custom('自定义排序', '自定义');

  const ToolSortMode(this.label, this.shortLabel);

  final String label;
  final String shortLabel;

  static ToolSortMode parse(String? raw) => switch (raw) {
        'defaultCategory' || 'default' => ToolSortMode.defaultCategory,
        'recent' => ToolSortMode.recent,
        'custom' => ToolSortMode.custom,
        _ => ToolSortMode.frequency,
      };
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
  static const _kSidebarAutoCollapse = 'sidebar_auto_collapse';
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
  static const _kDesktopPinnedHeaderActions = 'desktop_pinned_header_actions';
  static const _kDefaultFourOrderDistanceLimitM =
      'default_four_order_distance_limit_m';
  static const _kDefaultExportFormat = 'default_export_format';
  static const _kDefaultImportOverwrite = 'default_import_overwrite';
  static const _kToolSortMode = 'tool_sort_mode';
  static const _kToolUsageCounts = 'tool_usage_counts';
  static const _kToolLastUsedMs = 'tool_last_used_ms';
  static const _kCustomToolOrder = 'custom_tool_order';
  static const _kSurveyHalfToEven = 'survey_half_to_even';
  static const _kHeightDatumPreset = 'height_datum_preset';
  static const _kSurveyProjectName = 'survey_project_name';
  static const _kSurveyInstrument = 'survey_instrument';
  static const _kSurveyObserver = 'survey_observer';
  static const _kSurveyChecker = 'survey_checker';
  static const _kSurveyDate = 'survey_date';

  static const List<String> kDefaultPinnedTools = [
    'elevation_calc',
    'leveling4',
    'traverse',
    'intersection',
  ];

  static const List<String> kValidHeaderActions = [
    'import',
    'export',
    'point_names',
    'sample',
    'clear',
    'save_snapshot',
    'snapshot_diff',
  ];

  static const List<String> kMobileValidHeaderActions = [
    'import',
    'export',
    'point_names',
    'sample',
    'clear',
  ];

  static const List<String> kDesktopValidHeaderActions = [
    'sample',
    'clear',
    'point_names',
    'save_snapshot',
    'snapshot_diff',
  ];

  static const List<String> kDefaultPinnedHeaderActions = [
    'import',
    'export',
    'clear',
  ];

  static const List<String> kDefaultDesktopPinnedHeaderActions = [
    'sample',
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
  final _sidebarCollapsed = ValueNotifier(true);
  final _toolUsage = ValueNotifier(0);
  final _toolOrder = ValueNotifier(0);
  late final Listenable toolCatalog = Listenable.merge([_toolUsage, _toolOrder]);
  Listenable get toolUsage => _toolUsage;
  Listenable get sidebarVisibility => _sidebarCollapsed;
  bool _sidebarAutoCollapse = false;
  WorkspaceCoordinatePreset _workspaceCoordinatePreset =
      WorkspaceCoordinatePreset.cgcs2000ThreeDegree;
  bool _portraitGlassNav = false;
  bool _skipStartupAnimation = false;
  bool _highRefreshRate = true;
  bool _showFpsOverlay = false;

  UiStyle _uiStyle = UiStyle.classic;

  bool? _glassNav;

  /// 是否启用莫奈取色（用种子色生成整套 tonal 调色板）。
  bool _monet = false;
  MonetSeed _monetSeed = MonetSeed.auto;
  List<String> _pinnedTools = List<String>.of(kDefaultPinnedTools);
  bool _keepScreenOn = false;
  List<String> _pinnedHeaderActions =
      List<String>.of(kDefaultPinnedHeaderActions);
  List<String> _desktopPinnedHeaderActions =
      List<String>.of(kDefaultDesktopPinnedHeaderActions);
  double _defaultFourOrderDistanceLimitM = 5.0;
  ExportFormat _defaultExportFormat = ExportFormat.xlsx;
  bool _defaultImportOverwrite = false;
  ToolSortMode _toolSortMode = ToolSortMode.frequency;
  Map<String, int> _toolUsageCounts = <String, int>{};
  Map<String, int> _toolLastUsedMs = <String, int>{};
  List<String> _customToolOrder = <String>[];
  bool _surveyHalfToEvenRounding = true;
  SurveyHeightDatumPreset _heightDatumPreset =
      SurveyHeightDatumPreset.national1985;
  String _surveyProjectName = '';
  String _surveyInstrument = '';
  String _surveyObserver = '';
  String _surveyChecker = '';
  String _surveyDate = '';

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
  bool get sidebarCollapsed => _sidebarCollapsed.value;
  bool get sidebarAutoCollapse => _sidebarAutoCollapse;
  WorkspaceCoordinatePreset get workspaceCoordinatePreset =>
      _workspaceCoordinatePreset;
  bool get portraitGlassNav => _portraitGlassNav;
  bool get skipStartupAnimation => _skipStartupAnimation;
  bool get highRefreshRate => _highRefreshRate;
  bool get showFpsOverlay => _showFpsOverlay;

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

  /// 顶栏快捷动作（移动端 1–3 个）。
  List<String> get pinnedHeaderActions =>
      List.unmodifiable(_pinnedHeaderActions);

  /// 桌面端页内快捷动作（1–3 个，不含已在窗口顶栏的导入/导出）。
  List<String> get desktopPinnedHeaderActions =>
      List.unmodifiable(_desktopPinnedHeaderActions);

  /// 新建四等水准草稿时的默认单站视距差限差（5 m 或 3 m）。
  double get defaultFourOrderDistanceLimitM => _defaultFourOrderDistanceLimitM;

  /// 默认导出格式。
  ExportFormat get defaultExportFormat => _defaultExportFormat;

  /// 智能导入默认写入方式（false = 追加，true = 覆盖）。
  bool get defaultImportOverwrite => _defaultImportOverwrite;

  /// 工具库排序方式。
  ToolSortMode get toolSortMode => _toolSortMode;

  /// 工具使用频次、最近使用时间戳及自定义顺序。
  Map<String, int> get toolUsageCounts => Map.unmodifiable(_toolUsageCounts);
  Map<String, int> get toolLastUsedMs => Map.unmodifiable(_toolLastUsedMs);
  List<String> get customToolOrder => List.unmodifiable(_customToolOrder);
  int toolUsageCount(String toolId) => _toolUsageCounts[toolId] ?? 0;
  int toolLastUsedEpoch(String toolId) => _toolLastUsedMs[toolId] ?? 0;

  /// GB/T 8170 四舍六入五成双修约开关（默认开启）。
  bool get surveyHalfToEvenRounding => _surveyHalfToEvenRounding;

  /// 高程基准预设（默认 1985 国家高程基准）。
  SurveyHeightDatumPreset get heightDatumPreset => _heightDatumPreset;

  /// 标准测绘成果表头元数据（跨工具页共享记忆并随导出写入）。
  String get surveyProjectName => _surveyProjectName;
  String get surveyInstrument => _surveyInstrument;
  String get surveyObserver => _surveyObserver;
  String get surveyChecker => _surveyChecker;
  String get surveyDate => _surveyDate;

  bool get hasSurveyHeaderMetadata =>
      _surveyProjectName.trim().isNotEmpty ||
      _surveyInstrument.trim().isNotEmpty ||
      _surveyObserver.trim().isNotEmpty ||
      _surveyChecker.trim().isNotEmpty ||
      _surveyDate.trim().isNotEmpty;

  /// 将标准测绘表头元数据与基准修约说明附加到导出的 [SheetTable]。
  SheetTable decorateExportTable(
    SheetTable table,
    String Function(String) tr,
  ) {
    final metaParts = <String>[
      if (_surveyProjectName.trim().isNotEmpty)
        '${tr('工程名称')}: ${_surveyProjectName.trim()}',
      if (_surveyInstrument.trim().isNotEmpty)
        '${tr('仪器型号')}: ${_surveyInstrument.trim()}',
      if (_surveyObserver.trim().isNotEmpty)
        '${tr('观测')}: ${_surveyObserver.trim()}',
      if (_surveyChecker.trim().isNotEmpty)
        '${tr('校核')}: ${_surveyChecker.trim()}',
      if (_surveyDate.trim().isNotEmpty)
        '${tr('日期')}: ${_surveyDate.trim()}',
    ];
    final datumLine =
        '${tr('测绘基准')}: ${tr(_workspaceCoordinatePreset.label)} · '
        '${tr(_heightDatumPreset.label)} · '
        '${tr(_surveyHalfToEvenRounding ? '四舍六入五成双 (GB/T 8170)' : '常规四舍五入')}';
    return SheetTable(
      title: table.title,
      rows: [
        if (metaParts.isNotEmpty) <String>[metaParts.join('  |  ')],
        ...table.rows,
      ],
      notes: [
        ...table.notes,
        if (metaParts.isNotEmpty) metaParts.join('  |  '),
        datumLine,
      ],
      toolId: table.toolId,
      xlsxBuilder: table.xlsxBuilder,
      formSheetsBuilder: table.formSheetsBuilder,
    );
  }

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
    _sidebarCollapsed.value = p.getBool(_kSidebar) ?? true;
    _sidebarAutoCollapse = p.getBool(_kSidebarAutoCollapse) ?? false;
    final preset = p.getString(_kWorkspaceCoordinatePreset);
    _workspaceCoordinatePreset = WorkspaceCoordinatePreset.values
            .where((value) => value.name == preset)
            .firstOrNull ??
        (p.getString(_kWorkspaceEllipsoid) == 'WGS84'
            ? WorkspaceCoordinatePreset.wgs84
            : WorkspaceCoordinatePreset.cgcs2000ThreeDegree);
    _portraitGlassNav = p.getBool(_kPortraitGlassNav) ?? false;
    _skipStartupAnimation = p.getBool(_kSkipStartupAnimation) ?? false;
    _highRefreshRate = p.getBool('high_refresh_rate') ?? true;
    _showFpsOverlay = p.getBool('show_fps_overlay') ?? false;
    _uiStyle = UiStyle.parse(p.getString(_kUiStyle));
    _glassNav = p.getBool(_kGlassNav);
    _monet = p.getBool(_kMonet) ?? false;
    _monetSeed = MonetSeed.parse(p.getString(_kMonetSeed));
    final pinned = p.getStringList(_kPinnedTools);
    _pinnedTools = (pinned ?? kDefaultPinnedTools)
        .map((id) => id == 'formula' ? 'elevation_calc' : id)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    _toolSortMode = ToolSortMode.parse(p.getString(_kToolSortMode));
    _toolUsageCounts = _decodeIntMap(p.getString(_kToolUsageCounts));
    _toolLastUsedMs = _decodeIntMap(p.getString(_kToolLastUsedMs));
    _customToolOrder = (p.getStringList(_kCustomToolOrder) ?? const <String>[])
        .map((id) => id == 'formula' ? 'elevation_calc' : id)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    _keepScreenOn = p.getBool(_kKeepScreenOn) ?? false;
    _pinnedHeaderActions =
        _sanitizePinnedHeaderActions(_readStringList(p, _kPinnedHeaderActions));
    _desktopPinnedHeaderActions = _sanitizeHeaderActionList(
      _readStringList(p, _kDesktopPinnedHeaderActions),
      allowed: kDesktopValidHeaderActions,
      fallback: kDefaultDesktopPinnedHeaderActions,
    );
    _defaultFourOrderDistanceLimitM =
        p.getDouble(_kDefaultFourOrderDistanceLimitM) == 3.0 ? 3.0 : 5.0;
    final rawFormat = p.getString(_kDefaultExportFormat);
    _defaultExportFormat = ExportFormat.values
            .where((v) => v.name == rawFormat)
            .firstOrNull ??
        ExportFormat.xlsx;
    _defaultImportOverwrite = p.getBool(_kDefaultImportOverwrite) ?? false;
    _surveyHalfToEvenRounding = p.getBool(_kSurveyHalfToEven) ?? true;
    useSurveyRoundHalfToEven = _surveyHalfToEvenRounding;
    _heightDatumPreset =
        SurveyHeightDatumPreset.parse(p.getString(_kHeightDatumPreset));
    _surveyProjectName = p.getString(_kSurveyProjectName) ?? '';
    _surveyInstrument = p.getString(_kSurveyInstrument) ?? '';
    _surveyObserver = p.getString(_kSurveyObserver) ?? '';
    _surveyChecker = p.getString(_kSurveyChecker) ?? '';
    _surveyDate = p.getString(_kSurveyDate) ?? '';
    notifyListeners();
    if (_keepScreenOn) {
      unawaited(NativeWindowBridge.setKeepScreenOn(true));
    }
  }

  Future<void> _writes = Future<void>.value();

  static List<String>? _readStringList(SharedPreferences p, String key) {
    final raw = p.get(key);
    if (raw is List) {
      return [
        for (final item in raw)
          if (item is String) item,
      ];
    }
    return null;
  }

  Future<void> _persist(Future<void> Function(SharedPreferences) fn) {
    final pending = _writes.then((_) async {
      final p = await SharedPreferences.getInstance();
      await fn(p);
    });
    _writes = pending.catchError((Object error, StackTrace stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Survey GT settings',
        context: ErrorDescription('persisting AppSettings'),
      ));
    });
    return _writes;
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

  Future<void> setHighRefreshRate(bool value) async {
    if (_highRefreshRate == value) return;
    _highRefreshRate = value;
    notifyListeners();
    await _persist((p) => p.setBool('high_refresh_rate', value));
  }

  Future<void> setShowFpsOverlay(bool value) async {
    if (_showFpsOverlay == value) return;
    _showFpsOverlay = value;
    notifyListeners();
    await _persist((p) => p.setBool('show_fps_overlay', value));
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

  static Map<String, int> _decodeIntMap(String? raw) {
    if (raw == null || raw.isEmpty) return <String, int>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, int>{};
      final result = <String, int>{};
      for (final entry in decoded.entries) {
        final key = entry.key.toString() == 'formula'
            ? 'elevation_calc'
            : entry.key.toString();
        final value = entry.value;
        if (value is num && value.toInt() > 0) {
          result[key] = (result[key] ?? 0) + value.toInt();
        }
      }
      return result;
    } on FormatException catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Survey GT settings',
        context: ErrorDescription('decoding tool usage map'),
      ));
      return <String, int>{};
    }
  }

  Future<void> setLastTool(String key, {String? draftId}) async {
    final normalized = key == 'formula' ? 'elevation_calc' : key;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _toolUsageCounts[normalized] = (_toolUsageCounts[normalized] ?? 0) + 1;
    _toolLastUsedMs[normalized] = nowMs;
    // 重复打开同一工具也要更新频次，但不广播到缓存中的测量表单。
    _recentTool.value = (normalized, draftId);
    _toolUsage.value++;
    await _persist((p) async {
      await p.setString(_kLastTool, normalized);
      if (draftId == null) {
        await p.remove(_kLastDraft);
      } else {
        await p.setString(_kLastDraft, draftId);
      }
      await p.setString(_kToolUsageCounts, jsonEncode(_toolUsageCounts));
      await p.setString(_kToolLastUsedMs, jsonEncode(_toolLastUsedMs));
    });
  }

  Future<void> setToolSortMode(ToolSortMode mode) async {
    if (_toolSortMode == mode) return;
    _toolSortMode = mode;
    _toolOrder.value++;
    await _persist((p) => p.setString(_kToolSortMode, mode.name));
  }

  Future<void> setCustomToolOrder(List<String> ids) async {
    final next = ids.where((id) => id.isNotEmpty).toSet().toList();
    _customToolOrder = next;
    _toolOrder.value++;
    await _persist((p) => p.setStringList(_kCustomToolOrder, next));
  }

  Future<void> movePinnedTool(String toolId, int delta) async {
    final idx = _pinnedTools.indexOf(toolId);
    if (idx < 0) return;
    final target = (idx + delta).clamp(0, _pinnedTools.length - 1);
    if (target == idx) return;
    final next = List<String>.of(_pinnedTools);
    final item = next.removeAt(idx);
    next.insert(target, item);
    await setPinnedToolIds(next);
  }

  Future<void> movePinnedToolToTop(String toolId) async {
    final idx = _pinnedTools.indexOf(toolId);
    if (idx <= 0) return;
    final next = List<String>.of(_pinnedTools);
    final item = next.removeAt(idx);
    next.insert(0, item);
    await setPinnedToolIds(next);
  }

  Future<void> moveCustomTool(
      String toolId, int delta, List<String> allToolIds) async {
    final order = _ensureCustomOrder(allToolIds);
    final idx = order.indexOf(toolId);
    if (idx < 0) return;
    final target = (idx + delta).clamp(0, order.length - 1);
    if (target == idx) return;
    final item = order.removeAt(idx);
    order.insert(target, item);
    await setCustomToolOrder(order);
  }

  Future<void> moveCustomToolToTop(
      String toolId, List<String> allToolIds) async {
    final order = _ensureCustomOrder(allToolIds);
    final idx = order.indexOf(toolId);
    if (idx <= 0) return;
    final item = order.removeAt(idx);
    order.insert(0, item);
    await setCustomToolOrder(order);
  }

  List<String> _ensureCustomOrder(List<String> allToolIds) {
    final order = <String>[
      for (final id in _customToolOrder)
        if (allToolIds.contains(id)) id,
      for (final id in allToolIds)
        if (!_customToolOrder.contains(id)) id,
    ];
    return order;
  }

  @override
  void dispose() {
    _recentTool.dispose();
    _toolUsage.dispose();
    _toolOrder.dispose();
    _sidebarCollapsed.dispose();
    super.dispose();
  }

  Future<void> setSidebarCollapsed(bool collapsed) async {
    if (sidebarCollapsed == collapsed) return;
    _sidebarCollapsed.value = collapsed;
    await _persist((p) => p.setBool(_kSidebar, collapsed));
  }

  Future<void> setSidebarAutoCollapse(bool enabled) async {
    if (_sidebarAutoCollapse == enabled) return;
    _sidebarAutoCollapse = enabled;
    notifyListeners();
    await _persist((p) => p.setBool(_kSidebarAutoCollapse, enabled));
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

  static List<String> _sanitizeHeaderActionList(
    List<String>? raw, {
    required List<String> allowed,
    required List<String> fallback,
  }) {
    if (raw == null || raw.isEmpty) {
      return List<String>.of(fallback);
    }
    final valid = <String>[];
    for (final id in raw) {
      if (allowed.contains(id) && !valid.contains(id)) {
        valid.add(id);
        if (valid.length == 3) break;
      }
    }
    if (valid.isEmpty) {
      return List<String>.of(fallback);
    }
    return valid;
  }

  static List<String> _sanitizePinnedHeaderActions(List<String>? raw) =>
      _sanitizeHeaderActionList(
        raw,
        allowed: kMobileValidHeaderActions,
        fallback: kDefaultPinnedHeaderActions,
      );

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

  /// 设置桌面端页内快捷动作（1–3 个去重有效桌面动作 ID）。
  Future<void> setDesktopPinnedHeaderActions(List<String> ids) async {
    final next = _sanitizeHeaderActionList(
      ids,
      allowed: kDesktopValidHeaderActions,
      fallback: kDefaultDesktopPinnedHeaderActions,
    );
    if (_desktopPinnedHeaderActions.length == next.length &&
        List.generate(
          next.length,
          (i) => _desktopPinnedHeaderActions[i] == next[i],
        ).every((e) => e)) {
      return;
    }
    _desktopPinnedHeaderActions = next;
    notifyListeners();
    await _persist((p) => p.setStringList(_kDesktopPinnedHeaderActions, next));
  }

  /// 恢复默认顶栏快捷动作。
  Future<void> resetPinnedHeaderActions() =>
      setPinnedHeaderActions(kDefaultPinnedHeaderActions);

  /// 恢复桌面端默认页内快捷动作。
  Future<void> resetDesktopPinnedHeaderActions() =>
      setDesktopPinnedHeaderActions(kDefaultDesktopPinnedHeaderActions);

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

  /// 切换 GB/T 8170 四舍六入五成双修约开关。
  Future<void> setSurveyHalfToEvenRounding(bool value) async {
    if (_surveyHalfToEvenRounding == value &&
        useSurveyRoundHalfToEven == value) {
      return;
    }
    _surveyHalfToEvenRounding = value;
    useSurveyRoundHalfToEven = value;
    notifyListeners();
    await _persist((p) => p.setBool(_kSurveyHalfToEven, value));
  }

  /// 设置高程基准预设。
  Future<void> setHeightDatumPreset(SurveyHeightDatumPreset preset) async {
    if (_heightDatumPreset == preset) return;
    _heightDatumPreset = preset;
    notifyListeners();
    await _persist((p) => p.setString(_kHeightDatumPreset, preset.name));
  }

  /// 更新测绘表头元数据字段（不触发整树高频重绘，仅在值变化时保存）。
  Future<void> updateSurveyHeader({
    String? projectName,
    String? instrument,
    String? observer,
    String? checker,
    String? date,
  }) async {
    var changed = false;
    if (projectName != null && _surveyProjectName != projectName) {
      _surveyProjectName = projectName;
      changed = true;
    }
    if (instrument != null && _surveyInstrument != instrument) {
      _surveyInstrument = instrument;
      changed = true;
    }
    if (observer != null && _surveyObserver != observer) {
      _surveyObserver = observer;
      changed = true;
    }
    if (checker != null && _surveyChecker != checker) {
      _surveyChecker = checker;
      changed = true;
    }
    if (date != null && _surveyDate != date) {
      _surveyDate = date;
      changed = true;
    }
    if (!changed) return;
    await _persist((p) async {
      if (projectName != null) {
        await p.setString(_kSurveyProjectName, _surveyProjectName);
      }
      if (instrument != null) {
        await p.setString(_kSurveyInstrument, _surveyInstrument);
      }
      if (observer != null) {
        await p.setString(_kSurveyObserver, _surveyObserver);
      }
      if (checker != null) {
        await p.setString(_kSurveyChecker, _surveyChecker);
      }
      if (date != null) {
        await p.setString(_kSurveyDate, _surveyDate);
      }
    });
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

  /// 可选不订阅读取：未挂载 [SettingsScope] 时返回 null。
  static AppSettings? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SettingsScope>()?.notifier;
}
