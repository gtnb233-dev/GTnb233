import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import '../../widgets/compact_controls.dart';
import '../../widgets/haptics.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../../engine/rust_bridge.dart';
import '../../../export/export_service.dart';
import '../../../export/leveling_handbook_xlsx.dart';
import '../../../export/survey_forms.dart';
import '../../../export/xlsx_writer.dart';
import '../../../l10n/survey_strings.dart';
import '../../../state/control_points.dart';
import '../../../state/live_plot_controller.dart';
import '../../../state/settings.dart';
import '../../../theme/tokens.dart';
import '../../page_scaffold.dart';
import '../../widgets/draft_mixin.dart';
import '../../widgets/gnss_chip.dart';
import '../../widgets/page_actions.dart';
import '../../widgets/point_names_dialog.dart';
import '../../widgets/widgets.dart';
import '../../widgets/workspace_commands.dart';
import '../../widgets/workspace_points.dart';
import 'control_points_page.dart';

/// 手簿一行的输入状态（默认 2×3 六格直读距或 8 格上下丝读数 + 转点点号 TP）。
class LevelingBookRow {
  LevelingBookRow(int index, {String? name})
      : name = TextEditingController(text: name ?? 'TP${index + 1}');

  final TextEditingController name;

  final backDirect = TextEditingController();
  final frontDirect = TextEditingController();
  final backUpper = TextEditingController();
  final backLower = TextEditingController();
  final frontUpper = TextEditingController();
  final frontLower = TextEditingController();
  final backBlack = TextEditingController();
  final backRed = TextEditingController();
  final frontBlack = TextEditingController();
  final frontRed = TextEditingController();
  final _readingFocus = <TextEditingController, FocusNode>{};

  FocusNode focusFor(TextEditingController controller) =>
      _readingFocus.putIfAbsent(controller, FocusNode.new);

  List<TextEditingController> entryOrder(
    bool electronic, {
    bool stadiaWires = true,
  }) =>
      [
        if (electronic || !stadiaWires)
          backDirect
        else ...[
          backUpper,
          backLower,
        ],
        backBlack,
        backRed,
        if (electronic || !stadiaWires)
          frontDirect
        else ...[
          frontUpper,
          frontLower,
        ],
        frontBlack,
        frontRed,
      ];

  /// 8 个读数（顺序与 [LevelingBookRow.toObservation] 一致）。
  List<TextEditingController> get readings => <TextEditingController>[
        backUpper,
        backLower,
        frontUpper,
        frontLower,
        backBlack,
        backRed,
        frontBlack,
        frontRed,
      ];

  Map<String, TextEditingController> get fields =>
      <String, TextEditingController>{
        'backDirect': backDirect,
        'frontDirect': frontDirect,
        'backUpper': backUpper,
        'backLower': backLower,
        'frontUpper': frontUpper,
        'frontLower': frontLower,
        'backBlack': backBlack,
        'backRed': backRed,
        'frontBlack': frontBlack,
        'frontRed': frontRed,
      };

  static double? _parseNonNeg(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    final d = double.tryParse(t);
    if (d == null || !d.isFinite || d < 0) return null;
    return d;
  }

  /// 读数齐了才算「本站完成」，支持 2×3 直读平距 6 格与传统上下丝 8 格，以及双面尺常数自动识别。
  DoubleStaffObservation? toObservation(
    double kBack,
    double kFront, {
    bool electronic = false,
    bool autoK = false,
    bool preferStadiaWires = false,
  }) {
    final bb = _parseNonNeg(backBlack);
    final br = _parseNonNeg(backRed);
    final fb = _parseNonNeg(frontBlack);
    final fr = _parseNonNeg(frontRed);
    if (bb == null || br == null || fb == null || fr == null) return null;

    final bd = _parseNonNeg(backDirect);
    final fd = _parseNonNeg(frontDirect);
    if (electronic) {
      if (bd == null || fd == null) return null;
      // 数字/电子水准仪配单面条码因瓦尺，两次读数无红黑面尺常数差（K 恒为 0）。
      return DoubleStaffObservation(
        backUpper: 0,
        backLower: 0,
        frontUpper: 0,
        frontLower: 0,
        backDirectM: bd,
        frontDirectM: fd,
        backBlack: bb,
        backRed: br,
        frontBlack: fb,
        frontRed: fr,
        kBack: 0,
        kFront: 0,
      );
    }

    final effKBack = autoK
        ? ((br - bb - 4687).abs() <= (br - bb - 4787).abs() ? 4687.0 : 4787.0)
        : kBack;
    final effKFront = autoK
        ? ((fr - fb - 4687).abs() <= (fr - fb - 4787).abs() ? 4687.0 : 4787.0)
        : kFront;

    final bu = _parseNonNeg(backUpper);
    final bl = _parseNonNeg(backLower);
    final fu = _parseNonNeg(frontUpper);
    final fl = _parseNonNeg(frontLower);
    final hasWires = bu != null && bl != null && fu != null && fl != null;
    final hasDirect = bd != null && fd != null;

    // 两组数据齐全时尊重当前输入模式，否则仅使用完整的一组。
    if (hasDirect && (!preferStadiaWires || !hasWires)) {
      return DoubleStaffObservation(
        backUpper: 0,
        backLower: 0,
        frontUpper: 0,
        frontLower: 0,
        backDirectM: bd,
        frontDirectM: fd,
        backBlack: bb,
        backRed: br,
        frontBlack: fb,
        frontRed: fr,
        kBack: effKBack,
        kFront: effKFront,
      );
    }
    if (hasWires) {
      return DoubleStaffObservation(
        backUpper: bu,
        backLower: bl,
        frontUpper: fu,
        frontLower: fl,
        backBlack: bb,
        backRed: br,
        frontBlack: fb,
        frontRed: fr,
        kBack: effKBack,
        kFront: effKFront,
      );
    }
    return null;
  }

  void dispose() {
    for (final node in _readingFocus.values) {
      node.dispose();
    }
    name.dispose();
    backDirect.dispose();
    frontDirect.dispose();
    for (final c in readings) {
      c.dispose();
    }
  }
}

/// 手簿表 18 列（列宽同序；最后多一列放删除按钮）。
const List<String> kHandbookColumns = <String>[
  '测站',
  '点号',
  '后尺上/下丝',
  '前尺上/下丝',
  '后距',
  '前距',
  '视距差 d',
  'Σd',
  '后黑',
  '后红',
  '前黑',
  '前红',
  'K+黑−红(后)',
  'K+黑−红(前)',
  '黑面高差',
  '红面高差',
  '高差中数',
  '检核',
];

const List<double> kHandbookWidths = <double>[
  44,
  74,
  120,
  120,
  58,
  58,
  62,
  58,
  64,
  64,
  64,
  64,
  86,
  86,
  76,
  76,
  80,
  60,
];

/// 尺常数配对方式（默认按黑红面读数差自动识别 4687 / 4787，抽屉内支持手动锁定）。
enum _RodKMode {
  auto('自动识别'),
  back4687Front4787('4687/4787'),
  back4787Front4687('4787/4687'),
  same4687('同尺4687');

  const _RodKMode(this.label);
  final String label;
}

/// 四等水准测量（整条路线）：手簿 → 闭合差 → 限差 → 配平 → 各点高程。
///
/// 站级用 core 的 [doubleStaffLeveling]，路线级用 [levelingRoute]。
class FourOrderLevelingPage extends StatefulWidget {
  const FourOrderLevelingPage({super.key, this.draftId});

  final String? draftId;

  @override
  State<FourOrderLevelingPage> createState() => _FourOrderLevelingPageState();
}

typedef _StationEdit = ({
  TextEditingController controller,
  String before,
  String after,
});

class _FourOrderLevelingPageState extends State<FourOrderLevelingPage>
    with DraftMixin<FourOrderLevelingPage> {
  /// 规范算例：闭合环 4 站，Σh = +8 mm、Σd = 400 m（四等限差 ±12.6 mm，合格）。
  /// 每站：后上/后下 50 m、前上/前下 50 m；K后=4687、K前=4787；K+黑−红 = 0。
  static const List<List<String>> _example = <List<String>>[
    <String>['1571', '1071', '1385', '885', '1384', '6071', '1381', '6168'],
    <String>['1600', '1100', '1420', '920', '1500', '6287', '1498', '6185'],
    <String>['1650', '1150', '1470', '970', '1600', '6287', '1596', '6383'],
    <String>['1700', '1200', '1520', '1020', '1700', '6487', '1701', '6388'],
  ];

  /// 电子水准仪标准算例（二等闭合环 4 站，单面条码尺 K=0，全站合格，fh = -0.10 mm）。
  /// 列序：[后距m, 前距m, 后1次mm, 后2次mm, 前1次mm, 前2次mm]
  static const List<List<String>> _exampleElectronic = <List<String>>[
    <String>['48.2', '48.5', '1293.10', '1293.07', '1365.44', '1365.39'],
    <String>['30.4', '29.7', '1790.84', '1790.92', '1218.50', '1218.53'],
    <String>['41.2', '41.6', '1142.47', '1142.46', '1456.20', '1456.35'],
    <String>['39.6', '39.3', '1261.08', '1260.90', '1447.34', '1447.25'],
  ];

  LevelingGrade _grade = LevelingGrade.fourth;
  LevelingInstrumentClass _instrument = LevelingInstrumentClass.ds3;
  LevelingReadingMethod _readingMethod = LevelingReadingMethod.middleWire;
  bool _closed = true;
  bool _byDistance = true;
  bool _opticalStadiaWires = false;
  bool _mountain = false;
  bool _electronic = false;
  bool _specExpanded = false;
  // 光学双面尺与电子水准仪双独立草稿缓存：切模式零报错、零数据互串。
  List<Map<String, String>>? _opticalRowBuffer;
  List<Map<String, String>>? _electronicRowBuffer;
  // 永久启用自动轮换双尺（偶数站后尺/前尺，奇数站前尺/后尺），符合双面尺观测规范。
  static const bool _alternateRods = true;
  double _stationLimit = kDoubleStaffDistanceDiffToleranceM;

  // GB/T 12897—2006（二等）与 GB/T 12898—2009（三、四等）统一限差口径；草稿与导出共享当前配置。
  LevelingSpec get _spec => levelingSpecFor(
        grade: _grade,
        instrument: _instrument,
        readingMethod: _readingMethod,
        mountain: _mountain,
        electronic: _electronic,
        fourthDistanceDiffLimitM: _stationLimit,
      );

  double get _distanceCoefficient => _spec.closureLengthCoefficient;
  int get _mmDigits => (_grade == LevelingGrade.second || _electronic) ? 2 : 1;
  int get _elevDigits => _grade == LevelingGrade.second ? 4 : 3;

  String _fmtCoeff(double c) =>
      (c - c.roundToDouble()).abs() < 1e-9
          ? c.toStringAsFixed(0)
          : c.toStringAsFixed(1);

  /// 默认自动按黑红读数差识别 4687 / 4787 尺常数；也可在抽屉内切为固定配对。
  _RodKMode _rodMode = _RodKMode.auto;
  String _backRodLabel = '';
  String _frontRodLabel = '';
  String _pointPrefix = 'TP';
  int _pointStep = 1;
  String? _autoFilledStartHeight;
  String? _autoFilledEndHeight;

  String get _pageTitle => switch (_grade) {
        LevelingGrade.second => '二等水准测量',
        LevelingGrade.third => '三等水准测量',
        LevelingGrade.fourth => '四等水准测量',
      };

  void _onStartNameChanged(String value) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) {
      final pt = ControlPointScope.maybeOf(context)?.byName(trimmed);
      if (pt != null && pt.h != null) {
        final cur = _startHeight.text.trim();
        if (cur.isEmpty || _startHeight.text == _autoFilledStartHeight) {
          final text = fmt(pt.h!, _elevDigits);
          _autoFilledStartHeight = text;
          _startHeight.text = text;
        }
      }
    }
    _calc();
  }

  void _onEndHeightChanged(String value) {
    final trimmed = value.trim();
    if (trimmed != _autoFilledEndHeight) {
      _autoFilledEndHeight = null;
    }
    final parsed = double.tryParse(trimmed);
    if (trimmed.isNotEmpty && parsed != null && _closed) {
      setState(() => _closed = false);
      _persistRowCount();
    } else if (trimmed.isEmpty && !_closed) {
      setState(() => _closed = true);
      _persistRowCount();
    }
    _calc();
  }

  Future<void> _pickBenchmarkControlPoint(bool isStart) async {
    final cp = await showControlPointPicker(context);
    if (cp == null || !mounted) return;
    if (cp.h == null) {
      SurveyToast.warning(
        context,
        context.tr('该控制点未记录高程 H'),
      );
      return;
    }
    final hStr = fmt(cp.h!, 3);
    if (isStart) {
      _startName.text = cp.name;
      _startHeight.text = hStr;
      _calc();
    } else {
      _endHeight.text = hStr;
      _onEndHeightChanged(hStr);
    }
  }

  void _onRowPointNameChanged(int index, String value) {
    if (index == _rows.length - 1) {
      final trimmed = value.trim();
      final start = _startName.text.trim();
      if (trimmed.isNotEmpty &&
          start.isNotEmpty &&
          trimmed.toLowerCase() == start.toLowerCase()) {
        if (!_closed) {
          setState(() => _closed = true);
          if (_endHeight.text == _autoFilledEndHeight) {
            _endHeight.clear();
            _autoFilledEndHeight = null;
          }
          _persistRowCount();
        }
      } else if (trimmed.isNotEmpty) {
        final pt = ControlPointScope.maybeOf(context)?.byName(trimmed);
        if (pt != null &&
            pt.h != null &&
            (start.isEmpty || pt.name.toLowerCase() != start.toLowerCase())) {
          final curEnd = _endHeight.text.trim();
          if (curEnd.isEmpty || _endHeight.text == _autoFilledEndHeight) {
            final text = fmt(pt.h!, _elevDigits);
            _autoFilledEndHeight = text;
            _endHeight.text = text;
            if (_closed) {
              setState(() => _closed = false);
              _persistRowCount();
            }
          }
        }
      }
    }
    _calc();
  }

  final _startName = TextEditingController();
  final _startHeight = TextEditingController();
  final _endHeight = TextEditingController();

  final List<LevelingBookRow> _rows = <LevelingBookRow>[];
  final Map<TextEditingController, VoidCallback> _rowListeners =
      <TextEditingController, VoidCallback>{};
  final _readingRows = <TextEditingController, LevelingBookRow>{};
  FieldEntryController? _fieldEntryCtrl;
  bool _restored = false;
  bool _suppressRowDraft = false;

  LevelingRouteResult? _route;
  List<DoubleStaffStationResult> _stationResults =
      const <DoubleStaffStationResult>[];

  /// 参与路线计算的行下标（与 [_stationResults] 一一对应）。
  List<int> _completeRows = const <int>[];
  String? _error;
  final _ignoredIssues = <LevelingBookRow>{};
  LevelingBookRow? _activeStation;
  bool _showRouteLines = true;

  void _selectStation(int rowIndex, {bool locate = false}) {
    if (rowIndex < 0 || rowIndex >= _rows.length) return;
    final row = _rows[rowIndex];
    setState(() => _activeStation = row);
    if (!locate) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anchor = GlobalObjectKey(row).currentContext;
      if (anchor != null) {
        Scrollable.ensureVisible(anchor, duration: Motion.base, alignment: .12);
      }
    });
  }

  final _undo = <_StationEdit>[];
  final _redo = <_StationEdit>[];
  bool _replayingEdit = false;

  void _replayEdit(bool undo) {
    final source = undo ? _undo : _redo;
    if (source.isEmpty) return;
    final edit = source.removeLast();
    _replayingEdit = true;
    try {
      edit.controller.text = undo ? edit.before : edit.after;
      (undo ? _redo : _undo).add(edit);
    } finally {
      _replayingEdit = false;
    }
    _calc();
  }

  String _l(BuildContext context, String zh, String en) =>
      SurveyStrings.of(context).languageCode == 'zh' ? zh : en;

  String _formatStationIssues(
    BuildContext context,
    DoubleStaffStationResult st,
  ) =>
      st.structuredIssues
          .map((e) => context.trError(e.code.name, e.args, e.defaultMessage))
          .join(' · ');

  Future<void> _showStationLimits(int index) async {
    final row = _rows[index];
    final result = _resultOf(index);
    if (result == null || result.ok) return;
    final choice = await workspacePanel<String>(
        context,
        '测站检核超限',
        Builder(
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                  '${row.name.text} · ${_formatStationIssues(context, result)}'),
              const SizedBox(height: 8),
              for (final (action, label, icon) in [
                ('repeat', '重测本站', Icons.refresh),
                ('locate', '定位修改', Icons.location_searching),
                ('ignore', '标记忽略', Icons.visibility_off_outlined),
              ])
                ListTile(
                    leading: Icon(icon),
                    title: LocalText(label),
                    onTap: () => Navigator.pop(context, action)),
            ],
          ),
        ),
        useBottomSheet: true);
    if (!mounted || choice == null || !_rows.contains(row)) return;
    if (choice == 'ignore') {
      setState(() => _ignoredIssues.add(row));
      return;
    }
    setState(() {
      _ignoredIssues.remove(row);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anchor = GlobalObjectKey(row).currentContext;
      final first = row
          .entryOrder(_electronic, stadiaWires: _opticalStadiaWires)
          .first;
      row.focusFor(first).requestFocus();
      if (anchor != null) {
        Scrollable.ensureVisible(anchor, duration: Motion.base, alignment: .12);
      }
    });
  }

  FocusNode _focusForReading(TextEditingController controller) {
    return _readingRows[controller]!.focusFor(controller);
  }

  Future<void> _advanceReading(TextEditingController controller) async {
    final row = _readingRows[controller];
    final value = _num(controller);
    if (row == null || value == null || !value.isFinite || value < 0) return;
    final index = _rows.indexOf(row);
    final order = row.entryOrder(
      _electronic,
      stadiaWires: _opticalStadiaWires,
    );
    final current = order.indexOf(controller);
    if (current < order.length - 1) {
      row.focusFor(order[current + 1]).requestFocus();
      return;
    }
    _calc();
    final result = _resultOf(index);
    if (result == null) {
      final missing = order.where((value) => _num(value) == null).firstOrNull;
      if (missing != null) row.focusFor(missing).requestFocus();
      return;
    }
    row.focusFor(controller).unfocus();
    if (!result.ok && !_ignoredIssues.contains(row)) {
      if (Platform.isAndroid) unawaited(_pulseLimit());
      await _showStationLimits(index);
      return;
    }
    if (result.ok) {
      if (Platform.isAndroid) {
        unawaited(HapticFeedback.lightImpact());
      }
      if (result.cumulativeWarning) {
        SurveyToast.info(context, '累计视距差达到预警值');
      }
    }
    if (index + 1 < _rows.length) {
      final next = _rows[index + 1];
      next
          .focusFor(
            next
                .entryOrder(
                  _electronic,
                  stadiaWires: _opticalStadiaWires,
                )
                .first,
          )
          .requestFocus();
      return;
    }
    // 末站最后一格按回车通过检核后，若未显式闭合回起点，自动新建下一站 TP 卡片并聚焦首格。
    final start = _startName.text.trim();
    final curName = row.name.text.trim();
    final closedBackToStart =
        start.isNotEmpty && curName.toLowerCase() == start.toLowerCase();
    if (result.ok && !closedBackToStart) {
      _addRow();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _rows.isEmpty) return;
        final next = _rows.last;
        final first = next
            .entryOrder(
              _electronic,
              stadiaWires: _opticalStadiaWires,
            )
            .first;
        next.focusFor(first).requestFocus();
        final anchor = GlobalObjectKey(next).currentContext;
        if (anchor != null) {
          Scrollable.ensureVisible(
            anchor,
            duration: Motion.base,
            alignment: .2,
          );
        }
      });
    }
  }

  Future<void> _pulseLimit() async {
    await HapticFeedback.lightImpact();
    await Future<void>.delayed(const Duration(milliseconds: 75));
    if (mounted) await HapticFeedback.lightImpact();
  }

  double get _kBack => _rodMode == _RodKMode.back4787Front4687 ? 4787 : 4687;
  double get _kFront => _rodMode == _RodKMode.back4687Front4787 ? 4787 : 4687;
  double get _effectiveKBack => _electronic ? 0.0 : _kBack;
  double get _effectiveKFront => _electronic ? 0.0 : _kFront;

  @override
  String get draftPageId => widget.draftId ?? 'leveling4';

  @override
  Map<String, TextEditingController> get draftFields =>
      <String, TextEditingController>{
        'startName': _startName,
        'startHeight': _startHeight,
        'endHeight': _endHeight,
      };

  @override
  void initState() {
    super.initState();
    // 默认初始化为空白态，保留 1 行可编辑空行，避免用户逐行删除旧示例数据。
    _rows.add(LevelingBookRow(0, name: ''));
    _bindRows();
    WidgetsBinding.instance.addPostFrameCallback((_) => _calc());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextEntry = FieldEntryScope.maybeRead(context);
    if (nextEntry != _fieldEntryCtrl) {
      _fieldEntryCtrl?.unregister(_addRow);
      _fieldEntryCtrl = nextEntry;
      _fieldEntryCtrl?.register(onAddRow: _addRow);
    }
    if (_restored) return;
    _restored = true;
    _restoreRows();
  }

  @override
  void onDraftRestored(Map<String, String> snapshot) {
    _restoreRows();
  }

  @override
  void dispose() {
    _fieldEntryCtrl?.unregister(_addRow);
    _unbindRows();
    for (final r in _rows) {
      r.dispose();
    }
    _startName.dispose();
    _startHeight.dispose();
    _endHeight.dispose();
    super.dispose();
  }

  // ───────────────────────── 行管理 / 草稿 ─────────────────────────

  List<Map<String, String>> _snapshotRows() => [
        for (final row in _rows)
          <String, String>{
            'name': row.name.text,
            for (final e in row.fields.entries) e.key: e.value.text,
          },
      ];

  void _replaceRowsFromSnapshot(List<Map<String, String>>? snapshot) {
    _undo.clear();
    _redo.clear();
    _ignoredIssues.clear();
    _unbindRows();
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    if (snapshot == null || snapshot.isEmpty) {
      _rows.add(LevelingBookRow(0, name: ''));
    } else {
      for (var i = 0; i < snapshot.length; i++) {
        final item = snapshot[i];
        final row = LevelingBookRow(i, name: item['name'] ?? '');
        for (final e in row.fields.entries) {
          e.value.text = item[e.key] ?? '';
        }
        _rows.add(row);
      }
    }
    _bindRows();
  }

  /// 切换「光学双面尺 / 电子水准仪」：默认切换独立双草稿缓存（零误报超限）；
  /// 当 [preserveData] 为 true（防呆提示一键切换）时，保留当前读数就地切换口径。
  void _switchElectronicMode(bool nextElectronic, {bool preserveData = false}) {
    if (_electronic == nextElectronic) return;
    _suppressRowDraft = true;
    try {
      setState(() {
        if (!preserveData) {
          final currentSnap = _snapshotRows();
          if (_electronic) {
            _electronicRowBuffer = currentSnap;
          } else {
            _opticalRowBuffer = currentSnap;
          }
          _electronic = nextElectronic;
          _replaceRowsFromSnapshot(
            nextElectronic ? _electronicRowBuffer : _opticalRowBuffer,
          );
        } else {
          _electronic = nextElectronic;
        }
        _ignoredIssues.clear();
        _activeStation = null;
      });
      _persistRowCount();
    } finally {
      _suppressRowDraft = false;
    }
    _calc();
  }

  /// 读数特征智能防呆：识别当前手簿读数是否与所选观测模式明显矛盾。
  /// 返回 true 表示疑似电子水准仪数据（应切电子）；false 表示疑似光学双面尺数据；null 表示无矛盾。
  bool? _detectModeMismatch() {
    var checked = 0;
    var hasOpticalSignature = false;
    var allElectronicSignature = true;
    for (final row in _rows) {
      final bb = _num(row.backBlack);
      final br = _num(row.backRed);
      final fb = _num(row.frontBlack);
      final fr = _num(row.frontRed);
      if (bb == null || br == null || fb == null || fr == null) continue;
      checked++;
      final dBack = (br - bb).abs();
      final dFront = (fr - fb).abs();
      if ((dBack >= 4500 && dBack <= 4900) ||
          (dFront >= 4500 && dFront <= 4900)) {
        hasOpticalSignature = true;
      }
      if (dBack >= 50 || dFront >= 50) {
        allElectronicSignature = false;
      }
    }
    if (checked == 0) return null;
    if (_electronic && hasOpticalSignature) return false;
    if (!_electronic && allElectronicSignature) return true;
    return null;
  }

  void _fillExample({bool bindDraft = true, bool? electronic}) {
    final useElectronic = electronic ?? _electronic;
    _undo.clear();
    _redo.clear();
    _ignoredIssues.clear();
    _unbindRows();
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    if (useElectronic) {
      for (var i = 0; i < _exampleElectronic.length; i++) {
        final row = LevelingBookRow(
          i,
          name: i == _exampleElectronic.length - 1
              ? 'BM1'
              : '$_pointPrefix${i + 1}',
        );
        final cells = _exampleElectronic[i];
        row.backDirect.text = cells[0];
        row.frontDirect.text = cells[1];
        row.backBlack.text = cells[2];
        row.backRed.text = cells[3];
        row.frontBlack.text = cells[4];
        row.frontRed.text = cells[5];
        _rows.add(row);
      }
    } else {
      for (var i = 0; i < _example.length; i++) {
        final row = LevelingBookRow(i, name: '$_pointPrefix${i + 1}');
        final cells = _example[i];
        for (var k = 0; k < 8; k++) {
          row.readings[k].text = cells[k];
        }
        final bu = double.tryParse(cells[0]);
        final bl = double.tryParse(cells[1]);
        final fu = double.tryParse(cells[2]);
        final fl = double.tryParse(cells[3]);
        if (bu != null && bl != null) {
          row.backDirect.text = ((bu - bl).abs() * 0.1).toStringAsFixed(1);
        }
        if (fu != null && fl != null) {
          row.frontDirect.text = ((fu - fl).abs() * 0.1).toStringAsFixed(1);
        }
        _rows.add(row);
      }
    }
    if (bindDraft) _bindRows();
    // 注意：这里不写 rowCount —— initState 先跑，会把用户草稿的行数覆盖掉。
  }

  /// 一键回填规范算例（光学模式载入四等双面尺算例，电子模式载入二等电子水准仪算例）。
  void _loadExample({bool persist = true}) {
    final useElectronic = _electronic;
    _suppressRowDraft = !persist;
    try {
      setState(() {
        _grade = useElectronic ? LevelingGrade.second : LevelingGrade.fourth;
        _instrument = LevelingInstrumentClass.ds3;
        _readingMethod = LevelingReadingMethod.middleWire;
        _electronic = useElectronic;
        _mountain = false;
        _closed = true;
        _byDistance = true;
        _rodMode = _RodKMode.auto;
        _backRodLabel = '';
        _frontRodLabel = '';
        _pointPrefix = 'TP';
        _pointStep = 1;
        _autoFilledStartHeight = null;
        _autoFilledEndHeight = null;
        _startName.text = 'BM1';
        _startHeight.text = useElectronic ? '50.0000' : '50.000';
        _endHeight.text = '';
        _fillExample(bindDraft: false, electronic: useElectronic);
        _bindRows();
        if (persist) _persistRowCount();
      });
    } finally {
      _suppressRowDraft = false;
    }
    _calc();
  }

  /// 清空本页为空白态（保留 1 行空白可编辑行，不回填示例）。
  void _clearToBlank() {
    _undo.clear();
    _redo.clear();
    _ignoredIssues.clear();
    _suppressRowDraft = true;
    try {
      clearDraft();
      _unbindRows();
      for (final r in _rows) {
        r.dispose();
      }
      setState(() {
        _rows
          ..clear()
          ..add(LevelingBookRow(0, name: ''));
        _startName.clear();
        _startHeight.clear();
        _endHeight.clear();
        _autoFilledStartHeight = null;
        _autoFilledEndHeight = null;
        _closed = true;
        _backRodLabel = '';
        _frontRodLabel = '';
        _pointPrefix = 'TP';
        _pointStep = 1;
        _route = null;
        _stationResults = const <DoubleStaffStationResult>[];
        _completeRows = const <int>[];
        _error = null;
        _activeStation = null;
      });
      _bindRows();
    } finally {
      _suppressRowDraft = false;
    }
  }

  void _addRow() {
    SurveyHaptics.light(context);
    final used = {
      _startName.text.trim(),
      for (final row in _rows) row.name.text.trim()
    };
    var number = 1 + _rows.length * _pointStep;
    while (used.contains('$_pointPrefix$number')) {
      number += _pointStep;
    }
    setState(() =>
        _rows.add(LevelingBookRow(_rows.length, name: '$_pointPrefix$number')));
    _bindRows();
    _persistRowCount();
  }

  void _removeRow(int index) {
    if (_rows.length <= 1) return;
    SurveyHaptics.medium(context);
    _undo.clear();
    _redo.clear();
    setState(() {
      final row = _rows.removeAt(index);
      _ignoredIssues.remove(row);
      row.dispose();
    });
    _bindRows();
    _persistRowCount();
    _calc();
  }

  void _persistRowCount() => drafts.putAll(draftPageId, {
        'rowCount': _rows.length.toString(),
        'closed': _closed.toString(),
        'byDistance': _byDistance.toString(),
        'grade': _grade.name,
        'instrument': _instrument.name,
        'readingMethod': _readingMethod.name,
        'rodMode': _rodMode.name,
        'opticalStadiaWires': _opticalStadiaWires.toString(),
        'mountain': _mountain.toString(),
        'electronic': _electronic.toString(),
        'pointPrefix': _pointPrefix,
        'pointStep': _pointStep.toString(),
        'stationLimit': _stationLimit.toString(),
        for (var i = 0; i < _rows.length; i++) ...{
          'r${i}_name': _rows[i].name.text,
          for (final f in _rows[i].fields.entries)
            'r${i}_${f.key}': f.value.text,
        },
      });

  void _unbindRows() {
    for (final e in _rowListeners.entries) {
      e.key.removeListener(e.value);
    }
    _rowListeners.clear();
    _readingRows.clear();
  }

  /// 每个输入格挂一个监听 → 写草稿（键：r{i}_{字段名}）。
  void _bindRows() {
    _unbindRows();
    for (var i = 0; i < _rows.length; i++) {
      final row = _rows[i];
      void bind(TextEditingController c, String key) {
        var previous = c.text;
        void listener() {
          final old = previous;
          previous = c.text;
          if (old == previous) return;
          if (!_replayingEdit && !_suppressRowDraft) {
            _undo.add((controller: c, before: old, after: previous));
            if (_undo.length > 100) _undo.removeAt(0);
            _redo.clear();
          }
          if (!_suppressRowDraft) {
            _activeStation = row;
            if (!_replayingEdit) _ignoredIssues.remove(row);
            final station = row.name.text.trim();
            drafts.putAll(draftPageId, {
              key: c.text,
              'lastStation':
                  station.isEmpty ? '$_pointPrefix${i + 1}' : station,
            });
          }
        }

        c.addListener(listener);
        _rowListeners[c] = listener;
      }

      bind(row.name, 'r${i}_name');
      for (final f in row.fields.entries) {
        _readingRows[f.value] = row;
        bind(f.value, 'r${i}_${f.key}');
      }
    }
  }

  /// 草稿恢复：先按 rowCount 重建行数，再逐格回填。
  void _restoreRows() {
    _unbindRows();
    _suppressRowDraft = true;
    try {
      final saved = drafts.read(draftPageId);
      _grade = LevelingGrade.values
              .where((value) => value.name == saved['grade'])
              .firstOrNull ??
          _grade;
      _instrument = LevelingInstrumentClass.values
              .where((value) => value.name == saved['instrument'])
              .firstOrNull ??
          _instrument;
      _readingMethod = LevelingReadingMethod.values
              .where((value) => value.name == saved['readingMethod'])
              .firstOrNull ??
          _readingMethod;
      _rodMode = _RodKMode.values
              .where((value) => value.name == saved['rodMode'])
              .firstOrNull ??
          _rodMode;
      _closed = saved['closed'] != 'false';
      _byDistance = saved['byDistance'] != 'false';
      _mountain = saved['mountain'] == 'true';
      _electronic = saved['electronic'] == 'true';
      if (saved.containsKey('opticalStadiaWires')) {
        _opticalStadiaWires = saved['opticalStadiaWires'] == 'true';
      } else {
        final hasWireOnlyData = !_electronic &&
            saved.entries.any(
              (e) =>
                  RegExp(r'^r\d+_(backUpper|frontUpper)$').hasMatch(e.key) &&
                  e.value.trim().isNotEmpty,
            ) &&
            !saved.entries.any(
              (e) =>
                  RegExp(r'^r\d+_(backDirect|frontDirect)$').hasMatch(e.key) &&
                  e.value.trim().isNotEmpty,
            );
        _opticalStadiaWires = hasWireOnlyData;
      }
      // Use persisted default limit only when the draft has not stored stationLimit yet.
      final savedLimit = saved['stationLimit'];
      if (savedLimit != null && savedLimit.isNotEmpty) {
        _stationLimit =
            double.tryParse(savedLimit) == kStrictStationDistanceDiffM
                ? kStrictStationDistanceDiffM
                : kDoubleStaffDistanceDiffToleranceM;
      } else {
        final defaultLimit = context
            .getInheritedWidgetOfExactType<SettingsScope>()
            ?.notifier
            ?.defaultFourOrderDistanceLimitM;
        _stationLimit = defaultLimit == kStrictStationDistanceDiffM
            ? kStrictStationDistanceDiffM
            : kDoubleStaffDistanceDiffToleranceM;
      }
      _pointPrefix = saved['pointPrefix']?.trim().isNotEmpty == true
          ? saved['pointPrefix']!
          : 'TP';
      _pointStep =
          (int.tryParse(saved['pointStep'] ?? '') ?? 1).clamp(1, 100000);
      final br = saved['backRodLabel'];
      final fr = saved['frontRodLabel'];
      if (br != null) _backRodLabel = br;
      if (fr != null) _frontRodLabel = fr;
      if (saved.containsKey('startName')) {
        _startName.text = saved['startName']!;
      }
      if (saved.containsKey('startHeight')) {
        _startHeight.text = saved['startHeight']!;
      }
      if (saved.containsKey('endHeight')) {
        _endHeight.text = saved['endHeight']!;
      }
      final n = int.tryParse(saved['rowCount'] ?? '');
      if (n != null && n > 0 && n != _rows.length) {
        setState(() {
          while (_rows.length > n) {
            _rows.removeLast().dispose();
          }
          while (_rows.length < n) {
            _rows.add(LevelingBookRow(_rows.length, name: ''));
          }
        });
      }
      final hasRowKeys = saved.containsKey('rowCount') ||
          saved.keys.any((k) => k.startsWith('r0_'));
      for (var i = 0; i < _rows.length; i++) {
        final row = _rows[i];
        final name = saved['r${i}_name'];
        if (name != null) {
          row.name.text = name;
        } else if (hasRowKeys) {
          row.name.text = '';
        }
        for (final f in row.fields.entries) {
          final v = saved['r${i}_${f.key}'];
          if (v != null) {
            f.value.text = v;
          } else if (hasRowKeys) {
            f.value.text = '';
          }
        }
      }
    } finally {
      _suppressRowDraft = false;
    }
    _bindRows();
    _calc();
    final saved = drafts.read(draftPageId);
    final station = saved['lastStation'];
    if (station != null && widget.draftId?.contains('/') == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final row = _rows.where((r) => r.name.text == station).firstOrNull;
        if (row == null) return;
        final anchor = GlobalObjectKey(row).currentContext;
        if (anchor != null) Scrollable.ensureVisible(anchor, alignment: .12);
        SurveyToast.info(
            context, context.tr('已恢复测站 {station}', {'station': station}));
      });
    }
  }

  // ───────────────────────── 计算 ─────────────────────────

  double? _num(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }

  bool get _hasAnyInput {
    if (_startHeight.text.trim().isNotEmpty) return true;
    if (!_closed && _endHeight.text.trim().isNotEmpty) return true;
    for (final r in _rows) {
      for (final f in r.fields.values) {
        if (f.text.trim().isNotEmpty) return true;
      }
    }
    return false;
  }

  void _calc() {
    if (!mounted) return;
    if (!_hasAnyInput) {
      setState(() {
        _route = null;
        _stationResults = const <DoubleStaffStationResult>[];
        _completeRows = const <int>[];
        _error = null;
      });
      return;
    }
    final observations = <DoubleStaffObservation>[];
    final idx = <int>[];
    final names = <String>[];
    for (var i = 0; i < _rows.length; i++) {
      final obs = _observation(i);
      if (obs == null) continue;
      observations.add(obs);
      idx.add(i);
      final n = _rows[i].name.text.trim();
      names.add(n.isEmpty ? '$_pointPrefix${i + 1}' : n);
    }
    if (observations.isEmpty) {
      final needsWires = !_electronic && _opticalStadiaWires;
      setState(() {
        _route = null;
        _stationResults = const <DoubleStaffStationResult>[];
        _completeRows = const <int>[];
        _error = _electronic
            ? _l(context, '请填写前后直读距离与四个尺面读数',
                'Enter BS/FS direct distances and 4 staff readings')
            : (needsWires
                ? _l(context, '请至少填满一站 8 个读数（mm）',
                    'Complete at least 1 station (8 readings in mm)')
                : _l(context, '请填写前后距离与四个尺面读数',
                    'Enter BS/FS distances and 4 staff readings'));
      });
      return;
    }
    final spec = _spec;
    final perStation = SurveyHybridEngine.instance.checkLeveling(
      observations,
      distanceLimit: spec.distanceDiffToleranceM,
      sightLimit: spec.sightLimitM,
      heightLimit: spec.heightDifferenceLimitMm,
      constantToleranceMm: spec.constantToleranceMm,
      cumulativeToleranceM: spec.cumulativeToleranceM,
      minSightHeightMm: spec.minSightHeightMm,
    );
    final anyBad = perStation.any((s) => !s.ok);
    final h0 = _num(_startHeight);
    if (h0 == null) {
      setState(() {
        _stationResults = perStation;
        _completeRows = idx;
        _route = null;
        _error = _l(context, '请填写起点高程', 'Please enter start elevation');
      });
      return;
    }
    final hEnd = _closed ? null : _num(_endHeight);
    if (!_closed && hEnd == null) {
      setState(() {
        _stationResults = perStation;
        _completeRows = idx;
        _route = null;
        _error = _l(
            context, '附合路线需填写终点高程', 'Connecting route requires end elevation');
      });
      return;
    }
    final stations = <LevelingRouteStation>[
      for (var k = 0; k < perStation.length; k++)
        LevelingRouteStation(
          pointName: names[k],
          meanDiffMm: perStation[k].meanDiffMm,
          distanceM: perStation[k].backDistanceM + perStation[k].frontDistanceM,
        ),
    ];
    final route = SurveyHybridEngine.instance.adjustLevelingRoute(
      grade: _grade,
      startHeightM: h0,
      startName:
          _startName.text.trim().isEmpty ? 'BM1' : _startName.text.trim(),
      endHeightM: hEnd,
      stations: stations,
      distributeByDistance: _byDistance,
      distanceClosureCoefficient: spec.closureLengthCoefficient,
    );
    setState(() {
      _stationResults = perStation;
      _completeRows = idx;
      _route = route;
      _error = anyBad ? context.tr('有测站检核超限（行下已标红），路线成果仅供参考') : null;
    });
    final localPoints = readWorkspacePoints(drafts);
    final pointsByRoute =
        route.pointNames.map((id) => localPoints[id]).toList();
    final routePoints = [
      for (final point in pointsByRoute)
        if (point != null)
          LivePlotPointData(
            x: point.x,
            y: point.y,
            label: point.label,
            emphasis: point.emphasis,
          ),
    ];
    final errorStations = <int>{
      for (var k = 0; k < perStation.length; k++)
        if (!perStation[k].ok) k,
    };
    if (routePoints.length >= 2) {
      LivePlotScope.maybeRead(context)?.updateSnapshot(
        LivePlotSnapshot(
          title: context.tr(_pageTitle),
          sourceToolId: 'leveling4',
          sourceLabel: context.tr(_pageTitle),
          points: routePoints,
          lines: [
            if (_showRouteLines)
              for (var i = 0; i + 1 < pointsByRoute.length; i++)
                if (pointsByRoute[i] case final from?)
                  if (pointsByRoute[i + 1] case final to?)
                    LivePlotLineData(
                      from: LivePlotPointData(
                          x: from.x, y: from.y, label: from.label),
                      to: LivePlotPointData(x: to.x, y: to.y, label: to.label),
                    ),
          ],
          unit: 'm',
        ),
      );
    } else if (route.heightsM.length >= 2) {
      // 无真实平面坐标时，闭合水准路线自动以正圆闭环图同步到 LivePlot，附合路线同步里程–高程纵断面。
      LivePlotScope.maybeRead(context)?.updateSnapshot(
        buildLevelingLivePlotSnapshot(
          title: context.tr(_pageTitle),
          sourceToolId: 'leveling4',
          sourceLabel: context.tr(_closed ? '闭合水准环' : _pageTitle),
          pointNames: route.pointNames,
          heightsM: route.heightsM,
          distancesM: [
            for (final s in perStation) s.backDistanceM + s.frontDistanceM,
          ],
          stationDiffsMm: [
            for (final s in perStation) s.meanDiffMm,
          ],
          isClosed: _closed,
          misclosureMm: route.misclosureMm,
          errorStations: errorStations,
          closedCenterLabel: context.tr('闭合环'),
          closureArcLabel: context.tr('闭合'),
        ),
      );
    }
  }

  DoubleStaffObservation? _observation(int index) {
    if (_electronic) {
      return _rows[index].toObservation(0, 0, electronic: true);
    }
    final swap = _alternateRods && index.isOdd;
    return _rows[index].toObservation(
      swap ? _kFront : _kBack,
      swap ? _kBack : _kFront,
      electronic: false,
      autoK: _rodMode == _RodKMode.auto,
      preferStadiaWires: _opticalStadiaWires,
    );
  }

  DoubleStaffStationResult? _resultOf(int rowIndex) {
    final pos = _completeRows.indexOf(rowIndex);
    if (pos < 0 || pos >= _stationResults.length) return null;
    return _stationResults[pos];
  }

  // ───────────────────────── 导出 ─────────────────────────

  List<XlsxSheetData> _buildHandbookSheets(SurveyStrings strings) {
    final route = _route;
    final start =
        _startName.text.trim().isEmpty ? 'BM1' : _startName.text.trim();
    final stations = <LevelingHandbookStation>[];
    var prevPoint = start;
    for (var k = 0; k < _completeRows.length; k++) {
      final rowIndex = _completeRows[k];
      final obs = _observation(rowIndex);
      if (obs == null) continue;
      final res = _stationResults[k];
      final rawName = _rows[rowIndex].name.text.trim();
      final toPoint = rawName.isEmpty ? '$_pointPrefix${rowIndex + 1}' : rawName;
      final elev = (route != null && k + 1 < route.heightsM.length)
          ? route.heightsM[k + 1]
          : null;
      stations.add(
        LevelingHandbookStation(
          stationIndex: k + 1,
          fromPoint: prevPoint,
          toPoint: toPoint,
          observation: obs,
          result: res,
          backRodLabel:
              _alternateRods && rowIndex.isOdd ? _frontRodLabel : _backRodLabel,
          frontRodLabel:
              _alternateRods && rowIndex.isOdd ? _backRodLabel : _frontRodLabel,
          adjustedElevationM: elev,
        ),
      );
      prevPoint = toPoint;
    }
    if (stations.isEmpty) {
      return <XlsxSheetData>[
        SurveyForms.fromSheetTable(
          const SheetTable(
            title: '三（四）等水准测量观测手簿',
            rows: <List<String>>[kHandbookColumns],
          ),
          landscape: true,
        ),
      ];
    }
    final spec = _spec;
    return LevelingHandbookXlsx.buildSheets(
      stations: stations,
      kBack: _effectiveKBack,
      kFront: _effectiveKFront,
      route: route,
      gradeLabel: _grade.label,
      closed: _closed,
      byDistance: _byDistance,
      backRodLabel: _backRodLabel,
      frontRodLabel: _frontRodLabel,
      distanceToleranceM: spec.distanceDiffToleranceM,
      cumulativeToleranceM: spec.cumulativeToleranceM,
      constantToleranceMm: spec.constantToleranceMm,
      sightToleranceM: spec.sightLimitM,
      faceToleranceMm: spec.heightDifferenceLimitMm,
      translateNote: strings.languageCode == 'zh' ? null : strings.translate,
    );
  }

  Future<void> _exportHandbook(ExportFormat format) async {
    final strings = SurveyStrings.of(context);
    final settings = SettingsScope.maybeRead(context);
    final localized = _exportTable().localizeLabels(strings.translate);
    final decorated = settings != null
        ? settings.decorateExportTable(localized, strings.translate)
        : localized;
    final res = await ExportService.export(
      decorated,
      format: format,
      strings: strings,
      fileNameHint: '三四等水准测量观测手簿',
    );
    if (!mounted) return;
    if (!res.ok) {
      SurveyToast.error(
        context,
        _l(context, '导出失败：${res.error ?? ''}',
            'Export failed: ${res.error ?? ''}'),
      );
      return;
    }
    final kindLabel = switch (format) {
      ExportFormat.png => _l(context, '手簿工程图', 'handbook image'),
      ExportFormat.xlsx => _l(context, '手簿 Excel', 'handbook Excel'),
      ExportFormat.csv => 'CSV',
      ExportFormat.txt => 'TXT',
      ExportFormat.dxf => 'DXF',
    };
    SurveyToast.success(
      context,
      _l(context, '已导出标准水准$kindLabel：${res.path}',
          'Exported $kindLabel: ${res.path}'),
      duration: const Duration(seconds: 4),
      actionLabel:
          Platform.isWindows && res.path != null ? context.tr('打开文件夹') : null,
      onAction: () => ExportService.openFolder(res.path!),
    );
  }

  List<(double, double, double)?> _routeDxfPoints(LevelingRouteResult route) {
    final localPoints = readWorkspacePoints(drafts);
    return [
      for (var i = 0; i < route.pointNames.length; i++)
        if (localPoints[route.pointNames[i]] case final point?)
          (point.x, point.y, route.heightsM[i])
        else
          null,
    ];
  }

  Future<void> _showRouteAssessment(LevelingRouteResult route) async {
    final failed = _stationResults.where((station) => !station.ok).length;
    final passed = route.ok && failed == 0;
    final dxfPoints = _routeDxfPoints(route);
    final format = await SurveyModal.show<String>(
      context,
      title: '水准路线评定',
      subtitle: passed ? '合格' : '超限',
      icon: passed ? Icons.check_circle_outline : Icons.info_outline,
      tone: passed ? ModalTone.success : ModalTone.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToleranceGauge(
            label: '闭合差 fh 检核',
            value: route.misclosureMm,
            limit: route.limitMm,
            valueText: '${fmt(route.misclosureMm, 1)} mm',
            limitText: '±${fmt(route.limitMm, 1)} mm',
            ok: route.ok,
          ),
          if (failed > 0)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(context.tr('{count} 站超限', {'count': failed})),
            ),
        ],
      ),
      actionsBuilder: (context) => [
        for (final format in [
          ExportFormat.xlsx,
          ExportFormat.csv,
          ExportFormat.png
        ])
          TextButton(
            onPressed: () => Navigator.of(context).pop(format.name),
            child: Text(format.name.toUpperCase()),
          ),
        if (dxfPoints.any((point) => point != null))
          TextButton(
            onPressed: () => Navigator.of(context).pop('dxf'),
            child: const Text('DXF'),
          ),
      ],
    );
    if (!mounted || format == null) return;
    if (format == 'dxf') {
      final result = await ExportService.exportSurveyDxf(dxfPoints, '水准路线');
      if (!mounted) return;
      if (result.path case final path?) {
        SurveyToast.success(
            context, context.tr('已导出 DXF：{path}', {'path': path}));
      } else {
        SurveyToast.error(context, result.error ?? context.tr('导出失败'));
      }
    } else {
      await _exportHandbook(ExportFormat.values.byName(format));
    }
  }

  Future<void> _openPointNamesDialog() async {
    final result = await showPointNamesDialog(
      context,
      title: '自定义点名（号）与尺号',
      startName:
          _startName.text.trim().isEmpty ? 'BM1' : _startName.text.trim(),
      startLabel: '起点点号',
      pointNames: [
        for (var i = 0; i < _rows.length; i++)
          _rows[i].name.text.trim().isEmpty
              ? '$_pointPrefix${i + 1}'
              : _rows[i].name.text.trim(),
      ],
      stationLabelBuilder: (i, prev) =>
          _l(context, '第 ${i + 1} 站（$prev →）', 'Station ${i + 1} ($prev →)'),
      backRodLabel: _backRodLabel,
      frontRodLabel: _frontRodLabel,
      isClosed: _closed,
      showRodFields: true,
      sequencePrefix: _pointPrefix,
      sequenceStep: _pointStep,
    );
    if (result == null || !mounted) return;
    _suppressRowDraft = false;
    setState(() {
      _startName.text = result.startName;
      _backRodLabel = result.backRod;
      _frontRodLabel = result.frontRod;
      _pointPrefix = result.prefix;
      _pointStep = result.step;
      for (var i = 0; i < _rows.length && i < result.names.length; i++) {
        _rows[i].name.text = result.names[i];
      }
    });
    drafts.put(draftPageId, 'backRodLabel', _backRodLabel);
    drafts.put(draftPageId, 'frontRodLabel', _frontRodLabel);
    drafts.put(draftPageId, 'pointPrefix', _pointPrefix);
    drafts.put(draftPageId, 'pointStep', _pointStep.toString());
    _calc();
  }

  SheetTable _exportTable() {
    final strings = SurveyStrings.of(context);
    final tr = strings.translate;
    final route = _route;
    final mmDigits = _mmDigits;
    final elevDigits = _elevDigits;
    final rows = <List<String>>[
      <String>[
        _electronic
            ? tr('观测手簿（电子直读，读数 mm，单面尺 K=0）')
            : tr('观测手簿（读数 mm，后尺 K={back}，前尺 K={front}）', {
                'back': _kBack.toStringAsFixed(0),
                'front': _kFront.toStringAsFixed(0),
              }),
      ],
      List.generate(kHandbookColumns.length, (i) => tr(_handbookColumn(i))),
      for (var i = 0; i < _rows.length; i++) _handbookExportRow(i, strings),
      <String>[''],
      <String>[tr('路线成果')],
      <String>[tr('项目'), tr('值'), tr('单位')],
      <String>[tr('等级'), tr(_grade.label), ''],
      <String>[tr('路线类型'), tr(_closed ? '闭合环' : '附合'), ''],
      <String>[tr('分配方式'), tr(_byDistance ? '按距离' : '按站数'), ''],
      <String>[tr('测站数'), '${_rows.length}', ''],
      if (route != null) ...<List<String>>[
        <String>['Σh 实测', fmt(route.sumDiffMm, mmDigits), 'mm'],
        <String>['理论高差', fmt(route.expectedDiffMm, mmDigits), 'mm'],
        <String>['闭合差 fh', fmt(route.misclosureMm, mmDigits), 'mm'],
        <String>['限差', '±${fmt(route.limitMm, mmDigits)}', 'mm'],
        <String>[tr('闭合差判定'), tr(route.ok ? '合格' : '超限'), ''],
        <String>['路线总长', fmt(route.totalDistanceM, 1), 'm'],
        <String>[''],
        <String>[
          for (final label in ['点名', '高程(m)', '本站改正数(mm)', '改正后高差(mm)'])
            tr(label)
        ],
        for (var i = 0; i < route.pointNames.length; i++)
          <String>[
            route.pointNames[i],
            fmt(route.heightsM[i], elevDigits),
            i > 0 ? fmt(route.correctionsMm[i - 1], mmDigits) : '',
            i > 0 ? fmt(route.correctedDiffsMm[i - 1], mmDigits) : '',
          ],
      ],
    ];
    return SheetTable(
      title: switch (_grade) {
        LevelingGrade.second => '二等水准测量',
        LevelingGrade.third => '三等水准测量',
        LevelingGrade.fourth => '四等水准测量',
      },
      rows: rows,
      formSheetsBuilder: () => _buildHandbookSheets(strings),
      notes: <String>[
        tr(
            _electronic
                ? '测站限差：|d| ≤ {distance} m、|Σd| ≤ {cumulative} m、两次读数差 ≤ {constant} mm、高差之差 ≤ {hdiff} mm。'
                : '测站限差：|d| ≤ {distance} m、|Σd| ≤ {cumulative} m、|K+黑−红| ≤ {constant} mm。',
            {
              'distance': _spec.distanceDiffToleranceM.toStringAsFixed(1),
              'cumulative': _spec.cumulativeToleranceM.toStringAsFixed(1),
              'constant': _spec.constantToleranceMm.toStringAsFixed(1),
              'hdiff': _spec.heightDifferenceLimitMm.toStringAsFixed(1),
            }),
        tr(
            _byDistance
                ? '路线限差：±{coefficient}√L mm（L 为路线长，km）。'
                : '路线限差：±{coefficient}√n mm（n 为测站数）。',
            {
              'coefficient': _fmtCoeff(_byDistance
                  ? _spec.closureLengthCoefficient
                  : _spec.closureStationCoefficient),
            }),
        tr(_byDistance
            ? '闭合差按各站距离成比例分配，Σ改正数 = −fh。'
            : '闭合差按站数平均分配，Σ改正数 = −fh。'),
      ],
    );
  }

  List<String> _handbookExportRow(int i, SurveyStrings strings) {
    final row = _rows[i];
    final res = _resultOf(i);
    String t(TextEditingController c) => c.text.trim();
    final hasBackWires =
        t(row.backUpper).isNotEmpty && t(row.backLower).isNotEmpty;
    final hasFrontWires =
        t(row.frontUpper).isNotEmpty && t(row.frontLower).isNotEmpty;
    return <String>[
      '${i + 1}',
      row.name.text.trim().isEmpty
          ? '$_pointPrefix${i + 1}'
          : row.name.text.trim(),
      _electronic
          ? t(row.backDirect)
          : (hasBackWires
              ? '${t(row.backUpper)}/${t(row.backLower)}'
              : t(row.backDirect)),
      _electronic
          ? t(row.frontDirect)
          : (hasFrontWires
              ? '${t(row.frontUpper)}/${t(row.frontLower)}'
              : t(row.frontDirect)),
      res == null ? '' : fmt(res.backDistanceM, 1),
      res == null ? '' : fmt(res.frontDistanceM, 1),
      res == null ? '' : fmt(res.distanceDiffM, 1),
      res == null ? '' : fmt(res.cumulativeDistanceDiffM, 1),
      t(row.backBlack),
      t(row.backRed),
      t(row.frontBlack),
      t(row.frontRed),
      res == null ? '' : fmt(res.backConstantDiffMm, _mmDigits),
      res == null ? '' : fmt(res.frontConstantDiffMm, _mmDigits),
      res == null ? '' : fmt(res.blackDiffMm, _mmDigits),
      res == null ? '' : fmt(res.redDiffMm, _mmDigits),
      res == null ? '' : fmt(res.meanDiffMm, _mmDigits),
      strings.translate(res == null
          ? '未填完'
          : (!res.ok
              ? '超限'
              : res.cumulativeWarning
                  ? '预警'
                  : '合格')),
    ];
  }

  // ───────────────────────── 界面 ─────────────────────────

  String _handbookColumn(int index) {
    if (!_electronic) return kHandbookColumns[index];
    return switch (index) {
      2 => '后视直读距 (m)',
      3 => '前视直读距 (m)',
      8 => '后尺第1次',
      9 => '后尺第2次',
      10 => '前尺第1次',
      11 => '前尺第2次',
      12 => '后尺读数差',
      13 => '前尺读数差',
      14 => '第1次高差',
      15 => '第2次高差',
      _ => kHandbookColumns[index],
    };
  }

  Widget _label(ColorScheme scheme, String text) => Padding(
        padding: const EdgeInsets.only(right: 2),
        child: LocalText(
          text,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
      );

  Widget _settingRow(
    ColorScheme scheme,
    List<(String, Widget)> items,
  ) {
    return Wrap(
      spacing: Insets.m,
      runSpacing: Insets.s,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (label, control) in items)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _label(scheme, label),
              control,
            ],
          ),
      ],
    );
  }

  Widget _settingBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final spec = _spec;
    final mountainLabel = _grade == LevelingGrade.third
        ? '山地 ±15√L'
        : '山地 ±25√L';
    final sightChipLabel = _instrument == LevelingInstrumentClass.ds3
        ? 'DS3 ≤${spec.sightLimitM.toStringAsFixed(0)} m'
        : 'DS1/DS05 ≤${spec.sightLimitM.toStringAsFixed(0)} m';
    final specSummary =
        '${context.tr(_closed ? '闭合环' : '附合')} · ${context.tr(_byDistance ? '按距离' : '按站数')} · '
        '≤${spec.sightLimitM.toStringAsFixed(0)} m · '
        '${context.tr('读数差')} ≤${spec.constantToleranceMm.toStringAsFixed(1)} mm';

    // GB/T 12897—2006（二等）与 GB/T 12898—2009（三/四等）：
    // 一级主控栏只保留「等级 + 观测模式 + 路线」，
    // 分配方式、尺常数 K、视距方式与限差参数统一收敛进高级限差抽屉；手簿表统一卡片录入并保留标准 Excel/图片导出。
    return SkipFocusTraversal(
      child: WideParamSurface(
        key: const ValueKey('leveling4-setting-bar'),
        breakpoint: 840,
        cardPadding: const EdgeInsets.all(Insets.m),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 一级常驻主控栏：等级 + 观测模式（光学双面尺 / 电子水准仪）+ 路线（闭合环 / 附合）
              _settingRow(scheme, [
                (
                  '等级',
                  SurveySegmentedControl<LevelingGrade>(
                    alwaysSlide: true,
                    showSelectedIcon: false,
                    segments: [
                      for (final g in LevelingGrade.values)
                        ButtonSegment(value: g, label: LocalText(g.label)),
                    ],
                    selected: {_grade},
                    onSelectionChanged: (v) => setState(() {
                      // 切换等级仅更新规范限差，绝不静默篡改观测模式。
                      _grade = v.first;
                      _ignoredIssues.clear();
                      _persistRowCount();
                      _calc();
                    }),
                  ),
                ),
                (
                  '观测',
                  SurveySegmentedControl<bool>(
                    key: const ValueKey('leveling4-instrument-mode'),
                    alwaysSlide: true,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: LocalText('光学双面尺')),
                      ButtonSegment(value: true, label: LocalText('电子水准仪')),
                    ],
                    selected: {_electronic},
                    onSelectionChanged: (v) => _switchElectronicMode(v.first),
                  ),
                ),
                (
                  '路线',
                  SurveySegmentedControl<bool>(
                    key: const ValueKey('leveling4-route-mode'),
                    alwaysSlide: true,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: true, label: LocalText('闭合环')),
                      ButtonSegment(value: false, label: LocalText('附合')),
                    ],
                    selected: {_closed},
                    onSelectionChanged: (v) => setState(() {
                      _closed = v.first;
                      if (!_closed &&
                          _endHeight.text.trim().isEmpty &&
                          _startHeight.text.trim().isNotEmpty) {
                        _endHeight.text = _startHeight.text;
                        _autoFilledEndHeight = _endHeight.text;
                      } else if (_closed &&
                          _endHeight.text == _autoFilledEndHeight) {
                        _endHeight.clear();
                        _autoFilledEndHeight = null;
                      }
                      _persistRowCount();
                      _calc();
                    }),
                  ),
                ),
                if (_electronic)
                  (
                    '尺常数 K',
                    Pill(
                      label: context.tr('单面条码尺 K=0'),
                      tone: PillTone.neutral,
                    ),
                  ),
              ]),
              const SizedBox(height: Insets.s),
              // 单行限差摘要 + 弹簧展开抽屉
              Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(Radii.field),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.4),
                    width: 0.7,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InkWell(
                      key: const ValueKey('leveling4-spec-toggle'),
                      borderRadius: BorderRadius.circular(Radii.field),
                      onTap: () =>
                          setState(() => _specExpanded = !_specExpanded),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                context.tr('限差'),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                specSummary,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurface,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              context.tr(_specExpanded ? '收起参数' : '高级限差'),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 2),
                            AnimatedRotation(
                              turns: _specExpanded ? 0.5 : 0.0,
                              duration: Motion.base,
                              curve: Motion.spring,
                              child: Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 16,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ClipRect(
                      child: AnimatedSize(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : Motion.base,
                        curve: Motion.spring,
                        alignment: Alignment.topCenter,
                        child: _specExpanded
                            ? Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(10, 4, 10, 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Divider(
                                      height: 12,
                                      thickness: 0.6,
                                      color: scheme.outlineVariant
                                          .withValues(alpha: 0.4),
                                    ),
                                    _settingRow(scheme, [
                                      (
                                        '分配',
                                        SurveySegmentedControl<bool>(
                                          alwaysSlide: true,
                                          showSelectedIcon: false,
                                          segments: const [
                                            ButtonSegment(
                                                value: true,
                                                label: LocalText('按距离')),
                                            ButtonSegment(
                                                value: false,
                                                label: LocalText('按站数')),
                                          ],
                                          selected: {_byDistance},
                                          onSelectionChanged: (v) =>
                                              setState(() {
                                            _byDistance = v.first;
                                            _persistRowCount();
                                            _calc();
                                          }),
                                        ),
                                      ),
                                    ]),
                                    if (!_electronic) ...[
                                      const SizedBox(height: Insets.s),
                                      _settingRow(scheme, [
                                        (
                                          '尺常数 K',
                                          SurveySegmentedControl<_RodKMode>(
                                            key: const ValueKey(
                                                'leveling4-rod-k-mode'),
                                            alwaysSlide: true,
                                            showSelectedIcon: false,
                                            segments: [
                                              for (final m in _RodKMode.values)
                                                ButtonSegment(
                                                  value: m,
                                                  label: LocalText(m.label),
                                                ),
                                            ],
                                            selected: {_rodMode},
                                            onSelectionChanged: (v) =>
                                                setState(() {
                                              _rodMode = v.first;
                                              _persistRowCount();
                                              _calc();
                                            }),
                                          ),
                                        ),
                                        (
                                          '视距方式',
                                          SurveySegmentedControl<bool>(
                                            key: const ValueKey(
                                                'leveling4-stadia-mode'),
                                            alwaysSlide: true,
                                            showSelectedIcon: false,
                                            segments: const [
                                              ButtonSegment(
                                                value: false,
                                                label: LocalText('直读平距'),
                                              ),
                                              ButtonSegment(
                                                value: true,
                                                label: LocalText('上下丝视距'),
                                              ),
                                            ],
                                            selected: {_opticalStadiaWires},
                                            onSelectionChanged: (v) =>
                                                setState(() {
                                              _opticalStadiaWires = v.first;
                                              _persistRowCount();
                                              _calc();
                                            }),
                                          ),
                                        ),
                                      ]),
                                    ],
                                    const SizedBox(height: Insets.s),
                                    _settingRow(scheme, [
                                      (
                                        '地形与仪器',
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 6,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            if (_grade != LevelingGrade.second)
                                              FilterChip(
                                                label: LocalText(mountainLabel),
                                                selected: _mountain,
                                                onSelected: (v) {
                                                  setState(() => _mountain = v);
                                                  _persistRowCount();
                                                  _calc();
                                                },
                                              ),
                                            if (_grade == LevelingGrade.second)
                                              const Pill(
                                                label: '≤ 50 m',
                                                tone: PillTone.neutral,
                                              )
                                            else
                                              FilterChip(
                                                label: Text(sightChipLabel),
                                                selected: _instrument ==
                                                    LevelingInstrumentClass
                                                        .ds1OrDs05,
                                                onSelected: (v) {
                                                  setState(() {
                                                    _instrument = v
                                                        ? LevelingInstrumentClass
                                                            .ds1OrDs05
                                                        : LevelingInstrumentClass
                                                            .ds3;
                                                    _ignoredIssues.clear();
                                                  });
                                                  _persistRowCount();
                                                  _calc();
                                                },
                                              ),
                                            if (_grade == LevelingGrade.third &&
                                                !_electronic)
                                              FilterChip(
                                                label: LocalText(
                                                    _readingMethod.label),
                                                selected: _readingMethod ==
                                                    LevelingReadingMethod
                                                        .opticalMicrometer,
                                                onSelected: (v) {
                                                  setState(() {
                                                    _readingMethod = v
                                                        ? LevelingReadingMethod
                                                            .opticalMicrometer
                                                        : LevelingReadingMethod
                                                            .middleWire;
                                                    _ignoredIssues.clear();
                                                  });
                                                  _persistRowCount();
                                                  _calc();
                                                },
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (_grade == LevelingGrade.fourth)
                                        (
                                          '单站视距差限差',
                                          SurveySegmentedControl<double>(
                                            alwaysSlide: true,
                                            showSelectedIcon: false,
                                            segments: const [
                                              ButtonSegment(
                                                value:
                                                    kDoubleStaffDistanceDiffToleranceM,
                                                label: LocalText('5 m'),
                                              ),
                                              ButtonSegment(
                                                value:
                                                    kStrictStationDistanceDiffM,
                                                label: LocalText('3 m'),
                                              ),
                                            ],
                                            selected: {_stationLimit},
                                            onSelectionChanged: (values) {
                                              setState(() {
                                                _stationLimit = values.first;
                                                _ignoredIssues.clear();
                                              });
                                              _persistRowCount();
                                              _calc();
                                            },
                                          ),
                                        )
                                      else
                                        (
                                          '单站视距差限差',
                                          Pill(
                                            label:
                                                '≤ ${spec.distanceDiffToleranceM.toStringAsFixed(1)} m / Σd ≤ ${spec.cumulativeToleranceM.toStringAsFixed(1)} m',
                                            tone: PillTone.neutral,
                                          ),
                                        ),
                                    ]),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _compactRow3(
    (String, TextEditingController, String) first,
    (String, TextEditingController, String) second,
    (String, TextEditingController, String) third,
  ) {
    return Row(
      children: [
        Expanded(
          child: _labeledReadingField(first.$1, first.$2, unit: first.$3),
        ),
        const SizedBox(width: Insets.s),
        Expanded(
          child: _labeledReadingField(second.$1, second.$2, unit: second.$3),
        ),
        const SizedBox(width: Insets.s),
        Expanded(
          child: _labeledReadingField(third.$1, third.$2, unit: third.$3),
        ),
      ],
    );
  }

  Widget _labeledReadingField(String label, TextEditingController ctrl,
      {String unit = 'mm'}) {
    return TextField(
      controller: ctrl,
      focusNode: _focusForReading(ctrl),
      onChanged: (_) => _calc(),
      onEditingComplete: () => _advanceReading(ctrl),
      textInputAction: TextInputAction.next,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        fontFamily: kSurveyMono,
        fontFamilyFallback: ['Noto Sans SC'],
        fontFeatures: [FontFeature.tabularFigures()],
      ),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[0-9.\-]')),
      ],
      decoration: InputDecoration(
        isDense: true,
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: unit,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 10,
        ),
      ),
    );
  }

  Widget _stationStatusPill(
    BuildContext context,
    DoubleStaffStationResult? res,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = scheme.brightness;
    final (String label, Color fg, Color bg) = switch (res) {
      null => (
          context.tr('未填完'),
          scheme.onSurfaceVariant,
          scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        ),
      DoubleStaffStationResult(:final ok) when !ok => (
          context.tr('超限'),
          scheme.error,
          scheme.error.withValues(alpha: 0.14),
        ),
      DoubleStaffStationResult(:final cumulativeWarning)
          when cumulativeWarning =>
        (
          context.tr('预警'),
          IosColors.orange(brightness),
          IosColors.orange(brightness).withValues(alpha: 0.15),
        ),
      _ => (
          context.tr('合格'),
          IosColors.green(brightness),
          IosColors.green(brightness).withValues(alpha: 0.14),
        ),
    };
    final flatDesktop = Theme.of(context).platform == TargetPlatform.windows;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: flatDesktop ? 8 : 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius:
            BorderRadius.circular(flatDesktop ? Radii.chip : Radii.pill),
        border: flatDesktop
            ? Border.all(color: fg.withValues(alpha: 0.25), width: 0.8)
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }

  Widget _stationCardList(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String one(double v) => fmt(v, 1);
    String signedOne(double v) => v >= 0 ? '+${fmt(v, 1)}' : fmt(v, 1);
    String signedMm(double v) =>
        v >= 0 ? '+${fmt(v, _mmDigits)}' : fmt(v, _mmDigits);

    Widget rodGroup(
      String title,
      TextEditingController upper,
      TextEditingController lower,
      TextEditingController black,
      TextEditingController red,
      String prefix,
    ) {
      final prefixEn = prefix == '后' ? 'BS ' : 'FS ';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                  child: _labeledReadingField(
                      _l(context, '$prefix上丝', '${prefixEn}Upper'), upper)),
              const SizedBox(width: Insets.s),
              Expanded(
                  child: _labeledReadingField(
                      _l(context, '$prefix下丝', '${prefixEn}Lower'), lower)),
            ],
          ),
          const SizedBox(height: Insets.s),
          Row(
            children: [
              Expanded(
                  child: _labeledReadingField(
                      _l(context, '$prefix黑面', '${prefixEn}Black'), black)),
              const SizedBox(width: Insets.s),
              Expanded(
                  child: _labeledReadingField(
                      _l(context, '$prefix红面', '${prefixEn}Red'), red)),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _rows.length; i++) ...[
          Builder(
            builder: (context) {
              final row = _rows[i];
              final res = _resultOf(i);
              return KeyedSubtree(
                key: ValueKey<String>('leveling4-row-$i'),
                child: SurfaceCard(
                  key: GlobalObjectKey(_rows[i]),
                  padding: const EdgeInsets.all(Insets.m),
                  margin: const EdgeInsets.only(bottom: Insets.m),
                  child: Column(
                    key: ValueKey<String>('leveling4-card-$i'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SkipFocusTraversal(
                                child: InkWell(
                                  canRequestFocus: false,
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: () => _selectStation(i),
                                  child: Pill(
                                    label: _l(context, '第 ${i + 1} 站',
                                        'Station ${i + 1}'),
                                    tone: PillTone.neutral,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  context.tr('前点'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: scheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                width: 92,
                                child: ValueListenableBuilder<TextEditingValue>(
                                  valueListenable: row.name,
                                  builder: (context, val, _) => TextField(
                                    controller: row.name,
                                    onChanged: (v) =>
                                        _onRowPointNameChanged(i, v),
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: val.text.isEmpty
                                          ? '$_pointPrefix${i + 1}'
                                          : null,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 8,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _stationStatusPill(context, res),
                              const SizedBox(width: 2),
                              SkipFocusTraversal(
                                child: SurveyPopconfirm(
                                  enabled: _rows.length > 1,
                                  title: _l(context, '删除第 ${i + 1} 站？',
                                      'Delete station ${i + 1}?'),
                                  description: '将移除该站观测读数，且不可撤销',
                                  confirmLabel: '删除',
                                  destructive: true,
                                  onConfirm: () => _removeRow(i),
                                  builder: (ctx, open) => SurveyTooltip(
                                    message: context.tr('删除本站'),
                                    child: IconButton(
                                      onPressed:
                                          _rows.length <= 1 ? null : open,
                                      icon: const Icon(
                                        Icons.remove_circle_outline,
                                        size: 18,
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                        width: 30,
                                        height: 30,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: Insets.m),
                      if (_electronic) ...[
                        _compactRow3(
                          (context.tr('后距 (m)'), row.backDirect, 'm'),
                          (context.tr('后尺第1次'), row.backBlack, 'mm'),
                          (context.tr('后尺第2次'), row.backRed, 'mm'),
                        ),
                        const SizedBox(height: Insets.s),
                        _compactRow3(
                          (context.tr('前距 (m)'), row.frontDirect, 'm'),
                          (context.tr('前尺第1次'), row.frontBlack, 'mm'),
                          (context.tr('前尺第2次'), row.frontRed, 'mm'),
                        ),
                      ] else if (!_opticalStadiaWires) ...[
                        _compactRow3(
                          (context.tr('后距 (m)'), row.backDirect, 'm'),
                          (context.tr('后黑面 (mm)'), row.backBlack, 'mm'),
                          (context.tr('后红面 (mm)'), row.backRed, 'mm'),
                        ),
                        const SizedBox(height: Insets.s),
                        _compactRow3(
                          (context.tr('前距 (m)'), row.frontDirect, 'm'),
                          (context.tr('前黑面 (mm)'), row.frontBlack, 'mm'),
                          (context.tr('前红面 (mm)'), row.frontRed, 'mm'),
                        ),
                      ] else ...[
                        rodGroup(
                          _l(context, '后尺读数（mm）', 'BS Readings (mm)'),
                          row.backUpper,
                          row.backLower,
                          row.backBlack,
                          row.backRed,
                          '后',
                        ),
                        const SizedBox(height: Insets.m),
                        rodGroup(
                          _l(context, '前尺读数（mm）', 'FS Readings (mm)'),
                          row.frontUpper,
                          row.frontLower,
                          row.frontBlack,
                          row.frontRed,
                          '前',
                        ),
                      ],
                      if (res != null) ...[
                        const SizedBox(height: Insets.s),
                        Divider(
                          height: 14,
                          thickness: 0.6,
                          color: scheme.outlineVariant.withValues(alpha: 0.45),
                        ),
                        Text(
                          '${_l(context, '后/前距 ${one(res.backDistanceM)}/${one(res.frontDistanceM)} m', 'BS/FS ${one(res.backDistanceM)}/${one(res.frontDistanceM)} m')}'
                          ' · d=${signedOne(res.distanceDiffM)}m'
                          ' · Σd=${signedOne(res.cumulativeDistanceDiffM)}m'
                          ' · ${_electronic ? '${_l(context, '读数差', 'Diff')} ${fmt(res.backConstantDiffMm, _mmDigits)}/${fmt(res.frontConstantDiffMm, _mmDigits)}mm' : '${_l(context, 'K+黑−红', 'K+B−R')} ${fmt(res.backConstantDiffMm, _mmDigits)}/${fmt(res.frontConstantDiffMm, _mmDigits)}mm'}',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                            fontFamily: kSurveyMono,
                            fontFamilyFallback: const ['Noto Sans SC'],
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _l(
                            context,
                            '高差中数 ${signedMm(res.meanDiffMm)} mm',
                            'Mean ΔH ${signedMm(res.meanDiffMm)} mm',
                          ),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                            fontFamily: kSurveyMono,
                            fontFamilyFallback: const ['Noto Sans SC'],
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (!res.ok) ...[
                          const SizedBox(height: Insets.s),
                          KeyedSubtree(
                            key: ValueKey<String>('leveling4-issue-$i'),
                            child: SurveyAlert(
                              key: ValueKey<String>('leveling4-card-issue-$i'),
                              tone: AlertTone.error,
                              message:
                                  '${_l(context, '第 ${i + 1} 站', 'Station ${i + 1}')}: ${_formatStationIssues(context, res)}',
                            ),
                          ),
                          SkipFocusTraversal(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: () => _showStationLimits(i),
                                child: LocalText(_ignoredIssues.contains(row)
                                    ? '已标记'
                                    : '重测本站'),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ],
        SurfaceCard(
          padding: const EdgeInsets.symmetric(
            horizontal: Insets.m,
            vertical: Insets.s,
          ),
          child: SkipFocusTraversal(
            child: Wrap(
              spacing: Insets.s,
              runSpacing: Insets.xs,
              children: [
                TextButton.icon(
                  onPressed: _addRow,
                  icon: const Icon(Icons.add_circle_outline, size: 16),
                  label: const LocalText('添加测站'),
                ),
                TextButton.icon(
                  onPressed: _openPointNamesDialog,
                  icon: const Icon(Icons.edit_note_rounded, size: 16),
                  label: Text(_l(context, '批量自定义点名', 'Batch Point IDs')),
                ),
                TextButton.icon(
                  onPressed: () => _exportHandbook(ExportFormat.xlsx),
                  icon: const Icon(Icons.table_view_rounded, size: 16),
                  label: Text(_l(
                      context, '导出标准手簿 Excel', 'Export Handbook Excel')),
                ),
                TextButton.icon(
                  onPressed: () => _exportHandbook(ExportFormat.png),
                  icon: const Icon(Icons.image_outlined, size: 16),
                  label: Text(
                      _l(context, '导出标准手簿图片', 'Export Handbook Image')),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _resultSection(BuildContext context) {
    final route = _route;
    final active = _activeStation ?? _rows.firstOrNull;
    final selected =
        active == null ? -1 : _completeRows.indexOf(_rows.indexOf(active));
    final emptyMsg = (_electronic || !_opticalStadiaWires)
        ? '填满一站 6 个读数后显示路线成果'
        : '填满一站 8 个读数后显示路线成果';
    final profile = LevelingProfileChart(
      key: const ValueKey('leveling4-profile-chart'),
      pointNames: route?.pointNames ?? const [],
      heightsM: route?.heightsM ?? const [],
      distancesM: [
        for (final st in _stationResults) st.backDistanceM + st.frontDistanceM,
      ],
      correctionsMm: route?.correctionsMm ?? const [],
      stationDiffsMm: [
        for (final st in _stationResults) st.meanDiffMm,
      ],
      isClosed: route?.isClosed ?? _closed,
      misclosureMm: route?.misclosureMm,
      emptyHint: emptyMsg,
      selectedStation: selected >= 0 ? selected : null,
      onStationSelected: (index) =>
          _selectStation(_completeRows[index], locate: true),
      errorStations: <int>{
        for (var k = 0; k < _stationResults.length; k++)
          if (!_stationResults[k].ok) k,
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        profile,
        if (route == null) ...[
          const SizedBox(height: Insets.m),
          EmptyResultCard(
            message: emptyMsg,
            onLoadSample: () => _loadExample(),
          ),
        ] else ...[
          const SizedBox(height: Insets.m),
          _routeSummary(context, route, selected),
        ],
      ],
    );
  }

  Future<void> _saveElevationsToControlStore(LevelingRouteResult route) async {
    final store = ControlPointScope.maybeRead(context);
    if (store == null || route.pointNames.isEmpty) return;
    final lastExclusive = route.isClosed && route.pointNames.length > 2
        ? route.pointNames.length - 1
        : route.pointNames.length;
    var count = 0;
    for (var i = 1; i < lastExclusive; i++) {
      final name = route.pointNames[i].trim();
      if (name.isEmpty) continue;
      final h = route.heightsM[i];
      final existing = store.byName(name);
      if (existing != null) {
        await store.update(existing.copyWith(h: h, note: _pageTitle));
      } else {
        await store.add(
          name: name,
          x: 0,
          y: 0,
          h: h,
          group: '水准成果',
          note: _pageTitle,
        );
      }
      count++;
    }
    if (mounted && count > 0) {
      SurveyToast.success(
        context,
        context.tr('已将 {count} 个高程点写入控制点库', {'count': '$count'}),
      );
    }
  }

  Widget _routeSummary(
      BuildContext context, LevelingRouteResult route, int selected) {
    final scheme = Theme.of(context).colorScheme;
    final localPoints = readWorkspacePoints(drafts);
    final pointsByRoute =
        route.pointNames.map((id) => localPoints[id]).toList();
    final routePoints = <PlotPoint>[
      for (final point in pointsByRoute)
        if (point != null) point,
    ];
    final highlightedPoint = selected < 0 ? null : pointsByRoute[selected + 1];
    final hasCumWarning = _stationResults.any((s) => s.cumulativeWarning);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasCumWarning) ...[
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: Insets.m, vertical: Insets.s),
            decoration: BoxDecoration(
              color:
                  IosColors.orange(scheme.brightness).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(Radii.field),
              border: Border.all(
                color:
                    IosColors.orange(scheme.brightness).withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: IosColors.orange(scheme.brightness),
                ),
                const SizedBox(width: Insets.s),
                Expanded(
                  child: Text(
                    _l(
                      context,
                      '累计视距差 |Σd| 已超过 ${(_spec.cumulativeToleranceM * 0.7).toStringAsFixed(1)} m 预警阈值（限差 ±${_spec.cumulativeToleranceM.toStringAsFixed(1)} m），请注意平衡前后视距。',
                      'Cumulative stadia difference |Σd| exceeds ${(_spec.cumulativeToleranceM * 0.7).toStringAsFixed(1)} m warning threshold (limit ±${_spec.cumulativeToleranceM.toStringAsFixed(1)} m). Balance BS/FS distances.',
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      color: IosColors.orange(scheme.brightness),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Insets.m),
        ],
        ToleranceGauge(
          label: '闭合差 fh 检核',
          value: route.misclosureMm,
          limit: route.limitMm,
          valueText: '${fmt(route.misclosureMm, _mmDigits)} mm',
          limitText: _l(context, '限差 ±${fmt(route.limitMm, _mmDigits)} mm',
              'Limit ±${fmt(route.limitMm, _mmDigits)} mm'),
          ok: route.ok,
        ),
        const SizedBox(height: Insets.m),
        if (routePoints.isNotEmpty) ...[
          SectionHeader(
            title: '测站平面图',
            actions: [
              FilterChip(
                selected: _showRouteLines,
                label: const LocalText('路线连线'),
                onSelected: (show) => setState(() => _showRouteLines = show),
              ),
            ],
          ),
          LivePlot(
            height: 204,
            points: routePoints,
            selectedIndex: highlightedPoint == null
                ? null
                : routePoints.indexOf(highlightedPoint),
            surveyNorthUp: true,
            lines: [
              if (_showRouteLines)
                for (var i = 0; i + 1 < pointsByRoute.length; i++)
                  if (pointsByRoute[i] case final from?)
                    if (pointsByRoute[i + 1] case final to?)
                      PlotLine(from: from, to: to),
            ],
            onTap: (point) {
              final routeIndex = route.pointNames.indexOf(point.label, 1);
              if (routeIndex > 0) {
                _selectStation(_completeRows[routeIndex - 1], locate: true);
              }
            },
          ),
          const SizedBox(height: Insets.m),
        ],
        ResultGrid(
          items: [
            ResultTile(
              label: 'Σh 实测',
              value: fmt(route.sumDiffMm, _mmDigits),
              unit: 'mm',
              emphasis: true,
              icon: Icons.summarize_outlined,
            ),
            ResultTile(
              label: '闭合差 fh',
              value: fmt(route.misclosureMm, _mmDigits),
              unit: 'mm',
              emphasis: true,
              note: _l(context, '理论 ${fmt(route.expectedDiffMm, _mmDigits)} mm',
                  'Theo. ${fmt(route.expectedDiffMm, _mmDigits)} mm'),
              icon: Icons.rule,
            ),
            ResultTile(
              label: '限差',
              value: '±${fmt(route.limitMm, _mmDigits)}',
              unit: 'mm',
              note: _byDistance
                  ? '${context.tr(_grade.label)} ±${_fmtCoeff(_distanceCoefficient)}√L'
                  : '${context.tr(_grade.label)} ±${_fmtCoeff(_grade.stationCoefficient)}√n',
            ),
            ResultTile(
              label: '路线总长',
              value: fmt(route.totalDistanceM, 1),
              unit: 'm',
              note: _l(
                context,
                '${route.stationCount} 站 · ${route.distributionLabel}分配',
                '${route.stationCount} stn · ${context.tr(route.distributionLabel)}',
              ),
            ),
          ],
        ),
        const SizedBox(height: Insets.m),
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.s),
          child: WideTable(
            columns: const <String>['点名', '高程(m)', '本站改正数(mm)', '改正后高差(mm)'],
            rows: <List<String>>[
              for (var i = 0; i < route.pointNames.length; i++)
                <String>[
                  route.isClosed && i == route.pointNames.length - 1 && i > 0
                      ? (route.pointNames[i] == route.pointNames.first
                          ? '${route.pointNames[i]} (${context.tr('闭合')})'
                          : '${route.pointNames[i]} (${context.tr('闭合')}→${route.pointNames.first})')
                      : route.pointNames[i],
                  fmt(route.heightsM[i], _elevDigits),
                  i > 0 ? fmt(route.correctionsMm[i - 1], _mmDigits) : '',
                  i > 0 ? fmt(route.correctedDiffsMm[i - 1], _mmDigits) : '',
                ],
            ],
            columnWidths: const <double>[136, 92, 116, 116],
            highlightRows: <int>{
              selected >= 0 ? selected + 1 : route.pointNames.length - 1
            },
            onRowSelected: (index) {
              if (index > 0) _selectStation(_completeRows[index - 1]);
            },
          ),
        ),
        const SizedBox(height: Insets.s),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            key: const ValueKey('leveling-save-elevations'),
            onPressed: () => unawaited(_saveElevationsToControlStore(route)),
            icon: const Icon(Icons.bookmark_add_outlined, size: 15),
            label: Text(
              context.tr('高程写入控制点库'),
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ),
        // 闭合差按距离或站数分配，Σ改正数 = −fh，末点高程见上表末行。
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    return DetailScaffold(
      resultsBesideInputs: true,
      showUnitsButton: false,
      sideVisual: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: '路线成果',
            actions: [
              if (route != null)
                TextButton(
                  onPressed: () => _showRouteAssessment(route),
                  child: const LocalText('查看评定'),
                ),
            ],
          ),
          const SizedBox(height: Insets.s),
          _resultSection(context),
        ],
      ),
      title: _pageTitle,
      subtitle:
          _electronic ? '电子水准仪 · 单面条码尺直读' : '光学双面尺 · 逐站检核',
      mobileSubtitle:
          _electronic ? '电子水准仪 · 单面条码尺直读' : '光学双面尺 · 逐站检核',
      toolbar: PageActions(
        pageId: draftPageId,
        buildTable: _exportTable,
        windowsDxfPoints: () => _route == null ? [] : _routeDxfPoints(_route!),
        confirmClear: true,
        canUndo: _undo.isNotEmpty,
        canRedo: _redo.isNotEmpty,
        onUndo: () => _replayEdit(true),
        onRedo: () => _replayEdit(false),
        onPointNames: _openPointNamesDialog,
        onLoadSample: () async {
          final confirmed = await SurveyModal.confirm(
            context,
            title: '载入规范算例？',
            message: '当前手簿读数将被替换为 4 站教材算例',
            confirmLabel: '载入',
          );
          if (!confirmed || !context.mounted) return;
          _loadExample();
        },
        onClear: _clearToBlank,
      ),
      children: [
        _settingBar(context),
        if (_detectModeMismatch() case final suggestedElectronic?) ...[
          const SizedBox(height: Insets.s),
          SkipFocusTraversal(
            child: SurfaceCard(
              key: const ValueKey('leveling4-mode-mismatch-banner'),
              padding: const EdgeInsets.symmetric(
                horizontal: Insets.m,
                vertical: Insets.s,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: IosColors.orange(Theme.of(context).brightness),
                  ),
                  const SizedBox(width: Insets.s),
                  Expanded(
                    child: Text(
                      context.tr(
                        suggestedElectronic
                            ? '检测到两次读数差小于 50 mm，疑似电子水准仪直读数据'
                            : '检测到读数差约 4687/4787 mm，疑似光学双面尺数据',
                      ),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                  const SizedBox(width: Insets.s),
                  FilledButton.tonal(
                    key: const ValueKey('leveling4-fix-mismatch-btn'),
                    onPressed: () => _switchElectronicMode(
                      suggestedElectronic,
                      preserveData: true,
                    ),
                    child: Text(
                      context.tr(
                        suggestedElectronic
                            ? '切换至电子水准仪'
                            : '切换至光学双面尺',
                      ),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: Insets.m),
        SurfaceCard(
          key: const ValueKey('leveling4-benchmark-bar'),
          padding: const EdgeInsets.all(Insets.m),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final startNameWidget = TextValueField(
                key: const ValueKey('leveling4-start-name'),
                controller: _startName,
                label: '起点名',
                hint: 'BM1',
                onChanged: _onStartNameChanged,
              );
              final startHeightWidget = NumberField(
                key: const ValueKey('leveling4-start-height'),
                controller: _startHeight,
                label: '起点高程',
                unit: 'm',
                onChanged: (_) => _calc(),
              );
              final endHeightWidget = NumberField(
                key: const ValueKey('leveling4-end-height'),
                controller: _endHeight,
                label: '终点高程',
                hint: context.tr('选填自动切附合'),
                unit: 'm',
                onChanged: _onEndHeightChanged,
              );
              final compact = constraints.maxWidth < 400;
              final scheme = Theme.of(context).colorScheme;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.tr('起算水准点'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      SkipFocusTraversal(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message: context.tr('从控制点库选择起点'),
                              child: IconButton(
                                key: const ValueKey('leveling4-pick-start-bm'),
                                icon: const Icon(Icons.place_outlined, size: 18),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 32,
                                  height: 32,
                                ),
                                onPressed: () =>
                                    _pickBenchmarkControlPoint(true),
                              ),
                            ),
                            if (!_closed)
                              Tooltip(
                                message: context.tr('从控制点库选择终点'),
                                child: IconButton(
                                  key: const ValueKey('leveling4-pick-end-bm'),
                                  icon: const Icon(Icons.flag_outlined,
                                      size: 17),
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 32,
                                    height: 32,
                                  ),
                                  onPressed: () =>
                                      _pickBenchmarkControlPoint(false),
                                ),
                              ),
                            GnssSampleChip(
                              heightOnly: true,
                              onSample: (_, __, h) {
                                _startHeight.text = fmt(h, 3);
                                _calc();
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Insets.xs),
                  if (compact) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: startNameWidget),
                        const SizedBox(width: Insets.s),
                        Expanded(child: startHeightWidget),
                      ],
                    ),
                    const SizedBox(height: Insets.s),
                    endHeightWidget,
                  ] else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: startNameWidget),
                        const SizedBox(width: Insets.s),
                        Expanded(child: startHeightWidget),
                        const SizedBox(width: Insets.s),
                        Expanded(child: endHeightWidget),
                      ],
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: Insets.m),
        _stationCardList(context),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: Insets.m),
            child: SurveyAlert(
              tone: AlertTone.error,
              title: '测站检核提示',
              message: _error!,
            ),
          ),
      ],
    );
  }
}
