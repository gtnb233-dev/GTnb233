import 'dart:convert';
import 'elevation_pad.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:survey_core/survey_core.dart';

import '../../../export/export_service.dart';
import '../../../l10n/survey_strings.dart';
import '../../../state/settings.dart';
import '../../../theme/tokens.dart';
import '../../page_scaffold.dart';
import '../../widgets/compact_controls.dart';
import '../../widgets/draft_mixin.dart';
import '../../widgets/page_actions.dart';
import '../../widgets/widgets.dart';

enum _ElevationCalcMode { leveling, trig }

enum _TrigDistanceMode { slope, horizontal }

enum _TrigAngleMode { vertical, zenith }

class _LevelingStationRow {
  _LevelingStationRow({
    String name = '',
    String backSight = '',
    String foreSight = '',
    String directDiff = '',
  })  : name = TextEditingController(text: name),
        backSight = TextEditingController(text: backSight),
        foreSight = TextEditingController(text: foreSight),
        directDiff = TextEditingController(text: directDiff);

  final TextEditingController name;
  final TextEditingController backSight;
  final TextEditingController foreSight;
  final TextEditingController directDiff;

  bool get isBlank =>
      name.text.trim().isEmpty &&
      backSight.text.trim().isEmpty &&
      foreSight.text.trim().isEmpty &&
      directDiff.text.trim().isEmpty;

  Map<String, String> toJson() => <String, String>{
        'name': name.text,
        'a': backSight.text,
        'b': foreSight.text,
        'h': directDiff.text,
      };

  void dispose() {
    name.dispose();
    backSight.dispose();
    foreSight.dispose();
    directDiff.dispose();
  }
}

/// 高程测量计算器：水准高程单站/连续推算 + 三角高程测量（含球气差改正）。
///
/// 水准模式：视线高 H_i = H_A + a、高差 h = a - b（或直接输入 h）、H_B = H_i - b；
/// 三角高程：h = h_0 + i - v + f，球气差 f = (1 - k) / (2R) · D^2（默认 k = 0.14, R = 6371000 m）。
class ElevationCalcPage extends StatefulWidget {
  const ElevationCalcPage({super.key});

  @override
  State<ElevationCalcPage> createState() => _ElevationCalcPageState();
}

class _ElevationCalcPageState extends State<ElevationCalcPage>
    with DraftMixin<ElevationCalcPage> {
  _ElevationCalcMode _mode = _ElevationCalcMode.leveling;
  _TrigDistanceMode _distanceMode = _TrigDistanceMode.slope;
  _TrigAngleMode _angleMode = _TrigAngleMode.vertical;
  bool _applyCurvatureRefraction = true;

  final _padData = TextEditingController();
  ElevationPad _pad = ElevationPad();
  void _savePad() => setState(() => _padData.text = _pad.save());

  // 水准高程输入（默认空白）
  final _levStartName = TextEditingController();
  final _levStartH = TextEditingController();
  final _levRowsJson = TextEditingController();
  final List<_LevelingStationRow> _rows = <_LevelingStationRow>[];

  // 三角高程输入（默认空白）
  final _trigStartH = TextEditingController();
  final _trigDistance = TextEditingController();
  final _trigAngle = TextEditingController();
  final _trigInstrumentH = TextEditingController();
  final _trigTargetH = TextEditingController();
  final _trigK = TextEditingController();
  final _trigRadius = TextEditingController();

  // 状态同步字段
  final _modeCtrl = TextEditingController();
  final _distModeCtrl = TextEditingController();
  final _angleModeCtrl = TextEditingController();
  final _crEnabledCtrl = TextEditingController();

  LevelingElevationChainResult? _levResult;
  TrigElevationResult? _trigResult;
  String? _error;
  bool _syncingRows = false;
  bool _restored = false;

  @override
  String get draftPageId => 'elevation_calc';

  @override
  Map<String, TextEditingController> get draftFields => {
        'keypad': _padData,
        'mode': _modeCtrl,
        'distMode': _distModeCtrl,
        'angleMode': _angleModeCtrl,
        'crEnabled': _crEnabledCtrl,
        'levStartName': _levStartName,
        'levStartH': _levStartH,
        'levRows': _levRowsJson,
        'trigStartH': _trigStartH,
        'trigDistance': _trigDistance,
        'trigAngle': _trigAngle,
        'trigInstrumentH': _trigInstrumentH,
        'trigTargetH': _trigTargetH,
        'trigK': _trigK,
        'trigRadius': _trigRadius,
      };

  @override
  Map<String, String> get draftDefaults => const {};

  @override
  void initState() {
    super.initState();
    _rows.add(_LevelingStationRow());
    _bindRowListeners(_rows.first);
    WidgetsBinding.instance.addPostFrameCallback((_) => _calc());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restored) return;
    _restored = true;
    _restoreFromControllers();
    _calc();
  }

  @override
  void onDraftRestored(Map<String, String> snapshot) {
    _restoreFromControllers();
    _calc();
  }

  void _restoreFromControllers() {
    _pad = ElevationPad.restore(_padData.text);
    if (_modeCtrl.text == 'trig') {
      _mode = _ElevationCalcMode.trig;
    } else if (_modeCtrl.text == 'leveling') {
      _mode = _ElevationCalcMode.leveling;
    }
    if (_distModeCtrl.text == 'horizontal') {
      _distanceMode = _TrigDistanceMode.horizontal;
    } else if (_distModeCtrl.text == 'slope') {
      _distanceMode = _TrigDistanceMode.slope;
    }
    if (_angleModeCtrl.text == 'zenith') {
      _angleMode = _TrigAngleMode.zenith;
    } else if (_angleModeCtrl.text == 'vertical') {
      _angleMode = _TrigAngleMode.vertical;
    }
    if (_crEnabledCtrl.text == 'false') {
      _applyCurvatureRefraction = false;
    } else if (_crEnabledCtrl.text == 'true') {
      _applyCurvatureRefraction = true;
    }
    final rawRows = _levRowsJson.text.trim();
    if (rawRows.isEmpty) {
      _replaceRows([_LevelingStationRow()]);
    } else {
      try {
        final decoded = json.decode(rawRows);
        if (decoded is List && decoded.isNotEmpty) {
          _replaceRows([
            for (final item in decoded)
              if (item is Map)
                _LevelingStationRow(
                  name: item['name']?.toString() ?? '',
                  backSight: item['a']?.toString() ?? '',
                  foreSight: item['b']?.toString() ?? '',
                  directDiff: item['h']?.toString() ?? '',
                ),
          ]);
        } else {
          _replaceRows([_LevelingStationRow()]);
        }
      } catch (_) {
        // 忽略无效草稿行数据
      }
    }
  }

  void _replaceRows(List<_LevelingStationRow> next) {
    for (final r in _rows) {
      r.dispose();
    }
    _rows
      ..clear()
      ..addAll(next.isEmpty ? [_LevelingStationRow()] : next);
    for (final r in _rows) {
      _bindRowListeners(r);
    }
  }

  void _bindRowListeners(_LevelingStationRow row) {
    void onChange() {
      if (_syncingRows) return;
      _serializeRows();
      _calc();
    }

    row.name.addListener(onChange);
    row.backSight.addListener(onChange);
    row.foreSight.addListener(onChange);
    row.directDiff.addListener(onChange);
  }

  void _serializeRows() {
    _syncingRows = true;
    try {
      final hasAny = _rows.any((r) => !r.isBlank);
      _levRowsJson.text =
          hasAny ? json.encode([for (final r in _rows) r.toJson()]) : '';
    } finally {
      _syncingRows = false;
    }
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    _padData.dispose();
    _levStartName.dispose();
    _levStartH.dispose();
    _levRowsJson.dispose();
    _trigStartH.dispose();
    _trigDistance.dispose();
    _trigAngle.dispose();
    _trigInstrumentH.dispose();
    _trigTargetH.dispose();
    _trigK.dispose();
    _trigRadius.dispose();
    _modeCtrl.dispose();
    _distModeCtrl.dispose();
    _angleModeCtrl.dispose();
    _crEnabledCtrl.dispose();
    super.dispose();
  }

  double? _parseNum(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    final v = double.tryParse(t);
    return (v != null && v.isFinite) ? v : null;
  }

  /// 可选数字字段：留空取 [fallback]，若非空但格式非法（如孤立 `-`/`.`）则返回 null 以阻断静默误算。
  double? _parseOptionalNum(TextEditingController c, double fallback) {
    final t = c.text.trim();
    if (t.isEmpty) return fallback;
    final v = double.tryParse(t);
    return (v != null && v.isFinite) ? v : null;
  }

  double? _parseAngleDeg(String text, AngleInputMode mode) {
    final t = text.trim();
    if (t.isEmpty || t == '-' || t == '.' || t == '-.') return null;
    try {
      return parseAngle(t, mode: mode);
    } on FormatException {
      return null;
    }
  }

  bool get _isLevelingBlank =>
      _levStartH.text.trim().isEmpty &&
      _levStartName.text.trim().isEmpty &&
      _rows.every((r) => r.isBlank);

  bool get _isTrigBlank =>
      _trigStartH.text.trim().isEmpty &&
      _trigDistance.text.trim().isEmpty &&
      _trigAngle.text.trim().isEmpty &&
      _trigInstrumentH.text.trim().isEmpty &&
      _trigTargetH.text.trim().isEmpty;

  void _calc() {
    if (!mounted) return;
    final settings = SettingsScope.read(context);
    const u = LengthUnit.meter;
    if (_mode == _ElevationCalcMode.leveling) {
      if (_isLevelingBlank) {
        setState(() {
          _levResult = null;
          _error = null;
        });
        return;
      }
      final hA = _parseNum(_levStartH);
      if (hA == null) {
        setState(() {
          _levResult = null;
          _error = '请填写已知起点高程';
        });
        return;
      }
      final inputs = <LevelingElevationInput>[];
      for (var i = 0; i < _rows.length; i++) {
        final r = _rows[i];
        if (r.isBlank) continue;
        final a = _parseNum(r.backSight);
        final b = _parseNum(r.foreSight);
        final h = _parseNum(r.directDiff);
        final ptName =
            r.name.text.trim().isEmpty ? 'TP${i + 1}' : r.name.text.trim();
        final hasBadA = r.backSight.text.trim().isNotEmpty && a == null;
        final hasBadB = r.foreSight.text.trim().isNotEmpty && b == null;
        final hasBadH = r.directDiff.text.trim().isNotEmpty && h == null;
        if (hasBadA || hasBadB || hasBadH) {
          setState(() {
            _levResult = null;
            _error = '请输入有效数值';
          });
          return;
        }
        if (a != null && b != null) {
          inputs.add(LevelingElevationInput(
            pointName: ptName,
            backSightM: u.toMeters(a),
            foreSightM: u.toMeters(b),
          ));
        } else if (h != null) {
          inputs.add(LevelingElevationInput(
            pointName: ptName,
            directDiffM: u.toMeters(h),
          ));
        } else {
          setState(() {
            _levResult = null;
            _error = '每站请填写后视与前视读数，或直接填写高差';
          });
          return;
        }
      }
      if (inputs.isEmpty) {
        setState(() {
          _levResult = null;
          _error = null;
        });
        return;
      }
      try {
        final res = levelingElevationChain(
          startElevationM: u.toMeters(hA),
          inputs: inputs,
        );
        setState(() {
          _levResult = res;
          _error = null;
        });
      } catch (_) {
        setState(() {
          _levResult = null;
          _error = '水准高程计算失败，请检查输入数值';
        });
      }
    } else {
      if (_isTrigBlank) {
        setState(() {
          _trigResult = null;
          _error = null;
        });
        return;
      }
      final hA = _parseNum(_trigStartH);
      final dist = _parseNum(_trigDistance);
      final degVal = _parseAngleDeg(_trigAngle.text, settings.angleMode);
      if (hA == null || dist == null || degVal == null) {
        setState(() {
          _trigResult = null;
          _error = '请填写已知高程、距离与竖直角/天顶距';
        });
        return;
      }
      final angleRad = degToRad(degVal);
      final instH = _parseOptionalNum(_trigInstrumentH, 0.0);
      final targH = _parseOptionalNum(_trigTargetH, 0.0);
      final kVal = _parseOptionalNum(_trigK, 0.14);
      final rVal = _parseOptionalNum(_trigRadius, 6371000.0);
      if (instH == null || targH == null || kVal == null || rVal == null) {
        setState(() {
          _trigResult = null;
          _error = '请输入有效数值';
        });
        return;
      }
      if (dist < 0 || rVal <= 0) {
        setState(() {
          _trigResult = null;
          _error = '距离不能为负且地球半径必须大于 0';
        });
        return;
      }
      try {
        final res = trigElevation(
          startElevationM: u.toMeters(hA),
          slopeDistanceM: _distanceMode == _TrigDistanceMode.slope
              ? u.toMeters(dist)
              : null,
          horizontalDistanceM: _distanceMode == _TrigDistanceMode.horizontal
              ? u.toMeters(dist)
              : null,
          verticalAngleRad:
              _angleMode == _TrigAngleMode.vertical ? angleRad : null,
          zenithAngleRad: _angleMode == _TrigAngleMode.zenith ? angleRad : null,
          instrumentHeightM: u.toMeters(instH),
          targetHeightM: u.toMeters(targH),
          applyCurvatureRefraction: _applyCurvatureRefraction,
          refractionK: kVal,
          earthRadiusM: rVal,
        );
        setState(() {
          _trigResult = res;
          _error = null;
        });
      } catch (_) {
        setState(() {
          _trigResult = null;
          _error = '三角高程计算失败，请检查竖直角或距离';
        });
      }
    }
  }

  void _addStation() {
    setState(() {
      final row = _LevelingStationRow();
      _rows.add(row);
      _bindRowListeners(row);
    });
    _serializeRows();
  }

  void _removeStation(int index) {
    if (_rows.length <= 1) return;
    setState(() {
      _rows.removeAt(index).dispose();
    });
    _serializeRows();
    _calc();
  }

  void _loadSample() {
    if (_mode == _ElevationCalcMode.leveling) {
      _pad.inputs.setAll(0, ['50.000', '1.571', '1.385']);
      _pad.recordStation();
      _pad.recall(_pad.end!);
      _savePad();
    } else {
      final mode = SettingsScope.read(context).angleMode;
      final sampleDeg = _angleMode == _TrigAngleMode.vertical ? 5.5 : 84.5;
      _trigStartH.text = '100.000';
      _trigDistance.text = '250.000';
      _trigAngle.text = mode == AngleInputMode.dmsCompact
          ? fmtDmsCompact(sampleDeg, secDigits: 1)
          : mode.encodeDegrees(sampleDeg);
      _trigInstrumentH.text = '1.520';
      _trigTargetH.text = '1.600';
      _trigK.text = '0.14';
      _trigRadius.text = '6371000';
      setState(() => _applyCurvatureRefraction = true);
      _crEnabledCtrl.text = 'true';
    }
    _calc();
  }

  void _clear() {
    _pad = ElevationPad();
    clearDraft();
    setState(() {
      _levStartName.clear();
      _levStartH.clear();
      _levRowsJson.clear();
      _replaceRows([_LevelingStationRow()]);
      _trigStartH.clear();
      _trigDistance.clear();
      _trigAngle.clear();
      _trigInstrumentH.clear();
      _trigTargetH.clear();
      _trigK.clear();
      _trigRadius.clear();
      _levResult = null;
      _trigResult = null;
      _error = null;
    });
  }

  SheetTable _buildTable() {
    final strings = SurveyStrings.of(context);
    final tr = strings.translate;
    final settings = SettingsScope.read(context);
    const u = LengthUnit.meter;
    final digits = u.displayDigits(settings.coordDigits);
    final unit = u.symbol;
    if (_mode == _ElevationCalcMode.leveling) {
      if (_pad.records.isNotEmpty || _isLevelingBlank) {
        return SheetTable(title: tr('高程测量计算器'), rows: [
          [tr('表达式'), '${tr('结果')} (m)'],
          for (final item in _pad.records)
            [item.expression, fmt(item.value, digits)]
        ]);
      }
      final res = _levResult;
      if (res == null) {
        return SheetTable(title: tr('高程测量计算器'), rows: const []);
      }
      final startName =
          _levStartName.text.trim().isEmpty ? 'BM1' : _levStartName.text.trim();
      return SheetTable(
        title: tr('高程测量计算器'),
        rows: [
          [
            tr('测站'),
            tr('点号'),
            '${tr('视线高')} ($unit)',
            '${tr('高差')} ($unit)',
            '${tr('高程')} ($unit)',
          ],
          [
            tr('起点'),
            startName,
            '—',
            '—',
            fmt(u.fromMeters(res.startElevationM), digits),
          ],
          for (final st in res.steps)
            [
              '${st.index}',
              st.pointName,
              st.sightHeightM == null
                  ? '—'
                  : fmt(u.fromMeters(st.sightHeightM!), digits),
              fmt(u.fromMeters(st.heightDiffM), digits),
              fmt(u.fromMeters(st.elevationM), digits),
            ],
        ],
        notes: [
          '${tr('总高差 Σh')} = ${fmt(u.fromMeters(res.totalDiffM), digits)} $unit',
          '${tr('终点高程')} = ${fmt(u.fromMeters(res.finalElevationM), digits)} $unit',
        ],
      );
    }
    final res = _trigResult;
    if (res == null) {
      return SheetTable(title: tr('高程测量计算器'), rows: const []);
    }
    return SheetTable(
      title: tr('高程测量计算器'),
      rows: [
        [tr('项目'), tr('值'), tr('单位')],
        [tr('平距 D'), fmt(u.fromMeters(res.horizontalDistanceM), digits), unit],
        [tr('斜距 S'), fmt(u.fromMeters(res.slopeDistanceM), digits), unit],
        [tr('初算高差 h₀'), fmt(u.fromMeters(res.rawDiffM), digits), unit],
        [tr('球气差改正 f'), fmt(res.curvatureRefractionM * 1000.0, 2), 'mm'],
        [tr('高差 h'), fmt(u.fromMeters(res.heightDiffM), digits), unit],
        [
          tr('待定点高程 H_B'),
          fmt(u.fromMeters(res.targetElevationM), digits),
          unit,
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    const u = LengthUnit.meter;
    final digits = u.displayDigits(settings.coordDigits);
    final unit = u.symbol;
    final scheme = Theme.of(context).colorScheme;

    return DetailScaffold(
      title: '高程测量计算器',
      toolbar: PageActions(
        pageId: draftPageId,
        buildTable: _buildTable,
        showUnitSelector: false,
        onUnitChanged: _calc,
        showAngleSelector: _mode == _ElevationCalcMode.trig,
        onAngleModeChanged: _calc,
        onLoadSample: _loadSample,
        onClear: _clear,
      ),
      children: [
        SkipFocusTraversal(
          child: SurveySegmentedControl<_ElevationCalcMode>(
            key: const ValueKey('elevation-calc-mode'),
            alwaysSlide: true,
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: _ElevationCalcMode.leveling,
                label: LocalText('高程计算器'),
              ),
              ButtonSegment(
                value: _ElevationCalcMode.trig,
                label: LocalText('三角高程'),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (v) {
              setState(() {
                _mode = v.first;
                _modeCtrl.text = _mode.name;
                _error = null;
              });
              _calc();
            },
          ),
        ),
        if (_mode == _ElevationCalcMode.leveling) ...[
          ElevationKeypad(pad: _pad, onChanged: _savePad, digits: digits),
          if (!_isLevelingBlank)
            ExpansionTile(
                title: const LocalText('水准高程'),
                children:
                    _buildLevelingSection(context, u, digits, unit, scheme)),
          TextButton(
              key: const ValueKey('load-sample-btn'),
              onPressed: _loadSample,
              child: const LocalText('填入示例')),
        ] else
          ..._buildTrigSection(context, settings, u, digits, unit, scheme),
      ],
    );
  }

  List<Widget> _buildLevelingSection(
    BuildContext context,
    LengthUnit u,
    int digits,
    String unit,
    ColorScheme scheme,
  ) {
    final res = _levResult;
    return [
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: FieldShell(
                    label: '起点点号',
                    child: TextField(
                      key: const ValueKey('elev-lev-start-name'),
                      controller: _levStartName,
                      onChanged: (_) => _calc(),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: context.tr('BM1'),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: Insets.m),
                Expanded(
                  flex: 2,
                  child: NumberField(
                    key: const ValueKey('elev-lev-start-h'),
                    label: '已知高程 H_A',
                    controller: _levStartH,
                    unit: unit,
                    onChanged: (_) => _calc(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Insets.m),
            for (var i = 0; i < _rows.length; i++) ...[
              if (i > 0)
                Divider(
                  height: Insets.l,
                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                ),
              LayoutBuilder(
                builder: (context, rowConstraints) {
                  final nameField = FieldShell(
                    label: i == 0
                        ? context.tr('前视点号')
                        : context.tr('转点 {n}', {'n': '${i + 1}'}),
                    child: TextField(
                      key: ValueKey('elev-lev-row-$i-name'),
                      controller: _rows[i].name,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'TP${i + 1}',
                      ),
                    ),
                  );
                  final backField = NumberField(
                    key: ValueKey('elev-lev-row-$i-a'),
                    label: '后视 a',
                    controller: _rows[i].backSight,
                    unit: unit,
                  );
                  final foreField = NumberField(
                    key: ValueKey('elev-lev-row-$i-b'),
                    label: '前视 b',
                    controller: _rows[i].foreSight,
                    unit: unit,
                  );
                  final diffField = NumberField(
                    key: ValueKey('elev-lev-row-$i-h'),
                    label: '或直接高差 h',
                    controller: _rows[i].directDiff,
                    unit: unit,
                  );
                  final removeBtn = SkipFocusTraversal(
                    child: IconButton(
                      tooltip: context.tr('删除转点'),
                      onPressed:
                          _rows.length <= 1 ? null : () => _removeStation(i),
                      icon: const Icon(Icons.remove_circle_outline, size: 18),
                      visualDensity: VisualDensity.compact,
                    ),
                  );
                  if (rowConstraints.maxWidth >= 520) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(flex: 2, child: nameField),
                        const SizedBox(width: Insets.s),
                        Expanded(flex: 3, child: backField),
                        const SizedBox(width: Insets.s),
                        Expanded(flex: 3, child: foreField),
                        const SizedBox(width: Insets.s),
                        Expanded(flex: 3, child: diffField),
                        const SizedBox(width: 4),
                        removeBtn,
                      ],
                    );
                  }
                  // 窄屏分两行排布，保证手机端 320dp 与 1.3x 字号下输入框宽度充足不溢出。
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(flex: 2, child: nameField),
                          const SizedBox(width: Insets.s),
                          Expanded(flex: 3, child: diffField),
                          const SizedBox(width: 4),
                          removeBtn,
                        ],
                      ),
                      const SizedBox(height: Insets.s),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(child: backField),
                          const SizedBox(width: Insets.s),
                          Expanded(child: foreField),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: Insets.s),
            SkipFocusTraversal(
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('elev-lev-add-row'),
                  onPressed: _addStation,
                  icon: const Icon(Icons.add_circle_outline, size: 16),
                  label: const LocalText('添加转点'),
                ),
              ),
            ),
          ],
        ),
      ),
      if (_error != null)
        SurveyAlert(tone: AlertTone.error, title: '输入提示', message: _error!)
      else if (res == null)
        EmptyResultCard(onLoadSample: _loadSample)
      else ...[
        SurfaceCard(
          tone: CardTone.accent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ResultTile(
                label: '终点高程 H_B',
                value: fmt(u.fromMeters(res.finalElevationM), digits),
                unit: unit,
                emphasis: true,
              ),
              ResultTile(
                label: '总高差 Σh',
                value: fmt(u.fromMeters(res.totalDiffM), digits),
                unit: unit,
              ),
              if (res.steps.length == 1 && res.steps.first.sightHeightM != null)
                ResultTile(
                  label: '视线高 H_i',
                  value:
                      fmt(u.fromMeters(res.steps.first.sightHeightM!), digits),
                  unit: unit,
                ),
            ],
          ),
        ),
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 36,
              dataRowMinHeight: 34,
              dataRowMaxHeight: 40,
              columnSpacing: 20,
              columns: [
                DataColumn(label: Text(context.tr('测站'))),
                DataColumn(label: Text(context.tr('点号'))),
                DataColumn(
                  label: Text('${context.tr('视线高')} ($unit)'),
                  numeric: true,
                ),
                DataColumn(
                  label: Text('${context.tr('高差')} ($unit)'),
                  numeric: true,
                ),
                DataColumn(
                  label: Text('${context.tr('高程')} ($unit)'),
                  numeric: true,
                ),
              ],
              rows: [
                for (final st in res.steps)
                  DataRow(
                    cells: [
                      DataCell(Text('${st.index}')),
                      DataCell(Text(st.pointName)),
                      DataCell(Text(st.sightHeightM == null
                          ? '—'
                          : fmt(u.fromMeters(st.sightHeightM!), digits))),
                      DataCell(Text(fmt(u.fromMeters(st.heightDiffM), digits))),
                      DataCell(Text(fmt(u.fromMeters(st.elevationM), digits))),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildTrigSection(
    BuildContext context,
    AppSettings settings,
    LengthUnit u,
    int digits,
    String unit,
    ColorScheme scheme,
  ) {
    final res = _trigResult;
    return [
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SkipFocusTraversal(
              child: Wrap(
                spacing: Insets.m,
                runSpacing: Insets.s,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SurveySegmentedControl<_TrigDistanceMode>(
                    key: const ValueKey('elev-trig-dist-mode'),
                    alwaysSlide: true,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: _TrigDistanceMode.slope,
                        label: LocalText('斜距 S'),
                      ),
                      ButtonSegment(
                        value: _TrigDistanceMode.horizontal,
                        label: LocalText('平距 D'),
                      ),
                    ],
                    selected: {_distanceMode},
                    onSelectionChanged: (v) {
                      setState(() {
                        _distanceMode = v.first;
                        _distModeCtrl.text = _distanceMode.name;
                      });
                      _calc();
                    },
                  ),
                  SurveySegmentedControl<_TrigAngleMode>(
                    key: const ValueKey('elev-trig-angle-mode'),
                    alwaysSlide: true,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: _TrigAngleMode.vertical,
                        label: LocalText('竖直角 α'),
                      ),
                      ButtonSegment(
                        value: _TrigAngleMode.zenith,
                        label: LocalText('天顶距 Z'),
                      ),
                    ],
                    selected: {_angleMode},
                    onSelectionChanged: (v) {
                      setState(() {
                        _angleMode = v.first;
                        _angleModeCtrl.text = _angleMode.name;
                      });
                      _calc();
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: Insets.m),
            Row(
              children: [
                Expanded(
                  child: NumberField(
                    key: const ValueKey('elev-trig-start-h'),
                    label: '已知点高程 H_A',
                    controller: _trigStartH,
                    unit: unit,
                    onChanged: (_) => _calc(),
                  ),
                ),
                const SizedBox(width: Insets.m),
                Expanded(
                  child: NumberField(
                    key: const ValueKey('elev-trig-distance'),
                    label: _distanceMode == _TrigDistanceMode.slope
                        ? '斜距 S'
                        : '平距 D',
                    controller: _trigDistance,
                    unit: unit,
                    allowNegative: false,
                    onChanged: (_) => _calc(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Insets.m),
            AngleField(
              key: const ValueKey('elev-trig-angle'),
              label: _angleMode == _TrigAngleMode.vertical ? '竖直角 α' : '天顶距 Z',
              controller: _trigAngle,
              mode: settings.angleMode,
              secDigits: settings.angleSecDigits,
              onChanged: (_) => _calc(),
            ),
            const SizedBox(height: Insets.m),
            Row(
              children: [
                Expanded(
                  child: NumberField(
                    key: const ValueKey('elev-trig-inst-h'),
                    label: '仪器高 i',
                    controller: _trigInstrumentH,
                    unit: unit,
                    onChanged: (_) => _calc(),
                  ),
                ),
                const SizedBox(width: Insets.m),
                Expanded(
                  child: NumberField(
                    key: const ValueKey('elev-trig-target-h'),
                    label: '目标高 v',
                    controller: _trigTargetH,
                    unit: unit,
                    onChanged: (_) => _calc(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Insets.m),
            SkipFocusTraversal(
              child: SwitchListTile.adaptive(
                key: const ValueKey('elev-trig-cr-switch'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('球气差改正')),
                value: _applyCurvatureRefraction,
                onChanged: (v) {
                  setState(() {
                    _applyCurvatureRefraction = v;
                    _crEnabledCtrl.text = v.toString();
                  });
                  _calc();
                },
              ),
            ),
            if (_applyCurvatureRefraction) ...[
              const SizedBox(height: Insets.xs),
              Row(
                children: [
                  Expanded(
                    child: NumberField(
                      key: const ValueKey('elev-trig-k'),
                      label: '折光系数 k',
                      controller: _trigK,
                      hint: '0.14',
                      onChanged: (_) => _calc(),
                    ),
                  ),
                  const SizedBox(width: Insets.m),
                  Expanded(
                    child: NumberField(
                      key: const ValueKey('elev-trig-radius'),
                      label: '地球半径 R',
                      controller: _trigRadius,
                      unit: 'm',
                      allowNegative: false,
                      hint: '6371000',
                      onChanged: (_) => _calc(),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      if (_error != null)
        SurveyAlert(tone: AlertTone.error, title: '输入提示', message: _error!)
      else if (res == null)
        EmptyResultCard(onLoadSample: _loadSample)
      else
        SurfaceCard(
          tone: CardTone.accent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ResultTile(
                label: '待定点高程 H_B',
                value: fmt(u.fromMeters(res.targetElevationM), digits),
                unit: unit,
                emphasis: true,
              ),
              ResultTile(
                label: '高差 h',
                value: fmt(u.fromMeters(res.heightDiffM), digits),
                unit: unit,
              ),
              ResultTile(
                label: '初算高差 h₀',
                value: fmt(u.fromMeters(res.rawDiffM), digits),
                unit: unit,
              ),
              ResultTile(
                label: '球气差改正 f',
                value: fmt(res.curvatureRefractionM * 1000.0, 2),
                unit: 'mm',
                note: '${fmt(res.curvatureRefractionM, math.max(digits, 4))} m',
              ),
              ResultTile(
                label: '平距 D',
                value: fmt(u.fromMeters(res.horizontalDistanceM), digits),
                unit: unit,
              ),
              ResultTile(
                label: '斜距 S',
                value: fmt(u.fromMeters(res.slopeDistanceM), digits),
                unit: unit,
              ),
            ],
          ),
        ),
    ];
  }
}
