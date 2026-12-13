part of 'live_plot.dart';

class _PlotViewport {
  _PlotViewport(this.range, this.size, this.northUp)
      : scale = size.shortestSide / range.span;
  final PlotRange range;
  final Size size;
  final bool northUp;
  final double scale;
  Offset screen(double x, double y) {
    final dx = (x - range.centerX) * scale, dy = (y - range.centerY) * scale;
    return northUp
        ? Offset(size.width / 2 + dy, size.height / 2 - dx)
        : Offset(size.width / 2 + dx, size.height / 2 - dy);
  }

  Offset data(Offset local) {
    final dx = (local.dx - size.width / 2) / scale,
        dy = (size.height / 2 - local.dy) / scale;
    return Offset(range.centerX + (northUp ? dy : dx),
        range.centerY + (northUp ? dx : dy));
  }

  Rect world(Rect clip) =>
      Rect.fromPoints(data(clip.topLeft), data(clip.bottomRight));
}

// 仅在坐标改变时建立索引。工作 isolate 不接收 Widget、颜色或原生绘图对象。
class _PointGrid {
  _PointGrid(Float64List xy)
      : side = math.sqrt(xy.length / 16).ceil().clamp(1, 256) {
    for (var i = 0; i < xy.length; i += 2) {
      minX = math.min(minX, xy[i]);
      maxX = math.max(maxX, xy[i]);
      minY = math.min(minY, xy[i + 1]);
      maxY = math.max(maxY, xy[i + 1]);
    }
    for (var i = 0; i < xy.length; i += 2) {
      (bins[_x(xy[i]) + side * _y(xy[i + 1])] ??= <int>[]).add(i ~/ 2);
    }
  }
  final int side;
  double minX = double.infinity,
      minY = double.infinity,
      maxX = double.negativeInfinity,
      maxY = double.negativeInfinity;
  final bins = <int, List<int>>{};
  int _bin(double v, double lo, double hi) =>
      hi <= lo ? 0 : (((v - lo) / (hi - lo)) * side).clamp(0, side - 1).toInt();
  int _x(double v) => _bin(v, minX, maxX);
  int _y(double v) => _bin(v, minY, maxY);

  // 全图直接用原顺序，局部视图只访问相交桶。相同距离的命中仍取原始下标最大者。
  List<int>? query(Rect r) {
    if (r.left <= minX &&
        r.right >= maxX &&
        r.top <= minY &&
        r.bottom >= maxY) {
      return null;
    }
    if (r.right < minX || r.left > maxX || r.bottom < minY || r.top > maxY) {
      return [];
    }
    final out = <int>[];
    final lastX = _x(r.right), lastY = _y(r.bottom), firstX = _x(r.left);
    for (var y = _y(r.top); y <= lastY; y++) {
      for (var x = firstX; x <= lastX; x++) {
        final list = bins[x + side * y];
        if (list != null) out.addAll(list);
      }
    }
    return out;
  }

  static Future<_PointGrid> background(Float64List xy) =>
      Isolate.run(() => _PointGrid(xy));
}

typedef _TextKey = (String, TextStyle, Locale?, TextDirection, TextScaler);

class _PlotCache {
  final _texts = <_TextKey, TextPainter>{};
  final paints = <String, int>{};
  int hits = 0, misses = 0;
  TextPainter layout(_TextKey key) {
    final found = _texts.remove(key);
    if (found != null) {
      hits++;
      return _texts[key] = found;
    }
    misses++;
    if (_texts.length >= 512) _texts.remove(_texts.keys.first)!.dispose();
    return _texts[key] = TextPainter(
      text: TextSpan(text: key.$1, style: key.$2),
      locale: key.$3,
      textDirection: key.$4,
      textScaler: key.$5,
      maxLines: 1,
    )..layout();
  }

  // 复用路线生长的路径长度，屏幕投影变化后释放旧路径。
  final routes = Map<PlotPath, (Path, ui.PathMetric?)>.identity();
  (PlotRange, Size, bool, bool)? projection;
  void clear() {
    for (final p in _texts.values) {
      p.dispose();
    }
    _texts.clear();
    routes.clear();
  }

  int? level;
  int lod(double spacing) {
    const boundaries = [12.0, 32.0, 64.0];
    var current = level ?? boundaries.where((v) => spacing >= v).length;
    while (current < 3 && spacing >= boundaries[current] * 1.15) {
      current++;
    }
    while (current > 0 && spacing < boundaries[current - 1] * .85) {
      current--;
    }
    return level = current;
  }
}

// 用屏幕网格占位，碰撞查询只访问相邻格，不逐对扫描全部标注。
class _LabelGrid {
  final occupied = <(int, int)>{};
  bool reserve(Rect rect, {bool priority = false}) {
    final l = (rect.left / 16).floor(), r = (rect.right / 16).floor();
    final t = (rect.top / 16).floor(), b = (rect.bottom / 16).floor();
    if (!priority) {
      for (var x = l; x <= r; x++) {
        for (var y = t; y <= b; y++) {
          if (occupied.contains((x, y))) return false;
        }
      }
    }
    for (var x = l; x <= r; x++) {
      for (var y = t; y <= b; y++) {
        occupied.add((x, y));
      }
    }
    return true;
  }
}

// 在原线段参数空间裁剪，保留跨窗线段和虚线相位。
(double, double)? _clipSegment(Offset a, Offset b, Rect rect) {
  var start = 0.0, end = 1.0;
  bool axis(double p, double d, double lo, double hi) {
    if (d == 0) return p >= lo && p <= hi;
    final f = (lo - p) / d, g = (hi - p) / d;
    start = math.max(start, math.min(f, g));
    end = math.min(end, math.max(f, g));
    return end >= start;
  }

  if (!axis(a.dx, b.dx - a.dx, rect.left, rect.right) ||
      !axis(a.dy, b.dy - a.dy, rect.top, rect.bottom)) {
    return null;
  }
  return (start, end);
}

enum _PlotLayer { grid, geometry, points, interaction }

class _LayerPainter extends CustomPainter {
  _LayerPainter(this.plot, this.layer);
  final _PlotPainter plot;
  final _PlotLayer layer;
  @override
  void paint(Canvas canvas, Size size) => plot.paintLayer(canvas, size, layer);
  @override
  bool shouldRepaint(_LayerPainter old) =>
      layer != old.layer || plot.changed(old.plot, layer);
}
