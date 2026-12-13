import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../../export/export_service.dart';
import '../../../l10n/survey_strings.dart';
import '../../../state/control_points.dart';
import '../../../state/live_plot_controller.dart';
import '../../../state/settings.dart';
import '../../../theme/tokens.dart';
import '../../page_scaffold.dart';
import '../../widgets/compact_controls.dart';
import '../../widgets/draft_mixin.dart';
import '../../widgets/page_actions.dart';
import '../../widgets/widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// 1. 南方 CASS 数据转换（点号,编码,东Y,北X,高程H 双向防北东颠倒）
// ═══════════════════════════════════════════════════════════════════════════

/// 安全解析角度文本为弧度；空串或格式非法返回 null。
double? _tryParseAngleRad(String raw, AngleInputMode mode) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  try {
    return degToRad(parseAngle(t, mode: mode));
  } catch (_) {
    return null;
  }
}

class CassParsedPoint {
  const CassParsedPoint({
    required this.name,
    required this.code,
    required this.xNorth,
    required this.yEast,
    required this.h,
  });

  final String name;
  final String code;
  final double xNorth;
  final double yEast;
  final double h;

  String toCassLine([int digits = 3]) =>
      '$name,$code,${fmt(yEast, digits)},${fmt(xNorth, digits)},${fmt(h, digits)}';

  String toStandardLine([int digits = 3]) => code.isEmpty
      ? '$name, ${fmt(xNorth, digits)}, ${fmt(yEast, digits)}, ${fmt(h, digits)}'
      : '$name, ${fmt(xNorth, digits)}, ${fmt(yEast, digits)}, ${fmt(h, digits)}, $code';
}

/// 解析多行坐标：
/// - [fromCassDat] 为 true 时按南方 CASS `.dat` 规范：`点号,编码,东Y,北X[,高程H]`；
/// - [fromCassDat] 为 false 时按测量常规：`点号,北X,东Y[,高程H,编码]`。
List<CassParsedPoint> parseCassOrStandardPoints(
  String raw, {
  required bool fromCassDat,
}) {
  final out = <CassParsedPoint>[];
  final lines = raw.replaceAll('\r\n', '\n').split('\n');
  for (var idx = 0; idx < lines.length; idx++) {
    final trimmed = lines[idx].trim();
    if (trimmed.isEmpty || trimmed.startsWith('#') || trimmed.startsWith('//')) {
      continue;
    }
    if (fromCassDat) {
      final parts = trimmed.split(RegExp(r'[,，;\t]'));
      if (parts.length < 4) continue;
      final name = parts[0].trim().isEmpty ? 'P${idx + 1}' : parts[0].trim();
      final code = parts[1].trim();
      final yEast = double.tryParse(parts[2].trim());
      final xNorth = double.tryParse(parts[3].trim());
      if (yEast == null || xNorth == null) continue;
      final h = parts.length >= 5 ? (double.tryParse(parts[4].trim()) ?? 0.0) : 0.0;
      out.add(
        CassParsedPoint(
          name: name,
          code: code,
          xNorth: xNorth,
          yEast: yEast,
          h: h,
        ),
      );
    } else {
      final parts = trimmed.contains(RegExp(r'[,，;\t]'))
          ? trimmed.split(RegExp(r'[,，;\t]'))
          : trimmed.split(RegExp(r'\s+'));
      if (parts.length < 3) continue;
      final firstNum = double.tryParse(parts[0].trim());
      String name;
      double? xNorth;
      double? yEast;
      var h = 0.0;
      var code = '';
      if (firstNum != null && double.tryParse(parts[1].trim()) != null) {
        name = 'P${out.length + 1}';
        xNorth = firstNum;
        yEast = double.tryParse(parts[1].trim());
        h = double.tryParse(parts[2].trim()) ?? 0.0;
        if (parts.length >= 4) code = parts[3].trim();
      } else {
        name = parts[0].trim().isEmpty ? 'P${out.length + 1}' : parts[0].trim();
        xNorth = double.tryParse(parts[1].trim());
        yEast = double.tryParse(parts[2].trim());
        if (parts.length >= 4) {
          final maybeH = double.tryParse(parts[3].trim());
          if (maybeH != null) {
            h = maybeH;
            if (parts.length >= 5) code = parts[4].trim();
          } else {
            code = parts[3].trim();
          }
        }
      }
      if (xNorth == null || yEast == null) continue;
      out.add(
        CassParsedPoint(
          name: name,
          code: code,
          xNorth: xNorth,
          yEast: yEast,
          h: h,
        ),
      );
    }
  }
  return out;
}

class CassDatPage extends StatefulWidget {
  const CassDatPage({super.key});

  @override
  State<CassDatPage> createState() => _CassDatPageState();
}

class _CassDatPageState extends DraftFormState<CassDatPage> {
  final _inputCtrl = TextEditingController();
  final _defaultCodeCtrl = TextEditingController();
  bool _fromCassDat = true;

  @override
  String get draftPageId => 'cass_dat';

  @override
  late final Map<String, TextEditingController> draftFields = {
    'input': _inputCtrl,
    'code': _defaultCodeCtrl,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final savedMode = drafts.value(draftPageId, 'fromCass');
    if (savedMode != null) {
      _fromCassDat = savedMode != 'false';
    }
  }

  void _loadSample() {
    setState(() {
      if (_fromCassDat) {
        _inputCtrl.text =
            'K1,,542130.258,3068412.640,865.320\n'
            'K2,JZD,542198.740,3068455.120,866.105\n'
            'K3,JZD,542245.500,3068390.880,864.890\n'
            'BM1,GCD,542160.000,3068360.000,865.000';
      } else {
        _inputCtrl.text =
            'K1, 3068412.640, 542130.258, 865.320\n'
            'K2, 3068455.120, 542198.740, 866.105, JZD\n'
            'K3, 3068390.880, 542245.500, 864.890, JZD';
      }
    });
  }

  void _clear() {
    setState(() {
      _inputCtrl.clear();
      _defaultCodeCtrl.clear();
    });
  }

  List<CassParsedPoint> _parsedPoints() {
    final fallbackCode = _defaultCodeCtrl.text.trim();
    final rawPoints = parseCassOrStandardPoints(
      _inputCtrl.text,
      fromCassDat: _fromCassDat,
    );
    if (fallbackCode.isEmpty) return rawPoints;
    return [
      for (final p in rawPoints)
        CassParsedPoint(
          name: p.name,
          code: p.code.isEmpty ? fallbackCode : p.code,
          xNorth: p.xNorth,
          yEast: p.yEast,
          h: p.h,
        ),
    ];
  }

  void _loadFromControlPoints() {
    final store = ControlPointScope.maybeRead(context);
    if (store == null || store.points.isEmpty) {
      SurveyToast.info(context, '控制点库当前为空');
      return;
    }
    final digits = SettingsScope.read(context).coordDigits;
    setState(() {
      _fromCassDat = false;
      drafts.put(draftPageId, 'fromCass', 'false');
      _inputCtrl.text = [
        for (final p in store.points)
          '${p.name}, ${fmt(p.x, digits)}, ${fmt(p.y, digits)}, ${fmt(p.h ?? 0.0, digits)}',
      ].join('\n');
    });
  }

  Future<void> _saveToControlPoints(List<CassParsedPoint> points) async {
    if (points.isEmpty) return;
    final store = ControlPointScope.maybeRead(context);
    if (store == null) return;
    var stamp = DateTime.now().microsecondsSinceEpoch;
    await store.addAll([
      for (final p in points)
        ControlPoint(
          id: 'cass_${stamp++}',
          name: p.name,
          x: p.xNorth,
          y: p.yEast,
          h: p.h,
          group: p.code.isEmpty ? 'CASS' : p.code,
        ),
    ]);
    if (!mounted) return;
    SurveyToast.success(
      context,
      context.tr('已写入控制点库（{count} 点）', {'count': points.length}),
    );
  }

  Future<void> _exportDatFile(List<CassParsedPoint> points) async {
    if (points.isEmpty) return;
    final res = await ExportService.exportCassCsv(
      [
        for (final p in points)
          (name: p.name, x: p.xNorth, y: p.yEast, h: p.h),
      ],
      title: '南方CASS坐标',
      ext: 'dat',
    );
    if (!mounted) return;
    if (res.ok && res.path != null) {
      SurveyToast.success(
        context,
        context.tr('已导出 CASS dat：{path}', {'path': res.path!}),
      );
    } else {
      SurveyToast.error(context, res.error ?? context.tr('导出失败'));
    }
  }

  SheetTable _exportTable() {
    final digits = SettingsScope.read(context).coordDigits;
    final pts = _parsedPoints();
    return SheetTable(
      title: '南方 CASS 数据转换',
      rows: [
        const ['点名', '地物编码', '北坐标 X (m)', '东坐标 Y (m)', '高程 H (m)'],
        for (final p in pts)
          [
            p.name,
            p.code,
            fmt(p.xNorth, digits),
            fmt(p.yEast, digits),
            fmt(p.h, digits),
          ],
      ],
      notes: const [
        '南方 CASS 标准 dat 列序为：点号,地物编码,东坐标Y,北坐标X,高程H；测量平面直角坐标系北为 X、东为 Y。',
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final digits = settings.coordDigits;
    final pts = _parsedPoints();
    final convertedText = [
      for (final p in pts)
        _fromCassDat ? p.toStandardLine(digits) : p.toCassLine(digits),
    ].join('\n');

    if (pts.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        LivePlotScope.maybeRead(context)?.updateSnapshot(
          LivePlotSnapshot(
            title: context.tr('南方 CASS 数据转换'),
            sourceToolId: 'cass_dat',
            sourceLabel: context.tr('南方 CASS 数据转换'),
            points: [
              for (final p in pts)
                LivePlotPointData(x: p.xNorth, y: p.yEast, label: p.name),
            ],
            unit: 'm',
          ),
        );
      });
    }

    double minH = 0, maxH = 0;
    if (pts.isNotEmpty) {
      minH = pts.map((e) => e.h).reduce(math.min);
      maxH = pts.map((e) => e.h).reduce(math.max);
    }

    return DetailScaffold(
      title: '南方 CASS 数据转换',
      subtitle: '点号,编码,东Y,北X,高程H 双向转换与防颠倒校验',
      resultsBesideInputs: true,
      toolbar: PageActions(
        pageId: draftPageId,
        buildTable: _exportTable,
        windowsDxfPoints: () => [
          for (final p in pts) (p.xNorth, p.yEast, p.h),
        ],
        onLoadSample: _loadSample,
        onClear: _clear,
      ),
      sideVisual: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader(title: '转换校验与点位分布'),
          const SizedBox(height: Insets.s),
          if (pts.isEmpty)
            EmptyResultCard(
              message: '输入或粘贴 CASS dat / 北东坐标后显示点位图与转换文本',
              onLoadSample: _loadSample,
            )
          else ...[
            LivePlot(
              height: 220,
              surveyNorthUp: true,
              points: [
                for (final p in pts)
                  PlotPoint(x: p.xNorth, y: p.yEast, label: p.name),
              ],
            ),
            const SizedBox(height: Insets.m),
            ResultGrid(
              items: [
                ResultTile(
                  label: '有效点数',
                  value: '${pts.length}',
                  emphasis: true,
                ),
                ResultTile(
                  label: '输出格式',
                  value: context.tr(_fromCassDat ? '北X, 东Y, H' : 'CASS dat'),
                ),
                ResultTile(
                  label: '最低高程',
                  value: fmt(minH, digits),
                  unit: 'm',
                ),
                ResultTile(
                  label: '最高高程',
                  value: fmt(maxH, digits),
                  unit: 'm',
                ),
              ],
            ),
            const SizedBox(height: Insets.m),
            SurfaceCard(
              padding: const EdgeInsets.all(Insets.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.tr(
                            _fromCassDat
                                ? '转换结果（测量常规：点名, 北X, 东Y, H）'
                                : '转换结果（南方 CASS：点号,编码,东Y,北X,H）',
                          ),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: convertedText));
                          SurveyToast.success(context, '已复制转换结果');
                        },
                        icon: const Icon(Icons.copy_rounded, size: 15),
                        label: const LocalText('复制文本'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SelectableText(
                    convertedText,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontFamily: kSurveyMono,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Insets.m),
            SurfaceCard(
              padding: const EdgeInsets.all(Insets.s),
              child: WideTable(
                columns: const [
                  '点名',
                  '地物编码',
                  '北坐标 X (m)',
                  '东坐标 Y (m)',
                  '高程 H (m)',
                ],
                rows: [
                  for (final p in pts)
                    [
                      p.name,
                      p.code.isEmpty ? '-' : p.code,
                      fmt(p.xNorth, digits),
                      fmt(p.yEast, digits),
                      fmt(p.h, digits),
                    ],
                ],
              ),
            ),
          ],
        ],
      ),
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SurveySegmentedControl<bool>(
                key: const ValueKey('cass-direction-mode'),
                alwaysSlide: true,
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: true,
                    label: LocalText('CASS dat → 北X东Y'),
                  ),
                  ButtonSegment(
                    value: false,
                    label: LocalText('北X东Y → CASS dat'),
                  ),
                ],
                selected: {_fromCassDat},
                onSelectionChanged: (v) {
                  setState(() => _fromCassDat = v.first);
                  drafts.put(draftPageId, 'fromCass', v.first.toString());
                },
              ),
              const SizedBox(height: Insets.m),
              TextValueField(
                controller: _defaultCodeCtrl,
                label: '默认地物编码（选填）',
                hint: '如 JZD / GCD（原行无编码时补入）',
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: Insets.m),
              DataTextField(
                controller: _inputCtrl,
                label: _fromCassDat ? '南方 CASS dat 原始文本' : '测量北X东Y坐标列表',
                formatKind: DataFieldFormatKind.coordRows,
                formatHint: _fromCassDat
                    ? '点号,编码,东Y,北X,高程H'
                    : '点名, 北X, 东Y, 高程H, [编码]',
                minLines: 6,
                maxLines: 12,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: Insets.m),
              SkipFocusTraversal(
                child: Wrap(
                  spacing: Insets.s,
                  runSpacing: Insets.s,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _loadFromControlPoints,
                      icon: const Icon(Icons.pin_drop_outlined, size: 16),
                      label: const LocalText('从控制点库读取'),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          pts.isEmpty ? null : () => _saveToControlPoints(pts),
                      icon: const Icon(Icons.playlist_add_check, size: 16),
                      label: const LocalText('写入控制点库'),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('cass-export-dat-btn'),
                      onPressed:
                          pts.isEmpty ? null : () => _exportDatFile(pts),
                      icon: const Icon(Icons.save_alt_rounded, size: 16),
                      label: const LocalText('导出标准 .dat'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 2. 曲线桩号反算（由实测 X/Y 反算里程桩号 K+xxx.xxx 与左右偏距，贯通直线+缓和+圆曲线）
// ═══════════════════════════════════════════════════════════════════════════

class AlignmentInverseRow {
  const AlignmentInverseRow({
    required this.name,
    required this.measuredX,
    required this.measuredY,
    required this.stationM,
    required this.offsetM,
    required this.footX,
    required this.footY,
    required this.tangentAzimuthRad,
    required this.segmentType,
  });

  final String name;
  final double measuredX;
  final double measuredY;
  final double stationM;

  /// 左负右正偏距（m）。
  final double offsetM;
  final double footX;
  final double footY;
  final double tangentAzimuthRad;
  final String segmentType;

  String get formattedStation {
    final neg = stationM < 0;
    final absS = stationM.abs();
    final km = (absS / 1000).floor();
    final rem = absS - km * 1000;
    final remStr = fmt(rem, 3).padLeft(7, '0');
    return '${neg ? '-' : ''}K$km+$remStr';
  }
}

class _HorizontalAlignmentEvaluator {
  _HorizontalAlignmentEvaluator({
    required this.startStation,
    required this.x0,
    required this.y0,
    required this.az0Rad,
    required this.turnSign,
    required this.radius,
    required this.alphaRad,
    required this.ls,
  }) {
    if (radius <= 0 || alphaRad <= 0) {
      isStraightOnly = true;
      ly = 0;
      totalCurveLen = 0;
      beta0 = 0;
    } else {
      isStraightOnly = false;
      beta0 = ls > 0 ? ls / (2 * radius) : 0.0;
      ly = math.max(0.0, radius * (alphaRad - 2 * beta0));
      totalCurveLen = 2 * ls + ly;
    }
  }

  final double startStation;
  final double x0;
  final double y0;
  final double az0Rad;

  /// +1 右偏，-1 左偏。
  final int turnSign;
  final double radius;
  final double alphaRad;
  final double ls;

  late final bool isStraightOnly;
  late final double beta0;
  late final double ly;
  late final double totalCurveLen;

  // 8-point Gauss-Legendre nodes & weights on [0, 1].
  static const List<double> _glNodes = [
    0.019855071751231884,
    0.10166676129318663,
    0.2372337950418355,
    0.4082826787521751,
    0.5917173212478249,
    0.7627662049581645,
    0.8983332387068134,
    0.9801449282487681,
  ];
  static const List<double> _glWeights = [
    0.05061426814518813,
    0.11119051722668723,
    0.15685332293894364,
    0.181341891689181,
    0.181341891689181,
    0.15685332293894364,
    0.11119051722668723,
    0.05061426814518813,
  ];

  double curvatureAtArc(double u) {
    if (isStraightOnly || u <= 0 || u >= totalCurveLen) return 0.0;
    if (ls > 0 && u < ls) {
      return turnSign * (u / (radius * ls));
    }
    if (u <= ls + ly) {
      return turnSign / radius;
    }
    final rem = totalCurveLen - u;
    return ls > 0 ? turnSign * (rem / (radius * ls)) : 0.0;
  }

  double azimuthAtArc(double u) {
    if (isStraightOnly || u <= 0) return az0Rad;
    if (u >= totalCurveLen) {
      final totalDeflection = 2 * beta0 + (ly / radius);
      return az0Rad + turnSign * totalDeflection;
    }
    if (ls > 0 && u < ls) {
      return az0Rad + turnSign * (u * u / (2 * radius * ls));
    }
    if (u <= ls + ly) {
      return az0Rad + turnSign * (beta0 + (u - ls) / radius);
    }
    final totalDeflection = 2 * beta0 + (ly / radius);
    final rem = totalCurveLen - u;
    final tailAngle = ls > 0 ? (rem * rem) / (2 * radius * ls) : 0.0;
    return az0Rad + turnSign * (totalDeflection - tailAngle);
  }

  String segmentAtArc(double u) {
    if (isStraightOnly) return '直线段';
    if (u < 0) return '前切线';
    if (ls > 0 && u < ls) return '第一缓和段';
    if (u <= ls + ly) return '圆曲线段';
    if (u <= totalCurveLen) return '第二缓和段';
    return '后切线';
  }

  (double x, double y) _integrateSegment(double a, double b) {
    final len = b - a;
    if (len.abs() < 1e-12) return (0.0, 0.0);
    // Subdivide every <= 25 m so 8-point Gauss-Legendre reaches < 1e-12 m accuracy.
    final steps = math.max(1, (len.abs() / 25.0).ceil());
    final h = len / steps;
    var dx = 0.0;
    var dy = 0.0;
    for (var s = 0; s < steps; s++) {
      final base = a + s * h;
      for (var k = 0; k < 8; k++) {
        final u = base + _glNodes[k] * h;
        final az = azimuthAtArc(u);
        dx += h * _glWeights[k] * math.cos(az);
        dy += h * _glWeights[k] * math.sin(az);
      }
    }
    return (dx, dy);
  }

  ({double x, double y, double az}) evaluateAtArc(double u) {
    if (isStraightOnly || u <= 0) {
      return (
        x: x0 + u * math.cos(az0Rad),
        y: y0 + u * math.sin(az0Rad),
        az: az0Rad,
      );
    }
    if (u <= totalCurveLen) {
      final (dx, dy) = _integrateSegment(0, u);
      return (x: x0 + dx, y: y0 + dy, az: azimuthAtArc(u));
    }
    final (dxCurve, dyCurve) = _integrateSegment(0, totalCurveLen);
    final endAz = azimuthAtArc(totalCurveLen);
    final extra = u - totalCurveLen;
    return (
      x: x0 + dxCurve + extra * math.cos(endAz),
      y: y0 + dyCurve + extra * math.sin(endAz),
      az: endAz,
    );
  }
}

/// 贯通直线、缓和曲线、圆曲线的精确坐标反算（桩号 + 左负右正偏距）。
List<AlignmentInverseRow> solveAlignmentInverse({
  required double startStationM,
  required double startX,
  required double startY,
  required double startAzimuthRad,
  required bool turnRight,
  required double radiusM,
  required double deflectionAngleDeg,
  required double spiralLengthM,
  required List<({String name, double x, double y})> points,
}) {
  final eval = _HorizontalAlignmentEvaluator(
    startStation: startStationM,
    x0: startX,
    y0: startY,
    az0Rad: startAzimuthRad,
    turnSign: turnRight ? 1 : -1,
    radius: radiusM,
    alphaRad: deflectionAngleDeg * math.pi / 180.0,
    ls: math.max(0.0, spiralLengthM),
  );

  final out = <AlignmentInverseRow>[];
  for (final pt in points) {
    double bestU;
    if (eval.isStraightOnly) {
      final dx = pt.x - startX;
      final dy = pt.y - startY;
      bestU = dx * math.cos(startAzimuthRad) + dy * math.sin(startAzimuthRad);
    } else {
      // Coarse scan across [-300, L + 300] + tangent projection candidates.
      final dx0 = pt.x - startX;
      final dy0 = pt.y - startY;
      final uTan0 =
          dx0 * math.cos(startAzimuthRad) + dy0 * math.sin(startAzimuthRad);
      final endState = eval.evaluateAtArc(eval.totalCurveLen);
      final uTanEnd = eval.totalCurveLen +
          (pt.x - endState.x) * math.cos(endState.az) +
          (pt.y - endState.y) * math.sin(endState.az);

      final scanMin = math.min(-200.0, math.min(uTan0, uTanEnd) - 50.0);
      final scanMax =
          math.max(eval.totalCurveLen + 200.0, math.max(uTan0, uTanEnd) + 50.0);
      const step = 4.0;
      bestU = 0.0;
      var bestDist2 = double.infinity;
      for (var u = scanMin; u <= scanMax; u += step) {
        final st = eval.evaluateAtArc(u);
        final d2 =
            (pt.x - st.x) * (pt.x - st.x) + (pt.y - st.y) * (pt.y - st.y);
        if (d2 < bestDist2) {
          bestDist2 = d2;
          bestU = u;
        }
      }
      // Newton-Raphson refinement on f'(u) = -(Xp - X(u))cos(az) - (Yp - Y(u))sin(az) = 0
      for (var iter = 0; iter < 10; iter++) {
        final st = eval.evaluateAtArc(bestU);
        final vx = pt.x - st.x;
        final vy = pt.y - st.y;
        final cosA = math.cos(st.az);
        final sinA = math.sin(st.az);
        final g = vx * cosA + vy * sinA;
        if (g.abs() < 1e-10) break;
        final kappa = eval.curvatureAtArc(bestU);
        // dg/du = -1 + kappa * (-vx * sinA + vy * cosA)
        final rightOffset = -vx * sinA + vy * cosA;
        final dg = -1.0 + kappa * rightOffset;
        final denom = dg.abs() < 1e-6 ? -1.0 : dg;
        final delta = (-g / denom).clamp(-25.0, 25.0);
        bestU += delta;
      }
    }

    final foot = eval.evaluateAtArc(bestU);
    final vx = pt.x - foot.x;
    final vy = pt.y - foot.y;
    // 工程测量北X东Y坐标系：前进切向 (cosα, sinα)，右侧法向 (-sinα, cosα)，左负右正。
    final offset = -vx * math.sin(foot.az) + vy * math.cos(foot.az);
    out.add(
      AlignmentInverseRow(
        name: pt.name,
        measuredX: pt.x,
        measuredY: pt.y,
        stationM: startStationM + bestU,
        offsetM: offset,
        footX: foot.x,
        footY: foot.y,
        tangentAzimuthRad: foot.az,
        segmentType: eval.segmentAtArc(bestU),
      ),
    );
  }
  return out;
}

class CurveInversePage extends StatefulWidget {
  const CurveInversePage({super.key});

  @override
  State<CurveInversePage> createState() => _CurveInversePageState();
}

class _CurveInversePageState extends DraftFormState<CurveInversePage> {
  final _startStationCtrl = TextEditingController();
  final _x0Ctrl = TextEditingController();
  final _y0Ctrl = TextEditingController();
  final _az0Ctrl = TextEditingController();
  final _radiusCtrl = TextEditingController();
  final _alphaCtrl = TextEditingController();
  final _lsCtrl = TextEditingController();
  final _pointsCtrl = TextEditingController();
  bool _turnRight = true;
  String? _lastPlotSig;

  @override
  String get draftPageId => 'curve_inverse';

  @override
  late final Map<String, TextEditingController> draftFields = {
    'startStation': _startStationCtrl,
    'x0': _x0Ctrl,
    'y0': _y0Ctrl,
    'az0': _az0Ctrl,
    'radius': _radiusCtrl,
    'alpha': _alphaCtrl,
    'ls': _lsCtrl,
    'points': _pointsCtrl,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final savedTurn = drafts.value(draftPageId, 'turnRight');
    if (savedTurn != null) _turnRight = savedTurn != 'false';
  }

  void _loadSample() {
    setState(() {
      _startStationCtrl.text = '1000.000';
      _x0Ctrl.text = '3068000.000';
      _y0Ctrl.text = '542000.000';
      _az0Ctrl.text = '45.0000';
      _radiusCtrl.text = '500';
      _alphaCtrl.text = '30.0000';
      _lsCtrl.text = '60';
      _turnRight = true;
      _pointsCtrl.text =
          'P1, 3068070.500, 542073.200\n'
          'P2, 3068125.000, 542152.800\n'
          'P3, 3068168.400, 542240.100';
    });
  }

  void _clear() {
    setState(() {
      for (final c in draftFields.values) {
        c.clear();
      }
    });
  }

  List<({String name, double x, double y})> _parseMeasuredPoints() {
    final pts = <({String name, double x, double y})>[];
    for (final rawLine in _pointsCtrl.text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final parts = line.contains(RegExp(r'[,，;\t]'))
          ? line.split(RegExp(r'[,，;\t]'))
          : line.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final n0 = double.tryParse(parts[0].trim());
      if (n0 != null && double.tryParse(parts[1].trim()) != null) {
        pts.add((
          name: 'P${pts.length + 1}',
          x: n0,
          y: double.parse(parts[1].trim()),
        ));
      } else if (parts.length >= 3) {
        final x = double.tryParse(parts[1].trim());
        final y = double.tryParse(parts[2].trim());
        if (x != null && y != null) {
          pts.add((
            name: parts[0].trim().isEmpty ? 'P${pts.length + 1}' : parts[0].trim(),
            x: x,
            y: y,
          ));
        }
      }
    }
    return pts;
  }

  List<AlignmentInverseRow>? _compute() {
    final s0 = double.tryParse(_startStationCtrl.text.trim());
    final x0 = double.tryParse(_x0Ctrl.text.trim());
    final y0 = double.tryParse(_y0Ctrl.text.trim());
    final settings = SettingsScope.read(context);
    final az0 = _tryParseAngleRad(_az0Ctrl.text, settings.angleMode);
    if (s0 == null || x0 == null || y0 == null || az0 == null) return null;
    final r = double.tryParse(_radiusCtrl.text.trim()) ?? 0.0;
    final alphaRad =
        _tryParseAngleRad(_alphaCtrl.text, settings.angleMode) ?? 0.0;
    final ls = double.tryParse(_lsCtrl.text.trim()) ?? 0.0;
    final pts = _parseMeasuredPoints();
    if (pts.isEmpty) return null;
    return solveAlignmentInverse(
      startStationM: s0,
      startX: x0,
      startY: y0,
      startAzimuthRad: az0,
      turnRight: _turnRight,
      radiusM: r,
      deflectionAngleDeg: alphaRad * 180.0 / math.pi,
      spiralLengthM: ls,
      points: pts,
    );
  }

  SheetTable _exportTable() {
    final rows = _compute() ?? const <AlignmentInverseRow>[];
    final digits = SettingsScope.read(context).coordDigits;
    return SheetTable(
      title: '曲线桩号反算',
      rows: [
        const ['点名', '里程桩号', '偏距 (m)', '左/右', '所处线元', '垂足 X (m)', '垂足 Y (m)'],
        for (final r in rows)
          [
            r.name,
            r.formattedStation,
            fmt(r.offsetM, digits),
            r.offsetM.abs() < 1e-4 ? '中线' : (r.offsetM > 0 ? '偏右' : '偏左'),
            r.segmentType,
            fmt(r.footX, digits),
            fmt(r.footY, digits),
          ],
      ],
      notes: const [
        '按 GB 50026 线路测量约定：面向里程递增方向，偏距左负右正，垂足为中线法向投影点。',
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final digits = settings.coordDigits;
    final rows = _compute();

    final plotPoints = <PlotPoint>[];
    final plotLines = <PlotLine>[];
    if (rows != null && rows.isNotEmpty) {
      for (final r in rows) {
        final meas = PlotPoint(
          x: r.measuredX,
          y: r.measuredY,
          label: r.name,
          emphasis: true,
        );
        final foot = PlotPoint(
          x: r.footX,
          y: r.footY,
          label: r.formattedStation,
        );
        plotPoints.add(meas);
        plotPoints.add(foot);
        plotLines.add(PlotLine(from: foot, to: meas, dashed: true));
      }
      for (var i = 0; i + 1 < rows.length; i++) {
        plotLines.add(
          PlotLine(
            from: PlotPoint(
              x: rows[i].footX,
              y: rows[i].footY,
              label: rows[i].formattedStation,
            ),
            to: PlotPoint(
              x: rows[i + 1].footX,
              y: rows[i + 1].footY,
              label: rows[i + 1].formattedStation,
            ),
          ),
        );
      }
      final sig = rows
          .map((r) => '${r.name}:${r.measuredX.toStringAsFixed(3)}:${r.measuredY.toStringAsFixed(3)}:${r.stationM.toStringAsFixed(3)}')
          .join('|');
      if (sig != _lastPlotSig) {
        _lastPlotSig = sig;
        final snapPoints = [
          for (final p in plotPoints)
            LivePlotPointData(
              x: p.x,
              y: p.y,
              label: p.label,
              emphasis: p.emphasis,
              draggable: false,
            ),
        ];
        final snapLines = [
          for (final l in plotLines)
            LivePlotLineData(
              from: LivePlotPointData(
                  x: l.from.x, y: l.from.y, label: l.from.label),
              to: LivePlotPointData(x: l.to.x, y: l.to.y, label: l.to.label),
              dashed: l.dashed,
            ),
        ];
        final title = context.tr('曲线桩号反算');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          LivePlotScope.maybeRead(context)?.updateSnapshot(
            LivePlotSnapshot(
              title: title,
              sourceToolId: 'curve_inverse',
              sourceLabel: title,
              points: snapPoints,
              lines: snapLines,
              surveyNorthUp: true,
              unit: 'm',
            ),
          );
        });
      }
    }

    return DetailScaffold(
      title: '曲线桩号反算',
      subtitle: '由实测 X/Y 反算里程桩号 K+xxx 与左右偏距（左负右正）',
      resultsBesideInputs: true,
      toolbar: PageActions(
        pageId: draftPageId,
        buildTable: _exportTable,
        windowsDxfPoints: () => rows == null
            ? const []
            : [for (final r in rows) (r.measuredX, r.measuredY, 0.0)],
        onLoadSample: _loadSample,
        onClear: _clear,
      ),
      sideVisual: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader(title: '桩号与偏距反算成果'),
          const SizedBox(height: Insets.s),
          if (rows == null || rows.isEmpty)
            EmptyResultCard(
              message: '填写线元起算参数与实测点 X/Y 后实时反算桩号与偏距',
              onLoadSample: _loadSample,
            )
          else ...[
            LivePlot(
              height: 220,
              surveyNorthUp: true,
              points: plotPoints,
              lines: plotLines,
            ),
            const SizedBox(height: Insets.m),
            ResultGrid(
              items: [
                ResultTile(
                  label: '首点桩号',
                  value: rows.first.formattedStation,
                  emphasis: true,
                ),
                ResultTile(
                  label: '首点偏距',
                  value: fmt(rows.first.offsetM, digits),
                  unit: 'm',
                  note: context.tr(
                    rows.first.offsetM.abs() < 1e-4
                        ? '中线'
                        : (rows.first.offsetM > 0 ? '偏右' : '偏左'),
                  ),
                ),
                ResultTile(
                  label: '反算点数',
                  value: '${rows.length}',
                ),
                ResultTile(
                  label: '最大偏距',
                  value: fmt(
                    rows.map((e) => e.offsetM.abs()).reduce(math.max),
                    digits,
                  ),
                  unit: 'm',
                ),
              ],
            ),
            const SizedBox(height: Insets.m),
            SurfaceCard(
              padding: const EdgeInsets.all(Insets.s),
              child: WideTable(
                columns: const [
                  '点名',
                  '里程桩号',
                  '偏距 (m)',
                  '左/右',
                  '所处线元',
                  '垂足 X (m)',
                  '垂足 Y (m)',
                ],
                rows: [
                  for (final r in rows)
                    [
                      r.name,
                      r.formattedStation,
                      fmt(r.offsetM, digits),
                      context.tr(
                        r.offsetM.abs() < 1e-4
                            ? '中线'
                            : (r.offsetM > 0 ? '偏右' : '偏左'),
                      ),
                      context.tr(r.segmentType),
                      fmt(r.footX, digits),
                      fmt(r.footY, digits),
                    ],
                ],
              ),
            ),
          ],
        ],
      ),
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: NumberField(
                      controller: _startStationCtrl,
                      label: '起点 ZH/ZY 里程',
                      unit: 'm',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: Insets.s),
                  Expanded(
                    child: AngleField(
                      controller: _az0Ctrl,
                      label: '起始切线方位角',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Insets.m),
              Row(
                children: [
                  Expanded(
                    child: NumberField(
                      controller: _x0Ctrl,
                      label: '起点北坐标 X0',
                      unit: 'm',
                      allowNegative: true,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: Insets.s),
                  Expanded(
                    child: NumberField(
                      controller: _y0Ctrl,
                      label: '起点东坐标 Y0',
                      unit: 'm',
                      allowNegative: true,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Insets.m),
              Row(
                children: [
                  Expanded(
                    child: NumberField(
                      controller: _radiusCtrl,
                      label: '圆曲线半径 R（直线填 0）',
                      unit: 'm',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: Insets.s),
                  Expanded(
                    child: NumberField(
                      controller: _lsCtrl,
                      label: '缓和曲线长 ls',
                      unit: 'm',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Insets.m),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: AngleField(
                      controller: _alphaCtrl,
                      label: '路线转角 α',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: Insets.s),
                  SurveySegmentedControl<bool>(
                    alwaysSlide: true,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: true, label: LocalText('右偏')),
                      ButtonSegment(value: false, label: LocalText('左偏')),
                    ],
                    selected: {_turnRight},
                    onSelectionChanged: (v) {
                      setState(() => _turnRight = v.first);
                      drafts.put(draftPageId, 'turnRight', v.first.toString());
                    },
                  ),
                ],
              ),
              const SizedBox(height: Insets.m),
              DataTextField(
                controller: _pointsCtrl,
                label: '实测点坐标列表',
                formatKind: DataFieldFormatKind.coordRows,
                formatHint: '点名, 北X, 东Y',
                minLines: 4,
                maxLines: 10,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: Insets.s),
              Wrap(
                spacing: Insets.s,
                runSpacing: Insets.s,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('curve-inv-load-cp'),
                    onPressed: () {
                      final store = ControlPointScope.maybeRead(context);
                      if (store == null || store.points.isEmpty) {
                        SurveyToast.info(context, context.tr('控制点库当前为空'));
                        return;
                      }
                      final lines = [
                        for (final p in store.points)
                          '${p.name}, ${fmt(p.x, 3)}, ${fmt(p.y, 3)}',
                      ].join('\n');
                      setState(() => _pointsCtrl.text = lines);
                      SurveyToast.success(
                        context,
                        context.tr('已从控制点库读取 {count} 个点',
                            {'count': '${store.points.length}'}),
                      );
                    },
                    icon: const Icon(Icons.place_outlined, size: 16),
                    label: Text(context.tr('从控制点库读取')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 3. 沉降变形监测（GB 50026 / JGJ 8 本期沉降、累计沉降、日速率 mm/d 与双控预警）
// ═══════════════════════════════════════════════════════════════════════════

enum SettlementAlertLevel { normal, warning, alarm }

class SettlementPointRow {
  const SettlementPointRow({
    required this.name,
    required this.initialH,
    required this.prevH,
    required this.currH,
    required this.deltaMm,
    required this.cumulativeMm,
    required this.rateMmPerDay,
    required this.alert,
  });

  final String name;
  final double initialH;
  final double prevH;
  final double currH;

  /// 本期变化量 (H_curr - H_prev) * 1000，负值为沉降，正值为隆起。
  final double deltaMm;

  /// 累计变化量 (H_curr - H_0) * 1000。
  final double cumulativeMm;

  /// 日变化速率 mm/d。
  final double rateMmPerDay;
  final SettlementAlertLevel alert;
}

List<SettlementPointRow> computeSettlementRows({
  required String rawLines,
  required double daysInterval,
  required double cumLimitMm,
  required double rateLimitMmPerDay,
}) {
  final dt = daysInterval <= 0 ? 1.0 : daysInterval;
  final out = <SettlementPointRow>[];
  for (final raw in rawLines.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final parts = line.contains(RegExp(r'[,，;\t]'))
        ? line.split(RegExp(r'[,，;\t]'))
        : line.split(RegExp(r'\s+'));
    if (parts.length < 4) continue;
    final name = parts[0].trim().isEmpty ? 'JC${out.length + 1}' : parts[0].trim();
    final h0 = double.tryParse(parts[1].trim());
    final hp = double.tryParse(parts[2].trim());
    final hc = double.tryParse(parts[3].trim());
    if (h0 == null || hp == null || hc == null) continue;
    final deltaMm = (hc - hp) * 1000.0;
    final cumMm = (hc - h0) * 1000.0;
    final rate = deltaMm / dt;
    final cumRatio = cumLimitMm > 0 ? cumMm.abs() / cumLimitMm : 0.0;
    final rateRatio =
        rateLimitMmPerDay > 0 ? rate.abs() / rateLimitMmPerDay : 0.0;
    final maxRatio = math.max(cumRatio, rateRatio);
    final level = maxRatio >= 1.0
        ? SettlementAlertLevel.alarm
        : (maxRatio >= 0.7
            ? SettlementAlertLevel.warning
            : SettlementAlertLevel.normal);
    out.add(
      SettlementPointRow(
        name: name,
        initialH: h0,
        prevH: hp,
        currH: hc,
        deltaMm: deltaMm,
        cumulativeMm: cumMm,
        rateMmPerDay: rate,
        alert: level,
      ),
    );
  }
  return out;
}

class SettlementMonitorPage extends StatefulWidget {
  const SettlementMonitorPage({super.key});

  @override
  State<SettlementMonitorPage> createState() => _SettlementMonitorPageState();
}

class _SettlementMonitorPageState
    extends DraftFormState<SettlementMonitorPage> {
  final _daysCtrl = TextEditingController();
  final _cumLimitCtrl = TextEditingController();
  final _rateLimitCtrl = TextEditingController();
  final _rowsCtrl = TextEditingController();
  String? _lastPlotSig;

  @override
  String get draftPageId => 'settlement_monitor';

  @override
  late final Map<String, TextEditingController> draftFields = {
    'days': _daysCtrl,
    'cumLimit': _cumLimitCtrl,
    'rateLimit': _rateLimitCtrl,
    'rows': _rowsCtrl,
  };

  void _loadSample() {
    setState(() {
      _daysCtrl.text = '7';
      _cumLimitCtrl.text = '30.0';
      _rateLimitCtrl.text = '2.00';
      _rowsCtrl.text =
          'JC1, 50.0000, 49.9912, 49.9884\n'
          'JC2, 50.1200, 50.1045, 50.0960\n'
          'JC3, 49.8500, 49.8260, 49.8110\n'
          'JC4, 50.0500, 50.0440, 50.0426';
    });
  }

  void _clear() {
    setState(() {
      for (final c in draftFields.values) {
        c.clear();
      }
    });
  }

  List<SettlementPointRow> _compute() {
    if (_rowsCtrl.text.trim().isEmpty) return const [];
    final days = double.tryParse(_daysCtrl.text.trim()) ?? 7.0;
    final cumLimit = double.tryParse(_cumLimitCtrl.text.trim()) ?? 30.0;
    final rateLimit = double.tryParse(_rateLimitCtrl.text.trim()) ?? 2.0;
    return computeSettlementRows(
      rawLines: _rowsCtrl.text,
      daysInterval: days,
      cumLimitMm: cumLimit,
      rateLimitMmPerDay: rateLimit,
    );
  }

  String _alertLabel(SettlementAlertLevel level) => switch (level) {
        SettlementAlertLevel.normal => '正常',
        SettlementAlertLevel.warning => '预警',
        SettlementAlertLevel.alarm => '报警',
      };

  SheetTable _exportTable() {
    final rows = _compute();
    return SheetTable(
      title: '沉降变形监测成果表',
      rows: [
        const [
          '监测点',
          '初始高程 (m)',
          '上期高程 (m)',
          '本期高程 (m)',
          '本期变化 (mm)',
          '累计沉降 (mm)',
          '沉降速率 (mm/d)',
          '预警判定',
        ],
        for (final r in rows)
          [
            r.name,
            fmt(r.initialH, 4),
            fmt(r.prevH, 4),
            fmt(r.currH, 4),
            fmt(r.deltaMm, 2),
            fmt(r.cumulativeMm, 2),
            fmt(r.rateMmPerDay, 3),
            _alertLabel(r.alert),
          ],
      ],
      notes: const [
        '按 GB 50026 / JGJ 8 建筑变形测量规范：负值代表下沉，正值代表隆起；达到双控限值 70% 为黄色预警，达到 100% 为红色报警。',
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _compute();
    final cumLimit = double.tryParse(_cumLimitCtrl.text.trim()) ?? 30.0;
    final alarmCount =
        rows.where((r) => r.alert != SettlementAlertLevel.normal).length;
    if (rows.isNotEmpty) {
      final sig = rows
          .map((r) => '${r.name}:${r.cumulativeMm.toStringAsFixed(2)}')
          .join('|');
      if (sig != _lastPlotSig) {
        _lastPlotSig = sig;
        final pts = [
          for (var i = 0; i < rows.length; i++)
            LivePlotPointData(
              x: i.toDouble(),
              y: rows[i].cumulativeMm,
              label: rows[i].name,
              emphasis: rows[i].alert != SettlementAlertLevel.normal,
              color: rows[i].alert == SettlementAlertLevel.alarm
                  ? const Color(0xFFEF4444)
                  : null,
              draggable: false,
            ),
        ];
        final lines = [
          for (var i = 0; i + 1 < pts.length; i++)
            LivePlotLineData(from: pts[i], to: pts[i + 1]),
        ];
        final title = context.tr('沉降变形监测');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          LivePlotScope.maybeRead(context)?.updateSnapshot(
            LivePlotSnapshot(
              title: title,
              sourceToolId: 'settlement_monitor',
              sourceLabel: title,
              points: pts,
              lines: lines,
              surveyNorthUp: false,
              unit: 'mm',
            ),
          );
        });
      }
    }

    return DetailScaffold(
      title: '沉降变形监测',
      subtitle: '本期沉降 Δh · 累计沉降 ΣΔh · 日速率 mm/d · 双控阈值预警',
      resultsBesideInputs: true,
      toolbar: PageActions(
        pageId: draftPageId,
        buildTable: _exportTable,
        onLoadSample: _loadSample,
        onClear: _clear,
      ),
      sideVisual: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader(title: '变形监测评定与沉降曲线'),
          const SizedBox(height: Insets.s),
          if (rows.isEmpty)
            EmptyResultCard(
              message: '录入监测点三期高程与间隔天数后自动生成累计沉降曲线与预警表',
              onLoadSample: _loadSample,
            )
          else ...[
            SurfaceCard(
              padding: const EdgeInsets.all(Insets.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('各监测点累计沉降分布图 (mm)'),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: Insets.s),
                  SizedBox(
                    height: 196,
                    width: double.infinity,
                    child: InteractiveAxisViewport(
                      canvasKey: const ValueKey('settlement-curve-canvas'),
                      readoutBuilder: (pos, size) {
                        if (rows.isEmpty) return null;
                        const padL = 44.0;
                        const padR = 16.0;
                        final w = math.max(10.0, size.width - padL - padR);
                        if (pos.dx < padL || pos.dx > padL + w) return null;
                        final idx = rows.length == 1
                            ? 0
                            : (((pos.dx - padL) / w) * rows.length)
                                .floor()
                                .clamp(0, rows.length - 1);
                        final r = rows[idx];
                        return '${r.name} · ΣΔh ${fmt(r.cumulativeMm, 2)} mm (${fmt(r.rateMmPerDay, 2)} mm/d)';
                      },
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _SettlementChartPainter(
                            rows: rows,
                            cumLimitMm: cumLimit,
                            scheme: Theme.of(context).colorScheme,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Insets.m),
            ResultGrid(
              items: [
                ResultTile(
                  label: '极值累计变化',
                  value: fmt(
                    rows
                        .reduce((a, b) =>
                            a.cumulativeMm.abs() >= b.cumulativeMm.abs()
                                ? a
                                : b)
                        .cumulativeMm,
                    2,
                  ),
                  unit: 'mm',
                  emphasis: true,
                ),
                ResultTile(
                  label: '最大日速率',
                  value: fmt(
                    rows
                        .map((r) => r.rateMmPerDay.abs())
                        .reduce(math.max),
                    3,
                  ),
                  unit: 'mm/d',
                  emphasis: true,
                ),
                ResultTile(
                  label: '监测点数',
                  value: '${rows.length}',
                ),
                ResultTile(
                  label: '预警/报警点',
                  value: '$alarmCount',
                ),
              ],
            ),
            const SizedBox(height: Insets.m),
            SurfaceCard(
              padding: const EdgeInsets.all(Insets.s),
              child: WideTable(
                columns: const [
                  '监测点',
                  '本期高程 (m)',
                  '本期变化 (mm)',
                  '累计沉降 (mm)',
                  '速率 (mm/d)',
                  '预警判定',
                ],
                rows: [
                  for (final r in rows)
                    [
                      r.name,
                      fmt(r.currH, 4),
                      fmt(r.deltaMm, 2),
                      fmt(r.cumulativeMm, 2),
                      fmt(r.rateMmPerDay, 3),
                      context.tr(_alertLabel(r.alert)),
                    ],
                ],
              ),
            ),
          ],
        ],
      ),
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: NumberField(
                      controller: _daysCtrl,
                      label: '间隔天数 Δt',
                      hint: '7',
                      unit: 'd',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: Insets.s),
                  Expanded(
                    child: NumberField(
                      controller: _cumLimitCtrl,
                      label: '累计报警阈值',
                      hint: '30.0',
                      unit: 'mm',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: Insets.s),
                  Expanded(
                    child: NumberField(
                      controller: _rateLimitCtrl,
                      label: '日速率报警阈值',
                      hint: '2.00',
                      unit: 'mm/d',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Insets.m),
              DataTextField(
                controller: _rowsCtrl,
                label: '监测点三期高程台账',
                formatKind: DataFieldFormatKind.coordRows,
                formatHint: '点名, 初始高程H0(m), 上期高程(m), 本期高程(m)',
                minLines: 5,
                maxLines: 12,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: Insets.s),
              Wrap(
                spacing: Insets.s,
                runSpacing: Insets.s,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('settlement-load-cp'),
                    onPressed: () {
                      final store = ControlPointScope.maybeRead(context);
                      final withH = store?.points
                              .where((p) => p.h != null)
                              .toList(growable: false) ??
                          const <ControlPoint>[];
                      if (withH.isEmpty) {
                        SurveyToast.info(
                            context, context.tr('控制点库中暂无带高程 H 的点'));
                        return;
                      }
                      final lines = [
                        for (final p in withH)
                          '${p.name}, ${fmt(p.h!, 4)}, ${fmt(p.h!, 4)}, ${fmt(p.h!, 4)}',
                      ].join('\n');
                      setState(() => _rowsCtrl.text = lines);
                      SurveyToast.success(
                        context,
                        context.tr('已从控制点库读取 {count} 个高程点',
                            {'count': '${withH.length}'}),
                      );
                    },
                    icon: const Icon(Icons.place_outlined, size: 16),
                    label: Text(context.tr('从控制点库读取高程')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettlementChartPainter extends CustomPainter {
  const _SettlementChartPainter({
    required this.rows,
    required this.cumLimitMm,
    required this.scheme,
  });

  final List<SettlementPointRow> rows;
  final double cumLimitMm;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    if (rows.isEmpty) return;
    const padL = 44.0;
    const padR = 16.0;
    const padT = 18.0;
    const padB = 26.0;
    final w = math.max(10.0, size.width - padL - padR);
    final h = math.max(10.0, size.height - padT - padB);

    final maxAbs = math.max(
      cumLimitMm > 0 ? cumLimitMm * 1.1 : 10.0,
      rows.map((e) => e.cumulativeMm.abs()).reduce(math.max) * 1.15,
    );
    double yOf(double mm) => padT + h * (0.15 + 0.75 * (-mm / maxAbs).clamp(-0.2, 1.0));
    final zeroY = yOf(0);

    final gridPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.25)
      ..strokeWidth = 0.85;
    final axisPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.65)
      ..strokeWidth = 1.05;
    // 坐标轴框与水平沉降刻度网格
    canvas.drawLine(
        const Offset(padL, padT), Offset(padL, padT + h), axisPaint);
    canvas.drawLine(
        Offset(padL, padT + h), Offset(padL + w, padT + h), axisPaint);
    canvas.drawLine(Offset(padL, zeroY), Offset(padL + w, zeroY), axisPaint);
    if (cumLimitMm > 0) {
      final halfY = yOf(-cumLimitMm / 2);
      canvas.drawLine(Offset(padL, halfY), Offset(padL + w, halfY), gridPaint);
      final halfTp = TextPainter(
        text: TextSpan(
          text: '-${fmt(cumLimitMm / 2, 0)}',
          style: TextStyle(fontSize: 9.5, color: scheme.onSurfaceVariant),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      halfTp.paint(canvas, Offset(2, halfY - halfTp.height / 2));
    }

    if (cumLimitMm > 0) {
      final limY = yOf(-cumLimitMm);
      final limPaint = Paint()
        ..color = scheme.error.withValues(alpha: 0.55)
        ..strokeWidth = 1.0;
      for (var x = padL; x < padL + w; x += 8) {
        canvas.drawLine(
          Offset(x, limY),
          Offset(math.min(x + 4, padL + w), limY),
          limPaint,
        );
      }
      final tp = TextPainter(
        text: TextSpan(
          text: '-${fmt(cumLimitMm, 0)}',
          style: TextStyle(fontSize: 10, color: scheme.error),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(2, limY - tp.height / 2));
    }

    final zeroTp = TextPainter(
      text: TextSpan(
        text: '0.0',
        style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    zeroTp.paint(canvas, Offset(8, zeroY - zeroTp.height / 2));

    final path = Path();
    final pts = <Offset>[];
    for (var i = 0; i < rows.length; i++) {
      final x = rows.length == 1
          ? padL + w / 2
          : padL + (w * (i + 0.5) / rows.length);
      final y = yOf(rows[i].cumulativeMm);
      pts.add(Offset(x, y));
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    if (pts.length >= 2) {
      canvas.drawPath(
        path,
        Paint()
          ..color = scheme.primary
          ..strokeWidth = 2.0
          ..style = PaintingStyle.stroke,
      );
    }

    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      final color = switch (r.alert) {
        SettlementAlertLevel.alarm => scheme.error,
        SettlementAlertLevel.warning => IosColors.orange(scheme.brightness),
        SettlementAlertLevel.normal => scheme.primary,
      };
      canvas.drawLine(
        Offset(pts[i].dx, zeroY),
        pts[i],
        Paint()
          ..color = color.withValues(alpha: 0.35)
          ..strokeWidth = 10,
      );
      canvas.drawCircle(pts[i], 4.0, Paint()..color = color);

      final nameTp = TextPainter(
        text: TextSpan(
          text: r.name,
          style: TextStyle(fontSize: 10.5, color: scheme.onSurface),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      nameTp.paint(
        canvas,
        Offset(pts[i].dx - nameTp.width / 2, size.height - nameTp.height - 2),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SettlementChartPainter oldDelegate) =>
      oldDelegate.rows != rows || oldDelegate.cumLimitMm != cumLimitMm;
}

// ═══════════════════════════════════════════════════════════════════════════
// 4. 测回法方向手簿（GB 50026-2020 DJ1/DJ2/DJ6 检核 2C 互差、盘左/盘右半测回归零差、测回较差）
// ═══════════════════════════════════════════════════════════════════════════

enum TheodoliteGrade {
  dj1('DJ1', twoCDiffArcsec: 9.0, halfClosureArcsec: 6.0, setDiffArcsec: 6.0),
  dj2('DJ2', twoCDiffArcsec: 13.0, halfClosureArcsec: 8.0, setDiffArcsec: 9.0),
  // 按 GB 50026-2020 方向观测法限差表：DJ6 对一测回内 2C 互差不作要求。
  dj6('DJ6', twoCDiffArcsec: null, halfClosureArcsec: 18.0, setDiffArcsec: 24.0);

  const TheodoliteGrade(
    this.label, {
    required this.twoCDiffArcsec,
    required this.halfClosureArcsec,
    required this.setDiffArcsec,
  });

  final String label;
  final double? twoCDiffArcsec;
  final double halfClosureArcsec;
  final double setDiffArcsec;
}

class DirectionObservationRow {
  const DirectionObservationRow({
    required this.setIndex,
    required this.target,
    required this.leftDeg,
    required this.rightDeg,
    required this.twoCArcsec,
    required this.meanDeg,
    required this.reducedDeg,
    required this.isClosureRow,
  });

  final int setIndex;
  final String target;
  final double leftDeg;
  final double rightDeg;
  final double twoCArcsec;
  final double meanDeg;
  final double reducedDeg;
  final bool isClosureRow;
}

class DirectionBookResult {
  const DirectionBookResult({
    required this.observations,
    required this.maxTwoCDiffArcsec,
    required this.maxLeftClosureArcsec,
    required this.maxRightClosureArcsec,
    required this.maxClosureArcsec,
    required this.maxSetSpreadArcsec,
    required this.twoCOk,
    required this.closureOk,
    required this.setSpreadOk,
    required this.finalDirectionsDeg,
  });

  final List<DirectionObservationRow> observations;
  final double maxTwoCDiffArcsec;
  final double maxLeftClosureArcsec;
  final double maxRightClosureArcsec;
  final double maxClosureArcsec;
  final double maxSetSpreadArcsec;
  final bool twoCOk;
  final bool closureOk;
  final bool setSpreadOk;
  final Map<String, double> finalDirectionsDeg;

  bool get allOk => twoCOk && closureOk && setSpreadOk;
}

double _normDeg360(double deg) {
  var r = deg % 360.0;
  if (r < 0) r += 360.0;
  return r;
}

double _signedAngleDiffDeg(double a, double b) {
  var d = (a - b) % 360.0;
  if (d > 180.0) d -= 360.0;
  if (d <= -180.0) d += 360.0;
  return d;
}

DirectionBookResult? computeDirectionBook({
  required String rawLines,
  required TheodoliteGrade grade,
  required AngleInputMode angleMode,
}) {
  final rawBySet =
      <int, List<({String target, double leftDeg, double rightDeg})>>{};
  for (final raw in rawLines.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final parts = line.contains(RegExp(r'[,，;\t]'))
        ? line.split(RegExp(r'[,，;\t]'))
        : line.split(RegExp(r'\s+'));
    int setNo = 1;
    String target;
    String lStr;
    String rStr;
    if (parts.length >= 4 && int.tryParse(parts[0].trim()) != null) {
      setNo = int.parse(parts[0].trim());
      target = parts[1].trim();
      lStr = parts[2].trim();
      rStr = parts[3].trim();
    } else if (parts.length >= 3) {
      target = parts[0].trim();
      lStr = parts[1].trim();
      rStr = parts[2].trim();
    } else {
      continue;
    }
    final lRad = _tryParseAngleRad(lStr, angleMode);
    final rRad = _tryParseAngleRad(rStr, angleMode);
    if (lRad == null || rRad == null || target.isEmpty) continue;
    rawBySet.putIfAbsent(setNo, () => []).add((
      target: target,
      leftDeg: _normDeg360(lRad * 180.0 / math.pi),
      rightDeg: _normDeg360(rRad * 180.0 / math.pi),
    ));
  }
  if (rawBySet.isEmpty) return null;

  final obsRows = <DirectionObservationRow>[];
  var maxTwoCDiff = 0.0;
  var maxLeftClosure = 0.0;
  var maxRightClosure = 0.0;
  var maxClosure = 0.0;
  final perTargetSetValues = <String, List<double>>{};

  final sortedSets = rawBySet.keys.toList()..sort();
  for (final setNo in sortedSets) {
    final list = rawBySet[setNo]!;
    if (list.isEmpty) continue;
    final zeroTarget = list.first.target;
    final hasReturnToZero =
        list.length >= 3 && list.last.target == zeroTarget;

    final twoCList = <double>[];
    final meanList = <double>[];
    for (final item in list) {
      final rShifted = _normDeg360(item.rightDeg + 180.0);
      final diffDeg = _signedAngleDiffDeg(item.leftDeg, rShifted);
      final twoCSec = diffDeg * 3600.0;
      final meanDeg = _normDeg360(rShifted + diffDeg / 2.0);
      twoCList.add(twoCSec);
      meanList.add(meanDeg);
    }

    if (twoCList.length >= 2) {
      final spread = twoCList.reduce(math.max) - twoCList.reduce(math.min);
      if (spread > maxTwoCDiff) maxTwoCDiff = spread;
    }

    double zeroRefDeg = meanList.first;
    if (hasReturnToZero) {
      // 按 GB 50026-2020 方向观测法分别检核盘左半测回归零差与盘右半测回归零差，
      // 避免盘左与盘右异号超限在取均值时相互抵消。
      final leftClosureSec =
          _signedAngleDiffDeg(list.last.leftDeg, list.first.leftDeg).abs() *
              3600.0;
      final rightClosureSec =
          _signedAngleDiffDeg(list.last.rightDeg, list.first.rightDeg).abs() *
              3600.0;
      if (leftClosureSec > maxLeftClosure) maxLeftClosure = leftClosureSec;
      if (rightClosureSec > maxRightClosure) maxRightClosure = rightClosureSec;
      final closureSec = math.max(leftClosureSec, rightClosureSec);
      if (closureSec > maxClosure) maxClosure = closureSec;
      zeroRefDeg = _normDeg360(
        meanList.first + _signedAngleDiffDeg(meanList.last, meanList.first) / 2.0,
      );
    }

    for (var i = 0; i < list.length; i++) {
      final isClosure = hasReturnToZero && i == list.length - 1;
      final reduced = isClosure
          ? 0.0
          : (i == 0 ? 0.0 : _normDeg360(meanList[i] - zeroRefDeg));
      obsRows.add(
        DirectionObservationRow(
          setIndex: setNo,
          target: list[i].target,
          leftDeg: list[i].leftDeg,
          rightDeg: list[i].rightDeg,
          twoCArcsec: twoCList[i],
          meanDeg: meanList[i],
          reducedDeg: reduced,
          isClosureRow: isClosure,
        ),
      );
      if (!isClosure) {
        perTargetSetValues
            .putIfAbsent(list[i].target, () => [])
            .add(reduced);
      }
    }
  }

  var maxSetSpread = 0.0;
  final finalDirs = <String, double>{};
  var isFirstTarget = true;
  for (final entry in perTargetSetValues.entries) {
    final vals = entry.value;
    if (isFirstTarget) {
      finalDirs[entry.key] = 0.0;
      isFirstTarget = false;
      continue;
    }
    final base = vals.first;
    final offsetsDeg = [for (final v in vals) _signedAngleDiffDeg(v, base)];
    if (offsetsDeg.length >= 2) {
      final spreadSec =
          (offsetsDeg.reduce(math.max) - offsetsDeg.reduce(math.min)) * 3600.0;
      if (spreadSec > maxSetSpread) maxSetSpread = spreadSec;
    }
    final avgOffset =
        offsetsDeg.reduce((a, b) => a + b) / offsetsDeg.length;
    finalDirs[entry.key] = _normDeg360(base + avgOffset);
  }

  return DirectionBookResult(
    observations: obsRows,
    maxTwoCDiffArcsec: maxTwoCDiff,
    maxLeftClosureArcsec: maxLeftClosure,
    maxRightClosureArcsec: maxRightClosure,
    maxClosureArcsec: maxClosure,
    maxSetSpreadArcsec: maxSetSpread,
    twoCOk: grade.twoCDiffArcsec == null
        ? true
        : maxTwoCDiff <= grade.twoCDiffArcsec! + 1e-6,
    closureOk: maxClosure <= grade.halfClosureArcsec + 1e-6,
    setSpreadOk: maxSetSpread <= grade.setDiffArcsec + 1e-6,
    finalDirectionsDeg: finalDirs,
  );
}

class DirectionBookPage extends StatefulWidget {
  const DirectionBookPage({super.key});

  @override
  State<DirectionBookPage> createState() => _DirectionBookPageState();
}

class _DirectionBookPageState extends DraftFormState<DirectionBookPage> {
  final _rowsCtrl = TextEditingController();
  TheodoliteGrade _grade = TheodoliteGrade.dj2;
  String? _lastPlotSig;

  @override
  String get draftPageId => 'direction_book';

  @override
  late final Map<String, TextEditingController> draftFields = {
    'rows': _rowsCtrl
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final savedGrade = drafts.value(draftPageId, 'grade');
    if (savedGrade != null) {
      _grade = TheodoliteGrade.values
              .where((g) => g.name == savedGrade)
              .firstOrNull ??
          _grade;
    }
  }

  void _loadSample() {
    setState(() {
      _grade = TheodoliteGrade.dj2;
      _rowsCtrl.text =
          '1, A, 0.0000, 180.0004\n'
          '1, B, 62.1824, 242.1830\n'
          '1, C, 145.4210, 325.4214\n'
          '1, A, 0.0004, 180.0006\n'
          '2, A, 90.0002, 270.0006\n'
          '2, B, 152.1828, 332.1832\n'
          '2, C, 235.4214, 55.4218\n'
          '2, A, 90.0006, 270.0008';
    });
  }

  void _clear() {
    setState(() => _rowsCtrl.clear());
  }

  String _fmtDegDms(double deg, int secDigits) {
    final dms = degToDms(deg, secDigits: secDigits);
    final mStr = dms.minute.toString().padLeft(2, '0');
    final sStr = fmt(dms.second, secDigits)
        .padLeft(secDigits > 0 ? 3 + secDigits : 2, '0');
    return '${dms.isNegative ? '-' : ''}${dms.degree.abs()}°$mStr′$sStr″';
  }

  DirectionBookResult? _compute() {
    if (_rowsCtrl.text.trim().isEmpty) return null;
    final mode = SettingsScope.read(context).angleMode;
    return computeDirectionBook(
      rawLines: _rowsCtrl.text,
      grade: _grade,
      angleMode: mode,
    );
  }

  SheetTable _exportTable() {
    final res = _compute();
    final secDigits = SettingsScope.read(context).angleSecDigits;
    return SheetTable(
      title: '测回法水平方向观测手簿',
      rows: [
        const [
          '测回',
          '目标点',
          '盘左读数',
          '盘右读数',
          '2C (″)',
          '半测回均值',
          '归零方向值',
        ],
        if (res != null)
          for (final o in res.observations)
            [
              '${o.setIndex}',
              o.isClosureRow ? '${o.target} (归零)' : o.target,
              _fmtDegDms(o.leftDeg, secDigits),
              _fmtDegDms(o.rightDeg, secDigits),
              fmt(o.twoCArcsec, 1),
              _fmtDegDms(o.meanDeg, secDigits),
              o.isClosureRow ? '-' : _fmtDegDms(o.reducedDeg, secDigits),
            ],
      ],
      notes: [
        '仪器等级 ${_grade.label} 限差（GB 50026-2020）：一测回 2C 较差 ${_grade.twoCDiffArcsec == null ? '不作要求' : '≤ ${fmt(_grade.twoCDiffArcsec!, 0)}″'}，半测回归零差（盘左/盘右分别检核）≤ ${fmt(_grade.halfClosureArcsec, 0)}″，各测回方向较差 ≤ ${fmt(_grade.setDiffArcsec, 0)}″。',
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final secDigits = settings.angleSecDigits;
    final res = _compute();
    if (res != null && res.finalDirectionsDeg.isNotEmpty) {
      final sig = res.finalDirectionsDeg.entries
          .map((e) => '${e.key}:${e.value.toStringAsFixed(5)}')
          .join('|');
      if (sig != _lastPlotSig) {
        _lastPlotSig = sig;
        final origin = LivePlotPointData(
          x: 0,
          y: 0,
          label: context.tr('测站'),
          emphasis: true,
          draggable: false,
        );
        final pts = <LivePlotPointData>[origin];
        final lines = <LivePlotLineData>[];
        for (final e in res.finalDirectionsDeg.entries) {
          final rad = e.value * math.pi / 180.0;
          final target = LivePlotPointData(
            x: 100.0 * math.cos(rad),
            y: 100.0 * math.sin(rad),
            label: e.key,
            draggable: false,
          );
          pts.add(target);
          lines.add(
            LivePlotLineData(
              from: origin,
              to: target,
              label: _fmtDegDms(e.value, secDigits),
            ),
          );
        }
        final title = context.tr('测回法方向手簿');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          LivePlotScope.maybeRead(context)?.updateSnapshot(
            LivePlotSnapshot(
              title: title,
              sourceToolId: 'direction_book',
              sourceLabel: title,
              points: pts,
              lines: lines,
              surveyNorthUp: true,
              unit: 'm',
            ),
          );
        });
      }
    }

    return DetailScaffold(
      title: '测回法方向手簿',
      subtitle: '盘左盘右 2C 互差 · 半测回归零差 · 多测回方向较差与均值平差',
      resultsBesideInputs: true,
      toolbar: PageActions(
        pageId: draftPageId,
        buildTable: _exportTable,
        onLoadSample: _loadSample,
        onClear: _clear,
      ),
      sideVisual: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader(title: '方向观测检核与平差成果'),
          const SizedBox(height: Insets.s),
          if (res == null)
            EmptyResultCard(
              message: '录入各测回目标盘左与盘右读数后实时检核 2C、归零差与测回差',
              onLoadSample: _loadSample,
            )
          else ...[
            if (_grade.twoCDiffArcsec != null) ...[
              ToleranceGauge(
                label: '一测回内 2C 互差检核',
                value: res.maxTwoCDiffArcsec,
                limit: _grade.twoCDiffArcsec!,
                valueText: '${fmt(res.maxTwoCDiffArcsec, 1)}″',
                limitText: '≤ ${fmt(_grade.twoCDiffArcsec!, 0)}″',
                ok: res.twoCOk,
              ),
              const SizedBox(height: Insets.s),
            ],
            ToleranceGauge(
              label: '半测回归零差检核（盘左/盘右）',
              value: res.maxClosureArcsec,
              limit: _grade.halfClosureArcsec,
              valueText: '${fmt(res.maxClosureArcsec, 1)}″',
              limitText: '≤ ${fmt(_grade.halfClosureArcsec, 0)}″',
              ok: res.closureOk,
            ),
            const SizedBox(height: Insets.s),
            ResultGrid(
              items: [
                ResultTile(
                  label: '检核总评',
                  value: context.tr(res.allOk ? '合格' : '超限'),
                  emphasis: true,
                ),
                ResultTile(
                  label: '最大 2C 互差',
                  value: fmt(res.maxTwoCDiffArcsec, 1),
                  unit: '″',
                  note: _grade.twoCDiffArcsec == null
                      ? context.tr('DJ6 不作要求')
                      : '≤ ${fmt(_grade.twoCDiffArcsec!, 0)}″',
                ),
                ResultTile(
                  label: '最大半测回归零差',
                  value: fmt(res.maxClosureArcsec, 1),
                  unit: '″',
                  note:
                      'L ${fmt(res.maxLeftClosureArcsec, 1)}″ / R ${fmt(res.maxRightClosureArcsec, 1)}″ · ≤ ${fmt(_grade.halfClosureArcsec, 0)}″',
                ),
                ResultTile(
                  label: '最大各测回较差',
                  value: fmt(res.maxSetSpreadArcsec, 1),
                  unit: '″',
                  note: '≤ ${fmt(_grade.setDiffArcsec, 0)}″',
                ),
              ],
            ),
            const SizedBox(height: Insets.m),
            SurfaceCard(
              padding: const EdgeInsets.all(Insets.s),
              child: WideTable(
                columns: const ['目标方向', '各测回平均归零方向值'],
                rows: [
                  for (final e in res.finalDirectionsDeg.entries)
                    [e.key, _fmtDegDms(e.value, secDigits)],
                ],
              ),
            ),
            const SizedBox(height: Insets.m),
            SurfaceCard(
              padding: const EdgeInsets.all(Insets.s),
              child: WideTable(
                columns: const [
                  '测回',
                  '目标点',
                  '盘左读数',
                  '盘右读数',
                  '2C (″)',
                  '归零方向值',
                ],
                rows: [
                  for (final o in res.observations)
                    [
                      '${o.setIndex}',
                      o.isClosureRow
                          ? '${o.target} (${context.tr('归零')})'
                          : o.target,
                      _fmtDegDms(o.leftDeg, secDigits),
                      _fmtDegDms(o.rightDeg, secDigits),
                      fmt(o.twoCArcsec, 1),
                      o.isClosureRow
                          ? '-'
                          : _fmtDegDms(o.reducedDeg, secDigits),
                    ],
                ],
              ),
            ),
          ],
        ],
      ),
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
                      context.tr('全站仪精度等级'),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SurveySegmentedControl<TheodoliteGrade>(
                    key: const ValueKey('direction-book-grade'),
                    alwaysSlide: true,
                    showSelectedIcon: false,
                    segments: [
                      for (final g in TheodoliteGrade.values)
                        ButtonSegment(value: g, label: Text(g.label)),
                    ],
                    selected: {_grade},
                    onSelectionChanged: (v) {
                      setState(() => _grade = v.first);
                      drafts.put(draftPageId, 'grade', v.first.name);
                    },
                  ),
                ],
              ),
              const SizedBox(height: Insets.m),
              DataTextField(
                controller: _rowsCtrl,
                label: '测回盘左盘右方向手簿',
                formatHint: '测回号, 目标点, 盘左读数, 盘右读数（末行重测零方向检核归零差）',
                minLines: 6,
                maxLines: 14,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
