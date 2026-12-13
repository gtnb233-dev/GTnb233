import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';
import 'compact_controls.dart';
import 'haptics.dart';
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

/// 统一实时交互坐标轴视口（对齐 LivePlot 交互语法）：
/// 支持鼠标滚轮/双指缩放、拖拽平移、双击复位、悬停/点击十字游标读数 HUD 及右下角缩放控制条。
class InteractiveAxisViewport extends StatefulWidget {
  const InteractiveAxisViewport({
    super.key,
    required this.child,
    this.canvasKey,
    this.readoutBuilder,
    this.onCanvasTap,
    this.minScale = 1.0,
    this.maxScale = 5.0,
    this.showZoomControls = true,
  });

  final Widget child;
  final Key? canvasKey;
  final String? Function(Offset canvasPos, Size size)? readoutBuilder;
  final void Function(Offset canvasPos, Size size)? onCanvasTap;
  final double minScale;
  final double maxScale;
  final bool showZoomControls;

  @override
  State<InteractiveAxisViewport> createState() =>
      _InteractiveAxisViewportState();
}

class _InteractiveAxisViewportState extends State<InteractiveAxisViewport> {
  double _scale = 1.0;
  Offset _offset = Offset.zero;
  double _startScale = 1.0;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;
  Offset? _pointerViewportPos;
  Offset? _pointerCanvasPos;
  Size _viewportSize = Size.zero;
  DateTime? _lastTapTime;
  Offset? _lastTapPos;

  bool get _isTransformed =>
      _scale > 1.01 || _offset.dx.abs() > 0.5 || _offset.dy.abs() > 0.5;

  Offset _clampOffset(Offset raw, double scale, Size size) {
    if (size.isEmpty || scale <= 1.0) return Offset.zero;
    final minX = size.width * (1.0 - scale);
    final minY = size.height * (1.0 - scale);
    return Offset(
      raw.dx.clamp(minX, 0.0).toDouble(),
      raw.dy.clamp(minY, 0.0).toDouble(),
    );
  }

  void _zoomAround(double factor, Offset focal, Size size) {
    final nextScale =
        (_scale * factor).clamp(widget.minScale, widget.maxScale).toDouble();
    final canvasFocal = (focal - _offset) / _scale;
    final rawOffset = focal - canvasFocal * nextScale;
    setState(() {
      _scale = nextScale;
      _offset = _clampOffset(rawOffset, nextScale, size);
      if (_pointerViewportPos != null) {
        _pointerCanvasPos = (_pointerViewportPos! - _offset) / _scale;
      }
    });
  }

  void _resetView() {
    setState(() {
      _scale = 1.0;
      _offset = Offset.zero;
      _pointerViewportPos = null;
      _pointerCanvasPos = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        _viewportSize = size;
        final readout = (_pointerCanvasPos != null &&
                widget.readoutBuilder != null &&
                !size.isEmpty)
            ? widget.readoutBuilder!(_pointerCanvasPos!, size)
            : null;
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    final factor = event.scrollDelta.dy < 0 ? 1.18 : 1 / 1.18;
                    _zoomAround(factor, event.localPosition, size);
                  }
                },
                child: MouseRegion(
                  onHover: (event) {
                    setState(() {
                      _pointerViewportPos = event.localPosition;
                      _pointerCanvasPos =
                          (event.localPosition - _offset) / _scale;
                    });
                  },
                  onExit: (_) {
                    if (_pointerViewportPos != null) {
                      setState(() {
                        _pointerViewportPos = null;
                        _pointerCanvasPos = null;
                      });
                    }
                  },
                  child: GestureDetector(
                    key: widget.canvasKey,
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) {
                      final now = DateTime.now();
                      final isDoubleTap = _lastTapTime != null &&
                          _lastTapPos != null &&
                          now.difference(_lastTapTime!).inMilliseconds < 280 &&
                          (details.localPosition - _lastTapPos!).distance < 20;
                      _lastTapTime = isDoubleTap ? null : now;
                      _lastTapPos = isDoubleTap ? null : details.localPosition;
                      if (isDoubleTap && _isTransformed) {
                        _resetView();
                        return;
                      }
                      final canvasPos =
                          (details.localPosition - _offset) / _scale;
                      setState(() {
                        _pointerViewportPos = details.localPosition;
                        _pointerCanvasPos = canvasPos;
                      });
                      widget.onCanvasTap?.call(canvasPos, size);
                    },
                    onScaleStart: (details) {
                      _startScale = _scale;
                      _startOffset = _offset;
                      _startFocal = details.localFocalPoint;
                    },
                    onScaleUpdate: (details) {
                      final nextScale = (_startScale * details.scale)
                          .clamp(widget.minScale, widget.maxScale)
                          .toDouble();
                      final canvasFocal =
                          (_startFocal - _startOffset) / _startScale;
                      final rawOffset =
                          details.localFocalPoint - canvasFocal * nextScale;
                      setState(() {
                        _scale = nextScale;
                        _offset = _clampOffset(rawOffset, nextScale, size);
                      });
                    },
                    child: Transform.translate(
                      offset: _offset,
                      child: Transform.scale(
                        scale: _scale,
                        alignment: Alignment.topLeft,
                        child: widget.child,
                      ),
                    ),
                  ),
                ),
              ),
              if (_pointerViewportPos != null)
                IgnorePointer(
                  child: CustomPaint(
                    painter: _CrosshairPainter(
                      pos: _pointerViewportPos!,
                      color: scheme.primary.withValues(alpha: 0.45),
                    ),
                  ),
                ),
              if (readout != null && readout.isNotEmpty)
                Positioned(
                  left: 6,
                  top: 4,
                  child: IgnorePointer(
                    child: Container(
                      key: const ValueKey('chart-coord-hud'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: (isDark
                                ? const Color(0xFF141517)
                                : const Color(0xFFFFFFFF))
                            .withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: scheme.outlineVariant.withValues(alpha: 0.55),
                          width: 0.7,
                        ),
                      ),
                      child: Text(
                        readout,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          fontFamily: kSurveyMono,
                          fontFamilyFallback: const ['Noto Sans SC'],
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              if (widget.showZoomControls)
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: ExcludeFocusTraversal(
                    child: Material(
                      color: Colors.transparent,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: (isDark
                                  ? const Color(0xFF1C1C1E)
                                  : const Color(0xFFFFFFFF))
                              .withValues(alpha: 0.86),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color:
                                scheme.outlineVariant.withValues(alpha: 0.55),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ChartMiniIconBtn(
                              key: const ValueKey('chart-zoom-in'),
                              icon: Icons.add_rounded,
                              tooltip: context.tr('放大'),
                              onTap: () => _zoomAround(
                                1.35,
                                Offset(
                                  _viewportSize.width / 2,
                                  _viewportSize.height / 2,
                                ),
                                _viewportSize,
                              ),
                            ),
                            _ChartMiniIconBtn(
                              key: const ValueKey('chart-zoom-out'),
                              icon: Icons.remove_rounded,
                              tooltip: context.tr('缩小'),
                              onTap: () => _zoomAround(
                                1 / 1.35,
                                Offset(
                                  _viewportSize.width / 2,
                                  _viewportSize.height / 2,
                                ),
                                _viewportSize,
                              ),
                            ),
                            if (_isTransformed)
                              _ChartMiniIconBtn(
                                key: const ValueKey('chart-zoom-reset'),
                                icon: Icons.restart_alt_rounded,
                                tooltip: context.tr('重置视图'),
                                onTap: _resetView,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ChartMiniIconBtn extends StatelessWidget {
  const _ChartMiniIconBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: SizedBox(
          width: 24,
          height: 24,
          child: Icon(icon, size: 14, color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _CrosshairPainter extends CustomPainter {
  const _CrosshairPainter({required this.pos, required this.color});

  final Offset pos;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.8;
    _drawDashed(canvas, Offset(pos.dx, 0), Offset(pos.dx, size.height), paint,
        dash: 3, gap: 3);
    _drawDashed(canvas, Offset(0, pos.dy), Offset(size.width, pos.dy), paint,
        dash: 3, gap: 3);
  }

  @override
  bool shouldRepaint(covariant _CrosshairPainter old) =>
      old.pos != pos || old.color != color;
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
            child: DeferredTransitionChild(
              fadeIn: true,
              placeholder: const ChartLoadingPlaceholder(),
              placeholderHeight: height,
              child: InteractiveAxisViewport(
                canvasKey: const ValueKey('section-profile-canvas'),
                readoutBuilder: (pos, size) {
                  const left = 42.0;
                  const right = 18.0;
                  final plotW = math.max(10.0, size.width - left - right);
                  if (pos.dx < left || pos.dx > left + plotW) return null;
                  final xs = <double>[0];
                  for (final s in spacings) {
                    xs.add(xs.last + s);
                  }
                  final maxX = xs.last <= 0 ? 1.0 : xs.last;
                  final xVal = ((pos.dx - left) / plotW).clamp(0.0, 1.0) * maxX;
                  var areaVal = areas.first;
                  for (var i = 0; i + 1 < xs.length; i++) {
                    if (xVal <= xs[i + 1] || i == xs.length - 2) {
                      final span = math.max(1e-6, xs[i + 1] - xs[i]);
                      final t = ((xVal - xs[i]) / span).clamp(0.0, 1.0);
                      areaVal = areas[i] + (areas[i + 1] - areas[i]) * t;
                      break;
                    }
                  }
                  return 'K${fmt(xVal, 1)} · A = ${fmt(areaVal, 2)} m²';
                },
                child: RepaintBoundary(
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
                    child: const SizedBox.expand(),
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
    const left = 42.0;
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
      ..color = scheme.outlineVariant.withValues(alpha: 0.28)
      ..strokeWidth = 0.9;
    final axisPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.65)
      ..strokeWidth = 1.1;
    // 水平面积刻度网与纵轴读数
    for (var i = 0; i <= 3; i++) {
      final y = top + plotH * (i / 3.0);
      canvas.drawLine(Offset(left, y), Offset(left + plotW, y), gridPaint);
      final aVal = maxY * (1.0 - i / 3.0);
      _paintText(
        canvas,
        fmt(aVal, 1),
        Offset(left - 4, y),
        scheme.onSurfaceVariant,
        fontSize: 8.5,
        rightAlign: true,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }
    for (var i = 0; i < xs.length; i++) {
      final xPx = left + (xs[i] / maxX) * plotW;
      canvas.drawLine(Offset(xPx, top), Offset(xPx, baseY), gridPaint);
    }
    canvas.drawLine(
        Offset(left, baseY), Offset(left + plotW, baseY), axisPaint);
    canvas.drawLine(const Offset(left, top), Offset(left, baseY), axisPaint);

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
            child: DeferredTransitionChild(
              fadeIn: true,
              placeholder: const ChartLoadingPlaceholder(),
              placeholderHeight: height,
              child: InteractiveAxisViewport(
                canvasKey: const ValueKey('vertical-curve-canvas'),
                readoutBuilder: (pos, size) {
                  const left = 44.0;
                  const right = 20.0;
                  final plotW = math.max(10.0, size.width - left - right);
                  if (pos.dx < left || pos.dx > left + plotW) return null;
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
                  final s =
                      minS + ((pos.dx - left) / plotW).clamp(0.0, 1.0) * (maxS - minS);
                  final h = verticalElevationAt(curve: curve, station: s);
                  return 'K${fmt(s, 1)} · H = ${fmt(h, 3)} m';
                },
                child: RepaintBoundary(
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
                    child: const SizedBox.expand(),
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

    // 网格与坐标框（横纵双向坐标轴与桩号/高程刻度）
    final gridPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.28)
      ..strokeWidth = 0.9;
    final axisPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.65)
      ..strokeWidth = 1.1;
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
    for (var i = 0; i <= 4; i++) {
      final x = left + plotW * (i / 4.0);
      canvas.drawLine(Offset(x, top), Offset(x, top + plotH), gridPaint);
      final sVal = minS + (maxS - minS) * (i / 4.0);
      _paintText(
        canvas,
        'K${fmt(sVal, 0)}',
        Offset(x, top + plotH + 10),
        scheme.onSurfaceVariant,
        fontSize: 8.5,
        center: true,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }
    canvas.drawLine(
        Offset(left, top + plotH), Offset(left + plotW, top + plotH), axisPaint);
    canvas.drawLine(
        const Offset(left, top), Offset(left, top + plotH), axisPaint);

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
                        return InteractiveAxisViewport(
                          canvasKey:
                              const ValueKey('leveling-closed-loop-canvas'),
                          readoutBuilder: (pos, size) {
                            final hit = loopPainter.stationAt(pos, size);
                            if (hit == null) return null;
                            final v = hit < widget.correctionsMm.length
                                ? widget.correctionsMm[hit]
                                : null;
                            return v != null
                                ? '${context.tr('第 {n} 站', {'n': '${hit + 1}'})} · v = ${_signedMm(v)} mm'
                                : context.tr('第 {n} 站', {'n': '${hit + 1}'});
                          },
                          onCanvasTap: widget.onStationSelected == null
                              ? null
                              : (pos, size) {
                                  final hit = loopPainter.stationAt(pos, size);
                                  if (hit != null) {
                                    SurveyHaptics.selection(context);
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
                      return InteractiveAxisViewport(
                        canvasKey: const ValueKey('leveling-profile-canvas'),
                        readoutBuilder: (pos, size) {
                          final x = painter.chainageAt(pos.dx, size.width);
                          if (x == null) return null;
                          final h = painter.elevationAtChainage(x);
                          return 'L ${fmt(x, 1)} m · H ${fmt(h, 3)} m';
                        },
                        onCanvasTap: widget.onStationSelected == null
                            ? null
                            : (pos, size) {
                                final x =
                                    painter.chainageAt(pos.dx, size.width);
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

  double elevationAtChainage(double x) {
    if (heightsM.isEmpty) return 0;
    for (var i = 0; i + 1 < chainages.length; i++) {
      if (x <= chainages[i + 1] || i == chainages.length - 2) {
        final span = math.max(1e-6, chainages[i + 1] - chainages[i]);
        final t = ((x - chainages[i]) / span).clamp(0.0, 1.0);
        return heightsM[i] + (heightsM[i + 1] - heightsM[i]) * t;
      }
    }
    return heightsM.last;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const left = _left;
    const right = _right;
    const top = 20.0;
    const bottom = 22.0;
    final gap = isClosed == true ? 30.0 : 26.0;
    final plotW = math.max(10.0, size.width - left - right);
    final totalH = math.max(40.0, size.height - top - bottom - gap);
    final profileH = totalH * 0.64;
    final barH = totalH * 0.36;
    final barTop = top + profileH + gap;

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
      ..color = scheme.outlineVariant.withValues(alpha: 0.26)
      ..strokeWidth = 0.85;
    final axisPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.62)
      ..strokeWidth = 1.05;
    final selected = selectedStation;
    if (selected != null && selected >= 0 && selected + 1 < heightsM.length) {
      final a = toPx(selected).dx;
      final b = toPx(selected + 1).dx;
      canvas.drawRect(
        Rect.fromLTRB(a, top, b, barTop + barH),
        Paint()..color = scheme.primary.withValues(alpha: 0.10),
      );
    }
    // 实时坐标轴网：水平高程网格 + 纵轴 4 档刻度、垂直累积距离网格 + 横轴刻度
    for (var i = 0; i <= 3; i++) {
      final y = top + profileH * (i / 3.0);
      canvas.drawLine(Offset(left, y), Offset(left + plotW, y), gridPaint);
      final hVal = maxH - (maxH - minH) * (i / 3.0);
      _paintText(
        canvas,
        fmt(hVal, 2),
        Offset(left - 4, y),
        scheme.onSurfaceVariant,
        fontSize: 8.5,
        rightAlign: true,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }
    final xTickCount = math.min(4, math.max(2, heightsM.length - 1));
    for (var i = 0; i <= xTickCount; i++) {
      final xPx = left + plotW * (i / xTickCount);
      canvas.drawLine(Offset(xPx, top), Offset(xPx, top + profileH), gridPaint);
      if (isClosed != true || i == 0 || i == xTickCount) {
        final distVal = maxX * (i / xTickCount);
        _paintText(
          canvas,
          '${fmt(distVal, 0)}m',
          Offset(xPx, top + profileH + (isClosed == true ? 17 : 10)),
          scheme.onSurfaceVariant.withValues(alpha: 0.8),
          fontSize: 8.0,
          center: i > 0 && i < xTickCount,
          rightAlign: i == xTickCount,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );
      }
    }
    canvas.drawLine(
      Offset(left, top + profileH),
      Offset(left + plotW, top + profileH),
      axisPaint,
    );
    canvas.drawLine(
      const Offset(left, top),
      Offset(left, top + profileH),
      axisPaint,
    );

    // 起算高程基准虚线（闭合环 / 附合均绘制）与附合终测高程基准虚线 + 理论坡度参考线
    final startPt = toPx(0);
    final endPt = toPx(heightsM.length - 1);
    final profileLabelBounds = Rect.fromLTRB(
      left + 2,
      2,
      math.max(left + 12, size.width - 4),
      math.max(18, top + profileH - 2),
    );
    final placedDatumRects = <Rect>[];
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
      final tp = _makeTextPainter(
        startDatumLabel!,
        scheme.tertiary,
        fontSize: 8.5,
        bold: true,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
      final rawY = startDatumBelow ? startPt.dy + 3 : startPt.dy - tp.height - 3;
      final ox = (left + 4)
          .clamp(
            profileLabelBounds.left,
            math.max(profileLabelBounds.left, profileLabelBounds.right - tp.width),
          )
          .toDouble();
      final oy = rawY
          .clamp(
            profileLabelBounds.top,
            math.max(profileLabelBounds.top, profileLabelBounds.bottom - tp.height),
          )
          .toDouble();
      tp.paint(canvas, Offset(ox, oy));
      placedDatumRects.add(Rect.fromLTWH(ox, oy, tp.width, tp.height));
    }
    final endDatumBelow = endPt.dy + 15 <= top + profileH - 2;
    final connectingAccent = IosColors.orange(scheme.brightness);
    if (isClosed == false && endDatumLabel != null) {
      final endDatumPaint = Paint()
        ..color = connectingAccent.withValues(alpha: 0.78)
        ..strokeWidth = 1.25;
      if ((endPt.dy - startPt.dy).abs() > 2.0) {
        _drawDashed(
          canvas,
          Offset(left, endPt.dy),
          Offset(left + plotW, endPt.dy),
          endDatumPaint,
        );
        // 附合模式专属：已知起终点理论高程连线（区分闭合环）
        _drawDashed(
          canvas,
          startPt,
          endPt,
          Paint()
            ..color = connectingAccent.withValues(alpha: 0.45)
            ..strokeWidth = 1.0,
          dash: 2.5,
          gap: 3.5,
        );
      }
      final tp = _makeTextPainter(
        endDatumLabel!,
        connectingAccent,
        fontSize: 8.5,
        bold: true,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
      // 当 H_start == H_end 时自动放在右端上方避让，绝不与起点基准撞字
      final sameHeight = (endPt.dy - startPt.dy).abs() <= 2.0;
      final placed = layoutProfileLabels(
        items: [
          ProfileLabelItem(
            anchor: endPt,
            size: tp.size,
            preferredAlign: 1,
            preferAbove: sameHeight ? startDatumBelow : !endDatumBelow,
            priority: 0,
          ),
        ],
        bounds: profileLabelBounds,
        fixedObstacles: placedDatumRects,
      ).first;
      tp.paint(canvas, placed);
      placedDatumRects.add(Rect.fromLTWH(placed.dx, placed.dy, tp.width, tp.height));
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

    // 站点圆点与点号（矩形防碰撞排布，避免相邻站点与末站闭合标注撞字重叠）
    final startPointName = pointNames.isNotEmpty ? pointNames.first : 'BM1';
    final dotObstacles = <Rect>[];
    final labelItems = <ProfileLabelItem>[];
    final labelPainters = <TextPainter>[];
    final labelAnchors = <Offset>[];
    final labelColors = <Color>[];
    for (var i = 0; i < heightsM.length; i++) {
      final pt = toPx(i);
      final isErr =
          errorStations.contains(i) || (i > 0 && errorStations.contains(i - 1));
      final dotColor = isErr ? scheme.error : scheme.primary;
      if (i == 0) {
        // 已知起算水准点：实心三角标志 ▲
        final tri = Path()
          ..moveTo(pt.dx, pt.dy - 5.5)
          ..lineTo(pt.dx - 5.0, pt.dy + 4.0)
          ..lineTo(pt.dx + 5.0, pt.dy + 4.0)
          ..close();
        canvas.drawPath(
          tri,
          Paint()
            ..color = scheme.surface
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4,
        );
        canvas.drawPath(tri, Paint()..color = scheme.tertiary);
      } else if (isClosed == false && i == heightsM.length - 1) {
        // 附合终测已知水准点：琥珀色双环标志 ◎
        canvas.drawCircle(pt, 5.6, Paint()..color = scheme.surface);
        canvas.drawCircle(
          pt,
          4.8,
          Paint()
            ..color = connectingAccent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );
        canvas.drawCircle(pt, 2.2, Paint()..color = connectingAccent);
      } else {
        canvas.drawCircle(pt, 4.2, Paint()..color = scheme.surface);
        canvas.drawCircle(pt, 3.0, Paint()..color = dotColor);
      }
      dotObstacles.add(Rect.fromCircle(center: pt, radius: 6.0));
      if (heightsM.length <= 12 || i == 0 || i == heightsM.length - 1) {
        final rawName = i < pointNames.length ? pointNames[i] : 'TP$i';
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
        final color = isLastClosed ? scheme.tertiary : scheme.onSurface;
        final tp = _makeTextPainter(
          label,
          color,
          fontSize: 8.5,
          bold: isLastClosed || isFirst,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );
        labelPainters.add(tp);
        labelAnchors.add(pt);
        labelColors.add(color);
        labelItems.add(
          ProfileLabelItem(
            anchor: pt,
            size: tp.size,
            preferredAlign: isFirst ? -1 : (isLast ? 1 : 0),
            preferAbove: isFirst || isLast || i.isOdd,
            priority: (isFirst || isLast) ? 0 : 1,
          ),
        );
      }
    }
    if (labelItems.isNotEmpty) {
      final positions = layoutProfileLabels(
        items: labelItems,
        bounds: profileLabelBounds,
        fixedObstacles: placedDatumRects,
        dotObstacles: dotObstacles,
      );
      for (var k = 0; k < labelItems.length; k++) {
        final origin = positions[k];
        final tp = labelPainters[k];
        final pt = labelAnchors[k];
        final rect = Rect.fromLTWH(origin.dx, origin.dy, tp.width, tp.height);
        final nearest = Offset(
          pt.dx.clamp(rect.left, rect.right),
          pt.dy.clamp(rect.top, rect.bottom),
        );
        if ((nearest - pt).distance > 14.0) {
          canvas.drawLine(
            pt,
            nearest,
            Paint()
              ..color = labelColors[k].withValues(alpha: 0.35)
              ..strokeWidth = 0.8,
          );
        }
        tp.paint(canvas, origin);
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

/// 闭合水准环正圆示意图：以统一等半径正圆绘制 `BM1 → P1 → … → Pn → BM1`，
/// 各测站采用圆弧段并沿切向标注箭头，外侧标注高差与改正数，节点标注平差高程。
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
      math.max(1, _lastMatchesStart ? heightsM.length - 1 : heightsM.length);

  double _circleRadius(Size size) {
    final availW = math.max(56.0, size.width - 136.0);
    final availH = math.max(56.0, size.height - 96.0);
    return math.max(34.0, math.min(availW, availH) / 2);
  }

  Offset _pointOnCircle(Offset center, double radius, double angleRad) =>
      Offset(
        center.dx + radius * math.cos(angleRad),
        center.dy + radius * math.sin(angleRad),
      );

  List<Offset> _computeNodes(Size size) {
    final count = _nodeCount;
    final center = Offset(size.width / 2, size.height / 2);
    final r = _circleRadius(size);
    final sweep = 2 * math.pi / count;
    return [
      for (var i = 0; i < count; i++)
        _pointOnCircle(center, r, -math.pi / 2 + sweep * i),
    ];
  }

  void _drawDashedArc(
    Canvas canvas,
    Rect circleRect,
    double startAngle,
    double sweepAngle,
    Paint paint,
  ) {
    final radius = circleRect.width / 2;
    if (radius <= 0 || sweepAngle.abs() < 1e-4) return;
    final arcLen = radius * sweepAngle.abs();
    final dashCount = math.max(4, (arcLen / 9.0).round());
    final step = sweepAngle / dashCount;
    for (var s = 0; s < dashCount; s++) {
      if (s.isEven) {
        canvas.drawArc(
          circleRect,
          startAngle + step * s,
          step * 0.62,
          false,
          paint,
        );
      }
    }
  }

  void _drawArrowAt(Canvas canvas, Offset tip, Offset tangent, Color color) {
    final len = tangent.distance;
    if (len < 1e-3) return;
    final dir = tangent / len;
    final perp = Offset(-dir.dy, dir.dx);
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - dir.dx * 7.5 + perp.dx * 3.6,
          tip.dy - dir.dy * 7.5 + perp.dy * 3.6)
      ..lineTo(tip.dx - dir.dx * 7.5 - perp.dx * 3.6,
          tip.dy - dir.dy * 7.5 - perp.dy * 3.6)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  int? stationAt(Offset pos, Size size) {
    final stationCount = heightsM.length - 1;
    if (stationCount <= 0) return null;
    final center = Offset(size.width / 2, size.height / 2);
    final r = _circleRadius(size);
    final vec = pos - center;
    final dist = vec.distance;
    // 命中环带：正圆轨道内外 28px 范围，按顺时针 12 点起始极角定位对应测站圆弧。
    if ((dist - r).abs() > 28.0) return null;
    final count = _nodeCount;
    final cwAngle = (math.atan2(vec.dy, vec.dx) + math.pi / 2) % (2 * math.pi);
    final sector = (cwAngle / (2 * math.pi) * count).floor().clamp(0, count - 1);
    return sector < stationCount ? sector : null;
  }

  String _signed(double v) => v > 0 ? '+${fmt(v, 1)}' : fmt(v, 1);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || heightsM.length < 2) return;
    final count = _nodeCount;
    final center = Offset(size.width / 2, size.height / 2);
    final r = _circleRadius(size);
    final circleRect = Rect.fromCircle(center: center, radius: r);
    final nodes = _computeNodes(size);
    final stationCount = heightsM.length - 1;
    final sweep = 2 * math.pi / count;
    final bounds = Rect.fromLTWH(
        4, 4, math.max(8, size.width - 8), math.max(8, size.height - 8));
    final compactEdges = stationCount >= 7 || size.width < 330;
    final edgeFontSize = compactEdges ? 7.8 : 8.5;

    // 0. 浅色正圆基准轨道
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = scheme.outlineVariant.withValues(alpha: 0.28)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke,
    );

    // 1. 绘制各测站圆弧边（沿正圆顺时针行进，中点绘切向箭头，外侧标高差与改正数）
    for (var i = 0; i < stationCount; i++) {
      final startAngle = -math.pi / 2 + sweep * i;
      final isErr = errorStations.contains(i);
      final isSel = selectedStation == i;
      final edgeColor = isErr
          ? scheme.error
          : isSel
              ? scheme.secondary
              : scheme.primary;
      final edgePaint = Paint()
        ..color = edgeColor
        ..strokeWidth = isSel ? 3.4 : (isErr ? 2.6 : 2.1)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;

      if (isSel) {
        canvas.drawArc(
          circleRect,
          startAngle,
          sweep,
          false,
          Paint()
            ..color = edgeColor.withValues(alpha: 0.22)
            ..strokeWidth = 8.0
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round,
        );
      }

      canvas.drawArc(circleRect, startAngle, sweep, false, edgePaint);

      final arrowAngle = startAngle + sweep * 0.54;
      final arrowPos = _pointOnCircle(center, r, arrowAngle);
      final tangent = Offset(-math.sin(arrowAngle), math.cos(arrowAngle));
      _drawArrowAt(canvas, arrowPos, tangent, edgeColor);

      final midAngle = startAngle + sweep * 0.5;
      final horizontalPad = (compactEdges ? 10.0 : 18.0) * math.cos(midAngle).abs();
      final labelPos = _pointOnCircle(
        center,
        r + (compactEdges ? 14 : 18) + horizontalPad,
        midAngle,
      );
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

    // 2. 若末站名与起点不同，沿正圆余弧绘出闭合回起点的虚线圆弧
    if (!_lastMatchesStart && count >= 2) {
      final closeStart = -math.pi / 2 + sweep * (count - 1);
      final closePaint = Paint()
        ..color = scheme.tertiary
        ..strokeWidth = 1.9
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      _drawDashedArc(canvas, circleRect, closeStart, sweep, closePaint);
      final arrowAngle = closeStart + sweep * 0.54;
      final arrowPos = _pointOnCircle(center, r, arrowAngle);
      final tangent = Offset(-math.sin(arrowAngle), math.cos(arrowAngle));
      _drawArrowAt(canvas, arrowPos, tangent, scheme.tertiary);
      final midAngle = closeStart + sweep * 0.5;
      final horizontalPad = (compactEdges ? 10.0 : 18.0) * math.cos(midAngle).abs();
      final labelPos = _pointOnCircle(
        center,
        r + (compactEdges ? 14 : 18) + horizontalPad,
        midAngle,
      );
      _paintText(
        canvas,
        closureLabel,
        labelPos,
        scheme.tertiary,
        fontSize: edgeFontSize,
        bold: true,
        center: true,
        clampTo: bounds,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }

    // 3. 正圆节点圆点 + 点名与平差高程
    for (var i = 0; i < nodes.length; i++) {
      final angle = -math.pi / 2 + sweep * i;
      final pt = nodes[i];
      final isStart = i == 0;
      final isErr =
          errorStations.contains(i) || (i > 0 && errorStations.contains(i - 1));
      final dotColor = isStart
          ? scheme.tertiary
          : isErr
              ? scheme.error
              : scheme.primary;
      canvas.drawCircle(pt, isStart ? 6.6 : 5.0, Paint()..color = scheme.surface);
      canvas.drawCircle(pt, isStart ? 4.8 : 3.6, Paint()..color = dotColor);

      final name = i < pointNames.length ? pointNames[i] : 'TP$i';
      final elev = fmt(heightsM[i], 3);
      final labelPos = _pointOnCircle(center, r + 24, angle);
      _paintText(
        canvas,
        '$name\n$elev m',
        labelPos,
        isStart ? scheme.tertiary : scheme.onSurface,
        fontSize: compactEdges ? 8.2 : 8.8,
        bold: isStart,
        center: true,
        clampTo: bounds,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }

    // 4. 正圆中心摘要（闭合环 + 站数 + 闭合差 fh）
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

void _drawDashed(
  Canvas canvas,
  Offset a,
  Offset b,
  Paint paint, {
  double dash = 5.0,
  double gap = 4.0,
}) {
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

/// 纵断面图点位标签待布局项（用于矩形防碰撞排布与单元测试验证）。
@visibleForTesting
class ProfileLabelItem {
  const ProfileLabelItem({
    required this.anchor,
    required this.size,
    required this.preferredAlign,
    required this.preferAbove,
    this.priority = 1,
  });

  final Offset anchor;
  final Size size;

  /// -1 = 左对齐（向右延展），0 = 居中，1 = 右对齐（向左延展）。
  final int preferredAlign;
  final bool preferAbove;

  /// 数值越小越优先占位（0 = 基准线/起终点，1 = 中间点）。
  final int priority;
}

double _rectOverlapArea(Rect a, Rect b) {
  final inter = a.intersect(b);
  if (inter.width <= 0 || inter.height <= 0) return 0.0;
  return inter.width * inter.height;
}

/// 为纵断面图标签计算无重叠绘制原点（按优先级逐一占位，避免任意两段标签撞字）。
@visibleForTesting
List<Offset> layoutProfileLabels({
  required List<ProfileLabelItem> items,
  required Rect bounds,
  List<Rect> fixedObstacles = const <Rect>[],
  List<Rect> dotObstacles = const <Rect>[],
}) {
  final results = List<Offset>.filled(items.length, Offset.zero);
  final placed = <Rect>[...fixedObstacles];
  final order = [for (var i = 0; i < items.length; i++) i]
    ..sort((a, b) {
      final p = items[a].priority.compareTo(items[b].priority);
      return p != 0 ? p : a.compareTo(b);
    });

  for (final idx in order) {
    final item = items[idx];
    final w = item.size.width;
    final h = item.size.height;
    final maxX = math.max(bounds.left, bounds.right - w);
    final maxY = math.max(bounds.top, bounds.bottom - h);
    final baseX = switch (item.preferredAlign) {
      < 0 => item.anchor.dx + 4.0,
      > 0 => item.anchor.dx - 4.0 - w,
      _ => item.anchor.dx - w / 2.0,
    };

    final yCandidates = item.preferAbove
        ? <double>[
            -h - 6.0,
            7.0,
            -h * 2.0 - 10.0,
            h + 11.0,
            -h * 3.0 - 14.0,
            h * 2.0 + 15.0,
          ]
        : <double>[
            7.0,
            -h - 6.0,
            h + 11.0,
            -h * 2.0 - 10.0,
            h * 2.0 + 15.0,
            -h * 3.0 - 14.0,
          ];
    final xShifts = switch (item.preferredAlign) {
      < 0 => const <double>[0.0, 14.0, 28.0],
      > 0 => const <double>[0.0, -14.0, -28.0],
      _ => const <double>[0.0, -14.0, 14.0, -28.0, 28.0, -44.0, 44.0],
    };

    var bestScore = double.infinity;
    var bestRect = Rect.fromLTWH(
      baseX.clamp(bounds.left, maxX),
      (item.anchor.dy + yCandidates.first).clamp(bounds.top, maxY),
      w,
      h,
    );

    for (var yi = 0; yi < yCandidates.length; yi++) {
      final dy = yCandidates[yi];
      for (final dx in xShifts) {
        final rawX = baseX + dx;
        final rawY = item.anchor.dy + dy;
        final x = rawX.clamp(bounds.left, maxX);
        final y = rawY.clamp(bounds.top, maxY);
        final rect = Rect.fromLTWH(x, y, w, h);
        final padded = rect.inflate(1.5);

        var textOverlap = 0.0;
        for (final other in placed) {
          textOverlap += _rectOverlapArea(padded, other);
        }
        var dotOverlap = 0.0;
        for (final dot in dotObstacles) {
          dotOverlap += _rectOverlapArea(rect, dot);
        }
        final clampPenalty = (x - rawX).abs() + (y - rawY).abs();
        final distPenalty = dx.abs() * 0.45 + dy.abs() * 0.12 + yi * 2.0;
        final score = textOverlap * 10000.0 +
            dotOverlap * 20.0 +
            clampPenalty * 3.0 +
            distPenalty;
        if (score < bestScore) {
          bestScore = score;
          bestRect = rect;
          if (textOverlap == 0 &&
              dotOverlap == 0 &&
              clampPenalty == 0 &&
              dx == 0 &&
              yi == 0) {
            break;
          }
        }
      }
      if (bestScore < 3.0) break;
    }

    placed.add(bestRect);
    results[idx] = bestRect.topLeft;
  }

  return results;
}

TextPainter _makeTextPainter(
  String text,
  Color color, {
  double fontSize = 10,
  bool bold = false,
  bool center = false,
  String? fontFamily,
  List<String>? fontFamilyFallback,
}) {
  return TextPainter(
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
  final painter = _makeTextPainter(
    text,
    color,
    fontSize: fontSize,
    bold: bold,
    center: center,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
  );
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
