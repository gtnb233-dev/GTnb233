import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

/// 实时绘图快照的数据来源类型。
enum LivePlotSourceKind {
  activeDraft,
  controlPoints,
  importedFile,
  sample,
}

/// 实时绘图快照中的轻量级点要素（与具体 UI 组件解耦）。
class LivePlotPointData {
  const LivePlotPointData({
    required this.x,
    required this.y,
    required this.label,
    this.color,
    this.emphasis = false,
    this.draggable = true,
  });

  final double x;
  final double y;
  final String label;
  final Color? color;
  final bool emphasis;
  final bool draggable;
}

/// Lightweight line data for [LivePlotSnapshot].
class LivePlotLineData {
  const LivePlotLineData({
    required this.from,
    required this.to,
    this.label,
    this.color,
    this.dashed = false,
  });

  final LivePlotPointData from;
  final LivePlotPointData to;
  final String? label;
  final Color? color;
  final bool dashed;
}

/// Lightweight polygon data for [LivePlotSnapshot].
class LivePlotPolygonData {
  const LivePlotPolygonData({
    required this.points,
    this.fillColor,
    this.strokeColor,
    this.strokeWidth = 1.4,
  });

  final List<LivePlotPointData> points;
  final Color? fillColor;
  final Color? strokeColor;
  final double strokeWidth;
}

/// Lightweight arc data for [LivePlotSnapshot].
class LivePlotArcData {
  const LivePlotArcData({
    required this.centerX,
    required this.centerY,
    required this.startRad,
    required this.sweepRad,
    this.radiusPx = 28,
    this.label,
    this.color,
  });

  final double centerX;
  final double centerY;
  final double startRad;
  final double sweepRad;
  final double radiusPx;
  final String? label;
  final Color? color;
}

/// Lightweight vector arrow data for [LivePlotSnapshot].
class LivePlotArrowData {
  const LivePlotArrowData({
    required this.from,
    required this.to,
    this.color,
    this.label,
    this.dashed = false,
  });

  final LivePlotPointData from;
  final LivePlotPointData to;
  final Color? color;
  final String? label;
  final bool dashed;
}

/// Lightweight polyline path data for [LivePlotSnapshot].
class LivePlotPathData {
  const LivePlotPathData({
    required this.points,
    this.color,
    this.strokeWidth = 2.0,
    this.dashed = false,
    this.label,
  });

  final List<LivePlotPointData> points;
  final Color? color;
  final double strokeWidth;
  final bool dashed;
  final String? label;
}

/// Lightweight free-floating label data for [LivePlotSnapshot].
class LivePlotLabelData {
  const LivePlotLabelData({
    required this.x,
    required this.y,
    required this.text,
    this.color,
  });

  final double x;
  final double y;
  final String text;
  final Color? color;
}

/// Immutable snapshot of a live survey plot, shared across tools and split-view.
class LivePlotSnapshot {
  LivePlotSnapshot({
    required this.title,
    required this.sourceToolId,
    required this.sourceLabel,
    this.sourceKind = LivePlotSourceKind.activeDraft,
    this.points = const <LivePlotPointData>[],
    this.lines = const <LivePlotLineData>[],
    this.polygons = const <LivePlotPolygonData>[],
    this.arcs = const <LivePlotArcData>[],
    this.arrows = const <LivePlotArrowData>[],
    this.paths = const <LivePlotPathData>[],
    this.labels = const <LivePlotLabelData>[],
    this.surveyNorthUp = true,
    this.unit = 'm',
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();

  final String title;
  final String sourceToolId;
  final String sourceLabel;
  final LivePlotSourceKind sourceKind;
  final List<LivePlotPointData> points;
  final List<LivePlotLineData> lines;
  final List<LivePlotPolygonData> polygons;
  final List<LivePlotArcData> arcs;
  final List<LivePlotArrowData> arrows;
  final List<LivePlotPathData> paths;
  final List<LivePlotLabelData> labels;
  final bool surveyNorthUp;
  final String unit;
  final DateTime updatedAt;

  bool get isEmpty =>
      points.isEmpty &&
      lines.isEmpty &&
      polygons.isEmpty &&
      arcs.isEmpty &&
      arrows.isEmpty &&
      paths.isEmpty &&
      labels.isEmpty;
}

/// 全局实时绘图控制器，维护当前画布快照 [current]、历史快照与分屏显隐状态。
class LivePlotController extends ChangeNotifier {
  LivePlotController({int maxRecent = 12}) : _maxRecent = maxRecent;

  final int _maxRecent;
  final List<LivePlotSnapshot> _recentSnapshots = <LivePlotSnapshot>[];

  LivePlotSnapshot? _current;
  LivePlotSourceKind _sourceKind = LivePlotSourceKind.activeDraft;
  bool _splitOpen = false;
  final _routeReveal = ValueNotifier<int>(0);

  LivePlotSnapshot? get current => _current;
  List<LivePlotSnapshot> get recentSnapshots =>
      List<LivePlotSnapshot>.unmodifiable(_recentSnapshots);
  LivePlotSourceKind get sourceKind => _sourceKind;
  bool get splitOpen => _splitOpen;
  ValueListenable<int> get routeReveal => _routeReveal;

  void revealRoutes() => _routeReveal.value++;

  @override
  void dispose() {
    _routeReveal.dispose();
    super.dispose();
  }

  void updateSnapshot(
    LivePlotSnapshot snapshot, {
    LivePlotSourceKind? sourceKind,
  }) {
    _current = snapshot;
    _sourceKind = sourceKind ?? snapshot.sourceKind;
    _recentSnapshots.removeWhere(
      (s) =>
          s.sourceToolId == snapshot.sourceToolId && s.title == snapshot.title,
    );
    _recentSnapshots.insert(0, snapshot);
    if (_recentSnapshots.length > _maxRecent) {
      _recentSnapshots.removeRange(_maxRecent, _recentSnapshots.length);
    }
    notifyListeners();
  }

  /// Selects the most recent snapshot matching [preferredKind] if available.
  /// When [allowFallback] is true and no snapshot matches [preferredKind], falls
  /// back to the latest snapshot in [recentSnapshots].
  bool loadLatestAvailable({
    LivePlotSourceKind? preferredKind,
    bool allowFallback = true,
  }) {
    if (_recentSnapshots.isEmpty) return false;
    LivePlotSnapshot? match;
    if (preferredKind != null) {
      for (final s in _recentSnapshots) {
        if (s.sourceKind == preferredKind) {
          match = s;
          break;
        }
      }
    }
    if (match == null) {
      if (!allowFallback) return false;
      match = _recentSnapshots.first;
    }
    _current = match;
    _sourceKind = match.sourceKind;
    notifyListeners();
    return true;
  }

  void activateRecentForTool(String toolId) {
    final match = _recentSnapshots
        .where((snapshot) => snapshot.sourceToolId == toolId)
        .firstOrNull;
    if (match == null || identical(match, _current)) return;
    _current = match;
    _sourceKind = match.sourceKind;
    notifyListeners();
  }

  void toggleSplit() {
    _splitOpen = !_splitOpen;
    notifyListeners();
  }

  void setSplitOpen(bool open) {
    if (_splitOpen == open) return;
    _splitOpen = open;
    notifyListeners();
  }

  void clear() {
    _current = null;
    _recentSnapshots.clear();
    notifyListeners();
  }
}

/// Provides [LivePlotController] to the widget tree.
class LivePlotScope extends InheritedNotifier<LivePlotController> {
  const LivePlotScope({
    super.key,
    required LivePlotController controller,
    required super.child,
  }) : super(notifier: controller);

  static LivePlotController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LivePlotScope>();
    assert(scope != null, 'LivePlotScope 未挂载');
    return scope!.notifier!;
  }

  static LivePlotController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LivePlotScope>()?.notifier;

  static LivePlotController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<LivePlotScope>();
    assert(scope != null, 'LivePlotScope 未挂载');
    return scope!.notifier!;
  }

  static LivePlotController? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<LivePlotScope>()?.notifier;
}

/// 构建水准路线实时绘图快照：
/// - 闭合水准环采用等半径正圆轨道（起点位于正北 12 点钟方向顺时针排布），
///   各测站以平滑圆弧段呈现，未显式闭回起点名时自动补绘虚线闭合圆弧；
/// - 附合/支水准路线绘制累计里程–高程纵断面。
LivePlotSnapshot buildLevelingLivePlotSnapshot({
  required String title,
  required String sourceToolId,
  required String sourceLabel,
  required List<String> pointNames,
  required List<double> heightsM,
  required List<double> distancesM,
  List<double> stationDiffsMm = const <double>[],
  required bool isClosed,
  double? misclosureMm,
  Set<int> errorStations = const <int>{},
  String closedCenterLabel = '闭合环',
  String closureArcLabel = '闭合',
  String unit = 'm',
}) {
  if (heightsM.length < 2) {
    return LivePlotSnapshot(
      title: title,
      sourceToolId: sourceToolId,
      sourceLabel: sourceLabel,
      unit: unit,
    );
  }

  String fmtMm(double v) =>
      v > 0 ? '+${v.toStringAsFixed(1)}mm' : '${v.toStringAsFixed(1)}mm';

  if (isClosed) {
    final lastMatchesStart =
        pointNames.length >= 3 && pointNames.last == pointNames.first;
    final nodeCount =
        lastMatchesStart ? heightsM.length - 1 : heightsM.length;
    final stationCount = heightsM.length - 1;
    const cx = 100.0;
    const cy = 100.0;
    const radius = 80.0;
    final sweep = (2 * math.pi) / math.max(1, nodeCount);

    LivePlotPointData arcPoint(double theta, {String label = '', bool emphasis = false, Color? color}) {
      // surveyNorthUp: +X 朝北(上)，+Y 朝东(右)，theta=0 在 12 点钟并顺时针递增。
      return LivePlotPointData(
        x: cx + radius * math.cos(theta),
        y: cy + radius * math.sin(theta),
        label: label,
        emphasis: emphasis,
        color: color,
        draggable: false,
      );
    }

    final points = <LivePlotPointData>[
      for (var i = 0; i < nodeCount; i++)
        arcPoint(
          sweep * i,
          label: i < pointNames.length ? pointNames[i] : 'TP$i',
          emphasis: i == 0,
          color: i == 0 ? const Color(0xFF0EA5E9) : null,
        ),
    ];

    final paths = <LivePlotPathData>[];
    const samplesPerArc = 20;
    for (var i = 0; i < stationCount; i++) {
      final startTheta = sweep * i;
      final isErr = errorStations.contains(i);
      final sampled = <LivePlotPointData>[
        for (var s = 0; s <= samplesPerArc; s++)
          arcPoint(startTheta + sweep * (s / samplesPerArc)),
      ];
      final diffLabel =
          i < stationDiffsMm.length ? 'h ${fmtMm(stationDiffsMm[i])}' : null;
      paths.add(
        LivePlotPathData(
          points: sampled,
          color: isErr ? const Color(0xFFEF4444) : null,
          strokeWidth: isErr ? 2.4 : 2.0,
          label: diffLabel,
        ),
      );
    }

    if (!lastMatchesStart && nodeCount >= 2) {
      final startTheta = sweep * (nodeCount - 1);
      final sampled = <LivePlotPointData>[
        for (var s = 0; s <= samplesPerArc; s++)
          arcPoint(startTheta + sweep * (s / samplesPerArc)),
      ];
      final closeText = misclosureMm != null
          ? '$closureArcLabel · fh=${fmtMm(misclosureMm)}'
          : closureArcLabel;
      paths.add(
        LivePlotPathData(
          points: sampled,
          color: const Color(0xFF0EA5E9),
          strokeWidth: 1.8,
          dashed: true,
          label: closeText,
        ),
      );
    }

    final centerText = misclosureMm != null
        ? '$closedCenterLabel · fh=${fmtMm(misclosureMm)}'
        : closedCenterLabel;

    return LivePlotSnapshot(
      title: title,
      sourceToolId: sourceToolId,
      sourceLabel: sourceLabel,
      points: points,
      paths: paths,
      labels: [
        LivePlotLabelData(x: cx, y: cy, text: centerText),
      ],
      surveyNorthUp: true,
      unit: unit,
    );
  }

  // 附合 / 支水准路线：累计里程为横轴、平差高程为纵轴。
  var cumDistM = 0.0;
  final profilePoints = <LivePlotPointData>[
    LivePlotPointData(
      x: 0,
      y: heightsM.first,
      label: pointNames.isNotEmpty ? pointNames.first : 'BM1',
      emphasis: true,
      draggable: false,
    ),
    for (var i = 0; i + 1 < heightsM.length; i++)
      () {
        final step = (i < distancesM.length && distancesM[i] > 0)
            ? distancesM[i]
            : 50.0;
        cumDistM += step;
        final isLast = i + 1 == heightsM.length - 1;
        return LivePlotPointData(
          x: cumDistM,
          y: heightsM[i + 1],
          label: (i + 1) < pointNames.length ? pointNames[i + 1] : 'TP${i + 1}',
          emphasis: isLast,
          draggable: false,
        );
      }(),
  ];

  final lines = <LivePlotLineData>[
    for (var i = 0; i + 1 < profilePoints.length; i++)
      LivePlotLineData(
        from: profilePoints[i],
        to: profilePoints[i + 1],
        color: errorStations.contains(i) ? const Color(0xFFEF4444) : null,
        label: i < stationDiffsMm.length ? fmtMm(stationDiffsMm[i]) : null,
      ),
  ];

  return LivePlotSnapshot(
    title: title,
    sourceToolId: sourceToolId,
    sourceLabel: sourceLabel,
    points: profilePoints,
    lines: lines,
    surveyNorthUp: false,
    unit: unit,
  );
}
