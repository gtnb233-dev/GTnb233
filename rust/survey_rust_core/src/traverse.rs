//! 闭合导线与附合导线全流程平差内核（ABI v8）。
//!
//! 角度口径判定、理论角度和归算、方位角递推与坐标闭合差分配严格对齐
//! `packages/survey_core/lib/src/traverse.dart`：
//! - 闭合 + 左角固定内角和 `(n-2)*180°`；
//! - 闭合 + 右角按实测角和就近判定内角和或外角和（支持外部强制口径）；
//! - 附合导线按方位角条件 `α终 - α起 + 180°·n`（左角）或 `α起 - α终 + 180°·n`（右角）；
//! - 支持按边长比例与按坐标增量绝对值比例（某方向总绝对增量为 0 时回落按边长），
//!   末边严格吸收浮点残差保证终点落于已知点。

use std::f64::consts::PI;

const DEG2RAD: f64 = PI / 180.0;

pub const TRAVERSE_OK: i32 = 0;
pub const TRAVERSE_ERR_INVALID: i32 = -1;

pub const ANGLE_CONVENTION_NONE: i32 = 0;
pub const ANGLE_CONVENTION_INTERIOR: i32 = 1;
pub const ANGLE_CONVENTION_EXTERIOR: i32 = 2;

/// FFI 返回的导线平差汇总指标。
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiTraverseSummary {
    /// 状态码：`0` 成功，`-1` 输入非法或退化（Dart 侧映射为 `null`）。
    pub status: i32,
    /// 角度口径：`0` 无（附合导线），`1` 内角和 `(n-2)*180°`，`2` 外角和 `(n+2)*180°`。
    pub angle_convention: i32,
    /// 观测角之和（度）。
    pub angle_sum: f64,
    /// 归算后的理论角之和（度）。
    pub expected_angle_sum: f64,
    /// 角度闭合差（秒）。
    pub angle_misclosure_sec: f64,
    /// 角度闭合差限差（秒）。
    pub angle_limit_sec: f64,
    /// 纵坐标闭合差 fx（m）。
    pub fx: f64,
    /// 横坐标闭合差 fy（m）。
    pub fy: f64,
    /// 线性闭合差 f（m）。
    pub linear_misclosure: f64,
    /// 导线全长（m）。
    pub total_length: f64,
    /// 相对闭合差分母 K（完全闭合时为 `+inf`）。
    pub relative_denominator: f64,
    /// 相对闭合差限差分母。
    pub relative_limit_denominator: f64,
}

#[inline]
pub fn wrap_deg(deg: f64) -> f64 {
    if !deg.is_finite() {
        return deg;
    }
    let mut v = deg % 360.0;
    if v < 0.0 {
        v += 360.0;
    }
    if v >= 360.0 {
        v -= 360.0;
    }
    if v == 0.0 {
        return 0.0;
    }
    v
}

#[inline]
fn decide_angle_sum(
    closed: bool,
    left_angles: bool,
    n: usize,
    start_az: f64,
    end_az: f64,
    measured_sum: f64,
    forced_convention: i32,
) -> (f64, i32) {
    if closed {
        let nf = n as f64;
        let interior = (nf - 2.0) * 180.0;
        let exterior = (nf + 2.0) * 180.0;
        if forced_convention == ANGLE_CONVENTION_INTERIOR {
            return (interior, ANGLE_CONVENTION_INTERIOR);
        }
        if forced_convention == ANGLE_CONVENTION_EXTERIOR {
            return (exterior, ANGLE_CONVENTION_EXTERIOR);
        }
        if left_angles {
            return (interior, ANGLE_CONVENTION_INTERIOR);
        }
        let d_interior = (measured_sum - interior).abs();
        let d_exterior = (measured_sum - exterior).abs();
        if d_interior <= d_exterior {
            (interior, ANGLE_CONVENTION_INTERIOR)
        } else {
            (exterior, ANGLE_CONVENTION_EXTERIOR)
        }
    } else {
        let expected = if left_angles {
            end_az - start_az + 180.0 * (n as f64)
        } else {
            start_az - end_az + 180.0 * (n as f64)
        };
        (expected, ANGLE_CONVENTION_NONE)
    }
}

/// 导线全流程平差核心函数。
#[allow(clippy::too_many_arguments)]
pub fn adjust_traverse(
    start_x: f64,
    start_y: f64,
    has_end: bool,
    end_x: f64,
    end_y: f64,
    start_azimuth_deg: f64,
    has_end_azimuth: bool,
    end_azimuth_deg: f64,
    angles_deg: &[f64],
    distances: &[f64],
    left_angles: bool,
    closed: bool,
    forced_convention: i32,
    angle_limit_coeff: f64,
    relative_limit_denom: f64,
    by_component: bool,
    out_corrected_angles: &mut [f64],
    out_azimuths: &mut [f64],
    out_dx: &mut [f64],
    out_dy: &mut [f64],
    out_closed_dx: &mut [f64],
    out_closed_dy: &mut [f64],
    out_points_xy: &mut [f64],
) -> FfiTraverseSummary {
    let invalid = FfiTraverseSummary {
        status: TRAVERSE_ERR_INVALID,
        ..Default::default()
    };

    let n = angles_deg.len();
    let m = distances.len();
    if n < 1 {
        return invalid;
    }
    if if closed { m != n } else { m != n + 1 } {
        return invalid;
    }
    if out_corrected_angles.len() < n
        || out_azimuths.len() < m
        || out_dx.len() < m
        || out_dy.len() < m
        || out_closed_dx.len() < m
        || out_closed_dy.len() < m
        || out_points_xy.len() < (m + 1) * 2
    {
        return invalid;
    }

    let (actual_end_x, actual_end_y, actual_end_az) = if closed {
        (start_x, start_y, start_azimuth_deg)
    } else {
        if !has_end || !has_end_azimuth {
            return invalid;
        }
        (end_x, end_y, end_azimuth_deg)
    };

    if !start_x.is_finite()
        || !start_y.is_finite()
        || !start_azimuth_deg.is_finite()
        || !actual_end_x.is_finite()
        || !actual_end_y.is_finite()
        || !actual_end_az.is_finite()
        || angles_deg.iter().any(|a| !a.is_finite())
        || distances.iter().any(|d| !d.is_finite() || *d < 0.0)
    {
        return invalid;
    }

    let angle_sum: f64 = angles_deg.iter().copied().sum();
    let (expected, convention) = decide_angle_sum(
        closed,
        left_angles,
        n,
        start_azimuth_deg,
        actual_end_az,
        angle_sum,
        forced_convention,
    );

    let mut expected_sum = expected;
    let diff = expected_sum - angle_sum;
    if diff.abs() > 36000.0 {
        let turns = (diff / 360.0).round();
        expected_sum -= turns * 360.0;
    }
    while expected_sum - angle_sum > 180.0 {
        expected_sum -= 360.0;
    }
    while angle_sum - expected_sum > 180.0 {
        expected_sum += 360.0;
    }

    let misclosure_deg = angle_sum - expected_sum;
    let misclosure_sec = misclosure_deg * 3600.0;
    let limit_sec = angle_limit_coeff * (n as f64).sqrt();
    let correction_per_angle = -misclosure_deg / (n as f64);

    for (i, &a) in angles_deg.iter().enumerate() {
        out_corrected_angles[i] = a + correction_per_angle;
    }

    let mut az = wrap_deg(start_azimuth_deg);
    for i in 0..m {
        out_azimuths[i] = az;
        if i < n {
            az = wrap_deg(if left_angles {
                az + out_corrected_angles[i] + 180.0
            } else {
                az - out_corrected_angles[i] + 180.0
            });
        }
    }

    out_points_xy[0] = start_x;
    out_points_xy[1] = start_y;
    let mut cur_x = start_x;
    let mut cur_y = start_y;
    let mut total_length = 0.0;
    let mut sum_abs_dx = 0.0;
    let mut sum_abs_dy = 0.0;

    for i in 0..m {
        let a_rad = out_azimuths[i] * DEG2RAD;
        let ddx = distances[i] * a_rad.cos();
        let ddy = distances[i] * a_rad.sin();
        out_dx[i] = ddx;
        out_dy[i] = ddy;
        cur_x += ddx;
        cur_y += ddy;
        out_points_xy[(i + 1) * 2] = cur_x;
        out_points_xy[(i + 1) * 2 + 1] = cur_y;
        total_length += distances[i];
        sum_abs_dx += ddx.abs();
        sum_abs_dy += ddy.abs();
    }

    let fx = cur_x - actual_end_x;
    let fy = cur_y - actual_end_y;
    let linear = (fx * fx + fy * fy).sqrt();
    let rel_denom = if linear < 1e-9 {
        f64::INFINITY
    } else {
        total_length / linear
    };

    let target_x = actual_end_x - start_x;
    let target_y = actual_end_y - start_y;
    let use_component = by_component && sum_abs_dx > 0.0 && sum_abs_dy > 0.0;

    for i in 0..m {
        let share = if total_length <= 0.0 {
            0.0
        } else {
            distances[i] / total_length
        };
        let share_x = if use_component {
            out_dx[i].abs() / sum_abs_dx
        } else {
            share
        };
        let share_y = if use_component {
            out_dy[i].abs() / sum_abs_dy
        } else {
            share
        };
        out_closed_dx[i] = out_dx[i] - fx * share_x;
        out_closed_dy[i] = out_dy[i] - fy * share_y;
    }

    if m > 0 {
        let mut sum_x = 0.0;
        let mut sum_y = 0.0;
        for i in 0..(m - 1) {
            sum_x += out_closed_dx[i];
            sum_y += out_closed_dy[i];
        }
        out_closed_dx[m - 1] = target_x - sum_x;
        out_closed_dy[m - 1] = target_y - sum_y;
    }

    FfiTraverseSummary {
        status: TRAVERSE_OK,
        angle_convention: convention,
        angle_sum,
        expected_angle_sum: expected_sum,
        angle_misclosure_sec: misclosure_sec,
        angle_limit_sec: limit_sec,
        fx,
        fy,
        linear_misclosure: linear,
        total_length,
        relative_denominator: rel_denom,
        relative_limit_denominator: relative_limit_denom,
    }
}

/// 导线超限粗差自动定位诊断结果。
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct FfiTraverseBlunder {
    /// 0 = 无明显单一粗差；1 = 疑似测边粗差（方向与某边方位角平行）；2 = 疑似测角粗差（某测站转折角旋转闭合）。
    pub kind: u32,
    /// 最可疑边下标或测站下标（0-based）。
    pub index: u32,
    /// 估计粗差值（边长粗差为 m，角度粗差为角秒″）。
    pub estimated_error: f64,
    /// 扣除该粗差后的残余线性闭合差（m）。
    pub residual_m: f64,
    /// 置信度（0.0 ~ 1.0）。
    pub confidence: f64,
}

/// 导线超限粗差定位（综合测边平行检核与测角旋转检核）。
pub fn diagnose_traverse_blunder(
    azimuths_deg: &[f64],
    points_xy: &[f64],
    fx: f64,
    fy: f64,
    angle_misclosure_sec: f64,
    left_angles: bool,
) -> FfiTraverseBlunder {
    let m = azimuths_deg.len();
    let linear = (fx * fx + fy * fy).sqrt();
    if m == 0 || !linear.is_finite() || linear < 1e-6 {
        return FfiTraverseBlunder {
            kind: 0,
            index: 0,
            estimated_error: 0.0,
            residual_m: linear,
            confidence: 0.0,
        };
    }

    // 1. 测边粗差假设：若第 k 条边测错 ΔD，则 (fx, fy) ≈ ΔD * (cos α_k, sin α_k)
    let mut best_dist_idx = 0usize;
    let mut best_dist_res = f64::INFINITY;
    let mut best_dist_err = 0.0;
    for (k, &az_deg) in azimuths_deg.iter().enumerate() {
        let a = az_deg * DEG2RAD;
        let ca = a.cos();
        let sa = a.sin();
        let parallel = fx * ca + fy * sa;
        let perp = (fx * sa - fy * ca).abs();
        if perp < best_dist_res {
            best_dist_res = perp;
            best_dist_idx = k;
            best_dist_err = parallel;
        }
    }

    // 2. 测角粗差假设：若第 k 个测站角度偏了 fβ，则自第 k 点至终点的矢量绕点 k 旋转后产生 (fx, fy)
    let mut best_ang_idx = 0usize;
    let mut best_ang_res = f64::INFINITY;
    let mut best_ang_err = angle_misclosure_sec;
    let pt_count = points_xy.len() / 2;
    if pt_count >= 2 && angle_misclosure_sec.abs() > 1e-3 {
        let end_x = points_xy[(pt_count - 1) * 2];
        let end_y = points_xy[(pt_count - 1) * 2 + 1];
        let sign = if left_angles { 1.0 } else { -1.0 };
        let dtheta = sign * (angle_misclosure_sec / 3600.0) * DEG2RAD;
        let ct = dtheta.cos();
        let st = dtheta.sin();
        for k in 1..pt_count.min(m + 1) {
            let vx = end_x - points_xy[k * 2];
            let vy = end_y - points_xy[k * 2 + 1];
            // 测量坐标（X 北 Y 东，方位角顺时针为正）旋转 +dtheta：
            // vx' = vx*cos - vy*sin? 注意 α 顺时针增大：x = r cos α, y = r sin α
            // x' = x cos(dα) - y sin(dα), y' = x sin(dα) + y cos(dα)
            let pred_fx = (vx * ct - vy * st) - vx;
            let pred_fy = (vx * st + vy * ct) - vy;
            let res = ((fx - pred_fx).powi(2) + (fy - pred_fy).powi(2)).sqrt();
            if res < best_ang_res {
                best_ang_res = res;
                best_ang_idx = k - 1;
                best_ang_err = angle_misclosure_sec;
            }
        }
    }

    if best_ang_res < best_dist_res && best_ang_res < linear * 0.45 {
        let conf = (1.0 - best_ang_res / linear).clamp(0.45, 0.99);
        return FfiTraverseBlunder {
            kind: 2,
            index: best_ang_idx as u32,
            estimated_error: best_ang_err,
            residual_m: best_ang_res,
            confidence: conf,
        };
    }

    let conf = (1.0 - best_dist_res / linear).clamp(0.35, 0.99);
    FfiTraverseBlunder {
        kind: 1,
        index: best_dist_idx as u32,
        estimated_error: best_dist_err,
        residual_m: best_dist_res,
        confidence: conf,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn closed_square_left_angles_zero_misclosure() {
        let angles = [90.0, 90.0, 90.0, 90.0];
        let dists = [100.0, 100.0, 100.0, 100.0];
        let mut ca = [0.0; 4];
        let mut az = [0.0; 4];
        let mut dx = [0.0; 4];
        let mut dy = [0.0; 4];
        let mut cdx = [0.0; 4];
        let mut cdy = [0.0; 4];
        let mut pts = [0.0; 10];
        let s = adjust_traverse(
            1000.0,
            2000.0,
            false,
            0.0,
            0.0,
            0.0,
            false,
            0.0,
            &angles,
            &dists,
            true,
            true,
            ANGLE_CONVENTION_NONE,
            40.0,
            4000.0,
            false,
            &mut ca,
            &mut az,
            &mut dx,
            &mut dy,
            &mut cdx,
            &mut cdy,
            &mut pts,
        );
        assert_eq!(s.status, TRAVERSE_OK);
        assert_eq!(s.angle_convention, ANGLE_CONVENTION_INTERIOR);
        assert!(s.angle_misclosure_sec.abs() < 1e-12);
        assert!(s.linear_misclosure < 1e-11);
        assert!(s.relative_denominator.is_infinite());
        assert!((cdx.iter().sum::<f64>()).abs() < 1e-12);
        assert!((cdy.iter().sum::<f64>()).abs() < 1e-12);
    }

    #[test]
    fn closed_clockwise_right_angles_auto_detects_interior() {
        let angles = [108.0, 108.0, 108.0, 108.0, 107.98333333333333];
        let dists = [100.0; 5];
        let mut ca = [0.0; 5];
        let mut az = [0.0; 5];
        let mut dx = [0.0; 5];
        let mut dy = [0.0; 5];
        let mut cdx = [0.0; 5];
        let mut cdy = [0.0; 5];
        let mut pts = [0.0; 12];
        let s = adjust_traverse(
            0.0,
            0.0,
            false,
            0.0,
            0.0,
            45.0,
            false,
            0.0,
            &angles,
            &dists,
            false,
            true,
            ANGLE_CONVENTION_NONE,
            40.0,
            4000.0,
            true,
            &mut ca,
            &mut az,
            &mut dx,
            &mut dy,
            &mut cdx,
            &mut cdy,
            &mut pts,
        );
        assert_eq!(s.status, TRAVERSE_OK);
        assert_eq!(s.angle_convention, ANGLE_CONVENTION_INTERIOR);
        assert!((s.expected_angle_sum - 540.0).abs() < 1e-12);
        assert!((s.angle_misclosure_sec + 60.0).abs() < 1e-9);
    }
}
