import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../../app_info.dart';
import '../../../export/export_service.dart';
import '../../../l10n/survey_strings.dart';
import '../../../state/control_points.dart';
import '../../../state/live_plot_controller.dart';
import '../../../state/settings.dart';
import '../../../theme/tokens.dart';
import '../../../theme/workspace_layout.dart';
import '../../widgets/compact_controls.dart';
import '../../widgets/draft_mixin.dart';
import '../../widgets/haptics.dart';
import '../../widgets/page_actions.dart';
import '../../widgets/smart_import.dart';
import '../../widgets/widgets.dart';
import '../../widgets/workspace_commands.dart';
import '../../widgets/workspace_popover.dart';
import '../../widgets/workspace_sidebar_control.dart';
import '../../windows/windows_desktop_scope.dart';
import '../tools_page.dart' show FormulaPage;
import 'control_points_page.dart';
import 'elevation_pad.dart';

enum _CalcTopTab { basic, scientific, convert }

enum _ConvertToolId {
  levelingStation,
  trigElevation,
  formulaLib,
  length,
  area,
  volume,
  angleSlope,
  radix,
}

enum _TrigDistanceMode { slope, horizontal }

enum _TrigAngleMode { vertical, zenith }

/// 工程计算器：安卓端采用全屏零滚动胶囊计算器（竖屏 基础|科学|换算，横屏自动合并 计算|换算），
/// Windows 端同步计算/换算结构并采用 6px 纯平微圆角无阴影按键与实体键盘直输。
class ElevationCalcPage extends StatefulWidget {
  const ElevationCalcPage({
    super.key,
    this.initialTab,
    this.onExitToHome,
  });

  /// 可选初始页签（'basic' / 'scientific' / 'leveling' / 'trig' / 'formula' / 'convert'）。
  final String? initialTab;

  /// 作为安卓底栏根页签全屏进入时，点击左上角返回按钮或系统返回回到首页。
  final VoidCallback? onExitToHome;

  @override
  State<ElevationCalcPage> createState() => _ElevationCalcPageState();
}

class _ElevationCalcPageState extends State<ElevationCalcPage>
    with DraftMixin<ElevationCalcPage> {
  late _CalcTopTab _tab = switch (widget.initialTab) {
    'trig' || 'formula' || 'convert' => _CalcTopTab.convert,
    'scientific' => _CalcTopTab.scientific,
    _ => _CalcTopTab.basic,
  };
  late _ConvertToolId? _subTool = switch (widget.initialTab) {
    'trig' => _ConvertToolId.trigElevation,
    'formula' => _ConvertToolId.formulaLib,
    _ => null,
  };

  _TrigDistanceMode _distanceMode = _TrigDistanceMode.slope;
  _TrigAngleMode _angleMode = _TrigAngleMode.vertical;
  bool _applyCurvatureRefraction = true;

  final _padData = TextEditingController();
  ElevationPad _pad = ElevationPad();
  final _keyFocus = FocusNode();

  // 单站水准高程槽位输入（默认空白）
  final _levStartH = TextEditingController();
  final _levBackA = TextEditingController();
  final _levForeB = TextEditingController();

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

  // 单位换算面板状态
  final _convValueCtrl = TextEditingController();
  int _lengthFromIdx = 0; // m
  int _areaFromIdx = 0; // m²
  int _volumeFromIdx = 0; // m³
  int _angleFromIdx = 0; // DMS
  final _radixInputCtrl = TextEditingController();
  int _radixBase = 10;

  TrigElevationResult? _trigResult;
  String? _error;
  bool _restored = false;
  int _readoutTick = 0;
  bool _lastWasEquals = false;

  void _savePad() => setState(() => _padData.text = _pad.save());

  @override
  String get draftPageId => 'elevation_calc';

  @override
  Map<String, TextEditingController> get draftFields => {
        'keypad': _padData,
        'mode': _modeCtrl,
        'distMode': _distModeCtrl,
        'angleMode': _angleModeCtrl,
        'crEnabled': _crEnabledCtrl,
        'levStartH': _levStartH,
        'levBackA': _levBackA,
        'levForeB': _levForeB,
        'trigStartH': _trigStartH,
        'trigDistance': _trigDistance,
        'trigAngle': _trigAngle,
        'trigInstrumentH': _trigInstrumentH,
        'trigTargetH': _trigTargetH,
        'trigK': _trigK,
        'trigRadius': _trigRadius,
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _calc();
      if (_tab != _CalcTopTab.convert) {
        _keyFocus.requestFocus();
      }
    });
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
    if (widget.initialTab == null) {
      switch (_modeCtrl.text) {
        case 'scientific':
          _tab = _CalcTopTab.scientific;
          _subTool = null;
        case 'convert':
          _tab = _CalcTopTab.convert;
          _subTool = null;
        case 'trig':
          _tab = _CalcTopTab.convert;
          _subTool = _ConvertToolId.trigElevation;
        case 'formula':
          _tab = _CalcTopTab.convert;
          _subTool = _ConvertToolId.formulaLib;
        case 'basic':
          _tab = _CalcTopTab.basic;
          _subTool = null;
      }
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
  }

  @override
  void dispose() {
    _keyFocus.dispose();
    _padData.dispose();
    _levStartH.dispose();
    _levBackA.dispose();
    _levForeB.dispose();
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
    _convValueCtrl.dispose();
    _radixInputCtrl.dispose();
    super.dispose();
  }

  double? _parseNumber(String raw) =>
      double.tryParse(raw.trim().replaceAll('−', '-'));

  double? _parseOptionalNumber(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 0.0;
    return _parseNumber(t);
  }

  bool get _hasAnyTrigInput =>
      _trigStartH.text.trim().isNotEmpty ||
      _trigDistance.text.trim().isNotEmpty ||
      _trigAngle.text.trim().isNotEmpty ||
      _trigInstrumentH.text.trim().isNotEmpty ||
      _trigTargetH.text.trim().isNotEmpty;

  void _calc() {
    if (!mounted) return;
    if (_subTool != _ConvertToolId.trigElevation) {
      setState(() => _error = null);
      return;
    }
    if (!_hasAnyTrigInput) {
      setState(() {
        _trigResult = null;
        _error = null;
      });
      return;
    }
    final settings = SettingsScope.read(context);
    final startH = _parseNumber(_trigStartH.text);
    final dist = _parseNumber(_trigDistance.text);
    final angleText = _trigAngle.text.trim();
    if (startH == null || dist == null || angleText.isEmpty) {
      setState(() {
        _trigResult = null;
        _error = '请填写已知高程、距离与竖直角/天顶距';
      });
      return;
    }
    final instH = _parseOptionalNumber(_trigInstrumentH.text);
    final targetH = _parseOptionalNumber(_trigTargetH.text);
    if (instH == null || targetH == null) {
      setState(() {
        _trigResult = null;
        _error = '请输入有效数值';
      });
      return;
    }
    final kVal = _trigK.text.trim().isEmpty ? 0.14 : _parseNumber(_trigK.text);
    final rVal = _trigRadius.text.trim().isEmpty
        ? 6371000.0
        : _parseNumber(_trigRadius.text);
    if (kVal == null || rVal == null) {
      setState(() {
        _trigResult = null;
        _error = '请输入有效数值';
      });
      return;
    }
    double angleDeg;
    try {
      angleDeg = parseAngle(angleText, mode: settings.angleMode);
    } on FormatException catch (e) {
      setState(() {
        _trigResult = null;
        _error = e.message;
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
      final angleRad = degToRad(angleDeg);
      final res = trigElevation(
        startElevationM: startH,
        slopeDistanceM: _distanceMode == _TrigDistanceMode.slope ? dist : null,
        horizontalDistanceM:
            _distanceMode == _TrigDistanceMode.horizontal ? dist : null,
        verticalAngleRad:
            _angleMode == _TrigAngleMode.vertical ? angleRad : null,
        zenithAngleRad: _angleMode == _TrigAngleMode.zenith ? angleRad : null,
        instrumentHeightM: instH,
        targetHeightM: targetH,
        applyCurvatureRefraction: _applyCurvatureRefraction,
        refractionK: kVal,
        earthRadiusM: rVal,
      );
      setState(() {
        _trigResult = res;
        _error = null;
      });
      _syncTrigLivePlot(
          startH: startH, instH: instH, targetH: targetH, res: res);
    } on ArgumentError {
      setState(() {
        _trigResult = null;
        _error = '三角高程计算失败，请检查竖直角或距离';
      });
    }
  }

  void _syncTrigLivePlot({
    required double startH,
    required double instH,
    required double targetH,
    required TrigElevationResult res,
  }) {
    final d = res.horizontalDistanceM;
    final pA = LivePlotPointData(
      x: 0,
      y: startH,
      label: 'A (${fmt(startH, 3)})',
      emphasis: true,
      draggable: false,
    );
    final pInst = LivePlotPointData(
      x: 0,
      y: startH + instH,
      label: context.tr('仪器'),
      draggable: false,
    );
    final pPrism = LivePlotPointData(
      x: d,
      y: res.targetElevationM + targetH,
      label: context.tr('棱镜'),
      draggable: false,
    );
    final pB = LivePlotPointData(
      x: d,
      y: res.targetElevationM,
      label: 'B (${fmt(res.targetElevationM, 3)})',
      emphasis: true,
      draggable: false,
    );
    LivePlotScope.maybeRead(context)?.updateSnapshot(
      LivePlotSnapshot(
        title: context.tr('三角高程计算'),
        sourceToolId: 'elevation_calc',
        sourceLabel: context.tr('三角高程'),
        points: [pA, pInst, pPrism, pB],
        lines: [
          LivePlotLineData(from: pA, to: pInst, label: 'i=${fmt(instH, 2)}m'),
          LivePlotLineData(
            from: pInst,
            to: pPrism,
            dashed: true,
            label: 'S=${fmt(res.slopeDistanceM, 2)}m',
          ),
          LivePlotLineData(
              from: pB, to: pPrism, label: 'v=${fmt(targetH, 2)}m'),
          LivePlotLineData(
            from: pA,
            to: pB,
            label:
                'h=${res.heightDiffM >= 0 ? '+' : ''}${fmt(res.heightDiffM, 3)}m',
          ),
        ],
        surveyNorthUp: false,
        unit: 'm',
      ),
    );
  }

  void _syncLevelingStationLivePlot() {
    if (!mounted) return;
    final ha = _parseNumber(_levStartH.text);
    final a = _parseNumber(_levBackA.text);
    final b = _parseNumber(_levForeB.text);
    if (ha == null || a == null || b == null) return;
    final hi = ha + a;
    final hb = hi - b;
    final hDiff = a - b;
    final pA = LivePlotPointData(
      x: 0,
      y: ha,
      label: 'A (${fmt(ha, 3)})',
      emphasis: true,
      draggable: false,
    );
    final pHi = LivePlotPointData(
      x: 25,
      y: hi,
      label: 'Hi (${fmt(hi, 3)})',
      draggable: false,
    );
    final pB = LivePlotPointData(
      x: 50,
      y: hb,
      label: 'B (${fmt(hb, 3)})',
      emphasis: true,
      draggable: false,
    );
    LivePlotScope.maybeRead(context)?.updateSnapshot(
      LivePlotSnapshot(
        title: context.tr('水准单站高程计算'),
        sourceToolId: 'elevation_calc',
        sourceLabel: context.tr('水准高程'),
        points: [pA, pHi, pB],
        lines: [
          LivePlotLineData(
              from: pA, to: pHi, dashed: true, label: 'a=${fmt(a, 3)}m'),
          LivePlotLineData(
              from: pHi, to: pB, dashed: true, label: 'b=${fmt(b, 3)}m'),
          LivePlotLineData(
            from: pA,
            to: pB,
            label: 'h=${hDiff >= 0 ? '+' : ''}${fmt(hDiff, 3)}m',
          ),
        ],
        surveyNorthUp: false,
        unit: 'm',
      ),
    );
  }

  void _loadTrigSample() {
    setState(() {
      _distanceMode = _TrigDistanceMode.slope;
      _distModeCtrl.text = _distanceMode.name;
      _angleMode = _TrigAngleMode.vertical;
      _angleModeCtrl.text = _angleMode.name;
      _applyCurvatureRefraction = true;
      _crEnabledCtrl.text = 'true';
      _trigStartH.text = '100.000';
      _trigDistance.text = '250.000';
      _trigAngle.text =
          SettingsScope.read(context).angleMode == AngleInputMode.dmsCompact
              ? '5.3000'
              : '5.5';
      _trigInstrumentH.text = '1.520';
      _trigTargetH.text = '1.600';
      _trigK.text = '0.14';
      _trigRadius.text = '6371000';
    });
    _calc();
  }

  void _clearTrig() {
    setState(() {
      _trigStartH.clear();
      _trigDistance.clear();
      _trigAngle.clear();
      _trigInstrumentH.clear();
      _trigTargetH.clear();
      _trigK.clear();
      _trigRadius.clear();
      _trigResult = null;
      _error = null;
    });
  }

  void _loadLevelingSample() {
    setState(() {
      _levStartH.text = '50.000';
      _levBackA.text = '1.428';
      _levForeB.text = '1.242';
    });
    _syncLevelingStationLivePlot();
  }

  void _clearLeveling() {
    setState(() {
      _levStartH.clear();
      _levBackA.clear();
      _levForeB.clear();
    });
  }

  SheetTable _buildTable() {
    final settings = SettingsScope.read(context);
    final digits = settings.coordDigits;
    if (_subTool == _ConvertToolId.trigElevation && _trigResult != null) {
      final res = _trigResult!;
      final startHVal = _parseNumber(_trigStartH.text) ??
          (res.targetElevationM - res.heightDiffM);
      return SheetTable(
        title: '三角高程计算',
        rows: [
          const ['项目', '数值', '单位'],
          ['已知高程 H_A', fmt(startHVal, digits), 'm'],
          ['平距 D', fmt(res.horizontalDistanceM, digits), 'm'],
          ['斜距 S', fmt(res.slopeDistanceM, digits), 'm'],
          ['初算高差 h₀', fmt(res.rawDiffM, digits), 'm'],
          ['球气差改正 f', fmt(res.curvatureRefractionM * 1000.0, 2), 'mm'],
          ['高差 h', fmt(res.heightDiffM, digits), 'm'],
          ['待定点高程 H_B', fmt(res.targetElevationM, digits), 'm'],
        ],
      );
    }
    if (_subTool == _ConvertToolId.levelingStation) {
      final ha = _parseNumber(_levStartH.text);
      final a = _parseNumber(_levBackA.text);
      final b = _parseNumber(_levForeB.text);
      if (ha != null && a != null && b != null) {
        final hi = ha + a;
        final hb = hi - b;
        return SheetTable(
          title: '水准单站高程计算',
          rows: [
            const ['项目', '数值', '单位'],
            ['已知高程 H_A', fmt(ha, digits), 'm'],
            ['后视读数 a', fmt(a, digits), 'm'],
            ['前视读数 b', fmt(b, digits), 'm'],
            ['视线高 H_i', fmt(hi, digits), 'm'],
            ['高差 h', fmt(a - b, digits), 'm'],
            ['前视高程 H_B', fmt(hb, digits), 'm'],
          ],
        );
      }
    }
    final records = _pad.records.toList();
    return SheetTable(
      title: '工程计算器记录',
      rows: [
        const ['序号', '表达式', '结果'],
        for (var i = 0; i < records.length; i++)
          [
            '${i + 1}',
            records[i].expression,
            _pad.formatResultValue(records[i].value),
          ],
      ],
    );
  }

  void _pressKey(String key) {
    final settings = SettingsScope.maybeRead(context);
    if (settings?.haptic ?? true) {
      if (Theme.of(context).platform == TargetPlatform.android) {
        unawaited(HapticFeedback.selectionClick());
      }
    }
    _lastWasEquals = key == '=' || key == 'x²' || key == 'x³' || key == '1/x';
    _readoutTick++;
    _pad.press(key);
    _savePad();
  }

  KeyEventResult _handlePhysicalKey(FocusNode node, KeyEvent event) {
    if (_tab == _CalcTopTab.convert) return KeyEventResult.ignored;
    if (event is KeyUpEvent ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      _pressKey('=');
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.backspace) {
      _pressKey('⌫');
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape) {
      _pressKey('AC');
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.delete) {
      _pressKey('CE');
      return KeyEventResult.handled;
    }
    final numpadMap = <LogicalKeyboardKey, String>{
      LogicalKeyboardKey.numpad0: '0',
      LogicalKeyboardKey.numpad1: '1',
      LogicalKeyboardKey.numpad2: '2',
      LogicalKeyboardKey.numpad3: '3',
      LogicalKeyboardKey.numpad4: '4',
      LogicalKeyboardKey.numpad5: '5',
      LogicalKeyboardKey.numpad6: '6',
      LogicalKeyboardKey.numpad7: '7',
      LogicalKeyboardKey.numpad8: '8',
      LogicalKeyboardKey.numpad9: '9',
      LogicalKeyboardKey.numpadAdd: '+',
      LogicalKeyboardKey.numpadSubtract: '-',
      LogicalKeyboardKey.numpadDivide: '/',
      LogicalKeyboardKey.numpadMultiply: '*',
      LogicalKeyboardKey.numpadDecimal: '.',
      LogicalKeyboardKey.numpadEqual: '=',
    };
    final rawChar = event.character;
    final ch = (rawChar != null && rawChar.isNotEmpty)
        ? rawChar
        : numpadMap[k] ??
            (k.keyLabel.length == 1 ? k.keyLabel.toLowerCase() : '');
    if (ch.length == 1 &&
        RegExp(r'^[0-9a-zA-Z.+*/^()=%!\-°′″\x27"×÷−π√]$').hasMatch(ch)) {
      _pad.typeChar(ch);
      _savePad();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _showHistorySheet(BuildContext context) {
    final records = _pad.records.toList();
    if (records.isEmpty) {
      SurveyToast.info(
        context,
        '暂无历史记录',
        duration: const Duration(milliseconds: 1800),
      );
      return;
    }
    final android = WorkspaceHost.isAndroid(context);
    unawaited(
      workspacePanel<void>(
        context,
        '计算历史',
        StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            final items = _pad.records.toList();
            final scheme = Theme.of(sheetCtx).colorScheme;
            return ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Center(
                        child: Text(
                          sheetCtx.tr('暂无历史记录'),
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: items.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          color: scheme.outlineVariant.withValues(alpha: 0.4),
                        ),
                        itemBuilder: (ctx, i) {
                          final entry = items[i];
                          return ListTile(
                            dense: true,
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 6),
                            title: Text(
                              entry.expression,
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurfaceVariant,
                                fontFamily: kSurveyMono,
                              ),
                            ),
                            subtitle: Text(
                              '= ${_pad.formatResultValue(entry.value)}',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface,
                                fontFamily: kSurveyMono,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            onTap: () {
                              _pad.recallHistory(entry);
                              _savePad();
                              Navigator.of(sheetCtx).pop();
                            },
                          );
                        },
                      ),
                    ),
                  if (items.isNotEmpty) ...[
                    const SizedBox(height: Insets.s),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () {
                          _pad.clearHistory();
                          _savePad();
                          setSheetState(() {});
                        },
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: const LocalText('清空历史'),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
        useBottomSheet: android,
      ),
    );
  }

  void _showSettingsPopover(
    BuildContext anchor, {
    bool showInlineImport = false,
    bool showInlineHistory = false,
  }) {
    final settings = SettingsScope.read(context);
    final flatDesktop = usesFlatDesktopControls(context);
    unawaited(
      showWorkspacePopover<void>(
        anchor: anchor,
        label: context.tr('设置'),
        width: 288,
        trailing: true,
        builder: (popCtx) => StatefulBuilder(
          builder: (ctx, setPopState) {
            final scheme = Theme.of(ctx).colorScheme;
            final decimals = <int?>[null, 2, 3, 4, 6, 8];
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile.adaptive(
                  key: const ValueKey('calc-setting-haptic'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: LocalText('按键触感反馈',
                      style:
                          TextStyle(fontSize: 13.5, color: scheme.onSurface)),
                  value: settings.haptic,
                  onChanged: (v) {
                    unawaited(settings.setHaptic(v));
                    setPopState(() {});
                  },
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey('calc-setting-round'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: LocalText('四舍六入五成双 (GB/T 8170)',
                      style:
                          TextStyle(fontSize: 13.5, color: scheme.onSurface)),
                  value: settings.surveyHalfToEvenRounding,
                  onChanged: (v) {
                    unawaited(settings.setSurveyHalfToEvenRounding(v));
                    setState(() {});
                    setPopState(() {});
                  },
                ),
                const Divider(height: 16),
                Text(
                  ctx.tr('小数显示位数'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final d in decimals)
                      ChoiceChip(
                        label: Text(d == null ? ctx.tr('自动') : '$d'),
                        selected: _pad.maxDisplayDecimals == d,
                        shape: flatDesktop
                            ? RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(Radii.chip),
                              )
                            : const StadiumBorder(),
                        onSelected: (_) {
                          setState(() => _pad.maxDisplayDecimals = d);
                          setPopState(() {});
                        },
                      ),
                  ],
                ),
                const Divider(height: 18),
                if (showInlineImport) ...[
                  ListTile(
                    key: const ValueKey('calc-popover-import'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.file_download_outlined, size: 19),
                    title: LocalText('数据导入',
                        style:
                            TextStyle(fontSize: 13.5, color: scheme.onSurface)),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      unawaited(
                        showSmartImportFlow(
                          context,
                          targetPageId: draftPageId,
                        ),
                      );
                    },
                  ),
                ],
                if (showInlineHistory) ...[
                  ListTile(
                    key: const ValueKey('calc-popover-history'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.history_rounded, size: 19),
                    title: LocalText('计算历史',
                        style:
                            TextStyle(fontSize: 13.5, color: scheme.onSurface)),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _showHistorySheet(context);
                    },
                  ),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        ctx.tr('导出计算记录'),
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    for (final fmtOption in [
                      ExportFormat.xlsx,
                      ExportFormat.txt,
                    ])
                      TextButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          unawaited(
                            PageActions.runExport(
                              context,
                              buildTable: _buildTable,
                              format: fmtOption,
                            ),
                          );
                        },
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: Text(fmtOption.ext.toUpperCase()),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${ctx.tr('版本号')} $kAppVersion',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                    fontFamily: kSurveyMono,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _topIconBtn({
    Key? key,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    required bool flatDesktop,
    bool compact = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final bg = flatDesktop
        ? Colors.transparent
        : (dark ? const Color(0xFF1E2025) : const Color(0xFFECEEF3));
    final border = flatDesktop
        ? Colors.transparent
        : (dark
            ? Colors.white.withValues(alpha: 0.14)
            : scheme.outlineVariant.withValues(alpha: 0.72));
    final radius = BorderRadius.circular(flatDesktop ? Radii.chip : Radii.pill);
    final size = (flatDesktop || compact) ? 34.0 : 38.0;
    if (WorkspaceHost.isAndroid(context)) {
      return Tooltip(
        message: context.tr(tooltip),
        child: OutlinedButton(
          key: key,
          style: OutlinedButton.styleFrom(
            shape: const CircleBorder(),
            padding: EdgeInsets.zero,
            minimumSize: Size.square(size),
            fixedSize: Size.square(size),
            tapTargetSize: compact
                ? MaterialTapTargetSize.shrinkWrap
                : MaterialTapTargetSize.padded,
            visualDensity: compact
                ? VisualDensity.compact
                : VisualDensity.standard,
            backgroundColor: bg,
            foregroundColor: scheme.onSurface,
            side: BorderSide(color: border, width: 0.8),
          ),
          onPressed: onTap,
          child: Icon(icon, size: compact ? 17.5 : 19),
        ),
      );
    }
    return Tooltip(
      message: context.tr(tooltip),
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: border, width: 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: radius,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: compact ? 17.5 : 19,
              color: scheme.onSurface.withValues(alpha: 0.92),
            ),
          ),
        ),
      ),
    );
  }

  void _selectMode(_CalcTopTab mode) {
    SurveyHaptics.selection(context);
    setState(() {
      _tab = mode;
      if (mode != _CalcTopTab.convert) {
        _subTool = null;
        _keyFocus.requestFocus();
      }
      _modeCtrl.text = mode.name;
    });
  }

  Widget _buildTopBar(
    BuildContext context, {
    required double maxWidth,
    required double horizontalPadding,
    required bool landscapeMerged,
    required bool flatDesktop,
  }) {
    final canPop = Navigator.canPop(context);
    final sidebar = WorkspaceSidebarScope.maybeOf(context);
    final inDesktopShell = WindowsNavigationScope.read(context) != null;
    final android = WorkspaceHost.isAndroid(context);
    final modes = landscapeMerged
        ? const {_CalcTopTab.scientific: '计算', _CalcTopTab.convert: '换算'}
        : const {
            _CalcTopTab.basic: '基础',
            _CalcTopTab.scientific: '科学',
            _CalcTopTab.convert: '换算',
          };
    // ColorOS 自由浮窗或极窄分屏（< 360dp）自动收敛辅助按钮进设置浮层；
    // 常规竖屏手机（< 430dp）紧凑排布顶栏图标，确保中英文三段胶囊完整显示零裁切。
    final floatingNarrow = !flatDesktop && maxWidth < 360;
    final compactTopActions = !flatDesktop && !landscapeMerged && maxWidth < 430;
    final compactBtn = floatingNarrow || compactTopActions;
    final actionGap = compactTopActions ? 4.0 : 6.0;
    final showTopImport = !inDesktopShell && !floatingNarrow;
    final showTopHistory = _tab != _CalcTopTab.convert && !floatingNarrow;

    final activeSegment = landscapeMerged
        ? (_tab == _CalcTopTab.convert
            ? _CalcTopTab.convert
            : _CalcTopTab.scientific)
        : _tab;

    final hasLeadingNav = (_tab == _CalcTopTab.convert && _subTool != null) ||
        widget.onExitToHome != null ||
        (sidebar != null && !sidebar.persistentRail) ||
        (canPop && sidebar == null);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        floatingNarrow ? 6 : 10,
        horizontalPadding,
        floatingNarrow ? 4 : 6,
      ),
      child: SizedBox(
        height: android ? kMinInteractiveDimension : (floatingNarrow ? 38 : 42),
        child: Row(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_tab == _CalcTopTab.convert && _subTool != null)
                  _topIconBtn(
                    key: const ValueKey('calc-sub-back'),
                    icon: Icons.arrow_back_ios_new_rounded,
                    tooltip: '返回换算列表',
                    flatDesktop: flatDesktop,
                    compact: compactBtn,
                    onTap: () {
                      SurveyHaptics.selection(context);
                      setState(() => _subTool = null);
                    },
                  )
                else if (widget.onExitToHome != null)
                  _topIconBtn(
                    key: const ValueKey('calc-exit-to-home'),
                    icon: Icons.arrow_back_ios_new_rounded,
                    tooltip: '返回首页',
                    flatDesktop: flatDesktop,
                    compact: compactBtn,
                    onTap: () {
                      SurveyHaptics.selection(context);
                      widget.onExitToHome!();
                    },
                  )
                else if (sidebar != null && !sidebar.persistentRail)
                  WorkspaceSidebarControl(
                    open: sidebar.open,
                    onToggle: sidebar.onToggle,
                  )
                else if (canPop && sidebar == null)
                  _topIconBtn(
                    key: const ValueKey('calc-nav-back'),
                    icon: Icons.arrow_back_ios_new_rounded,
                    tooltip: '返回',
                    flatDesktop: flatDesktop,
                    compact: compactBtn,
                    onTap: () {
                      SurveyHaptics.selection(context);
                      Navigator.maybePop(context);
                    },
                  ),
                if (showTopImport) ...[
                  if (hasLeadingNav) SizedBox(width: actionGap),
                  _topIconBtn(
                    key: const ValueKey('header-import-btn'),
                    icon: Icons.file_download_outlined,
                    tooltip: '数据导入',
                    flatDesktop: flatDesktop,
                    compact: compactBtn,
                    onTap: () => showSmartImportFlow(
                      context,
                      targetPageId: draftPageId,
                    ),
                  ),
                ],
              ],
            ),
            SizedBox(width: actionGap),
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.center,
                  child: SurveySegmentedControl<_CalcTopTab>(
                    key: const ValueKey('elevation-calc-mode'),
                    alwaysSlide: true,
                    showSelectedIcon: false,
                    segments: [
                      for (final mode in modes.entries)
                        ButtonSegment(
                            value: mode.key, label: LocalText(mode.value)),
                    ],
                    selected: {activeSegment},
                    onSelectionChanged: (v) => _selectMode(v.first),
                  ),
                ),
              ),
            ),
            SizedBox(width: actionGap),
            if (showTopHistory) ...[
              _topIconBtn(
                key: const ValueKey('calc-history-btn'),
                icon: Icons.history_rounded,
                tooltip: '计算历史',
                flatDesktop: flatDesktop,
                compact: compactBtn,
                onTap: () => _showHistorySheet(context),
              ),
              SizedBox(width: actionGap),
            ],
            Builder(
              builder: (anchor) => _topIconBtn(
                key: const ValueKey('calc-settings-btn'),
                icon: Icons.settings_outlined,
                tooltip: '设置',
                flatDesktop: flatDesktop,
                compact: compactBtn,
                onTap: () => _showSettingsPopover(
                  anchor,
                  showInlineImport: !inDesktopShell && !showTopImport,
                  showInlineHistory:
                      _tab != _CalcTopTab.convert && !showTopHistory,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 将运算算式与大数字做清晰排版（如 `5555/` -> `5,555÷`），不影响小数字与单测值。
  static String _formatDisplayText(String raw) {
    if (raw.isEmpty) return '0';
    final prettyOps =
        raw.replaceAll('*', '×').replaceAll('/', '÷').replaceAll('-', '−');
    return prettyOps.replaceAllMapped(
      RegExp(r'(?<![0-9.])(\d{4,})(?=\.|[^0-9]|$)'),
      (m) {
        final s = m.group(1)!;
        final buf = StringBuffer();
        for (var i = 0; i < s.length; i++) {
          if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
          buf.write(s[i]);
        }
        return buf.toString();
      },
    );
  }

  Widget _buildDisplayZone(
    BuildContext context, {
    required double horizontalPadding,
    required bool compactHeight,
    required bool showAngleIndicator,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final exprStr = _pad.expression;
    final mainRaw = _pad.invalid ? context.tr('错误') : _pad.display;
    final mainStr = _pad.invalid ? mainRaw : _formatDisplayText(mainRaw);
    final preview = _pad.invalid ? null : _pad.livePreview;
    final angleLabel = switch (_pad.angleMode) {
      CalcAngleMode.deg => 'Deg',
      CalcAngleMode.dms => 'DMS',
      CalcAngleMode.rad => 'Rad',
    };

    Widget mainNumberText = Text(
      mainStr,
      key: const ValueKey('elev-display'),
      maxLines: 1,
      style: TextStyle(
        fontSize: compactHeight ? 40 : 62,
        height: 1.08,
        fontWeight: FontWeight.w400,
        letterSpacing: -0.8,
        color: _pad.invalid ? scheme.error : scheme.onSurface,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    if (!reduceMotion && _lastWasEquals) {
      mainNumberText = TweenAnimationBuilder<double>(
        key: ValueKey('calc-tick-$_readoutTick'),
        tween: Tween<double>(begin: 0.0, end: 1.0),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) {
          final dy = (1.0 - t) * 5.0;
          final scale = 1.0 + (1.0 - t) * 0.035;
          return Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.centerRight,
              child: child,
            ),
          );
        },
        child: mainNumberText,
      );
    }

    // 开放无边框画布直显（无任何圆角卡片或胶囊包裹），左下纯文本角制，右下大号结果。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _keyFocus.requestFocus(),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          horizontalPadding + 4,
          compactHeight ? 2 : 8,
          horizontalPadding + 4,
          compactHeight ? 6 : 14,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            const Spacer(),
            if (exprStr.isNotEmpty && _pad.finished)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      _formatDisplayText(exprStr),
                      key: const ValueKey('elev-expression'),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: compactHeight ? 16 : 22,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              )
            else
              const SizedBox.shrink(key: ValueKey('elev-expression')),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (showAngleIndicator)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8, right: 10),
                    child: Text(
                      angleLabel,
                      key: const ValueKey('calc-angle-indicator'),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: mainNumberText,
                    ),
                  ),
                ),
              ],
            ),
            if (preview != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      '= ${_formatDisplayText(preview)}',
                      key: const ValueKey('elev-live-preview'),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: compactHeight ? 15 : 22,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.78),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<List<_KeyDef>> _basicRows() => [
        [
          const _KeyDef(
            '⌫',
            '⌫',
            _KeyRole.utility,
            icon: Icons.backspace_outlined,
            key: ValueKey('pad-⌫'),
          ),
          const _KeyDef('C', 'AC', _KeyRole.utility, key: ValueKey('pad-C')),
          const _KeyDef('%', '%', _KeyRole.utility, key: ValueKey('pad-%')),
          const _KeyDef('÷', '/', _KeyRole.accentOp, key: ValueKey('pad-/')),
        ],
        [
          const _KeyDef('7', '7', _KeyRole.digit, key: ValueKey('pad-7')),
          const _KeyDef('8', '8', _KeyRole.digit, key: ValueKey('pad-8')),
          const _KeyDef('9', '9', _KeyRole.digit, key: ValueKey('pad-9')),
          const _KeyDef('×', '*', _KeyRole.accentOp, key: ValueKey('pad-*')),
        ],
        [
          const _KeyDef('4', '4', _KeyRole.digit, key: ValueKey('pad-4')),
          const _KeyDef('5', '5', _KeyRole.digit, key: ValueKey('pad-5')),
          const _KeyDef('6', '6', _KeyRole.digit, key: ValueKey('pad-6')),
          const _KeyDef('−', '-', _KeyRole.accentOp, key: ValueKey('pad--')),
        ],
        [
          const _KeyDef('1', '1', _KeyRole.digit, key: ValueKey('pad-1')),
          const _KeyDef('2', '2', _KeyRole.digit, key: ValueKey('pad-2')),
          const _KeyDef('3', '3', _KeyRole.digit, key: ValueKey('pad-3')),
          const _KeyDef('+', '+', _KeyRole.accentOp, key: ValueKey('pad-+')),
        ],
        [
          const _KeyDef('±', '±', _KeyRole.digit, key: ValueKey('pad-±')),
          const _KeyDef('0', '0', _KeyRole.digit, key: ValueKey('pad-0')),
          const _KeyDef('.', '.', _KeyRole.digit, key: ValueKey('pad-.')),
          const _KeyDef('=', '=', _KeyRole.accentOp, key: ValueKey('pad-=')),
        ],
      ];

  _KeyDef get _kSin => _KeyDef(
        _pad.second ? 'asin' : 'sin',
        _pad.second ? 'asin' : 'sin',
        _KeyRole.sci,
        key: const ValueKey('pad-sin'),
      );
  _KeyDef get _kCos => _KeyDef(
        _pad.second ? 'acos' : 'cos',
        _pad.second ? 'acos' : 'cos',
        _KeyRole.sci,
        key: const ValueKey('pad-cos'),
      );
  _KeyDef get _kTan => _KeyDef(
        _pad.second ? 'atan' : 'tan',
        _pad.second ? 'atan' : 'tan',
        _KeyRole.sci,
        key: const ValueKey('pad-tan'),
      );
  _KeyDef get _kSinh => _KeyDef(
        _pad.second ? 'asinh' : 'sinh',
        _pad.second ? 'asinh' : 'sinh',
        _KeyRole.sci,
        key: const ValueKey('pad-sinh'),
      );
  _KeyDef get _kCosh => _KeyDef(
        _pad.second ? 'acosh' : 'cosh',
        _pad.second ? 'acosh' : 'cosh',
        _KeyRole.sci,
        key: const ValueKey('pad-cosh'),
      );
  _KeyDef get _kTanh => _KeyDef(
        _pad.second ? 'atanh' : 'tanh',
        _pad.second ? 'atanh' : 'tanh',
        _KeyRole.sci,
        key: const ValueKey('pad-tanh'),
      );
  _KeyDef get _kAngleCycle {
    final nextLbl = switch (_pad.angleMode) {
      CalcAngleMode.deg => 'DMS',
      CalcAngleMode.dms => 'Rad',
      CalcAngleMode.rad => 'Deg',
    };
    return _KeyDef(
      nextLbl,
      'angle-mode',
      _KeyRole.sci,
      highlighted: _pad.angleMode != CalcAngleMode.deg,
      key: const ValueKey('pad-angle-mode'),
    );
  }

  _KeyDef get _kLog => _KeyDef(
        _pad.second ? '10ˣ' : 'log',
        _pad.second ? '10^' : 'log',
        _KeyRole.sci,
        key: const ValueKey('pad-log'),
      );
  _KeyDef get _kLn => _KeyDef(
        _pad.second ? 'eˣ' : 'ln',
        _pad.second ? 'e^' : 'ln',
        _KeyRole.sci,
        key: const ValueKey('pad-ln'),
      );
  _KeyDef get _kSecond => _KeyDef(
        '2nd',
        '2nd',
        _KeyRole.sci,
        highlighted: _pad.second,
        key: const ValueKey('pad-2nd'),
      );
  _KeyDef get _kDms => const _KeyDef(
        '°′″',
        '°′″',
        _KeyRole.sci,
        key: ValueKey('pad-dms'),
      );

  /// 竖屏科学模式上层 6×5 科学函数网格（对标 iOS 26 两层排布，置于 4×5 宽胶囊数字键上方）。
  List<List<_KeyDef>> _portraitSciUpperRows() => [
        [
          const _KeyDef('(', '(', _KeyRole.sci, key: ValueKey('pad-(')),
          const _KeyDef(')', ')', _KeyRole.sci, key: ValueKey('pad-)')),
          const _KeyDef('mc', 'MC', _KeyRole.sci, key: ValueKey('pad-mc')),
          const _KeyDef('m+', 'M+', _KeyRole.sci, key: ValueKey('pad-m+')),
          const _KeyDef('m-', 'M-', _KeyRole.sci, key: ValueKey('pad-m-')),
          const _KeyDef('mr', 'MR', _KeyRole.sci, key: ValueKey('pad-mr')),
        ],
        [
          _kSecond,
          const _KeyDef('x²', 'x²', _KeyRole.sci, key: ValueKey('pad-x2')),
          const _KeyDef('x³', 'x³', _KeyRole.sci, key: ValueKey('pad-x3')),
          const _KeyDef('xʸ', '^', _KeyRole.sci, key: ValueKey('pad-^')),
          const _KeyDef('eˣ', 'e^', _KeyRole.sci, key: ValueKey('pad-ex')),
          const _KeyDef('10ˣ', '10^', _KeyRole.sci, key: ValueKey('pad-10x')),
        ],
        [
          const _KeyDef('¹/x', '1/x', _KeyRole.sci, key: ValueKey('pad-inv')),
          const _KeyDef('√x', '√', _KeyRole.sci, key: ValueKey('pad-sqrt')),
          const _KeyDef('³√x', 'cbrt', _KeyRole.sci, key: ValueKey('pad-cbrt')),
          const _KeyDef('x!', '!', _KeyRole.sci, key: ValueKey('pad-!')),
          _kLn,
          _kLog,
        ],
        [
          _kDms,
          _kSin,
          _kCos,
          _kTan,
          const _KeyDef('e', 'e', _KeyRole.sci, key: ValueKey('pad-e')),
          const _KeyDef('00', '00', _KeyRole.sci, key: ValueKey('pad-00')),
        ],
        [
          const _KeyDef('Ans', 'Ans', _KeyRole.sci, key: ValueKey('pad-Ans')),
          _kSinh,
          _kCosh,
          _kTanh,
          const _KeyDef('π', 'π', _KeyRole.sci, key: ValueKey('pad-π')),
          _kAngleCycle,
        ],
      ];

  /// 平板横屏左侧 3×5 宽科学键区（支持 2nd 就地翻页，搭配右侧 4×5 超宽数字键组成 7 列舒展布局）。
  List<List<_KeyDef>> _landscapeSciLeftRows() {
    if (_pad.second) {
      return [
        [
          _kSecond,
          const _KeyDef('mc', 'MC', _KeyRole.sci, key: ValueKey('pad-mc')),
          const _KeyDef('mr', 'MR', _KeyRole.sci, key: ValueKey('pad-mr')),
        ],
        [_kSin, _kCos, _kTan],
        [
          const _KeyDef('x³', 'x³', _KeyRole.sci, key: ValueKey('pad-x3')),
          const _KeyDef('¹/x', '1/x', _KeyRole.sci, key: ValueKey('pad-inv')),
          const _KeyDef('!', '!', _KeyRole.sci, key: ValueKey('pad-!')),
        ],
        [
          const _KeyDef('eˣ', 'e^', _KeyRole.sci, key: ValueKey('pad-ex')),
          const _KeyDef('10ˣ', '10^', _KeyRole.sci, key: ValueKey('pad-10x')),
          const _KeyDef('Ans', 'Ans', _KeyRole.sci, key: ValueKey('pad-Ans')),
        ],
        [
          _kSinh,
          _kCosh,
          _kAngleCycle,
        ],
      ];
    }
    return [
      [
        _kSecond,
        const _KeyDef('(', '(', _KeyRole.sci, key: ValueKey('pad-(')),
        const _KeyDef(')', ')', _KeyRole.sci, key: ValueKey('pad-)')),
      ],
      [_kSin, _kCos, _kTan],
      [
        const _KeyDef('x²', 'x²', _KeyRole.sci, key: ValueKey('pad-x2')),
        const _KeyDef('√x', '√', _KeyRole.sci, key: ValueKey('pad-sqrt')),
        const _KeyDef('xʸ', '^', _KeyRole.sci, key: ValueKey('pad-^')),
      ],
      [_kLn, _kLog, _kDms],
      [
        const _KeyDef('π', 'π', _KeyRole.sci, key: ValueKey('pad-π')),
        const _KeyDef('e', 'e', _KeyRole.sci, key: ValueKey('pad-e')),
        _kAngleCycle,
      ],
    ];
  }

  Widget _buildCalculatorBody(
    BuildContext context, {
    required BoxConstraints bounds,
    required double horizontalPadding,
    required bool landscapeMerged,
    required bool flatDesktop,
  }) {
    final isSci = landscapeMerged || _tab == _CalcTopTab.scientific;
    final bodyH = math.max(180.0, bounds.maxHeight - 54);
    final maxContentW = flatDesktop ? 1280.0 : double.infinity;
    final contentW = math.min(bounds.maxWidth, maxContentW);
    final isPortraitSciTwoTier = !landscapeMerged && isSci;
    final floatingCompact = !flatDesktop && (contentW < 360 || bodyH < 360);
    final colGap = floatingCompact
        ? 5.0
        : (contentW >= 600 ? 12.0 : (isPortraitSciTwoTier ? 7.0 : 10.0));
    final rowGap = floatingCompact
        ? 5.0
        : (contentW >= 600
            ? (isPortraitSciTwoTier ? 9.0 : 12.0)
            : (isPortraitSciTwoTier ? 7.0 : 10.0));
    final bottomPad = floatingCompact ? 8.0 : 16.0;
    final gridW = math.max(160.0, contentW - horizontalPadding * 2);

    final double keypadH;
    if (isPortraitSciTwoTier) {
      // 竖屏科学模式：上方 6×5 科学键 + 下方 4×5 宽胶囊数字键，总高自适应占视口约 68%
      final desired = contentW >= 600
          ? (bodyH * 0.62).clamp(320.0, 620.0)
          : (bodyH * 0.68).clamp(220.0, 560.0);
      final maxH = math.max(170.0, bodyH - (floatingCompact ? 68.0 : 88.0));
      keypadH = math.min(desired, maxH);
    } else if (landscapeMerged) {
      // 平板横屏 7 列宽胶囊分栏（3fr 科学 + 4.8fr 加宽数字）
      final colW = (gridW - colGap * 6) / 7.8 * 1.2;
      final targetRowH = (colW / 2.25).clamp(40.0, flatDesktop ? 64.0 : 72.0);
      final desired = targetRowH * 5 + rowGap * 4 + bottomPad;
      final maxH = math.max(190.0, bodyH - (bodyH < 420 ? 84.0 : 116.0));
      keypadH =
          math.min(desired, math.min(maxH, bodyH * 0.64)).clamp(180.0, maxH);
    } else {
      // 基础模式：手机竖屏呈饱满圆键（宽高比约 1.05），平板呈宽胶囊（约 2.1）
      final colW = (gridW - colGap * 3) / 4;
      final aspect = contentW >= 600 ? 2.1 : 1.08;
      final maxRowH = flatDesktop ? 64.0 : (contentW >= 600 ? 82.0 : 88.0);
      final targetRowH = (colW / aspect).clamp(32.0, maxRowH);
      final desired = targetRowH * 5 + rowGap * 4 + bottomPad;
      final maxH = math.max(160.0, bodyH - (floatingCompact ? 76.0 : 110.0));
      keypadH =
          math.min(desired, math.min(maxH, bodyH * 0.60)).clamp(150.0, maxH);
    }

    return Focus(
      focusNode: _keyFocus,
      autofocus: true,
      onKeyEvent: _handlePhysicalKey,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxContentW),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _buildDisplayZone(
                  context,
                  horizontalPadding: horizontalPadding,
                  compactHeight: bodyH - keypadH < 120,
                  showAngleIndicator: isSci,
                ),
              ),
              SizedBox(
                height: keypadH,
                child: _CalcKeypadGrid(
                  flatDesktop: flatDesktop,
                  horizontalPadding: horizontalPadding,
                  bottomPadding: bottomPad,
                  colGap: colGap,
                  rowGap: rowGap,
                  landscapeSplit: landscapeMerged,
                  portraitTwoTier: isPortraitSciTwoTier,
                  sciRows: landscapeMerged
                      ? _landscapeSciLeftRows()
                      : (isPortraitSciTwoTier
                          ? _portraitSciUpperRows()
                          : const []),
                  numRows: _basicRows(),
                  onPressKey: _pressKey,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // 换算分组卡片页（对齐图 2：测绘高程/公式 + 单位换算 + 工程进制）
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildConvertHub(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = IosColors.blue(scheme.brightness);

    Widget groupCard(List<_ConvertMenuItem> items) {
      return SurfaceCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  indent: 52,
                  endIndent: 14,
                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                ),
              InkWell(
                key: ValueKey('convert-item-${items[i].id.name}'),
                onTap: () => setState(() {
                  _subTool = items[i].id;
                  _convValueCtrl.clear();
                  _radixInputCtrl.clear();
                  _calc();
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(items[i].icon, size: 22, color: items[i].color),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.tr(items[i].title),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface,
                              ),
                            ),
                            if (items[i].subtitle != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                context.tr(items[i].subtitle!),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return SingleChildScrollView(
      key: const ValueKey('calc-convert-scroll'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              groupCard([
                _ConvertMenuItem(
                  id: _ConvertToolId.levelingStation,
                  title: '水准单站与转点高程',
                  subtitle: '已知高程 H_A + 后视 a / 前视 b 一键顺推转点',
                  icon: Icons.height_rounded,
                  color: accent,
                ),
                _ConvertMenuItem(
                  id: _ConvertToolId.trigElevation,
                  title: '三角高程',
                  subtitle: '斜距/平距、竖直角/天顶距与球气差改正',
                  icon: Icons.change_history_rounded,
                  color: accent,
                ),
                _ConvertMenuItem(
                  id: _ConvertToolId.formulaLib,
                  title: '测量公式',
                  subtitle: '自由表达式代入与工程测量内置公式库',
                  icon: Icons.functions_rounded,
                  color: IosColors.teal(scheme.brightness),
                ),
              ]),
              const SizedBox(height: 14),
              groupCard([
                _ConvertMenuItem(
                  id: _ConvertToolId.length,
                  title: '长度',
                  subtitle: 'm · cm · mm · km · ft · in',
                  icon: Icons.straighten_rounded,
                  color: IosColors.green(scheme.brightness),
                ),
                _ConvertMenuItem(
                  id: _ConvertToolId.area,
                  title: '面积',
                  subtitle: 'm² · 亩 · 公顷 · km²',
                  icon: Icons.crop_square_rounded,
                  color: IosColors.green(scheme.brightness),
                ),
                _ConvertMenuItem(
                  id: _ConvertToolId.volume,
                  title: '体积与土方',
                  subtitle: 'm³ · 万m³ · cm³ · L',
                  icon: Icons.view_in_ar_rounded,
                  color: IosColors.green(scheme.brightness),
                ),
                _ConvertMenuItem(
                  id: _ConvertToolId.angleSlope,
                  title: '角度与坡度',
                  subtitle: '度分秒 DMS · 十进制度 · 弧度 · 密位 · 坡度',
                  icon: Icons.architecture_rounded,
                  color: IosColors.orange(scheme.brightness),
                ),
              ]),
              const SizedBox(height: 14),
              groupCard([
                _ConvertMenuItem(
                  id: _ConvertToolId.radix,
                  title: '进制',
                  subtitle: '二八十十六进制互转',
                  icon: Icons.code_rounded,
                  color: IosColors.orange(scheme.brightness),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConvertSubTool(BuildContext context, _ConvertToolId tool) {
    final settings = SettingsScope.of(context);
    final digits = settings.coordDigits;
    final scheme = Theme.of(context).colorScheme;

    if (tool == _ConvertToolId.formulaLib) {
      return InputOnlyFocusTraversalGroup(
        debugLabel: 'CalcSubTool:formula',
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: const FormulaPage(inline: true),
            ),
          ),
        ),
      );
    }

    Widget content;
    switch (tool) {
      case _ConvertToolId.levelingStation:
        content = _buildLevelingStationSub(context, digits);
      case _ConvertToolId.trigElevation:
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _buildTrigSection(context, settings, digits, scheme),
        );
      case _ConvertToolId.length:
        content = _buildLinearUnitSub(
          context,
          title: '长度换算',
          units: const [
            ('米 (m)', 1.0),
            ('厘米 (cm)', 0.01),
            ('毫米 (mm)', 0.001),
            ('千米 (km)', 1000.0),
            ('英尺 (ft)', 0.3048),
            ('英寸 (in)', 0.0254),
          ],
          selectedIndex: _lengthFromIdx,
          onIndexChanged: (i) => setState(() => _lengthFromIdx = i),
          digits: math.max(digits, 4),
        );
      case _ConvertToolId.area:
        content = _buildLinearUnitSub(
          context,
          title: '面积换算',
          units: const [
            ('平方米 (m²)', 1.0),
            ('亩', 666.66666666667),
            ('公顷 (hm²)', 10000.0),
            ('平方千米 (km²)', 1000000.0),
          ],
          selectedIndex: _areaFromIdx,
          onIndexChanged: (i) => setState(() => _areaFromIdx = i),
          digits: math.max(digits, 4),
        );
      case _ConvertToolId.volume:
        content = _buildLinearUnitSub(
          context,
          title: '体积与土方换算',
          units: const [
            ('立方米 (m³)', 1.0),
            ('万立方米 (万m³)', 10000.0),
            ('升 (L)', 0.001),
            ('立方厘米 (cm³)', 0.000001),
          ],
          selectedIndex: _volumeFromIdx,
          onIndexChanged: (i) => setState(() => _volumeFromIdx = i),
          digits: math.max(digits, 4),
        );
      case _ConvertToolId.angleSlope:
        content = _buildAngleSlopeSub(context, settings);
      case _ConvertToolId.radix:
        content = _buildRadixSub(context);
      case _ConvertToolId.formulaLib:
        content = const SizedBox.shrink();
    }

    return InputOnlyFocusTraversalGroup(
      debugLabel: 'CalcSubTool:${tool.name}',
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _buildLevelingStationSub(BuildContext context, int digits) {
    final ha = _parseNumber(_levStartH.text);
    final a = _parseNumber(_levBackA.text);
    final b = _parseNumber(_levForeB.text);
    final hi = (ha != null && a != null) ? ha + a : null;
    final hDiff = (a != null && b != null) ? a - b : null;
    final hb = (hi != null && b != null) ? hi - b : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.tr('水准单站与转点高程'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Tooltip(
                    message: context.tr('从控制点库选择起点'),
                    child: IconButton(
                      key: const ValueKey('elev-lev-pick-cp'),
                      icon: const Icon(Icons.place_outlined, size: 18),
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        final cp = await showControlPointPicker(
                          context,
                          title: '选择起算水准点',
                        );
                        if (cp == null || !context.mounted) return;
                        if (cp.h == null) {
                          SurveyToast.warning(
                            context,
                            context.tr('该控制点未记录高程 H'),
                          );
                          return;
                        }
                        setState(() {
                          _levStartH.text = fmt(cp.h!, digits);
                        });
                        _syncLevelingStationLivePlot();
                      },
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('sub-load-sample-btn'),
                    onPressed: _loadLevelingSample,
                    child: const LocalText('填入示例'),
                  ),
                  TextButton(
                    onPressed: _clearLeveling,
                    child: const LocalText('清空'),
                  ),
                ],
              ),
              const SizedBox(height: Insets.s),
              NumberField(
                key: const ValueKey('elev-lev-ha'),
                controller: _levStartH,
                label: '已知高程 H_A',
                unit: 'm',
                onChanged: (_) {
                  setState(() {});
                  _syncLevelingStationLivePlot();
                },
              ),
              const SizedBox(height: Insets.m),
              Row(
                children: [
                  Expanded(
                    child: NumberField(
                      key: const ValueKey('elev-lev-a'),
                      controller: _levBackA,
                      label: '后视读数 a',
                      unit: 'm',
                      onChanged: (_) {
                        setState(() {});
                        _syncLevelingStationLivePlot();
                      },
                    ),
                  ),
                  const SizedBox(width: Insets.m),
                  Expanded(
                    child: NumberField(
                      key: const ValueKey('elev-lev-b'),
                      controller: _levForeB,
                      label: '前视读数 b',
                      unit: 'm',
                      onChanged: (_) {
                        setState(() {});
                        _syncLevelingStationLivePlot();
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: Insets.m),
        if (hb == null && hi == null)
          EmptyResultCard(
            message: '填写已知高程与后视/前视读数后即时输出视线高与前视高程',
            onLoadSample: _loadLevelingSample,
          )
        else
          SurfaceCard(
            tone: CardTone.accent,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hb != null)
                  ResultTile(
                    label: '前视高程 H_B',
                    value: fmt(hb, digits),
                    unit: 'm',
                    emphasis: true,
                  ),
                if (hi != null)
                  ResultTile(
                    label: '视线高 H_i',
                    value: fmt(hi, digits),
                    unit: 'm',
                  ),
                if (hDiff != null)
                  ResultTile(
                    label: '高差 h',
                    value: fmt(hDiff, digits),
                    unit: 'm',
                    note: '${fmt(hDiff * 1000, 1)} mm',
                  ),
                if (hb != null) ...[
                  const SizedBox(height: Insets.m),
                  Wrap(
                    spacing: Insets.s,
                    runSpacing: Insets.s,
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('elev-lev-carry'),
                        onPressed: () {
                          SurveyHaptics.light(context);
                          setState(() {
                            _levStartH.text = fmt(hb, digits);
                            _levBackA.clear();
                            _levForeB.clear();
                          });
                        },
                        icon: const Icon(Icons.redo_rounded, size: 17),
                        label: const LocalText('转点顺推（H_B → H_A）'),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('elev-lev-save-cp'),
                        onPressed: () async {
                          final store = ControlPointScope.maybeRead(context);
                          if (store == null) return;
                          final idx = store.points.length + 1;
                          final name = 'H$idx';
                          await store.add(
                            name: name,
                            x: 0,
                            y: 0,
                            h: hb,
                            group: context.tr('水准成果'),
                            note: context.tr('水准单站高程'),
                          );
                          if (!context.mounted) return;
                          SurveyToast.success(
                            context,
                            context.tr('已存入控制点库：{name}', {'name': name}),
                          );
                        },
                        icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                        label: const LocalText('存入控制点库'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildLinearUnitSub(
    BuildContext context, {
    required String title,
    required List<(String label, double toBase)> units,
    required int selectedIndex,
    required ValueChanged<int> onIndexChanged,
    required int digits,
  }) {
    final val = _parseNumber(_convValueCtrl.text);
    final baseVal = val == null ? null : val * units[selectedIndex].$2;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr(title),
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: Insets.m),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < units.length; i++)
                    ChoiceChip(
                      label: LocalText(units[i].$1),
                      selected: selectedIndex == i,
                      onSelected: (_) => onIndexChanged(i),
                    ),
                ],
              ),
              const SizedBox(height: Insets.m),
              NumberField(
                controller: _convValueCtrl,
                label: '输入值',
                allowNegative: true,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        const SizedBox(height: Insets.m),
        if (baseVal == null)
          const EmptyResultCard(message: '输入数值后实时换算各单位')
        else
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (label, toBase) in units)
                  ResultTile(
                    label: label,
                    value: fmt(baseVal / toBase, digits)
                        .replaceFirst(RegExp(r'\.?0+$'), ''),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildAngleSlopeSub(BuildContext context, AppSettings settings) {
    final raw = _convValueCtrl.text.trim();
    double? deg;
    if (raw.isNotEmpty) {
      try {
        deg = switch (_angleFromIdx) {
          0 => parseAngle(raw, mode: AngleInputMode.dmsCompact),
          1 => double.tryParse(raw),
          2 =>
            double.tryParse(raw) == null ? null : radToDeg(double.parse(raw)),
          _ => double.tryParse(raw) == null
              ? null
              : radToDeg(math.atan(double.parse(raw) / 100.0)),
        };
      } on FormatException {
        deg = null;
      }
    }
    final rad = deg == null ? null : degToRad(deg);
    final slopePct = rad == null ? null : math.tan(rad) * 100.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr('角度与坡度'),
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: Insets.m),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (i, label) in const [
                    (0, '度分秒'),
                    (1, '十进制度'),
                    (2, '弧度'),
                    (3, '百分比坡度'),
                  ])
                    ChoiceChip(
                      label: LocalText(label),
                      selected: _angleFromIdx == i,
                      onSelected: (_) => setState(() => _angleFromIdx = i),
                    ),
                ],
              ),
              const SizedBox(height: Insets.m),
              TextValueField(
                controller: _convValueCtrl,
                label: '输入值',
                hint: _angleFromIdx == 0 ? '45.3000' : '45',
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        const SizedBox(height: Insets.m),
        if (deg == null || rad == null)
          const EmptyResultCard(message: '输入角度或坡度值后实时互转')
        else
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ResultTile(
                  label: '度分秒',
                  value: ElevationPad.formatDms(deg),
                  emphasis: true,
                ),
                ResultTile(
                  label: '十进制度',
                  value: fmt(deg, 6),
                  unit: '°',
                ),
                ResultTile(
                  label: '弧度',
                  value: fmt(rad, 6),
                  unit: 'rad',
                ),
                ResultTile(
                  label: '密位（6000 制）',
                  value: fmt(deg / 0.06, 2),
                ),
                if (slopePct != null &&
                    slopePct.isFinite &&
                    slopePct.abs() < 1e6)
                  ResultTile(
                    label: '百分比坡度',
                    value: fmt(slopePct, 3),
                    unit: '%',
                    note: '${fmt(slopePct * 10, 1)} ‰',
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildRadixSub(BuildContext context) {
    final cleaned = _radixInputCtrl.text.trim().replaceAll(' ', '');
    final parsed =
        cleaned.isEmpty ? null : int.tryParse(cleaned, radix: _radixBase);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr('进制'),
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: Insets.m),
              SurveySegmentedControl<int>(
                alwaysSlide: true,
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 2, label: Text('BIN')),
                  ButtonSegment(value: 8, label: Text('OCT')),
                  ButtonSegment(value: 10, label: Text('DEC')),
                  ButtonSegment(value: 16, label: Text('HEX')),
                ],
                selected: {_radixBase},
                onSelectionChanged: (v) => setState(() => _radixBase = v.first),
              ),
              const SizedBox(height: Insets.m),
              TextValueField(
                key: const ValueKey('calc-radix-input'),
                controller: _radixInputCtrl,
                label: '输入整数',
                hint: _radixBase == 16 ? 'FF' : '255',
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        const SizedBox(height: Insets.m),
        if (parsed == null)
          const EmptyResultCard(message: '输入整数后即时转换二、八、十、十六进制')
        else
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ResultTile(
                  label: 'HEX (16)',
                  value: parsed.toRadixString(16).toUpperCase(),
                  emphasis: true,
                ),
                ResultTile(
                  label: 'DEC (10)',
                  value: parsed.toString(),
                ),
                ResultTile(
                  label: 'OCT (8)',
                  value: parsed.toRadixString(8),
                ),
                ResultTile(
                  label: 'BIN (2)',
                  value: parsed.toRadixString(2),
                ),
              ],
            ),
          ),
      ],
    );
  }

  List<Widget> _buildTrigSection(
    BuildContext context,
    AppSettings settings,
    int digits,
    ColorScheme scheme,
  ) {
    final res = _trigResult;
    const unit = 'm';
    return [
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr('三角高程'),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                SkipFocusTraversal(
                  child: Tooltip(
                    message: context.tr('从控制点库选择起点'),
                    child: IconButton(
                      key: const ValueKey('elev-trig-pick-cp'),
                      icon: const Icon(Icons.place_outlined, size: 18),
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        final cp = await showControlPointPicker(
                          context,
                          title: '选择起算水准点',
                        );
                        if (cp == null || !context.mounted) return;
                        if (cp.h == null) {
                          SurveyToast.warning(
                            context,
                            context.tr('该控制点未记录高程 H'),
                          );
                          return;
                        }
                        _trigStartH.text = fmt(cp.h!, 3);
                        _calc();
                      },
                    ),
                  ),
                ),
                SkipFocusTraversal(
                  child: TextButton(
                    key: const ValueKey('sub-load-sample-btn'),
                    onPressed: _loadTrigSample,
                    child: const LocalText('填入示例'),
                  ),
                ),
                SkipFocusTraversal(
                  child: TextButton(
                    onPressed: _clearTrig,
                    child: const LocalText('清空'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Insets.s),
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
      const SizedBox(height: Insets.m),
      if (_error != null)
        SurveyAlert(tone: AlertTone.error, title: '输入提示', message: _error!)
      else if (res == null)
        EmptyResultCard(onLoadSample: _loadTrigSample)
      else
        SurfaceCard(
          tone: CardTone.accent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ResultTile(
                label: '待定点高程 H_B',
                value: fmt(res.targetElevationM, digits),
                unit: unit,
                emphasis: true,
              ),
              ResultTile(
                label: '高差 h',
                value: fmt(res.heightDiffM, digits),
                unit: unit,
              ),
              ResultTile(
                label: '初算高差 h₀',
                value: fmt(res.rawDiffM, digits),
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
                value: fmt(res.horizontalDistanceM, digits),
                unit: unit,
              ),
              ResultTile(
                label: '斜距 S',
                value: fmt(res.slopeDistanceM, digits),
                unit: unit,
              ),
            ],
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final flatDesktop = usesFlatDesktopControls(context);

    if (WindowsNavigationScope.read(context) != null) {
      WindowsPageCommandScope.register(
        context,
        WindowsPageCommands(
          draftId: draftPageId,
          supportsDxf: () => false,
          exporters: {
            for (final format in ExportFormat.values)
              if (format != ExportFormat.dxf)
                format: () => PageActions.runExport(
                      context,
                      buildTable: _buildTable,
                      format: format,
                    ),
          },
        ),
      );
    }

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) {
            final landscapeMerged =
                bounds.maxWidth >= 580 && bounds.maxWidth > bounds.maxHeight;
            final hPad = bounds.maxWidth >= 600
                ? 24.0
                : (bounds.maxWidth < 360 ? 8.0 : 14.0);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SkipFocusTraversal(
                  child: _buildTopBar(
                    context,
                    maxWidth: bounds.maxWidth,
                    horizontalPadding: hPad,
                    landscapeMerged: landscapeMerged,
                    flatDesktop: flatDesktop,
                  ),
                ),
                Expanded(
                  child: _tab == _CalcTopTab.convert
                      ? (_subTool == null
                          ? _buildConvertHub(context)
                          : _buildConvertSubTool(context, _subTool!))
                      : _buildCalculatorBody(
                          context,
                          bounds: bounds,
                          horizontalPadding: hPad,
                          landscapeMerged: landscapeMerged,
                          flatDesktop: flatDesktop,
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 物理微压感按键网格：每颗键独立拥有 `RepaintBoundary` 与按压动画，
/// 通过宽容边界 `Listener` 触发输入，避免轻微移指吞键与整台键盘重建掉帧。
class _CalcKeypadGrid extends StatelessWidget {
  const _CalcKeypadGrid({
    required this.flatDesktop,
    required this.horizontalPadding,
    required this.bottomPadding,
    required this.colGap,
    required this.rowGap,
    required this.landscapeSplit,
    required this.portraitTwoTier,
    required this.sciRows,
    required this.numRows,
    required this.onPressKey,
  });

  final bool flatDesktop;
  final double horizontalPadding;
  final double bottomPadding;
  final double colGap;
  final double rowGap;
  final bool landscapeSplit;
  final bool portraitTwoTier;
  final List<List<_KeyDef>> sciRows;
  final List<List<_KeyDef>> numRows;
  final ValueChanged<String> onPressKey;

  Widget _buildRowGrid({
    required List<List<_KeyDef>> rows,
    required double colGap,
    required double rowGap,
    required double digitFont,
    required double sciFont,
  }) {
    return Column(
      children: [
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) SizedBox(height: rowGap),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var c = 0; c < rows[r].length; c++) ...[
                  if (c > 0) SizedBox(width: colGap),
                  Expanded(
                    child: _CalcKeyCap(
                      spec: rows[r][c],
                      flatDesktop: flatDesktop,
                      fontSize:
                          rows[r][c].role == _KeyRole.sci ? sciFont : digitFont,
                      onPressKey: onPressKey,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, bounds) {
        final availH = math.max(120.0, bounds.maxHeight - bottomPadding);
        final numRowH = portraitTwoTier
            ? ((availH * 0.53 - rowGap * 4) / 5).clamp(24.0, 74.0)
            : ((availH - rowGap * 4) / 5).clamp(28.0, 84.0);
        final sciRowH = portraitTwoTier
            ? ((availH * 0.44 - rowGap * 4) / 5).clamp(20.0, 56.0)
            : numRowH;
        final digitFont = (numRowH * 0.45).clamp(14.0, 30.0);
        final sciFont = (sciRowH * 0.39).clamp(11.5, 20.0);

        final Widget gridBody;
        if (landscapeSplit) {
          // 平板横屏：3fr 测量科学键 + 4.8fr 加宽数字胶囊，7 列舒展零拥挤
          gridBody = Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 30,
                child: _buildRowGrid(
                  rows: sciRows,
                  colGap: colGap,
                  rowGap: rowGap,
                  digitFont: digitFont,
                  sciFont: sciFont,
                ),
              ),
              SizedBox(width: colGap + 4),
              Expanded(
                flex: 48,
                child: _buildRowGrid(
                  rows: numRows,
                  colGap: colGap,
                  rowGap: rowGap,
                  digitFont: digitFont,
                  sciFont: sciFont,
                ),
              ),
            ],
          );
        } else if (portraitTwoTier) {
          // 竖屏科学模式：上方 6×5 紧凑科学键 + 下方 4×5 饱满宽胶囊数字键
          gridBody = Column(
            children: [
              Expanded(
                flex: 45,
                child: _buildRowGrid(
                  rows: sciRows,
                  colGap: math.max(4.0, colGap - 2),
                  rowGap: math.max(4.0, rowGap - 1),
                  digitFont: digitFont,
                  sciFont: sciFont,
                ),
              ),
              SizedBox(height: rowGap + 2),
              Expanded(
                flex: 55,
                child: _buildRowGrid(
                  rows: numRows,
                  colGap: colGap,
                  rowGap: rowGap,
                  digitFont: digitFont,
                  sciFont: sciFont,
                ),
              ),
            ],
          );
        } else {
          gridBody = _buildRowGrid(
            rows: numRows,
            colGap: colGap,
            rowGap: rowGap,
            digitFont: digitFont,
            sciFont: sciFont,
          );
        }

        return Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            0,
            horizontalPadding,
            bottomPadding,
          ),
          child: gridBody,
        );
      },
    );
  }
}

/// 单键独立微压感键帽：按下时仅在本键 `RepaintBoundary` 内轻缩 `0.94x` 并柔和提亮，
/// 不覆盖邻键；抬手只要在键区 `14dp` 容差内即精准上屏，解决手指微移吞键问题。
class _CalcKeyCap extends StatefulWidget {
  const _CalcKeyCap({
    required this.spec,
    required this.flatDesktop,
    required this.fontSize,
    required this.onPressKey,
  });

  final _KeyDef spec;
  final bool flatDesktop;
  final double fontSize;
  final ValueChanged<String> onPressKey;

  @override
  State<_CalcKeyCap> createState() => _CalcKeyCapState();
}

class _CalcKeyCapState extends State<_CalcKeyCap>
    with SingleTickerProviderStateMixin {
  static const double _kSlopPadding = 14.0;

  AnimationController? _controller;
  AnimationController get _pressCtrl => _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 60),
        reverseDuration: const Duration(milliseconds: 120),
      );

  int? _activePointer;
  bool _inside = false;

  @override
  void dispose() {
    // 桌面按键不使用按压动画，销毁时避免首次创建 Ticker。
    _controller?.dispose();
    super.dispose();
  }

  bool _hitWithinTolerance(Offset localPosition) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return true;
    final size = box.size;
    return localPosition.dx >= -_kSlopPadding &&
        localPosition.dy >= -_kSlopPadding &&
        localPosition.dx <= size.width + _kSlopPadding &&
        localPosition.dy <= size.height + _kSlopPadding;
  }

  void _setPressed(bool pressed) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pressCtrl.value = pressed ? 1.0 : 0.0;
      return;
    }
    if (pressed) {
      unawaited(_pressCtrl.forward());
    } else {
      unawaited(_pressCtrl.reverse());
    }
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    _inside = true;
    _setPressed(true);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (_activePointer != event.pointer) return;
    final nowInside = _hitWithinTolerance(event.localPosition);
    if (nowInside != _inside) {
      _inside = nowInside;
      _setPressed(nowInside);
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (_activePointer != event.pointer) return;
    final trigger = _inside || _hitWithinTolerance(event.localPosition);
    _activePointer = null;
    _inside = false;
    _setPressed(false);
    if (trigger) {
      widget.onPressKey(widget.spec.action);
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (_activePointer != event.pointer) return;
    _activePointer = null;
    _inside = false;
    _setPressed(false);
  }

  ({Color bg, Color pressedBg, Color fg, Color? border}) _colorsFor(
    BuildContext context,
    _KeyDef spec,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final accent = IosColors.blue(scheme.brightness);
    switch (spec.role) {
      case _KeyRole.accentOp:
        return (
          bg: accent,
          pressedBg: Color.lerp(accent, Colors.white, dark ? 0.24 : 0.18)!,
          fg: Colors.white,
          border: null,
        );
      case _KeyRole.utility:
        final base = dark ? const Color(0xFF4B4D56) : const Color(0xFFDCE0E8);
        return (
          bg: base,
          pressedBg: Color.lerp(base, Colors.white, dark ? 0.20 : 0.34)!,
          fg: scheme.onSurface,
          border: dark
              ? Colors.white.withValues(alpha: 0.12)
              : const Color(0xFFC8CDD8),
        );
      case _KeyRole.digit:
        final base = dark ? const Color(0xFF2B2C32) : Colors.white;
        return (
          bg: base,
          pressedBg: dark
              ? const Color(0xFF444752)
              : Color.lerp(Colors.white, accent, 0.12)!,
          fg: scheme.onSurface,
          border: dark
              ? Colors.white.withValues(alpha: 0.10)
              : const Color(0xFFD6D8DE),
        );
      case _KeyRole.sci:
        final base = spec.highlighted
            ? (dark ? const Color(0xFF2F3646) : accent.withValues(alpha: 0.14))
            : (dark ? const Color(0xFF1C1D22) : const Color(0xFFEFF1F6));
        return (
          bg: base,
          pressedBg:
              dark ? const Color(0xFF363A46) : Color.lerp(base, accent, 0.14)!,
          fg: spec.highlighted
              ? (dark ? const Color(0xFF6BA6FF) : accent)
              : scheme.onSurface.withValues(alpha: 0.94),
          border: spec.highlighted
              ? accent.withValues(alpha: dark ? 0.45 : 0.38)
              : (dark
                  ? Colors.white.withValues(alpha: 0.08)
                  : const Color(0xFFD6D8DE)),
        );
    }
  }

  /// 使用标准 ASCII 底数+真实上标排版渲染幂函数键帽，避免 Android 17 等系统字体缺少
  /// Unicode 修饰上标（ʸ U+02B8 / ˣ U+02E3）导致键帽出现空白缺字。
  static const Map<String, ({String base, String sup})> _kSuperscriptLabels = {
    'x²': (base: 'x', sup: '2'),
    'x³': (base: 'x', sup: '3'),
    'xʸ': (base: 'x', sup: 'y'),
    'eˣ': (base: 'e', sup: 'x'),
    '10ˣ': (base: '10', sup: 'x'),
  };

  Widget _buildKeyLabel(String label, TextStyle style) {
    final supSpec = _kSuperscriptLabels[label];
    if (supSpec != null) {
      final baseSize = style.fontSize ?? widget.fontSize;
      return Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(supSpec.base, maxLines: 1, style: style),
          Transform.translate(
            offset: Offset(0.5, -baseSize * 0.14),
            child: Text(
              supSpec.sup,
              maxLines: 1,
              style: style.copyWith(
                fontSize: baseSize * 0.64,
                height: 1.0,
              ),
            ),
          ),
        ],
      );
    }
    return Text(
      label,
      maxLines: 1,
      style: style,
    );
  }

  Widget _buildPillBody({
    required BuildContext context,
    required ({Color bg, Color pressedBg, Color fg, Color? border}) palette,
    required double pressT,
  }) {
    final spec = widget.spec;
    final bg = Color.lerp(palette.bg, palette.pressedBg, pressT)!;
    final effectiveFont = spec.label == '°′″'
        ? widget.fontSize * 1.18
        : spec.role == _KeyRole.accentOp
            ? widget.fontSize * 1.14
            : widget.fontSize;
    final radius =
        BorderRadius.circular(widget.flatDesktop ? Radii.chip : Radii.pill);
    final labelStyle = TextStyle(
      fontSize: effectiveFont,
      letterSpacing: spec.label == '°′″' ? 1.0 : null,
      fontWeight: spec.role == _KeyRole.accentOp ||
              spec.role == _KeyRole.utility ||
              spec.highlighted ||
              spec.label == '°′″'
          ? FontWeight.w600
          : FontWeight.w500,
      color: palette.fg,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        border: palette.border == null
            ? null
            : Border.all(
                color: palette.border!,
                width: widget.flatDesktop ? 0.8 : 0.65,
              ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: spec.icon != null
                ? Icon(spec.icon, size: effectiveFont * 1.04, color: palette.fg)
                : _buildKeyLabel(spec.label, labelStyle),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    final palette = _colorsFor(context, spec);
    final radius =
        BorderRadius.circular(widget.flatDesktop ? Radii.chip : Radii.pill);

    if (widget.flatDesktop) {
      return RepaintBoundary(
        child: Material(
          color: palette.bg,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: palette.border == null
                ? BorderSide.none
                : BorderSide(color: palette.border!, width: 0.8),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: spec.key,
            onTap: () => widget.onPressKey(spec.action),
            borderRadius: radius,
            child: _buildPillBody(
              context: context,
              palette: palette,
              pressT: 0,
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: Semantics(
        button: true,
        label: spec.label,
        onTap: () => widget.onPressKey(spec.action),
        child: Listener(
          key: spec.key,
          behavior: HitTestBehavior.opaque,
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: _handlePointerUp,
          onPointerCancel: _handlePointerCancel,
          child: AnimatedBuilder(
            animation: _pressCtrl,
            builder: (context, _) {
              final t = Curves.easeOutCubic.transform(_pressCtrl.value);
              final scale = 1.0 - 0.06 * t;
              return Transform.scale(
                scale: scale,
                child: _buildPillBody(
                  context: context,
                  palette: palette,
                  pressT: t,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

enum _KeyRole { digit, utility, accentOp, sci }

class _KeyDef {
  const _KeyDef(
    this.label,
    this.action,
    this.role, {
    this.icon,
    this.highlighted = false,
    this.key,
  });

  final String label;
  final String action;
  final _KeyRole role;
  final IconData? icon;
  final bool highlighted;
  final Key? key;
}

class _ConvertMenuItem {
  const _ConvertMenuItem({
    required this.id,
    required this.title,
    this.subtitle,
    required this.icon,
    required this.color,
  });

  final _ConvertToolId id;
  final String title;
  final String? subtitle;
  final IconData icon;
  final Color color;
}
