//! 多边形面积/周长/形心与跨零线细分方格网土方量计算内核。
//!
//! 数学公式严格对齐 `packages/survey_core/lib/src/area.dart`。

/// FFI 返回的多边形几何汇总量。
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiPolygonMetrics {
    /// 有符号面积（m²）。
    pub signed_area: f64,
    /// 面积绝对值（m²）。
    pub area: f64,
    /// 周长（m）。
    pub perimeter: f64,
    /// 形心 X（北坐标，m）。
    pub centroid_x: f64,
    /// 形心 Y（东坐标，m）。
    pub centroid_y: f64,
}

/// FFI 返回的方格网土方量总汇总。
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiGridVolumeSummary {
    /// 挖方总量（m³）。
    pub cut: f64,
    /// 填方总量（m³）。
    pub fill: f64,
    /// 净方量 `cut - fill`（m³）。
    pub net: f64,
    /// 跨零线被三角形/梯形细分的方格数。
    pub split_cell_count: u32,
}

/// FFI 返回的单个方格明细。
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiGridCellVolume {
    pub cut: f64,
    pub fill: f64,
    pub split: u32,
}

/// 鞋带公式计算多边形有符号面积、面积、周长与形心。
pub fn compute_polygon_metrics(xy: &[f64]) -> FfiPolygonMetrics {
    let n = xy.len() / 2;
    if n == 0 {
        return FfiPolygonMetrics::default();
    }
    let mut perimeter = 0.0;
    if n >= 2 {
        for i in 0..n {
            let j = (i + 1) % n;
            let dx = xy[j * 2] - xy[i * 2];
            let dy = xy[j * 2 + 1] - xy[i * 2 + 1];
            perimeter += (dx * dx + dy * dy).sqrt();
        }
    }
    if n < 3 {
        let mut sx = 0.0;
        let mut sy = 0.0;
        for i in 0..n {
            sx += xy[i * 2];
            sy += xy[i * 2 + 1];
        }
        return FfiPolygonMetrics {
            signed_area: 0.0,
            area: 0.0,
            perimeter,
            centroid_x: sx / (n as f64),
            centroid_y: sy / (n as f64),
        };
    }

    let mut sum2 = 0.0;
    let mut cx = 0.0;
    let mut cy = 0.0;
    for i in 0..n {
        let j = (i + 1) % n;
        let (ax, ay) = (xy[i * 2], xy[i * 2 + 1]);
        let (bx, by) = (xy[j * 2], xy[j * 2 + 1]);
        let cross = ax * by - bx * ay;
        sum2 += cross;
        cx += (ax + bx) * cross;
        cy += (ay + by) * cross;
    }
    let signed_area = sum2 / 2.0;
    let (centroid_x, centroid_y) = if signed_area.abs() < 1e-9 {
        let mut sx = 0.0;
        let mut sy = 0.0;
        for i in 0..n {
            sx += xy[i * 2];
            sy += xy[i * 2 + 1];
        }
        (sx / (n as f64), sy / (n as f64))
    } else {
        (cx / (6.0 * signed_area), cy / (6.0 * signed_area))
    };

    FfiPolygonMetrics {
        signed_area,
        area: signed_area.abs(),
        perimeter,
        centroid_x,
        centroid_y,
    }
}

fn push_vertex(ox: &mut Vec<f64>, oy: &mut Vec<f64>, oh: &mut Vec<f64>, x: f64, y: f64, h: f64) {
    if let (Some(&lx), Some(&ly)) = (ox.last(), oy.last()) {
        let dx = x - lx;
        let dy = y - ly;
        if dx * dx + dy * dy < 1e-24 {
            return;
        }
    }
    ox.push(x);
    oy.push(y);
    oh.push(h);
}

fn clip_by_zero_line(xs: &[f64; 3], ys: &[f64; 3], hs: &[f64; 3], sign: f64) -> Option<(f64, f64)> {
    let mut ox = Vec::with_capacity(4);
    let mut oy = Vec::with_capacity(4);
    let mut oh = Vec::with_capacity(4);
    for i in 0..3 {
        let j = (i + 1) % 3;
        let inside_i = hs[i] * sign >= 0.0;
        let inside_j = hs[j] * sign >= 0.0;
        if inside_i {
            push_vertex(&mut ox, &mut oy, &mut oh, xs[i], ys[i], hs[i]);
        }
        if inside_i != inside_j {
            let t = hs[i] / (hs[i] - hs[j]);
            push_vertex(
                &mut ox,
                &mut oy,
                &mut oh,
                xs[i] + (xs[j] - xs[i]) * t,
                ys[i] + (ys[j] - ys[i]) * t,
                0.0,
            );
        }
    }
    if ox.len() >= 2 {
        let dx = ox[0] - ox[ox.len() - 1];
        let dy = oy[0] - oy[oy.len() - 1];
        if dx * dx + dy * dy < 1e-24 {
            ox.pop();
            oy.pop();
            oh.pop();
        }
    }
    if ox.len() < 3 {
        return None;
    }
    let mut area2 = 0.0;
    for i in 0..ox.len() {
        let j = (i + 1) % ox.len();
        area2 += ox[i] * oy[j] - ox[j] * oy[i];
    }
    let area = (area2 / 2.0).abs();
    let mean_h = oh.iter().sum::<f64>() / (oh.len() as f64);
    Some((area, mean_h))
}

fn triangle_volume(area: f64, h0: f64, h1: f64, h2: f64) -> (f64, f64) {
    let all_cut = h0 >= 0.0 && h1 >= 0.0 && h2 >= 0.0;
    let all_fill = h0 <= 0.0 && h1 <= 0.0 && h2 <= 0.0;
    if all_cut || all_fill {
        let mean = (h0 + h1 + h2) / 3.0;
        return if mean >= 0.0 {
            (area * mean, 0.0)
        } else {
            (0.0, -area * mean)
        };
    }
    let xs = [0.0, 1.0, 0.0];
    let ys = [0.0, 0.0, 1.0];
    let hs = [h0, h1, h2];
    let cut = clip_by_zero_line(&xs, &ys, &hs, 1.0)
        .map(|(a, m)| area * (a / 0.5) * m)
        .unwrap_or(0.0);
    let fill = clip_by_zero_line(&xs, &ys, &hs, -1.0)
        .map(|(a, m)| -area * (a / 0.5) * m)
        .unwrap_or(0.0);
    (cut, fill)
}

/// 方格网法土方量计算（与 `volumeByGrid` 逐格等价）。
pub fn compute_grid_earthwork(
    heights: &[f64],
    rows: usize,
    cols: usize,
    cell_size: f64,
    out_cells: Option<&mut [FfiGridCellVolume]>,
) -> FfiGridVolumeSummary {
    if rows < 2 || cols < 2 || !cell_size.is_finite() || cell_size <= 0.0 {
        return FfiGridVolumeSummary::default();
    }
    if heights.len() < rows * cols {
        return FfiGridVolumeSummary::default();
    }
    let area_full = cell_size * cell_size;
    let area_tri = area_full / 2.0;
    let unit = area_full / 4.0;
    let mut total_cut = 0.0;
    let mut total_fill = 0.0;
    let mut split_count = 0u32;
    let mut out_cells = out_cells;

    let mut cell_idx = 0usize;
    for r in 0..(rows - 1) {
        for c in 0..(cols - 1) {
            let h0 = heights[r * cols + c];
            let h1 = heights[r * cols + c + 1];
            let h2 = heights[(r + 1) * cols + c];
            let h3 = heights[(r + 1) * cols + c + 1];
            let mut cell_cut = 0.0;
            let mut cell_fill = 0.0;
            let same_sign = (h0 >= 0.0 && h1 >= 0.0 && h2 >= 0.0 && h3 >= 0.0)
                || (h0 <= 0.0 && h1 <= 0.0 && h2 <= 0.0 && h3 <= 0.0);
            let split = if same_sign {
                for v in [h0, h1, h2, h3] {
                    if v >= 0.0 {
                        cell_cut += v * unit;
                    } else {
                        cell_fill += -v * unit;
                    }
                }
                false
            } else {
                split_count += 1;
                for tri in [[h0, h1, h3], [h0, h3, h2]] {
                    let (tc, tf) = triangle_volume(area_tri, tri[0], tri[1], tri[2]);
                    cell_cut += tc;
                    cell_fill += tf;
                }
                true
            };
            total_cut += cell_cut;
            total_fill += cell_fill;
            if let Some(ref mut buf) = out_cells {
                if cell_idx < buf.len() {
                    buf[cell_idx] = FfiGridCellVolume {
                        cut: cell_cut,
                        fill: cell_fill,
                        split: if split { 1 } else { 0 },
                    };
                }
            }
            cell_idx += 1;
        }
    }

    FfiGridVolumeSummary {
        cut: total_cut,
        fill: total_fill,
        net: total_cut - total_fill,
        split_cell_count: split_count,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn polygon_square_metrics() {
        let xy = [0.0, 0.0, 0.0, 10.0, 10.0, 10.0, 10.0, 0.0];
        let m = compute_polygon_metrics(&xy);
        assert!((m.area - 100.0).abs() < 1e-12);
        assert!((m.perimeter - 40.0).abs() < 1e-12);
        assert!((m.centroid_x - 5.0).abs() < 1e-12);
        assert!((m.centroid_y - 5.0).abs() < 1e-12);
    }

    #[test]
    fn grid_earthwork_zero_line_split() {
        // 2x2 单格跨零线：+1, +1, -1, -1，边长 20 m
        let heights = [1.0, 1.0, -1.0, -1.0];
        let mut cells = [FfiGridCellVolume::default(); 1];
        let s = compute_grid_earthwork(&heights, 2, 2, 20.0, Some(&mut cells));
        assert_eq!(s.split_cell_count, 1);
        assert_eq!(cells[0].split, 1);
        assert!(s.cut > 0.0 && s.fill > 0.0);
        assert!((s.cut - s.fill).abs() < 1e-9);
    }
}
