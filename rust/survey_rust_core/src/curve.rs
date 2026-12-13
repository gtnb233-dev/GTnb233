//! 平曲线与竖曲线要素及支距内核（ABI v8）。
//!
//! 公式、数值稳定化写法与参数校验错误码严格对齐
//! `packages/survey_core/lib/src/curve.dart`。

use std::f64::consts::PI;

const DEG2RAD: f64 = PI / 180.0;
const RAD2DEG: f64 = 180.0 / PI;

pub const CURVE_OK: i32 = 0;
pub const CURVE_ERR_RADIUS_INVALID: i32 = -1;
pub const CURVE_ERR_ANGLE_INVALID: i32 = -2;
pub const CURVE_ERR_TRANSITION_INVALID: i32 = -3;
pub const CURVE_ERR_VALUE_NOT_FINITE: i32 = -4;

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiCircularCurveResult {
    pub status: i32,
    pub tangent: f64,
    pub curve_length: f64,
    pub external: f64,
    pub chord_length: f64,
    pub mid_ordinate: f64,
    pub tangent_defect: f64,
    pub zy_station: f64,
    pub qz_station: f64,
    pub yz_station: f64,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiCurveOffsetResult {
    pub status: i32,
    pub x: f64,
    pub y: f64,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiClothoidCurveResult {
    pub status: i32,
    pub parameter: f64,
    pub transition_angle_deg: f64,
    pub shift_p: f64,
    pub tangent_offset_m: f64,
    pub tangent: f64,
    pub curve_length: f64,
    pub circular_length: f64,
    pub external: f64,
    pub tangent_defect: f64,
    pub zh_station: f64,
    pub hy_station: f64,
    pub qz_station: f64,
    pub yh_station: f64,
    pub hz_station: f64,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiVerticalCurveResult {
    pub grade_change: f64,
    pub tangent: f64,
    pub curve_length: f64,
    pub external: f64,
    pub bvc_station: f64,
    pub bvc_elevation: f64,
    pub evc_station: f64,
    pub evc_elevation: f64,
    pub is_crest: u32,
}

#[inline]
fn check_horizontal_curve(
    radius: f64,
    alpha_deg: Option<f64>,
    transition_length: Option<f64>,
) -> i32 {
    if !radius.is_finite() || radius <= 0.0 {
        return CURVE_ERR_RADIUS_INVALID;
    }
    if let Some(a) = alpha_deg {
        if !(a > 0.0 && a < 180.0) {
            return CURVE_ERR_ANGLE_INVALID;
        }
    }
    if let Some(ls) = transition_length {
        if !ls.is_finite() || ls < 0.0 {
            return CURVE_ERR_TRANSITION_INVALID;
        }
    }
    CURVE_OK
}

/// 圆曲线主要素及三大主点里程。
pub fn circular_curve(alpha_deg: f64, radius: f64, jd_station: f64) -> FfiCircularCurveResult {
    let code = check_horizontal_curve(radius, Some(alpha_deg), None);
    if code != CURVE_OK {
        return FfiCircularCurveResult {
            status: code,
            ..Default::default()
        };
    }
    let a = alpha_deg * DEG2RAD;
    let half = a / 2.0;
    let t = radius * half.tan();
    let l = radius * a;
    let c = radius * (2.0 * half.sin());
    let sin_quarter = (half / 2.0).sin();
    let m = radius * (2.0 * sin_quarter * sin_quarter);
    let e = m / half.cos();
    let q = t + (t - l);
    let zy = jd_station - t;
    let qz = zy + l / 2.0;
    let yz = zy + l;
    if ![jd_station, t, l, e, c, m, q, zy, qz, yz]
        .iter()
        .all(|v| v.is_finite())
    {
        return FfiCircularCurveResult {
            status: CURVE_ERR_VALUE_NOT_FINITE,
            ..Default::default()
        };
    }
    FfiCircularCurveResult {
        status: CURVE_OK,
        tangent: t,
        curve_length: l,
        external: e,
        chord_length: c,
        mid_ordinate: m,
        tangent_defect: q,
        zy_station: zy,
        qz_station: qz,
        yz_station: yz,
    }
}

/// 圆曲线切线支距。
pub fn circular_curve_offset(radius: f64, arc_length: f64) -> FfiCurveOffsetResult {
    let code = check_horizontal_curve(radius, None, None);
    if code != CURVE_OK {
        return FfiCurveOffsetResult {
            status: code,
            ..Default::default()
        };
    }
    let phi = arc_length / radius;
    let sin_half = (phi / 2.0).sin();
    let x = radius * phi.sin();
    let y = radius * (2.0 * sin_half * sin_half);
    if !arc_length.is_finite() || !x.is_finite() || !y.is_finite() {
        return FfiCurveOffsetResult {
            status: CURVE_ERR_VALUE_NOT_FINITE,
            ..Default::default()
        };
    }
    FfiCurveOffsetResult {
        status: CURVE_OK,
        x,
        y,
    }
}

/// 带对称缓和曲线的基本型平曲线要素及五大主点里程。
pub fn clothoid_curve(
    alpha_deg: f64,
    radius: f64,
    transition_length: f64,
    jd_station: f64,
) -> FfiClothoidCurveResult {
    let code = check_horizontal_curve(radius, Some(alpha_deg), Some(transition_length));
    if code != CURVE_OK {
        return FfiClothoidCurveResult {
            status: code,
            ..Default::default()
        };
    }
    let a = alpha_deg * DEG2RAD;
    let ls = transition_length;
    let ratio = ls / radius;
    let ratio2 = ratio * ratio;
    let beta_deg = (ratio / 2.0) * RAD2DEG;
    let parameter = radius.sqrt() * ls.sqrt();
    let p = ls * ratio * (1.0 / 24.0 - ratio2 / 2688.0);
    let m = ls * (0.5 - ratio2 / 240.0);
    let t = (radius + p) * (a / 2.0).tan() + m;
    let ly = radius * a - ls;
    let l = radius * a + ls;
    let sin_quarter = (a / 4.0).sin();
    let e = (radius * (2.0 * sin_quarter * sin_quarter) + p) / (a / 2.0).cos();
    let q = t + (t - l);
    let zh = jd_station - t;
    let hy = zh + ls;
    let qz = zh + l / 2.0;
    let yh = zh + l - ls;
    let hz = zh + l;
    if ![
        jd_station, parameter, beta_deg, p, m, t, ly, l, e, q, zh, hy, qz, yh, hz,
    ]
    .iter()
    .all(|v| v.is_finite())
    {
        return FfiClothoidCurveResult {
            status: CURVE_ERR_VALUE_NOT_FINITE,
            ..Default::default()
        };
    }
    FfiClothoidCurveResult {
        status: CURVE_OK,
        parameter,
        transition_angle_deg: beta_deg,
        shift_p: p,
        tangent_offset_m: m,
        tangent: t,
        curve_length: l,
        circular_length: ly,
        external: e,
        tangent_defect: q,
        zh_station: zh,
        hy_station: hy,
        qz_station: qz,
        yh_station: yh,
        hz_station: hz,
    }
}

/// 缓和曲线段切线支距。
pub fn clothoid_offset(
    radius: f64,
    transition_length: f64,
    arc_length: f64,
) -> FfiCurveOffsetResult {
    let code = check_horizontal_curve(radius, None, Some(transition_length));
    if code != CURVE_OK {
        return FfiCurveOffsetResult {
            status: code,
            ..Default::default()
        };
    }
    if transition_length == 0.0 {
        return circular_curve_offset(radius, arc_length);
    }
    let ratio = (arc_length / radius) * (arc_length / transition_length);
    let ratio2 = ratio * ratio;
    let x = arc_length * (1.0 - ratio2 / 40.0);
    let y = arc_length * (ratio * (1.0 / 6.0 - ratio2 / 336.0));
    if !arc_length.is_finite() || !x.is_finite() || !y.is_finite() {
        return FfiCurveOffsetResult {
            status: CURVE_ERR_VALUE_NOT_FINITE,
            ..Default::default()
        };
    }
    FfiCurveOffsetResult {
        status: CURVE_OK,
        x,
        y,
    }
}

/// 竖曲线主要素（二次抛物线模型）。
pub fn vertical_curve(
    grade_in: f64,
    grade_out: f64,
    radius: f64,
    vpi_station: f64,
    vpi_elevation: f64,
) -> FfiVerticalCurveResult {
    let w = grade_out - grade_in;
    let l = radius * w.abs();
    let t = l / 2.0;
    let e = if radius == 0.0 {
        0.0
    } else {
        t * t / (2.0 * radius)
    };
    let bvc_station = vpi_station - t;
    let bvc_elevation = vpi_elevation - grade_in * t;
    let evc_station = vpi_station + t;
    let evc_elevation = vpi_elevation + grade_out * t;
    FfiVerticalCurveResult {
        grade_change: w,
        tangent: t,
        curve_length: l,
        external: e,
        bvc_station,
        bvc_elevation,
        evc_station,
        evc_elevation,
        is_crest: if w < 0.0 { 1 } else { 0 },
    }
}

/// 竖曲线内或切线延长段任一里程的设计高程。
#[allow(clippy::too_many_arguments)]
pub fn vertical_elevation_at(
    grade_in: f64,
    grade_out: f64,
    grade_change: f64,
    curve_length: f64,
    vpi_station: f64,
    vpi_elevation: f64,
    bvc_station: f64,
    bvc_elevation: f64,
    evc_station: f64,
    station: f64,
) -> f64 {
    let in_range = station >= bvc_station && station <= evc_station;
    if !in_range {
        let delta = station - vpi_station;
        return if delta <= 0.0 {
            vpi_elevation + grade_in * delta
        } else {
            vpi_elevation + grade_out * delta
        };
    }
    if curve_length <= 0.0 {
        return vpi_elevation + grade_in * (station - vpi_station);
    }
    let x = station - bvc_station;
    let k = grade_change / (2.0 * curve_length);
    bvc_elevation + grade_in * x + k * x * x
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn circular_clothoid_and_vertical_curves_match_formulas() {
        let cc = circular_curve(60.0, 500.0, 1000.0);
        assert_eq!(cc.status, CURVE_OK);
        assert!((cc.tangent - 500.0 * (30.0 * DEG2RAD).tan()).abs() < 1e-12);
        assert!((cc.chord_length - 500.0).abs() < 1e-12);

        let cl = clothoid_curve(45.0, 400.0, 80.0, 2000.0);
        assert_eq!(cl.status, CURVE_OK);
        assert!((cl.parameter - (400.0_f64 * 80.0).sqrt()).abs() < 1e-12);
        assert!((cl.hz_station - (cl.zh_station + cl.curve_length)).abs() < 1e-12);

        let vc = vertical_curve(0.03, -0.02, 5000.0, 1200.0, 100.0);
        assert_eq!(vc.is_crest, 1);
        assert!((vc.curve_length - 250.0).abs() < 1e-12);
        let h_vpi = vertical_elevation_at(
            0.03,
            -0.02,
            vc.grade_change,
            vc.curve_length,
            1200.0,
            100.0,
            vc.bvc_station,
            vc.bvc_elevation,
            vc.evc_station,
            1200.0,
        );
        assert!((h_vpi - (100.0 - vc.external)).abs() < 1e-12);
    }
}
