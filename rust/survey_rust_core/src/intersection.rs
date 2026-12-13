//! 交会计算内核（ABI v8）：三点测角后方交会、前方交会（余切式）、测边距离交会。
//!
//! 数学模型、奇异条件与危险圆检验严格对齐
//! `packages/survey_core/lib/src/intersection.dart`。

use std::f64::consts::PI;

use crate::traverse::wrap_deg;

const DEG2RAD: f64 = PI / 180.0;
const RAD2DEG: f64 = 180.0 / PI;

pub const INTERSECT_OK: i32 = 0;
pub const INTERSECT_ERR_INVALID: i32 = -1;

pub const DIST_INTERSECT_OK: i32 = 0;
pub const DIST_INTERSECT_ERR_COINCIDENT: i32 = -1;
pub const DIST_INTERSECT_ERR_NON_POSITIVE: i32 = -2;
pub const DIST_INTERSECT_ERR_SUM_TOO_SMALL: i32 = -3;
pub const DIST_INTERSECT_ERR_DIFF_TOO_LARGE: i32 = -4;

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiPoint2Result {
    /// 状态码：`0` 成功，`-1` 无解/奇异/危险圆。
    pub status: i32,
    pub x: f64,
    pub y: f64,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiForwardIntersectionResult {
    /// 状态码：`0` 成功，`-1` 退化或交会角过小。
    pub status: i32,
    pub x: f64,
    pub y: f64,
    pub gamma_deg: f64,
    pub distance_ap: f64,
    pub distance_bp: f64,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiDistanceIntersectionResult {
    /// 状态码：`0` 成功，`-1` 两已知点重合，`-2` 距离非正，`-3` d1+d2 < c，`-4` |d1-d2| > c。
    pub status: i32,
    /// 解个数：`0` / `1` / `2`。
    pub solution_count: u32,
    pub x1: f64,
    pub y1: f64,
    pub x2: f64,
    pub y2: f64,
}

#[inline]
fn dist_xy(ax: f64, ay: f64, bx: f64, by: f64) -> f64 {
    let dx = bx - ax;
    let dy = by - ay;
    (dx * dx + dy * dy).sqrt()
}

#[inline]
fn wrap_rad(rad: f64) -> f64 {
    if !rad.is_finite() {
        return rad;
    }
    const FULL: f64 = 2.0 * PI;
    let mut v = rad % FULL;
    if v < 0.0 {
        v += FULL;
    }
    if v >= FULL {
        v -= FULL;
    }
    if v == 0.0 {
        return 0.0;
    }
    v
}

#[inline]
fn azimuth_deg_xy(ax: f64, ay: f64, bx: f64, by: f64) -> f64 {
    wrap_rad((by - ay).atan2(bx - ax)) * RAD2DEG
}

/// 三点后方交会（测角交会），以 B 为原点并按最大边长归一化，带危险圆与残差检核。
#[allow(clippy::too_many_arguments)]
pub fn angular_resection(
    ax: f64,
    ay: f64,
    bx: f64,
    by: f64,
    cx: f64,
    cy: f64,
    ab_turn_deg: f64,
    bc_turn_deg: f64,
) -> FfiPoint2Result {
    let invalid = FfiPoint2Result {
        status: INTERSECT_ERR_INVALID,
        x: 0.0,
        y: 0.0,
    };
    if ![ax, ay, bx, by, cx, cy, ab_turn_deg, bc_turn_deg]
        .iter()
        .all(|v| v.is_finite())
    {
        return invalid;
    }
    let dab = dist_xy(ax, ay, bx, by);
    let dbc = dist_xy(bx, by, cx, cy);
    let dac = dist_xy(ax, ay, cx, cy);
    let scale = dab.max(dbc.max(dac));
    if scale == 0.0 || !scale.is_finite() {
        return invalid;
    }
    let ux = (ax - bx) / scale;
    let uy = (ay - by) / scale;
    let vx = (cx - bx) / scale;
    let vy = (cy - by) / scale;
    let u_norm = (ux * ux + uy * uy).sqrt();
    let v_norm = (vx * vx + vy * vy).sqrt();
    let uv_norm = ((ux - vx) * (ux - vx) + (uy - vy) * (uy - vy)).sqrt();
    if u_norm < 1e-10 || v_norm < 1e-10 || uv_norm < 1e-10 {
        return invalid;
    }
    let alpha = wrap_deg(ab_turn_deg) * DEG2RAD;
    let beta = wrap_deg(bc_turn_deg) * DEG2RAD;
    let sin_a = alpha.sin();
    let sin_b = beta.sin();
    if sin_a.abs() < 1e-10 || sin_b.abs() < 1e-10 {
        return invalid;
    }

    let cot_a = alpha.cos() / sin_a;
    let cot_b = beta.cos() / sin_b;
    let first_x = (ux + cot_a * uy) / 2.0;
    let first_y = (uy - cot_a * ux) / 2.0;
    let second_x = (vx - cot_b * vy) / 2.0;
    let second_y = (vy + cot_b * vx) / 2.0;
    let between_x = second_x - first_x;
    let between_y = second_y - first_y;
    let centre_distance = (between_x * between_x + between_y * between_y).sqrt();
    let first_norm = (first_x * first_x + first_y * first_y).sqrt();
    let second_norm = (second_x * second_x + second_y * second_y).sqrt();
    if centre_distance < 1e-9 * 1.0_f64.max(first_norm.max(second_norm)) {
        return invalid;
    }

    let dir_x = -between_y / centre_distance;
    let dir_y = between_x / centre_distance;
    let t = 2.0 * (dir_x * first_x + dir_y * first_y);
    let px = t * dir_x;
    let py = t * dir_y;
    let p_norm = (px * px + py * py).sqrt();
    let pu_norm = ((px - ux) * (px - ux) + (py - uy) * (py - uy)).sqrt();
    let pv_norm = ((px - vx) * (px - vx) + (py - vy) * (py - vy)).sqrt();
    if p_norm < 1e-9 || pu_norm < 1e-9 || pv_norm < 1e-9 {
        return invalid;
    }

    let residual = |from_x: f64, from_y: f64, to_x: f64, to_y: f64, turn: f64| -> f64 {
        (wrap_deg(
            azimuth_deg_xy(px, py, to_x, to_y) - azimuth_deg_xy(px, py, from_x, from_y)
                - turn
                + 180.0,
        ) - 180.0)
            .abs()
    };

    if residual(ux, uy, 0.0, 0.0, ab_turn_deg) > 1e-6
        || residual(0.0, 0.0, vx, vy, bc_turn_deg) > 1e-6
    {
        return invalid;
    }

    FfiPoint2Result {
        status: INTERSECT_OK,
        x: bx + px * scale,
        y: by + py * scale,
    }
}

/// 前方交会（余切公式）。
pub fn forward_intersection(
    ax: f64,
    ay: f64,
    bx: f64,
    by: f64,
    alpha_deg: f64,
    beta_deg: f64,
) -> FfiForwardIntersectionResult {
    let invalid = FfiForwardIntersectionResult {
        status: INTERSECT_ERR_INVALID,
        ..Default::default()
    };
    if !ax.is_finite()
        || !ay.is_finite()
        || !bx.is_finite()
        || !by.is_finite()
        || dist_xy(ax, ay, bx, by) < 1e-9
    {
        return invalid;
    }
    if !alpha_deg.is_finite()
        || !beta_deg.is_finite()
        || alpha_deg <= 0.0
        || beta_deg <= 0.0
        || alpha_deg >= 180.0
        || beta_deg >= 180.0
    {
        return invalid;
    }
    let alpha = alpha_deg * DEG2RAD;
    let beta = beta_deg * DEG2RAD;
    let gamma = PI - alpha - beta;
    if gamma <= 0.5 * DEG2RAD {
        return invalid;
    }
    let cot_a = alpha.cos() / alpha.sin();
    let cot_b = beta.cos() / beta.sin();
    let denom = cot_a + cot_b;
    if !denom.is_finite() || denom.abs() < 1e-12 {
        return invalid;
    }
    let x = (ax * cot_b + bx * cot_a + (by - ay)) / denom;
    let y = (ay * cot_b + by * cot_a + (ax - bx)) / denom;
    FfiForwardIntersectionResult {
        status: INTERSECT_OK,
        x,
        y,
        gamma_deg: gamma * RAD2DEG,
        distance_ap: dist_xy(ax, ay, x, y),
        distance_bp: dist_xy(bx, by, x, y),
    }
}

/// 距离交会（测边交会），返回 1 个或 2 个候选解及精确错误码。
pub fn distance_intersection(
    ax: f64,
    ay: f64,
    bx: f64,
    by: f64,
    distance_ap: f64,
    distance_bp: f64,
) -> FfiDistanceIntersectionResult {
    let c = dist_xy(ax, ay, bx, by);
    if c < 1e-9 {
        return FfiDistanceIntersectionResult {
            status: DIST_INTERSECT_ERR_COINCIDENT,
            ..Default::default()
        };
    }
    if distance_ap <= 0.0 || distance_bp <= 0.0 {
        return FfiDistanceIntersectionResult {
            status: DIST_INTERSECT_ERR_NON_POSITIVE,
            ..Default::default()
        };
    }
    if distance_ap + distance_bp < c {
        return FfiDistanceIntersectionResult {
            status: DIST_INTERSECT_ERR_SUM_TOO_SMALL,
            ..Default::default()
        };
    }
    if (distance_ap - distance_bp).abs() > c {
        return FfiDistanceIntersectionResult {
            status: DIST_INTERSECT_ERR_DIFF_TOO_LARGE,
            ..Default::default()
        };
    }
    let t = (distance_ap * distance_ap - distance_bp * distance_bp + c * c) / (2.0 * c);
    let h2 = distance_ap * distance_ap - t * t;
    let h = if h2 <= 0.0 { 0.0 } else { h2.sqrt() };
    let ux = (bx - ax) / c;
    let uy = (by - ay) / c;
    let nx = uy;
    let ny = -ux;
    let base_x = ax + ux * t;
    let base_y = ay + uy * t;
    if h.abs() < 1e-9 {
        return FfiDistanceIntersectionResult {
            status: DIST_INTERSECT_OK,
            solution_count: 1,
            x1: base_x,
            y1: base_y,
            x2: 0.0,
            y2: 0.0,
        };
    }
    FfiDistanceIntersectionResult {
        status: DIST_INTERSECT_OK,
        solution_count: 2,
        x1: base_x + nx * h,
        y1: base_y + ny * h,
        x2: base_x - nx * h,
        y2: base_y - ny * h,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resection_recovers_station_and_rejects_danger_circle() {
        let ax = 100.0;
        let ay = 0.0;
        let bx = 200.0;
        let by = 150.0;
        let cx = 50.0;
        let cy = 220.0;
        let px = 40.0;
        let py = 95.0;
        let ab = wrap_deg(azimuth_deg_xy(px, py, bx, by) - azimuth_deg_xy(px, py, ax, ay));
        let bc = wrap_deg(azimuth_deg_xy(px, py, cx, cy) - azimuth_deg_xy(px, py, bx, by));
        let res = angular_resection(ax, ay, bx, by, cx, cy, ab, bc);
        assert_eq!(res.status, INTERSECT_OK);
        assert!((res.x - px).abs() < 1e-11);
        assert!((res.y - py).abs() < 1e-11);

        // 危险圆：P, A, B, C 同在半径 100 的圆上
        let d = angular_resection(100.0, 0.0, 0.0, 100.0, -100.0, 0.0, 45.0, 45.0);
        assert_eq!(d.status, INTERSECT_ERR_INVALID);
    }

    #[test]
    fn forward_and_distance_intersection_basics() {
        let f = forward_intersection(0.0, 0.0, 0.0, 100.0, 60.0, 60.0);
        assert_eq!(f.status, INTERSECT_OK);
        assert!((f.gamma_deg - 60.0).abs() < 1e-12);
        assert!((f.distance_ap - 100.0).abs() < 1e-12);

        let d = distance_intersection(0.0, 0.0, 100.0, 0.0, 60.0, 80.0);
        assert_eq!(d.status, DIST_INTERSECT_OK);
        assert_eq!(d.solution_count, 2);
        assert!((d.x1 - 36.0).abs() < 1e-12);
        assert!((d.y1 + 48.0).abs() < 1e-12);
    }
}
