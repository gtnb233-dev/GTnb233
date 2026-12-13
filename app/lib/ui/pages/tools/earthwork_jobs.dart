import 'package:survey_core/survey_core.dart';

import '../../../engine/rust_bridge.dart';
import '../../../state/live_plot_controller.dart';
import '../../../state/settings.dart';
import '../../widgets/live_plot.dart';
import '../../widgets/results.dart' show DataSheet;

// Pure data only. These entry points run without a widget tree or platform channels.
typedef AreaInput = ({
  String text,
  LengthUnit unit,
  int coordDigits,
  int secDigits,
});

typedef AreaOutput = ({
  List<ParsedPoint> vertices,
  PolygonMetricsResult? metrics,
  List<List<String>> coordinates,
  List<int?> coordPrecision,
  List<int?> edgePrecision,
  List<List<String>> edges,
  List<PlotPoint> plot,
  List<PlotLine> lines,
  List<LivePlotPointData> snapshot,
});

AreaOutput solveArea(SurveyHybridEngine engine, AreaInput input) {
  final u = input.unit;
  final raw = parsePoints(input.text);
  final pts = [
    for (final p in raw)
      ParsedPoint(
          p.label, Point2(u.toMeters(p.point.x), u.toMeters(p.point.y))),
  ];
  final metrics = pts.length < 3
      ? null
      : engine.computePolygonMetrics([for (final p in pts) p.point]);
  final plot = [
    for (final p in pts)
      PlotPoint(
          x: u.fromMeters(p.point.x),
          y: u.fromMeters(p.point.y),
          label: p.label),
  ];
  final edges = <List<String>>[];
  final lines = <PlotLine>[];
  if (pts.length > 1) {
    for (var i = 0; i < pts.length; i++) {
      final next = (i + 1) % pts.length;
      final r = inverse(pts[i].point, pts[next].point);
      edges.add([
        '${pts[i].label}→${pts[next].label}',
        fmt(r.distance, 3),
        fmtAzimuth(r.azimuthDeg, secDigits: input.secDigits),
      ]);
      lines.add(PlotLine(from: plot[i], to: plot[next]));
    }
  }
  final coordinates = <List<String>>[
    for (final p in pts)
      [
        p.label,
        fmt(p.point.x, input.coordDigits),
        fmt(p.point.y, input.coordDigits)
      ],
  ];
  return (
    vertices: pts,
    metrics: metrics,
    plot: plot,
    lines: lines,
    edges: edges,
    coordinates: coordinates,
    coordPrecision: DataSheet.measureColumns(coordinates, 3),
    edgePrecision: DataSheet.measureColumns(edges, 3),
    snapshot: [
      for (final p in plot) LivePlotPointData(x: p.x, y: p.y, label: p.label),
    ],
  );
}

typedef VolumeInput = ({
  bool grid,
  String first,
  String second,
  LengthUnit unit,
  bool isZh,
});

enum VolumeIssue { sections, grid, ragged }

class VolumeOutput {
  const VolumeOutput({
    this.issue,
    this.section,
    this.grid,
    this.areas = const [],
    this.spacings = const [],
    this.points = const [],
    this.rows = const [],
    this.precision = const [],
    this.firstCount = 0,
    this.secondCount = 0,
  });
  final VolumeIssue? issue;
  final SectionVolumeResult? section;
  final GridVolumeResult? grid;
  final List<double> areas;
  final List<double> spacings;
  final List<LivePlotPointData> points;
  final List<List<String>> rows;
  final List<int?> precision;
  final int firstCount;
  final int secondCount;
}

VolumeOutput solveVolume(SurveyHybridEngine engine, VolumeInput input) {
  final u = input.unit;
  if (!input.grid) {
    final aRaw = parseNumberList(input.first);
    final dRaw = parseNumberList(input.second);
    if (aRaw.length < 2 || dRaw.isEmpty || aRaw.length != dRaw.length + 1) {
      return VolumeOutput(
          issue: VolumeIssue.sections,
          firstCount: aRaw.length,
          secondCount: dRaw.length);
    }
    final kLen = u.toMeters(1);
    final kArea = kLen * kLen;
    final a = [for (final v in aRaw) v * kArea];
    final d = [for (final v in dRaw) u.toMeters(v)];
    final sec = volumeBySections(areas: a, spacings: d);
    var dist = 0.0;
    final pts = <LivePlotPointData>[];
    for (var i = 0; i < a.length; i++) {
      pts.add(LivePlotPointData(
        x: u.fromMeters(dist),
        y: u.areaFromSqMeters(a[i]),
        label: 'S${i + 1}',
      ));
      if (i < d.length) dist += d[i];
    }

    final rows = _sectionRows(sec, a, d, isZh: input.isZh);
    return VolumeOutput(
        section: sec,
        areas: a,
        spacings: d,
        points: pts,
        rows: rows,
        precision: DataSheet.measureColumns(rows, 5),
        firstCount: a.length,
        secondCount: d.length);
  }

  final cellRaw = double.tryParse(input.first.trim());
  final hRaw = parseNumberMatrix(input.second);
  final cols = hRaw.isEmpty ? 0 : hRaw.first.length;
  if (cellRaw == null || cellRaw <= 0 || hRaw.length < 2 || cols < 2) {
    return VolumeOutput(
        issue: VolumeIssue.grid, firstCount: hRaw.length, secondCount: cols);
  }
  if (hRaw.any((row) => row.length != cols)) {
    return VolumeOutput(
        issue: VolumeIssue.ragged, firstCount: hRaw.length, secondCount: cols);
  }
  final cell = u.toMeters(cellRaw);
  final h = <List<double>>[
    for (final row in hRaw) [for (final v in row) u.toMeters(v)],
  ];
  final grid = engine.computeGridEarthwork(cellSize: cell, heights: h);
  final pts = <LivePlotPointData>[
    for (var r = 0; r < h.length; r++)
      for (var c = 0; c < cols; c++)
        LivePlotPointData(
          x: c * cellRaw,
          y: -r * cellRaw,
          label: _signedNumber(hRaw[r][c]),
        ),
  ];

  final rows = _gridRows(grid, isZh: input.isZh);
  return VolumeOutput(
      grid: grid,
      points: pts,
      rows: rows,
      precision: DataSheet.measureColumns(rows, 6),
      firstCount: hRaw.length,
      secondCount: cols);
}

typedef TinInput = ({String points, String triangles, String height});
typedef TinOutput = ({
  TinEarthworkResult result,
  List<PlotPoint> plot,
  List<PlotLine> edges,
  List<LivePlotPointData> points,
  List<LivePlotLineData> lines,
});

Iterable<List<String>> _triples(String text) => text
    .split(RegExp(r'\r?\n'))
    .where((line) => line.trim().isNotEmpty)
    .map((line) => line.trim().split(RegExp(r'[,，\s]+')));

TinOutput solveTin(SurveyHybridEngine engine, TinInput input) {
  final parsedPoints = _triples(input.points).map((v) {
    if (v.length != 3) throw const FormatException();
    final numbers = v.map(double.parse).toList();
    if (numbers.any((v) => !v.isFinite)) throw const FormatException();
    return TinPoint3D(x: numbers[0], y: numbers[1], z: numbers[2]);
  }).toList();
  final faces = _triples(input.triangles).map((v) {
    if (v.length != 3) throw const FormatException();
    final indices = v.map((v) => int.parse(v) - 1).toList();
    if (indices.toSet().length != 3 ||
        indices.any((i) => i < 0 || i >= parsedPoints.length)) {
      throw const FormatException();
    }
    return (indices[0], indices[1], indices[2]);
  }).toList();
  final designHeight = double.parse(input.height);
  if (faces.isEmpty || !designHeight.isFinite) {
    throw const FormatException();
  }
  final res = engine.computeTinVolume(parsedPoints, faces, designHeight);
  final plotPts = [
    for (var i = 0; i < parsedPoints.length; i++)
      PlotPoint(
        x: parsedPoints[i].x,
        y: parsedPoints[i].y,
        label: '${i + 1}',
        draggable: false,
      ),
  ];
  final edges = [
    for (final (a, b, c) in faces) ...[
      PlotLine(from: plotPts[a], to: plotPts[b]),
      PlotLine(from: plotPts[b], to: plotPts[c]),
      PlotLine(from: plotPts[c], to: plotPts[a]),
    ],
  ];
  final snapPts = [
    for (final p in plotPts)
      LivePlotPointData(x: p.x, y: p.y, label: p.label, draggable: false),
  ];

  return (
    result: res,
    plot: plotPts,
    edges: edges,
    points: snapPts,
    lines: [
      for (final (a, b, c) in faces) ...[
        LivePlotLineData(from: snapPts[a], to: snapPts[b]),
        LivePlotLineData(from: snapPts[b], to: snapPts[c]),
        LivePlotLineData(from: snapPts[c], to: snapPts[a]),
      ],
    ]
  );
}

/// 平均断面法成果行：逐段 + 末行总计。
List<List<String>> _sectionRows(
  SectionVolumeResult sec,
  List<double> areas,
  List<double> spacings, {
  bool isZh = true,
}) {
  final rows = <List<String>>[];
  for (var i = 0; i < sec.volumes.length; i++) {
    rows.add([
      '${i + 1}',
      i < areas.length ? fmt(areas[i], 2) : '',
      i + 1 < areas.length ? fmt(areas[i + 1], 2) : '',
      i < spacings.length ? fmt(spacings[i], 2) : '',
      fmt(sec.volumes[i], 2),
    ]);
  }
  rows.add([
    isZh ? '合计' : 'Total',
    '',
    '',
    fmt(sec.totalLength, 2),
    fmt(sec.total, 2),
  ]);
  return rows;
}

/// 方格网逐格明细行：四角施工高度直接取 core 回填的 [GridCellVolume.corners]，
/// 顺序 h0=(r,c)、h1=(r,c+1)、h2=(r+1,c)、h3=(r+1,c+1)，带 +/- 号；
/// 「跨零线」列标记该格是否跨挖填零线、由 core 按三角形/梯形细分计算。
List<List<String>> _gridRows(GridVolumeResult grid, {bool isZh = true}) {
  final rows = <List<String>>[];
  for (final cell in grid.cells) {
    rows.add([
      '${cell.row + 1}',
      '${cell.col + 1}',
      _cornersText(cell.corners),
      cell.split ? (isZh ? '是' : 'Yes') : '',
      fmt(cell.cut, 2),
      fmt(cell.fill, 2),
    ]);
  }
  rows.add([
    isZh ? '合计' : 'Total',
    '',
    '',
    '',
    fmt(grid.cut, 2),
    fmt(grid.fill, 2),
  ]);
  return rows;
}

/// 四角施工高度串：+0.35/+0.62/+0.05/-0.22（左上/右上/左下/右下）。
String _cornersText(List<double> corners) =>
    corners.map(_signedNumber).join('/');

String _signedNumber(double v) => v > 0 ? '+${fmt(v, 2)}' : fmt(v, 2);
