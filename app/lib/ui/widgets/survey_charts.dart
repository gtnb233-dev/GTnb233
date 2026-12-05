import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';
import 'compact_controls.dart';
import 'liquid_glass.dart';

bool _chartListEq<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _chartSetEq<T>(Set<T> a, Set<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  return a.containsAll(b);
}

/// 方格网挖填热力图 + 挖填零线 + 点击格交互明细。
class EarthworkGridChart extends StatefulWidget {
  const EarthworkGridChart({
    super.key,
    required this.grid,
    this.height = 240,
  });

  final GridVolumeResult grid;
  final double height;

  @override
  State<EarthworkGridChart> createState() => _EarthworkGridChartState();
}

class _EarthworkGridChartState extends State<EarthworkGridChart> {
  int? _selectedIndex;

  @override
  void didUpdateWidget(covariant EarthworkGridChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedIndex != null && _selectedIndex! >= widget.grid.cells.length) {
      _selectedIndex = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cells = widget.grid.cells;
    if (cells.isEmpty) {
      return const SizedBox.shrink();
    }
    var rows = 0;
    var cols = 0;
    var maxAbsH = 0.01;
    for (final c in cells) {
      if (c.row + 1 > rows) rows = c.row + 1;
      if (c.col + 1 > cols) cols = c.col + 1;
      for (final h in c.corners) {
        if (h.abs() > maxAbsH) maxAbsH = h.abs();
      }
    }
    final selected = (_selectedIndex != null && _selectedIndex! < cells.length)
        ? cells[_selectedIndex!]
        : null;

    const cutColor = Color(0xFFEA580C);
    const fillColor = Color(0xFF0284C7);

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.all(Insets.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                context.tr(
                  '方格网挖填热力与零线（{rows}×{cols} 格 · a={size}m）',
                  {
                    'rows': rows,
                    'cols': cols,
                    'size': fmt(widget.grid.cellSize, 1),
                  },
                ),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const _LegendDot(color: cutColor, label: '挖方 (+)'),
              const _LegendDot(color: fillColor, label: '填方 (−)'),
              _LegendLine(color: scheme.onSurface, label: '零线 (h=0)'),
            ],
          ),
          const SizedBox(height: Insets.s),
          SizedBox(
            height: widget.height,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(constraints.maxWidth, constraints.maxHeight);
                const pad = EdgeInsets.fromLTRB(16, 16, 16, 16);
                final plotW = math.max(10.0, size.width - pad.horizontal);
                final plotH = math.max(10.0, size.height - pad.vertical);
                final cellSide = math.min(plotW / cols, plotH / rows);
                final boardW = cellSide * cols;
                final boardH = cellSide * rows;
                final originX = (size.width - boardW) / 2;
                final originY = (size.height - boardH) / 2;

                int? hitCell(Offset pos) {
                  final dx = pos.dx - originX;
                  final dy = pos.dy - originY;
                  if (dx < 0 || dy < 0 || dx >= boardW || dy >= boardH) {
                    return null;
                  }
                  final col = (dx / cellSide).floor();
                  final row = (dy / cellSide).floor();
                  for (var i = 0; i < cells.length; i++) {
                    if (cells[i].row == row && cells[i].col == col) return i;
                  }
                  return null;
                }

                return GestureDetector(
                  onTapUp: (d) {
                    final hit = hitCell(d.localPosition);
                    if (hit != null) {
                      setState(() {
                        _selectedIndex = _selectedIndex == hit ? null : hit;
                      });
                    }
                  },
                  child: RepaintBoundary(
                    child: DeferredTransitionChild(
                      fadeIn: true,
                      placeholder: const ChartLoadingPlaceholder(),
                      placeholderHeight: widget.height,
                      child: CustomPaint(
                        size: size,
                        painter: _EarthworkGridPainter(
                          cells: cells,
                          rows: rows,
                          cols: cols,
                          maxAbsH: maxAbsH,
                          selectedIndex: _selectedIndex,
                          scheme: scheme,
                          cutColor: cutColor,
                          fillColor: fillColor,
                          fontFamily:
                              DefaultTextStyle.of(context).style.fontFamily,
                          fontFamilyFallback: DefaultTextStyle.of(context)
                              .style
                              .fontFamilyFallback,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: Insets.xs),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            child: Text(
              selected == null
                  ? context.tr('点击任意方格可查看四角施工高度与跨零线细分详情')
                  : context.tr(
                      '第 {row} 行第 {col} 列 · 角高 {corners} · 挖 {cut} m³ / 填 {fill} m³{split}',
                      {
                        'row': selected.row + 1,
                        'col': selected.col + 1,
                        'corners': selected.corners
                            .map((v) => v > 0 ? '+${fmt(v, 2)}' : fmt(v, 2))
                            .join(' / '),
                        'cut': fmt(selected.cut, 2),
                        'fill': fmt(selected.fill, 2),
                        'split': selected.split ? context.tr('（跨零线细分）') : '',
                      },
                    ),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EarthworkGridPainter extends CustomPainter {
  _EarthworkGridPainter({
    required this.cells,
    required this.rows,
    required this.cols,
    required this.maxAbsH,
    required this.selectedIndex,
    required this.scheme,
    required this.cutColor,
    required this.fillColor,
    this.fontFamily,
    this.fontFamilyFallback,
  });

  final List<GridCellVolume> cells;
  final int rows;
  final int cols;
  final double maxAbsH;
  final int? selectedIndex;
  final ColorScheme scheme;
  final Color cutColor;
  final Color fillColor;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const pad = 16.0;
    final cellSide = math.min(
      (size.width - pad * 2) / cols,
      (size.height - pad * 2) / rows,
    );
    if (cellSide <= 4) return;
    final boardW = cellSide * cols;
    final boardH = cellSide * rows;
    final ox = (size.width - boardW) / 2;
    final oy = (size.height - boardH) / 2;

    // 1. 画每格底色（按四角均值或挖填占比着色）与格内标注
    for (var i = 0; i < cells.length; i++) {
      final c = cells[i];
      final rect = Rect.fromLTWH(
        ox + c.col * cellSide,
        oy + c.row * cellSide,
        cellSide,
        cellSide,
      );
      final meanH = c.corners.isEmpty
          ? 0.0
          : c.corners.reduce((a, b) => a + b) / c.corners.length;
      final intensity = (meanH.abs() / maxAbsH).clamp(0.14, 0.52);
      final baseColor = c.split
          ? Color.lerp(
              fillColor,
              cutColor,
              (c.cut + c.fill) > 0 ? c.cut / (c.cut + c.fill) : 0.5,
            )!
          : (meanH >= 0 ? cutColor : fillColor);
      canvas.drawRect(
        rect,
        Paint()
          ..color = baseColor.withValues(alpha: c.split ? 0.24 : intensity),
      );
      canvas.drawRect(
        rect,
        Paint()
          ..color = scheme.outlineVariant.withValues(alpha: 0.65)
          ..strokeWidth = 1
          ..style = PaintingStyle.stroke,
      );

      // 2. 跨零线：按与 core 一致的两个三角形 (h0,h1,h3) 与 (h0,h3,h2) 插值画零线
      if (c.split && c.corners.length == 4) {
        final p0 = rect.topLeft;
        final p1 = rect.topRight;
        final p2 = rect.bottomLeft;
        final p3 = rect.bottomRight;
        final h0 = c.corners[0];
        final h1 = c.corners[1];
        final h2 = c.corners[2];
        final h3 = c.corners[3];
        _drawTriangleZero(canvas, p0, h0, p1, h1, p3, h3);
        _drawTriangleZero(canvas, p0, h0, p3, h3, p2, h2);
      }

      if (cellSide >= 38) {
        final txt = c.split
            ? '+${fmt(c.cut, 1)}\n−${fmt(c.fill, 1)}'
            : (c.cut >= c.fill ? '+${fmt(c.cut, 1)}' : '−${fmt(c.fill, 1)}');
        _paintText(
          canvas,
          txt,
          rect.center,
          scheme.onSurface,
          fontSize: cellSide >= 56 ? 10 : 8.5,
          bold: i == selectedIndex,
          center: true,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );
      }
    }

    // 3. 绘制选中格高亮边框
    if (selectedIndex != null && selectedIndex! < cells.length) {
      final sel = cells[selectedIndex!];
      final rect = Rect.fromLTWH(
        ox + sel.col * cellSide,
        oy + sel.row * cellSide,
        cellSide,
        cellSide,
      );
      canvas.drawRect(
        rect.deflate(1),
        Paint()
          ..color = scheme.primary
          ..strokeWidth = 2.4
          ..style = PaintingStyle.stroke,
      );
    }

    // 4. 在不拥挤时标注格网角点施工高程
    if (cellSide >= 42 && rows <= 8 && cols <= 8) {
      final seen = <String>{};
      for (final c in cells) {
        if (c.corners.length != 4) continue;
        final pts = [
          (c.row, c.col, c.corners[0]),
          (c.row, c.col + 1, c.corners[1]),
          (c.row + 1, c.col, c.corners[2]),
          (c.row + 1, c.col + 1, c.corners[3]),
        ];
        for (final (r, col, h) in pts) {
          final key = '$r:$col';
          if (!seen.add(key)) continue;
          final pos = Offset(ox + col * cellSide, oy + r * cellSide);
          canvas.drawCircle(
            pos,
            2.3,
            Paint()..color = h >= 0 ? cutColor : fillColor,
          );
          _paintText(
            canvas,
            h > 0 ? '+${fmt(h, 2)}' : fmt(h, 2),
            pos + const Offset(2, -11),
            scheme.onSurfaceVariant,
            fontSize: 8.5,
            fontFamily: fontFamily,
            fontFamilyFallback: fontFamilyFallback,
          );
        }
      }
    }
  }

  void _drawTriangleZero(
    Canvas canvas,
    Offset a,
    double ha,
    Offset b,
    double hb,
    Offset c,
    double hc,
  ) {
    final hits = <Offset>[];
    void edge(Offset p, double hp, Offset q, double hq) {
      if ((hp > 0 && hq < 0) || (hp < 0 && hq > 0)) {
        final t = hp / (hp - hq);
        hits.add(Offset.lerp(p, q, t)!);
      } else if (hp == 0 && hq != 0) {
        hits.add(p);
      }
    }

    edge(a, ha, b, hb);
    edge(b, hb, c, hc);
    edge(c, hc, a, ha);
    if (hits.length >= 2) {
      canvas.drawLine(
        hits[0],
        hits[1],
        Paint()
          ..color = scheme.surface
          ..strokeWidth = 3.6
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        hits[0],
        hits[1],
        Paint()
          ..color = scheme.onSurface
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EarthworkGridPainter old) =>
      !identical(old, this) &&
      (old.rows != rows ||
          old.cols != cols ||
          old.maxAbsH != maxAbsH ||
          old.selectedIndex != selectedIndex ||
          old.cutColor != cutColor ||
          old.fillColor != fillColor ||
          old.scheme != scheme ||
          old.fontFamily != fontFamily ||
          !_chartListEq(old.cells, cells));
}

/// 平均断面法：沿桩号断面面积变化包络图。
class SectionProfileChart extends StatelessWidget {
  const SectionProfileChart({
    super.key,
    required this.areas,
    required this.spacings,
    required this.result,
    this.height = 190,
  });

  final List<double> areas;
  final List<double> spacings;
  final SectionVolumeResult result;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (areas.length < 2 || spacings.length != areas.length - 1) {
      return const SizedBox.shrink();
    }
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      padding: const EdgeInsets.all(Insets.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              '断面面积沿线变化图（总方量 {total} m³）',
              {'total': fmt(result.total, 2)},
            ),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: Insets.s),
          SizedBox(
            height: height,
            child: RepaintBoundary(
              child: DeferredTransitionChild(
                fadeIn: true,
                placeholder: const ChartLoadingPlaceholder(),
                placeholderHeight: height,
                child: CustomPaint(
                  painter: _SectionProfilePainter(
                    areas: areas,
                    spacings: spacings,
                    volumes: result.volumes,
                    scheme: scheme,
                    fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                    fontFamilyFallback:
                        DefaultTextStyle.of(context).style.fontFamilyFallback,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionProfilePainter extends CustomPainter {
  _SectionProfilePainter({
    required this.areas,
    required this.spacings,
    required this.volumes,
    required this.scheme,
    this.fontFamily,
    this.fontFamilyFallback,
  });

  final List<double> areas;
  final List<double> spacings;
  final List<double> volumes;
  final ColorScheme scheme;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const left = 36.0;
    const right = 18.0;
    const top = 18.0;
    const bottom = 26.0;
    final plotW = math.max(10.0, size.width - left - right);
    final plotH = math.max(10.0, size.height - top - bottom);

    final xs = <double>[0];
    for (final s in spacings) {
      xs.add(xs.last + s);
    }
    final maxX = xs.last <= 0 ? 1.0 : xs.last;
    final maxY = math.max(1.0, areas.reduce(math.max) * 1.18);

    Offset toPx(double x, double a) => Offset(
          left + (x / maxX) * plotW,
          top + plotH - (a / maxY) * plotH,
        );

    final baseY = top + plotH;
    final gridPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    canvas.drawLine(
        Offset(left, baseY), Offset(left + plotW, baseY), gridPaint);
    canvas.drawLine(const Offset(left, top), Offset(left, baseY), gridPaint);

    final linePath = Path();
    final fillPath = Path()..moveTo(left, baseY);
    for (var i = 0; i < areas.length; i++) {
      final pt = toPx(xs[i], areas[i]);
      if (i == 0) {
        linePath.moveTo(pt.dx, pt.dy);
      } else {
        linePath.lineTo(pt.dx, pt.dy);
      }
      fillPath.lineTo(pt.dx, pt.dy);
    }
    fillPath.lineTo(toPx(xs.last, 0).dx, baseY);
    fillPath.close();

    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            scheme.primary.withValues(alpha: 0.28),
            scheme.primary.withValues(alpha: 0.03),
          ],
        ).createShader(Rect.fromLTWH(left, top, plotW, plotH)),
    );
    canvas.drawPath(
      linePath,
      Paint()
        ..color = scheme.primary
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke,
    );

    for (var i = 0; i < areas.length; i++) {
      final pt = toPx(xs[i], areas[i]);
      canvas.drawCircle(pt, 4, Paint()..color = scheme.primary);
      _paintText(
        canvas,
        '${fmt(areas[i], 1)}m²',
        pt + const Offset(0, -14),
        scheme.onSurface,
        fontSize: 9.5,
        center: true,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
      _paintText(
        canvas,
        'K${fmt(xs[i], 0)}',
        Offset(pt.dx, baseY + 10),
        scheme.onSurfaceVariant,
        fontSize: 9.5,
        center: true,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
      if (i < volumes.length) {
        final next = toPx(xs[i + 1], areas[i + 1]);
        final midX = (pt.dx + next.dx) / 2;
        final midY = (pt.dy + next.dy) / 2 + 12;
        if (next.dx - pt.dx >= 40) {
          _paintText(
            canvas,
            '${fmt(volumes[i], 0)}m³',
            Offset(midX, math.min(midY, baseY - 10)),
            scheme.tertiary,
            fontSize: 9.5,
            bold: true,
            center: true,
            fontFamily: fontFamily,
            fontFamilyFallback: fontFamilyFallback,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SectionProfilePainter old) =>
      !identical(old, this) &&
      (!_chartListEq(old.areas, areas) ||
          !_chartListEq(old.spacings, spacings) ||
          !_chartListEq(old.volumes, volumes) ||
          old.scheme != scheme ||
          old.fontFamily != fontFamily);
}

/// 竖曲线纵断面动态几何图：绘制前后坡度切线、变坡点、二次抛物线及查询桩号。
class VerticalCurveChart extends StatelessWidget {
  const VerticalCurveChart({
    super.key,
    required this.curve,
    this.queryStation,
    this.queryElevation,
    this.height = 220,
  });

  final VerticalCurveResult curve;
  final double? queryStation;
  final double? queryElevation;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      padding: const EdgeInsets.all(Insets.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                context.tr(
                  '竖曲线纵断面图（{type} · E={ext}m）',
                  {
                    'type': context.tr(curve.isCrest ? '凸形' : '凹形'),
                    'ext': fmt(curve.external, 3),
                  },
                ),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              _LegendDot(
                color: scheme.primary,
                label: '设计抛物线',
              ),
              _LegendLine(
                color: scheme.onSurfaceVariant,
                label: '坡度切线',
              ),
            ],
          ),
          const SizedBox(height: Insets.s),
          SizedBox(
            height: height,
            child: RepaintBoundary(
              child: DeferredTransitionChild(
                fadeIn: true,
                placeholder: const ChartLoadingPlaceholder(),
                placeholderHeight: height,
                child: CustomPaint(
                  painter: _VerticalCurvePainter(
                    curve: curve,
                    queryStation: queryStation,
                    queryElevation: queryElevation,
                    scheme: scheme,
                    startLabel: context.tr('起点'),
                    vpiLabel: context.tr('变坡点'),
                    endLabel: context.tr('终点'),
                    fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                    fontFamilyFallback:
                        DefaultTextStyle.of(context).style.fontFamilyFallback,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VerticalCurvePainter extends CustomPainter {
  _VerticalCurvePainter({
    required this.curve,
    required this.queryStation,
    required this.queryElevation,
    required this.scheme,
    required this.startLabel,
    required this.vpiLabel,
    required this.endLabel,
    this.fontFamily,
    this.fontFamilyFallback,
  });

  final VerticalCurveResult curve;
  final double? queryStation;
  final double? queryElevation;
  final ColorScheme scheme;
  final String startLabel;
  final String vpiLabel;
  final String endLabel;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const left = 44.0;
    const right = 20.0;
    const top = 22.0;
    const bottom = 26.0;
    final plotW = math.max(10.0, size.width - left - right);
    final plotH = math.max(10.0, size.height - top - bottom);

    final margin = math.max(10.0, curve.curveLength * 0.15);
    var minS = curve.bvcStation - margin;
    var maxS = curve.evcStation + margin;
    if (queryStation != null) {
      minS = math.min(minS, queryStation! - margin * 0.5);
      maxS = math.max(maxS, queryStation! + margin * 0.5);
    }
    if (maxS - minS < 1e-6) {
      minS -= 10;
      maxS += 10;
    }

    final samples = <(double, double)>[];
    final elevs = <double>[
      curve.vpiElevation,
      curve.bvcElevation,
      curve.evcElevation,
      verticalElevationAt(curve: curve, station: minS),
      verticalElevationAt(curve: curve, station: maxS),
    ];
    for (var i = 0; i <= 40; i++) {
      final s =
          curve.bvcStation + (curve.evcStation - curve.bvcStation) * (i / 40.0);
      final h = verticalElevationAt(curve: curve, station: s);
      samples.add((s, h));
      elevs.add(h);
    }
    if (queryElevation != null) elevs.add(queryElevation!);

    var minH = elevs.reduce(math.min);
    var maxH = elevs.reduce(math.max);
    final hSpan = math.max(0.2, maxH - minH);
    minH -= hSpan * 0.18;
    maxH += hSpan * 0.18;

    Offset toPx(double s, double h) => Offset(
          left + ((s - minS) / (maxS - minS)) * plotW,
          top + plotH - ((h - minH) / (maxH - minH)) * plotH,
        );

    // 网格与坐标框
    final gridPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.3)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = top + plotH * (i / 4.0);
      canvas.drawLine(Offset(left, y), Offset(left + plotW, y), gridPaint);
      final hVal = maxH - (maxH - minH) * (i / 4.0);
      _paintText(
        canvas,
        fmt(hVal, 2),
        Offset(left - 4, y),
        scheme.onSurfaceVariant,
        fontSize: 9,
        rightAlign: true,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }

    // 切线延长虚线
    final pMin = toPx(minS, verticalElevationAt(curve: curve, station: minS));
    final pVpi = toPx(curve.vpiStation, curve.vpiElevation);
    final pMax = toPx(maxS, verticalElevationAt(curve: curve, station: maxS));
    final tangentPaint = Paint()
      ..color = scheme.onSurfaceVariant.withValues(alpha: 0.7)
      ..strokeWidth = 1.2;
    _drawDashed(canvas, pMin, pVpi, tangentPaint);
    _drawDashed(canvas, pVpi, pMax, tangentPaint);

    // 抛物线实线
    final curvePath = Path();
    curvePath.moveTo(pMin.dx, pMin.dy);
    final pBvc = toPx(curve.bvcStation, curve.bvcElevation);
    curvePath.lineTo(pBvc.dx, pBvc.dy);
    for (final (s, h) in samples) {
      final pt = toPx(s, h);
      curvePath.lineTo(pt.dx, pt.dy);
    }
    curvePath.lineTo(pMax.dx, pMax.dy);
    canvas.drawPath(
      curvePath,
      Paint()
        ..color = scheme.primary
        ..strokeWidth = 2.4
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );

    // 外距 E 竖线
    final midH = verticalElevationAt(curve: curve, station: curve.vpiStation);
    final pMid = toPx(curve.vpiStation, midH);
    canvas.drawLine(
      pVpi,
      pMid,
      Paint()
        ..color = scheme.tertiary.withValues(alpha: 0.85)
        ..strokeWidth = 1.4,
    );

    // 主点标记
    void dot(Offset o, String label, Color color,
        {Offset offset = const Offset(0, -13)}) {
      canvas.drawCircle(o, 4.5, Paint()..color = scheme.surface);
      canvas.drawCircle(o, 3.2, Paint()..color = color);
      _paintText(
        canvas,
        label,
        o + offset,
        color,
        fontSize: 9.5,
        bold: true,
        center: true,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }

    dot(pBvc, startLabel, scheme.tertiary, offset: const Offset(0, 12));
    dot(pVpi, vpiLabel, scheme.onSurfaceVariant,
        offset: Offset(0, curve.isCrest ? -12 : 12));
    dot(toPx(curve.evcStation, curve.evcElevation), endLabel, scheme.tertiary,
        offset: const Offset(0, 12));

    if (queryStation != null && queryElevation != null) {
      final pq = toPx(queryStation!, queryElevation!);
      dot(pq, 'K${fmt(queryStation!, 1)}', scheme.error,
          offset: const Offset(0, -14));
    }
  }

  @override
  bool shouldRepaint(covariant _VerticalCurvePainter old) =>
      !identical(old, this) &&
      (old.curve != curve ||
          old.queryStation != queryStation ||
          old.queryElevation != queryElevation ||
          old.startLabel != startLabel ||
          old.vpiLabel != vpiLabel ||
          old.endLabel != endLabel ||
          old.scheme != scheme ||
          old.fontFamily != fontFamily);
}

/// 水准路线高程纵断面图 + 各站改正数分配柱图（闭合路线支持一键切换「闭合环示意」）。
class LevelingProfileChart extends StatefulWidget {
  const LevelingProfileChart({
    super.key,
    required this.pointNames,
    required this.heightsM,
    required this.distancesM,
    required this.correctionsMm,
    this.stationDiffsMm = const <double>[],
    this.isClosed,
    this.misclosureMm,
    this.errorStations = const <int>{},
    this.selectedStation,
    this.onStationSelected,
    this.height = 230,
    this.emptyHint,
  });

  final List<String> pointNames;
  final List<double> heightsM;
  final List<double> distancesM;
  final List<double> correctionsMm;
  final List<double> stationDiffsMm;
  final bool? isClosed;
  final double? misclosureMm;
  final Set<int> errorStations;
  final int? selectedStation;
  final ValueChanged<int>? onStationSelected;
  final double height;
  final String? emptyHint;

  @override
  State<LevelingProfileChart> createState() => _LevelingProfileChartState();
}

class _LevelingProfileChartState extends State<LevelingProfileChart> {
  bool _showClosedLoop = false;

  @override
  void didUpdateWidget(covariant LevelingProfileChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isClosed != true && _showClosedLoop) {
      _showClosedLoop = false;
    }
  }

  String _signedMm(double value) =>
      value > 0 ? '+${fmt(value, 1)}' : fmt(value, 1);

  String? _routeSubtitle(BuildContext context) {
    final closed = widget.isClosed;
    if (closed == null) return null;
    final names = widget.pointNames;
    if (closed) {
      final start = names.isNotEmpty ? names.first : 'BM1';
      final String path;
      if (names.length < 2) {
        path = '$start → … → $start';
      } else {
        final last = names.last;
        if (names.length == 2) {
          path = last == start ? '$start → … → $start' : '$start → $last → $start';
        } else if (last == start) {
          path = '$start → … → $start';
        } else {
          path = '$start → … → $last → $start';
        }
      }
      return context.tr('闭合水准路线（{path}）', {'path': path});
    }
    final String path;
    if (names.length < 2) {
      path = '${context.tr('起点')} → … → ${context.tr('终点')}';
    } else if (names.length == 2) {
      path = '${names.first} → ${names.last}';
    } else {
      path = '${names.first} → … → ${names.last}';
    }
    return context.tr('附合水准路线（{path}）', {'path': path});
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasData =
        widget.heightsM.length >= 2 && widget.correctionsMm.isNotEmpty;
    if (!hasData && widget.emptyHint == null) {
      return const SizedBox.shrink();
    }
    final chainages = <double>[0];
    for (var i = 0; i < widget.heightsM.length - 1; i++) {
      final distance =
          i < widget.distancesM.length && widget.distancesM[i] > 0
              ? widget.distancesM[i]
              : 1.0;
      chainages.add(chainages.last + distance);
    }
    final isClosed = widget.isClosed;
    final subtitle = _routeSubtitle(context);
    final showLoopView = isClosed == true && _showClosedLoop;
    final startName =
        widget.pointNames.isNotEmpty ? widget.pointNames.first : 'BM1';
    final endName = widget.pointNames.length >= 2
        ? widget.pointNames.last
        : context.tr('终点');
    final startDatumLabel = hasData && isClosed != null
        ? context.tr('{name} 起算 = {h} m', {
            'name': startName,
            'h': fmt(widget.heightsM.first, 3),
          })
        : null;
    final endDatumLabel = hasData && isClosed == false
        ? context.tr('{name} 终测 = {h} m', {
            'name': endName,
            'h': fmt(widget.heightsM.last, 3),
          })
        : null;
    final closureTag =
        isClosed == true ? '${context.tr('闭合')}→$startName' : null;
    final closureReturnLabel = isClosed == true
        ? widget.misclosureMm != null
            ? '${context.tr('闭合')}→$startName · fh = ${_signedMm(widget.misclosureMm!)} mm'
            : '${context.tr('闭合')}→$startName'
        : null;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      padding: const EdgeInsets.all(Insets.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr(showLoopView
                        ? '闭合水准路线示意图'
                        : '水准高程纵断面与改正数分配'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      key: const ValueKey('leveling-chart-subtitle'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isClosed == true
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
              if (isClosed == true)
                SurveySegmentedControl<bool>(
                  key: const ValueKey('leveling-chart-view-mode'),
                  alwaysSlide: true,
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: LocalText('纵断面')),
                    ButtonSegment(value: true, label: LocalText('闭合环示意')),
                  ],
                  selected: {_showClosedLoop},
                  onSelectionChanged: (v) =>
                      setState(() => _showClosedLoop = v.first),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _LegendDot(
                color: scheme.primary,
                label: showLoopView ? '测站观测边' : '高程断面 (m)',
              ),
              _LegendDot(
                color: scheme.tertiary,
                label: showLoopView ? '闭合回起点' : '站改正数 (mm)',
              ),
              if (widget.errorStations.isNotEmpty)
                _LegendDot(color: scheme.error, label: '检核超限站'),
            ],
          ),
          const SizedBox(height: Insets.s),
          SizedBox(
            height: showLoopView ? math.max(widget.height, 260) : widget.height,
            child: DeferredTransitionChild(
              fadeIn: true,
              placeholder: const ChartLoadingPlaceholder(),
              child: !hasData
                  ? Center(
                      child: Text(context.tr(widget.emptyHint!),
                          textAlign: TextAlign.center))
                  : LayoutBuilder(builder: (context, constraints) {
                      if (showLoopView) {
                        final loopPainter = _LevelingClosedLoopPainter(
                          pointNames: widget.pointNames,
                          heightsM: widget.heightsM,
                          stationDiffsMm: widget.stationDiffsMm,
                          correctionsMm: widget.correctionsMm,
                          misclosureMm: widget.misclosureMm,
                          errorStations: widget.errorStations,
                          selectedStation: widget.selectedStation,
                          centerTitle: context.tr('闭合环'),
                          stationUnit: context.tr('站'),
                          closureLabel: closureTag ?? context.tr('闭合'),
                          scheme: scheme,
                          fontFamily:
                              DefaultTextStyle.of(context).style.fontFamily,
                          fontFamilyFallback: DefaultTextStyle.of(context)
                              .style
                              .fontFamilyFallback,
                        );
                        return GestureDetector(
                          key: const ValueKey('leveling-closed-loop-canvas'),
                          behavior: HitTestBehavior.opaque,
                          onTapUp: widget.onStationSelected == null
                              ? null
                              : (event) {
                                  final hit = loopPainter.stationAt(
                                    event.localPosition,
                                    Size(
                                      constraints.maxWidth,
                                      constraints.maxHeight,
                                    ),
                                  );
                                  if (hit != null) {
                                    widget.onStationSelected!(hit);
                                  }
                                },
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: loopPainter,
                              child: const SizedBox.expand(),
                            ),
                          ),
                        );
                      }
                      final painter = _LevelingProfilePainter(
                        pointNames: widget.pointNames,
                        heightsM: widget.heightsM,
                        chainages: chainages,
                        correctionsMm: widget.correctionsMm,
                        isClosed: isClosed,
                        misclosureMm: widget.misclosureMm,
                        startDatumLabel: startDatumLabel,
                        endDatumLabel: endDatumLabel,
                        closedWord: context.tr('闭合'),
                        closureTag: closureTag,
                        closureReturnLabel: closureReturnLabel,
                        errorStations: widget.errorStations,
                        selectedStation: widget.selectedStation,
                        correctionLabel: context.tr('改正(mm)'),
                        scheme: scheme,
                        fontFamily:
                            DefaultTextStyle.of(context).style.fontFamily,
                        fontFamilyFallback: DefaultTextStyle.of(context)
                            .style
                            .fontFamilyFallback,
                      );
                      return GestureDetector(
                        key: const ValueKey('leveling-profile-canvas'),
                        behavior: HitTestBehavior.opaque,
                        onTapUp: widget.onStationSelected == null
                            ? null
                            : (event) {
                                final x = painter.chainageAt(
                                    event.localPosition.dx,
                                    constraints.maxWidth);
                                if (x == null) return;
                                var station = 0;
                                while (station < chainages.length - 2 &&
                                    x > chainages[station + 1]) {
                                  station++;
                                }
                                widget.onStationSelected!(station);
                              },
                        child: RepaintBoundary(
                          child: CustomPaint(
                              painter: painter, child: const SizedBox.expand()),
                        ),
                      );
                    }),
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelingProfilePainter extends CustomPainter {
  _LevelingProfilePainter({
    required this.pointNames,
    required this.heightsM,
    required this.chainages,
    required this.correctionsMm,
    required this.isClosed,
    required this.misclosureMm,
    required this.startDatumLabel,
    required this.endDatumLabel,
    required this.closedWord,
    required this.closureTag,
    required this.closureReturnLabel,
    required this.errorStations,
    required this.selectedStation,
    required this.correctionLabel,
    required this.scheme,
    this.fontFamily,
    this.fontFamilyFallback,
  });

  final List<String> pointNames;
  final List<double> heightsM;
  final List<double> chainages;
  final List<double> correctionsMm;
  final bool? isClosed;
  final double? misclosureMm;
  final String? startDatumLabel;
  final String? endDatumLabel;
  final String closedWord;
  final String? closureTag;
  final String? closureReturnLabel;
  final Set<int> errorStations;
  final int? selectedStation;
  final String correctionLabel;
  final ColorScheme scheme;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  static const _left = 46.0;
  static const _right = 22.0;

  double? chainageAt(double x, double width) {
    final span = math.max(10.0, width - _left - _right);
    if (x < _left || x > _left + span) return null;
    return (x - _left) / span * chainages.last;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const left = _left;
    const right = _right;
    const top = 20.0;
    const bottom = 22.0;
    final gap = isClosed == true ? 28.0 : 24.0;
    final plotW = math.max(10.0, size.width - left - right);
    final totalH = math.max(40.0, size.height - top - bottom - gap);
    final profileH = totalH * 0.64;
    final barH = totalH * 0.36;
    final barTop = top + profileH + gap;
    final canvasBounds = Rect.fromLTWH(2, 2, math.max(4, size.width - 4),
        math.max(4, size.height - 4));

    final xs = chainages;
    final maxX = xs.last;

    var minH = heightsM.reduce(math.min);
    var maxH = heightsM.reduce(math.max);
    final spanH = math.max(0.05, maxH - minH);
    minH -= spanH * 0.25;
    maxH += spanH * 0.25;

    Offset toPx(int i) => Offset(
          left + (xs[i] / maxX) * plotW,
          top + profileH - ((heightsM[i] - minH) / (maxH - minH)) * profileH,
        );

    final gridPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.32)
      ..strokeWidth = 1;
    final selected = selectedStation;
    if (selected != null && selected >= 0 && selected + 1 < heightsM.length) {
      final a = toPx(selected).dx;
      final b = toPx(selected + 1).dx;
      canvas.drawRect(
        Rect.fromLTRB(a, top, b, barTop + barH),
        Paint()..color = scheme.primary.withValues(alpha: 0.10),
      );
    }
    canvas.drawLine(
      Offset(left, top + profileH),
      Offset(left + plotW, top + profileH),
      gridPaint,
    );
    _paintText(
      canvas,
      fmt(maxH, 2),
      const Offset(left - 4, top),
      scheme.onSurfaceVariant,
      fontSize: 9,
      rightAlign: true,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );
    _paintText(
      canvas,
      fmt(minH, 2),
      Offset(left - 4, top + profileH),
      scheme.onSurfaceVariant,
      fontSize: 9,
      rightAlign: true,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );

    // 起算高程基准虚线（闭合环 / 附合均绘制）与附合终测高程基准虚线
    // 基准标注重叠防护：站点名标在点位上方，基准线标注放在虚线下方（贴底时整体上移避让）
    final startPt = toPx(0);
    final endPt = toPx(heightsM.length - 1);
    final startDatumBelow = startPt.dy + 15 <= top + profileH - 2;
    if (startDatumLabel != null) {
      final datumPaint = Paint()
        ..color = scheme.tertiary.withValues(alpha: 0.72)
        ..strokeWidth = 1.2;
      _drawDashed(
        canvas,
        Offset(left, startPt.dy),
        Offset(left + plotW, startPt.dy),
        datumPaint,
      );
      final labelY = startDatumBelow ? startPt.dy + 3 : startPt.dy - 11;
      _paintText(
        canvas,
        startDatumLabel!,
        Offset(left + 4, labelY),
        scheme.tertiary,
        fontSize: 8.5,
        bold: true,
        clampTo: canvasBounds,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }
    final endDatumBelow = endPt.dy + 15 <= top + profileH - 2;
    if (isClosed == false && endDatumLabel != null) {
      final endDatumPaint = Paint()
        ..color = scheme.secondary.withValues(alpha: 0.72)
        ..strokeWidth = 1.2;
      if ((endPt.dy - startPt.dy).abs() > 2.0) {
        _drawDashed(
          canvas,
          Offset(left, endPt.dy),
          Offset(left + plotW, endPt.dy),
          endDatumPaint,
        );
      }
      var labelY = endDatumBelow ? endPt.dy + 8 : endPt.dy - 8;
      if ((endPt.dy - startPt.dy).abs() < 12 && plotW < 210) {
        labelY += endDatumBelow ? 10 : -10;
      }
      _paintText(
        canvas,
        endDatumLabel!,
        Offset(left + plotW - 4, labelY),
        scheme.secondary,
        fontSize: 8.5,
        bold: true,
        rightAlign: true,
        clampTo: canvasBounds,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }

    // 填充折线底色
    final fillPath = Path()..moveTo(left, top + profileH);
    for (var i = 0; i < heightsM.length; i++) {
      final pt = toPx(i);
      fillPath.lineTo(pt.dx, pt.dy);
    }
    fillPath.lineTo(endPt.dx, top + profileH);
    fillPath.close();
    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            scheme.primary.withValues(alpha: 0.24),
            scheme.primary.withValues(alpha: 0.02),
          ],
        ).createShader(Rect.fromLTWH(left, top, plotW, profileH)),
    );

    // 逐段连线（超限测站段标红）
    for (var i = 0; i + 1 < heightsM.length; i++) {
      final a = toPx(i);
      final b = toPx(i + 1);
      final isErr = errorStations.contains(i);
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = isErr ? scheme.error : scheme.primary
          ..strokeWidth = isErr ? 2.6 : 2.0
          ..strokeCap = StrokeCap.round,
      );
    }

    // 闭合环模式：从末站绘制闭合回起点的虚线指示与闭合差 fh
    if (isClosed == true && heightsM.length >= 2) {
      final returnY = top + profileH - 2;
      final closePaint = Paint()
        ..color = scheme.tertiary.withValues(alpha: 0.85)
        ..strokeWidth = 1.4;
      _drawDashed(canvas, endPt, Offset(endPt.dx, returnY), closePaint);
      _drawDashed(
        canvas,
        Offset(endPt.dx, returnY),
        Offset(startPt.dx, returnY),
        closePaint,
      );
      _drawDashed(canvas, Offset(startPt.dx, returnY), startPt, closePaint);
      // 回到起点的小箭头
      final arrowTip = startPt + const Offset(0, 5);
      final arrowPath = Path()
        ..moveTo(arrowTip.dx, arrowTip.dy)
        ..lineTo(arrowTip.dx - 3.5, arrowTip.dy + 6)
        ..lineTo(arrowTip.dx + 3.5, arrowTip.dy + 6)
        ..close();
      canvas.drawPath(arrowPath, Paint()..color = scheme.tertiary);
      if (closureReturnLabel != null) {
        _paintText(
          canvas,
          closureReturnLabel!,
          Offset(left + plotW / 2, top + profileH + 9),
          scheme.tertiary,
          fontSize: 8.5,
          bold: true,
          center: true,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );
      }
    }

    // 站点圆点与点号
    final startPointName = pointNames.isNotEmpty ? pointNames.first : 'BM1';
    for (var i = 0; i < heightsM.length; i++) {
      final pt = toPx(i);
      final isErr =
          errorStations.contains(i) || (i > 0 && errorStations.contains(i - 1));
      final dotColor = isErr ? scheme.error : scheme.primary;
      canvas.drawCircle(pt, 4.2, Paint()..color = scheme.surface);
      canvas.drawCircle(pt, 3.0, Paint()..color = dotColor);
      if (heightsM.length <= 12 || i == 0 || i == heightsM.length - 1) {
        final rawName = i < pointNames.length ? pointNames[i] : 'P$i';
        final isLastClosed = isClosed == true &&
            i == heightsM.length - 1 &&
            i > 0 &&
            closureTag != null;
        final label = isLastClosed
            ? (rawName == startPointName
                ? '$rawName ($closedWord) (${fmt(heightsM[i], 3)})'
                : '$rawName ($closureTag) (${fmt(heightsM[i], 3)})')
            : '$rawName (${fmt(heightsM[i], 3)})';
        final isLast = i == heightsM.length - 1;
        final isFirst = i == 0;
        final startOffsetY = startDatumLabel != null && !startDatumBelow
            ? -22.0
            : -14.0;
        final endOffsetY =
            isClosed == false && endDatumLabel != null && !endDatumBelow
                ? -21.0
                : -13.0;
        _paintText(
          canvas,
          label,
          isLast
              ? pt + Offset(-4, endOffsetY)
              : isFirst
                  ? pt + Offset(4, startOffsetY)
                  : pt + const Offset(0, -12),
          isLastClosed ? scheme.tertiary : scheme.onSurface,
          fontSize: 8.5,
          bold: isLastClosed || isFirst,
          center: !isLast && !isFirst,
          rightAlign: isLast,
          clampTo: canvasBounds,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );
      }
    }

    // 下半区：各站改正数双向柱图（mm）
    final barZeroY = barTop + barH / 2;
    canvas.drawLine(
      Offset(left, barZeroY),
      Offset(left + plotW, barZeroY),
      gridPaint,
    );
    _paintText(
      canvas,
      correctionLabel,
      Offset(left - 4, barZeroY),
      scheme.onSurfaceVariant,
      fontSize: 8.5,
      rightAlign: true,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );

    final maxAbsCorr =
        correctionsMm.map((v) => v.abs()).fold<double>(0.1, math.max);
    for (var i = 0; i < correctionsMm.length; i++) {
      final x0 = left + (xs[i] / maxX) * plotW;
      final x1 =
          i + 1 < xs.length ? left + (xs[i + 1] / maxX) * plotW : left + plotW;
      final cx = (x0 + x1) / 2;
      final w = math.min(22.0, math.max(6.0, (x1 - x0) * 0.45));
      final v = correctionsMm[i];
      final h = (v.abs() / maxAbsCorr) * (barH / 2 - 4);
      final rect = v >= 0
          ? Rect.fromLTWH(cx - w / 2, barZeroY - h, w, math.max(2.0, h))
          : Rect.fromLTWH(cx - w / 2, barZeroY, w, math.max(2.0, h));
      final col = errorStations.contains(i)
          ? scheme.error
          : (v >= 0 ? scheme.tertiary : scheme.primary);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        Paint()..color = col.withValues(alpha: 0.78),
      );
      if (correctionsMm.length <= 10) {
        _paintText(
          canvas,
          v > 0 ? '+${fmt(v, 1)}' : fmt(v, 1),
          Offset(cx, v >= 0 ? barZeroY - h - 8 : barZeroY + h + 8),
          scheme.onSurfaceVariant,
          fontSize: 8.5,
          center: true,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LevelingProfilePainter old) =>
      !identical(old, this) &&
      (!_chartListEq(old.pointNames, pointNames) ||
          !_chartListEq(old.heightsM, heightsM) ||
          !_chartListEq(old.correctionsMm, correctionsMm) ||
          old.isClosed != isClosed ||
          old.misclosureMm != misclosureMm ||
          old.startDatumLabel != startDatumLabel ||
          old.endDatumLabel != endDatumLabel ||
          old.closedWord != closedWord ||
          old.closureTag != closureTag ||
          old.closureReturnLabel != closureReturnLabel ||
          old.selectedStation != selectedStation ||
          !_chartListEq(old.chainages, chainages) ||
          old.correctionLabel != correctionLabel ||
          !_chartSetEq(old.errorStations, errorStations) ||
          old.scheme != scheme ||
          old.fontFamily != fontFamily);
}

/// 闭合水准环多边形示意图：绘制 `BM1 → P1 → … → Pn → BM1`，边上标高差与改正数，节点标平差高程。
class _LevelingClosedLoopPainter extends CustomPainter {
  _LevelingClosedLoopPainter({
    required this.pointNames,
    required this.heightsM,
    required this.stationDiffsMm,
    required this.correctionsMm,
    required this.misclosureMm,
    required this.errorStations,
    required this.selectedStation,
    required this.centerTitle,
    required this.stationUnit,
    required this.closureLabel,
    required this.scheme,
    this.fontFamily,
    this.fontFamilyFallback,
  });

  final List<String> pointNames;
  final List<double> heightsM;
  final List<double> stationDiffsMm;
  final List<double> correctionsMm;
  final double? misclosureMm;
  final Set<int> errorStations;
  final int? selectedStation;
  final String centerTitle;
  final String stationUnit;
  final String closureLabel;
  final ColorScheme scheme;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  bool get _lastMatchesStart =>
      pointNames.length >= 3 && pointNames.last == pointNames.first;

  int get _nodeCount =>
      _lastMatchesStart ? heightsM.length - 1 : heightsM.length;

  List<Offset> _computeNodes(Size size) {
    final count = _nodeCount;
    final center = Offset(size.width / 2, size.height / 2);
    final rx = math.max(36.0, math.min(size.width * 0.32, size.width / 2 - 58));
    final ry =
        math.max(34.0, math.min(size.height * 0.30, size.height / 2 - 36));
    if (count == 2) {
      return [
        Offset(center.dx - rx * 0.85, center.dy),
        Offset(center.dx + rx * 0.85, center.dy),
      ];
    }
    return [
      for (var i = 0; i < count; i++)
        Offset(
          center.dx + rx * math.cos(-math.pi / 2 + 2 * math.pi * i / count),
          center.dy + ry * math.sin(-math.pi / 2 + 2 * math.pi * i / count),
        ),
    ];
  }

  double _twoNodeArcOffset(Size size) {
    final ry =
        math.max(34.0, math.min(size.height * 0.30, size.height / 2 - 36));
    return math.max(44.0, ry * 1.15);
  }

  static Offset _quadPoint(Offset a, Offset ctrl, Offset b, double t) {
    final u = 1.0 - t;
    return Offset(
      u * u * a.dx + 2 * u * t * ctrl.dx + t * t * b.dx,
      u * u * a.dy + 2 * u * t * ctrl.dy + t * t * b.dy,
    );
  }

  static Offset _quadTangent(Offset a, Offset ctrl, Offset b, double t) {
    return Offset(
      2 * (1 - t) * (ctrl.dx - a.dx) + 2 * t * (b.dx - ctrl.dx),
      2 * (1 - t) * (ctrl.dy - a.dy) + 2 * t * (b.dy - ctrl.dy),
    );
  }

  static double _pointToQuadDistance(
      Offset p, Offset a, Offset ctrl, Offset b) {
    var best = double.infinity;
    var prev = a;
    const steps = 10;
    for (var s = 1; s <= steps; s++) {
      final cur = _quadPoint(a, ctrl, b, s / steps);
      final d = _pointToSegmentDistance(p, prev, cur);
      if (d < best) best = d;
      prev = cur;
    }
    return best;
  }

  void _drawDashedQuad(
      Canvas canvas, Offset a, Offset ctrl, Offset b, Paint paint) {
    const steps = 16;
    var prev = a;
    for (var s = 1; s <= steps; s++) {
      final cur = _quadPoint(a, ctrl, b, s / steps);
      if (s.isOdd) {
        canvas.drawLine(prev, cur, paint);
      }
      prev = cur;
    }
  }

  void _drawArrowAt(Canvas canvas, Offset tip, Offset tangent, Color color) {
    final len = tangent.distance;
    if (len < 1e-3) return;
    final dir = tangent / len;
    final perp = Offset(-dir.dy, dir.dx);
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - dir.dx * 7 + perp.dx * 3.5,
          tip.dy - dir.dy * 7 + perp.dy * 3.5)
      ..lineTo(tip.dx - dir.dx * 7 - perp.dx * 3.5,
          tip.dy - dir.dy * 7 - perp.dy * 3.5)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  int? stationAt(Offset pos, Size size) {
    final nodes = _computeNodes(size);
    final center = Offset(size.width / 2, size.height / 2);
    final stationCount = heightsM.length - 1;
    var bestIndex = -1;
    var bestDist = 26.0;
    if (nodes.length == 2) {
      final arcOffset = _twoNodeArcOffset(size);
      for (var i = 0; i < stationCount; i++) {
        final a = nodes[i % 2];
        final b = nodes[(i + 1) % 2];
        final ctrl = Offset(
          center.dx,
          center.dy + (i == 0 ? -arcOffset : arcOffset),
        );
        final d = _pointToQuadDistance(pos, a, ctrl, b);
        if (d < bestDist) {
          bestDist = d;
          bestIndex = i;
        }
      }
      return bestIndex >= 0 ? bestIndex : null;
    }
    for (var i = 0; i < stationCount; i++) {
      final a = nodes[i];
      final b = nodes[(i + 1) % nodes.length];
      final d = _pointToSegmentDistance(pos, a, b);
      if (d < bestDist) {
        bestDist = d;
        bestIndex = i;
      }
    }
    return bestIndex >= 0 ? bestIndex : null;
  }

  static double _pointToSegmentDistance(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 < 1e-6) return (p - a).distance;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  void _drawArrowHead(Canvas canvas, Offset from, Offset to, Color color) {
    final vec = to - from;
    final len = vec.distance;
    if (len < 16) return;
    final dir = vec / len;
    final tip = Offset.lerp(from, to, 0.62)!;
    final perp = Offset(-dir.dy, dir.dx);
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - dir.dx * 7 + perp.dx * 3.5,
          tip.dy - dir.dy * 7 + perp.dy * 3.5)
      ..lineTo(tip.dx - dir.dx * 7 - perp.dx * 3.5,
          tip.dy - dir.dy * 7 - perp.dy * 3.5)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  String _signed(double v) => v > 0 ? '+${fmt(v, 1)}' : fmt(v, 1);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || heightsM.length < 2) return;
    final nodes = _computeNodes(size);
    final center = Offset(size.width / 2, size.height / 2);
    final stationCount = heightsM.length - 1;
    final bounds = Rect.fromLTWH(
        4, 4, math.max(8, size.width - 8), math.max(8, size.height - 8));
    final compactEdges = stationCount >= 7 || size.width < 330;
    final edgeFontSize = compactEdges ? 7.8 : 8.5;
    final twoNodeArc = nodes.length == 2 ? _twoNodeArcOffset(size) : 0.0;

    // 1. 绘制各测站有向边（边上标注高差与改正数；2 节点闭环用上下弧线避免共线重叠）
    for (var i = 0; i < stationCount; i++) {
      final a = nodes[i % nodes.length];
      final b = nodes[(i + 1) % nodes.length];
      final isErr = errorStations.contains(i);
      final isSel = selectedStation == i;
      final edgeColor = isErr
          ? scheme.error
          : isSel
              ? scheme.secondary
              : scheme.primary;
      final edgePaint = Paint()
        ..color = edgeColor
        ..strokeWidth = isSel ? 3.2 : (isErr ? 2.6 : 2.0)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;

      final Offset labelPos;
      if (nodes.length == 2) {
        final ctrl = Offset(
          center.dx,
          center.dy + (i == 0 ? -twoNodeArc : twoNodeArc),
        );
        final path = Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(ctrl.dx, ctrl.dy, b.dx, b.dy);
        canvas.drawPath(path, edgePaint);
        _drawArrowAt(
          canvas,
          _quadPoint(a, ctrl, b, 0.56),
          _quadTangent(a, ctrl, b, 0.56),
          edgeColor,
        );
        final apex = _quadPoint(a, ctrl, b, 0.5);
        labelPos = apex + Offset(0, i == 0 ? -13 : 13);
      } else {
        canvas.drawLine(a, b, edgePaint);
        _drawArrowHead(canvas, a, b, edgeColor);
        final mid = Offset.lerp(a, b, 0.5)!;
        final outVec = mid - center;
        final outLen = outVec.distance;
        final outDir =
            outLen > 1 ? outVec / outLen : const Offset(0, -1);
        labelPos = mid + outDir * (compactEdges ? 11 : 14);
      }

      final hasDiff = i < stationDiffsMm.length;
      final hasCorr = i < correctionsMm.length;
      final edgeText = hasDiff && hasCorr
          ? (compactEdges
              ? '${_signed(stationDiffsMm[i])}/${_signed(correctionsMm[i])}'
              : 'h ${_signed(stationDiffsMm[i])} / v ${_signed(correctionsMm[i])}')
          : hasCorr
              ? 'v ${_signed(correctionsMm[i])} mm'
              : '';
      if (edgeText.isNotEmpty) {
        _paintText(
          canvas,
          edgeText,
          labelPos,
          isErr ? scheme.error : scheme.onSurfaceVariant,
          fontSize: edgeFontSize,
          bold: isSel,
          center: true,
          clampTo: bounds,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );
      }
    }

    // 2. 若末站名与起点不同，绘出末站闭合回起点的虚线闭合边
    if (!_lastMatchesStart && nodes.length >= 2) {
      final from = nodes.last;
      final to = nodes.first;
      final closePaint = Paint()
        ..color = scheme.tertiary
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round;
      if (nodes.length == 2) {
        final ctrl = Offset(center.dx, center.dy + twoNodeArc);
        _drawDashedQuad(canvas, from, ctrl, to, closePaint);
        _drawArrowAt(
          canvas,
          _quadPoint(from, ctrl, to, 0.56),
          _quadTangent(from, ctrl, to, 0.56),
          scheme.tertiary,
        );
        final apex = _quadPoint(from, ctrl, to, 0.5);
        _paintText(
          canvas,
          closureLabel,
          apex + const Offset(0, 13),
          scheme.tertiary,
          fontSize: edgeFontSize,
          bold: true,
          center: true,
          clampTo: bounds,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );
      } else {
        _drawDashed(canvas, from, to, closePaint);
        _drawArrowHead(canvas, from, to, scheme.tertiary);
        final mid = Offset.lerp(from, to, 0.5)!;
        final outVec = mid - center;
        final outDir = outVec.distance > 1
            ? outVec / outVec.distance
            : const Offset(-1, 0);
        _paintText(
          canvas,
          closureLabel,
          mid + outDir * (compactEdges ? 11 : 14),
          scheme.tertiary,
          fontSize: edgeFontSize,
          bold: true,
          center: true,
          clampTo: bounds,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );
      }
    }

    // 3. 节点圆点 + 点名与平差高程
    for (var i = 0; i < nodes.length; i++) {
      final pt = nodes[i];
      final isStart = i == 0;
      final isErr =
          errorStations.contains(i) || (i > 0 && errorStations.contains(i - 1));
      final dotColor = isStart
          ? scheme.tertiary
          : isErr
              ? scheme.error
              : scheme.primary;
      canvas.drawCircle(pt, isStart ? 6.5 : 5.0, Paint()..color = scheme.surface);
      canvas.drawCircle(pt, isStart ? 4.8 : 3.6, Paint()..color = dotColor);

      final name = i < pointNames.length ? pointNames[i] : 'P$i';
      final elev = fmt(heightsM[i], 3);
      final outVec = pt - center;
      final outDir = outVec.distance > 1
          ? outVec / outVec.distance
          : const Offset(0, -1);
      final labelOffset = nodes.length == 2
          ? Offset(i == 0 ? -24 : 24, 0)
          : Offset(outDir.dx * 22, outDir.dy * 18);
      _paintText(
        canvas,
        '$name\n$elev m',
        pt + labelOffset,
        isStart ? scheme.tertiary : scheme.onSurface,
        fontSize: compactEdges ? 8.2 : 8.8,
        bold: isStart,
        center: true,
        clampTo: bounds,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }

    // 4. 闭合环中心摘要（路线类型 + 站数 + 闭合差 fh）
    final summaryLines = <String>[
      '$centerTitle · $stationCount $stationUnit',
      if (misclosureMm != null) 'fh = ${_signed(misclosureMm!)} mm',
    ];
    _paintText(
      canvas,
      summaryLines.join('\n'),
      center,
      scheme.onSurface,
      fontSize: 9.5,
      bold: true,
      center: true,
      clampTo: bounds,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );
  }

  @override
  bool shouldRepaint(covariant _LevelingClosedLoopPainter old) =>
      !identical(old, this) &&
      (!_chartListEq(old.pointNames, pointNames) ||
          !_chartListEq(old.heightsM, heightsM) ||
          !_chartListEq(old.stationDiffsMm, stationDiffsMm) ||
          !_chartListEq(old.correctionsMm, correctionsMm) ||
          old.misclosureMm != misclosureMm ||
          old.selectedStation != selectedStation ||
          old.centerTitle != centerTitle ||
          old.stationUnit != stationUnit ||
          old.closureLabel != closureLabel ||
          !_chartSetEq(old.errorStations, errorStations) ||
          old.scheme != scheme ||
          old.fontFamily != fontFamily);
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          context.tr(label),
          style: TextStyle(
            fontSize: 10.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _LegendLine extends StatelessWidget {
  const _LegendLine({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 12, height: 2, color: color),
        const SizedBox(width: 4),
        Text(
          context.tr(label),
          style: TextStyle(
            fontSize: 10.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

void _drawDashed(Canvas canvas, Offset a, Offset b, Paint paint) {
  const dash = 5.0;
  const gap = 4.0;
  final total = (b - a).distance;
  if (total <= 0) return;
  final dir = (b - a) / total;
  var travelled = 0.0;
  while (travelled < total) {
    final end = math.min(travelled + dash, total);
    canvas.drawLine(a + dir * travelled, a + dir * end, paint);
    travelled = end + gap;
  }
}

void _paintText(
  Canvas canvas,
  String text,
  Offset at,
  Color color, {
  double fontSize = 10,
  bool bold = false,
  bool center = false,
  bool rightAlign = false,
  Rect? clampTo,
  String? fontFamily,
  List<String>? fontFamilyFallback,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        height: 1.1,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: center ? TextAlign.center : TextAlign.left,
  )..layout();
  var origin = center
      ? at - Offset(painter.width / 2, painter.height / 2)
      : rightAlign
          ? at - Offset(painter.width, painter.height / 2)
          : at;
  if (clampTo != null) {
    final maxX = math.max(clampTo.left, clampTo.right - painter.width);
    final maxY = math.max(clampTo.top, clampTo.bottom - painter.height);
    origin = Offset(
      origin.dx.clamp(clampTo.left, maxX),
      origin.dy.clamp(clampTo.top, maxY),
    );
  }
  painter.paint(canvas, origin);
}
