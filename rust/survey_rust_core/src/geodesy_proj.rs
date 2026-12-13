//! 高斯-克吕格投影正反算、大地坐标 ↔ 空间直角坐标（ECEF）、七参数布尔莎与平面四参数变换及最小二乘拟合内核。
//!
//! 数学公式、展开阶数与收尾约定严格对齐 `packages/survey_core/lib/src/projection.dart`
//! 与 `packages/survey_core/lib/src/geodesy.dart`：
//! - 子午线弧长采用含 `e⁸` 项的完整级数；
//! - 高斯正算 `x` 展开到 `l⁶`、`y` 展开到 `l⁵`；
//! - 高斯反算牛顿迭代收敛阈值 `1e-12 rad`（最多 30 次），`B` 展开到 `y⁸`、`l` 展开到 `y⁷`；
//! - 七参数采用 Bursa-Wolf 位置矢量法小角度模型与 10 轮 Gauss-Newton 精化。

use std::f64::consts::PI;

const DEG2RAD: f64 = PI / 180.0;
const RAD2DEG: f64 = 180.0 / PI;
const ARCSEC_TO_RAD: f64 = PI / 648000.0;
const RAD_TO_ARCSEC: f64 = 648000.0 / PI;

pub const ERR_OK: i32 = 0;
pub const ERR_NULL_OR_EMPTY: i32 = -1;
pub const ERR_LAT_OUT_OF_RANGE: i32 = -2;
pub const ERR_LON_OUT_OF_RANGE: i32 = -3;
pub const ERR_ZONE_WIDTH_INVALID: i32 = -4;
pub const ERR_COORD_NOT_FINITE: i32 = -5;
pub const ERR_INVERSE_LAT_OUT_OF_RANGE: i32 = -6;
pub const ERR_ELLIPSOID_INVALID: i32 = -7;

struct ArcCoefficients {
    a0: f64,
    a2: f64,
    a4: f64,
    a6: f64,
    a8: f64,
}

#[inline]
fn ellipsoid_e2(inv_f: f64) -> Result<(f64, f64), i32> {
    if !inv_f.is_finite() || inv_f <= 1.0 {
        return Err(ERR_ELLIPSOID_INVALID);
    }
    let f = 1.0 / inv_f;
    let e2 = 2.0 * f - f * f;
    let ep2 = e2 / (1.0 - e2);
    Ok((e2, ep2))
}

#[inline]
fn arc_coefficients(e2: f64) -> ArcCoefficients {
    let e4 = e2 * e2;
    let e6 = e4 * e2;
    let e8 = e6 * e2;
    ArcCoefficients {
        a0: 1.0
            + 3.0 / 4.0 * e2
            + 45.0 / 64.0 * e4
            + 175.0 / 256.0 * e6
            + 11025.0 / 16384.0 * e8,
        a2: 3.0 / 8.0 * e2 + 15.0 / 32.0 * e4 + 525.0 / 1024.0 * e6 + 2205.0 / 4096.0 * e8,
        a4: 15.0 / 256.0 * e4 + 105.0 / 1024.0 * e6 + 2205.0 / 16384.0 * e8,
        a6: 35.0 / 3072.0 * e6 + 315.0 / 12288.0 * e8,
        a8: 315.0 / 131072.0 * e8,
    }
}

#[inline]
fn meridian_arc_length_rad(b_rad: f64, a: f64, e2: f64, c: &ArcCoefficients) -> f64 {
    a * (1.0 - e2)
        * (c.a0 * b_rad - c.a2 * (2.0 * b_rad).sin() + c.a4 * (4.0 * b_rad).sin()
            - c.a6 * (6.0 * b_rad).sin()
            + c.a8 * (8.0 * b_rad).sin())
}

#[inline]
pub fn gauss_zone_and_l0(lon_deg: f64, zone_width: i32) -> Result<(i32, f64), i32> {
    if !lon_deg.is_finite() || lon_deg.abs() > 180.0 {
        return Err(ERR_LON_OUT_OF_RANGE);
    }
    match zone_width {
        3 => {
            let zone = (lon_deg / 3.0).round() as i32;
            Ok((zone, 3.0 * (zone as f64)))
        }
        6 => {
            let zone = ((lon_deg + 3.0) / 6.0).ceil() as i32;
            Ok((zone, 6.0 * (zone as f64) - 3.0))
        }
        _ => Err(ERR_ZONE_WIDTH_INVALID),
    }
}

#[inline]
fn wrap_lon(lon_deg: f64) -> f64 {
    let mut v = lon_deg.rem_euclid(360.0);
    if v > 180.0 {
        v -= 360.0;
    }
    v
}

/// 批量高斯-克吕格投影正算：输入交错 `[lat_deg, lon_deg]`，输出交错 `[x, y, zone_f64, l0_deg]`。
pub fn gauss_forward_batch(
    lat_lon: &[f64],
    out_xy_zone_l0: &mut [f64],
    zone_width: i32,
    a: f64,
    inv_f: f64,
    false_easting: f64,
) -> i32 {
    if !a.is_finite() || a <= 0.0 || !false_easting.is_finite() {
        return ERR_ELLIPSOID_INVALID;
    }
    let (e2, ep2) = match ellipsoid_e2(inv_f) {
        Ok(v) => v,
        Err(code) => return code,
    };
    let coef = arc_coefficients(e2);

    for (idx, pair) in lat_lon.chunks_exact(2).enumerate() {
        let lat_deg = pair[0];
        let lon_deg = pair[1];
        if !lat_deg.is_finite() || lat_deg.abs() > 84.0 {
            return ERR_LAT_OUT_OF_RANGE;
        }
        let (zone, l0) = match gauss_zone_and_l0(lon_deg, zone_width) {
            Ok(v) => v,
            Err(code) => return code,
        };
        let b = lat_deg * DEG2RAD;
        let l = (lon_deg - l0) * DEG2RAD;
        let sin_b = b.sin();
        let cos_b = b.cos();
        let t = b.tan();
        let t2 = t * t;
        let t4 = t2 * t2;
        let eta2 = ep2 * cos_b * cos_b;
        let eta4 = eta2 * eta2;
        let c2 = cos_b * cos_b;
        let c3 = c2 * cos_b;
        let c5 = c3 * c2;
        let l2 = l * l;
        let l3 = l2 * l;
        let l4 = l2 * l2;
        let l5 = l4 * l;
        let l6 = l4 * l2;
        let n = a / (1.0 - e2 * sin_b * sin_b).sqrt();
        let arc = meridian_arc_length_rad(b, a, e2, &coef);
        let x = arc
            + n / 2.0 * sin_b * cos_b * l2
            + n / 24.0 * sin_b * c3 * (5.0 - t2 + 9.0 * eta2 + 4.0 * eta4) * l4
            + n / 720.0
                * sin_b
                * c5
                * (61.0 - 58.0 * t2 + t4 + 270.0 * eta2 - 330.0 * eta2 * t2)
                * l6;
        let y = n * cos_b * l
            + n / 6.0 * c3 * (1.0 - t2 + eta2) * l3
            + n / 120.0 * c5 * (5.0 - 18.0 * t2 + t4 + 14.0 * eta2 - 58.0 * eta2 * t2) * l5;
        let base = idx * 4;
        out_xy_zone_l0[base] = x;
        out_xy_zone_l0[base + 1] = y + false_easting;
        out_xy_zone_l0[base + 2] = zone as f64;
        out_xy_zone_l0[base + 3] = l0;
    }
    ERR_OK
}

/// 批量高斯-克吕格投影反算：输入交错 `[x, y]`，输出交错 `[lat_deg, lon_deg]`。
pub fn gauss_inverse_batch(
    xy: &[f64],
    out_lat_lon: &mut [f64],
    central_meridian_deg: f64,
    a: f64,
    inv_f: f64,
    false_easting: f64,
) -> i32 {
    if !a.is_finite() || a <= 0.0 || !false_easting.is_finite() {
        return ERR_ELLIPSOID_INVALID;
    }
    if !central_meridian_deg.is_finite() || central_meridian_deg.abs() > 180.0 {
        return ERR_LON_OUT_OF_RANGE;
    }
    let (e2, ep2) = match ellipsoid_e2(inv_f) {
        Ok(v) => v,
        Err(code) => return code,
    };
    let coef = arc_coefficients(e2);

    for (idx, pair) in xy.chunks_exact(2).enumerate() {
        let x = pair[0];
        let y = pair[1];
        if !x.is_finite() || !y.is_finite() {
            return ERR_COORD_NOT_FINITE;
        }
        let y_nat = y - false_easting;
        let mut bf = x / (a * (1.0 - e2) * coef.a0);
        for _ in 0..30 {
            let residual = x - meridian_arc_length_rad(bf, a, e2, &coef);
            let sin_bf = bf.sin();
            let w = 1.0 - e2 * sin_bf * sin_bf;
            let m = a * (1.0 - e2) / (w * w.sqrt());
            let step = residual / m;
            bf += step;
            if step.abs() < 1e-12 {
                break;
            }
        }
        let sin_bf = bf.sin();
        let cos_bf = bf.cos();
        let tf = bf.tan();
        let tf2 = tf * tf;
        let tf4 = tf2 * tf2;
        let tf6 = tf4 * tf2;
        let eta_f2 = ep2 * cos_bf * cos_bf;
        let w = 1.0 - e2 * sin_bf * sin_bf;
        let nf = a / w.sqrt();
        let mf = a * (1.0 - e2) / (w * w.sqrt());
        let y2 = y_nat * y_nat;
        let y3 = y2 * y_nat;
        let y4 = y2 * y2;
        let y5 = y4 * y_nat;
        let y6 = y4 * y2;
        let y7 = y6 * y_nat;
        let y8 = y4 * y4;
        let nf3 = nf * nf * nf;
        let nf5 = nf3 * nf * nf;
        let nf7 = nf5 * nf * nf;
        let b = bf - tf / (2.0 * mf * nf) * y2
            + tf / (24.0 * mf * nf3) * (5.0 + 3.0 * tf2 + eta_f2 - 9.0 * eta_f2 * tf2) * y4
            - tf / (720.0 * mf * nf5) * (61.0 + 90.0 * tf2 + 45.0 * tf4) * y6
            + tf / (40320.0 * mf * nf7)
                * (1385.0 + 3633.0 * tf2 + 4095.0 * tf4 + 1575.0 * tf6)
                * y8;
        let l = y_nat / (nf * cos_bf)
            - 1.0 / (6.0 * nf3 * cos_bf) * (1.0 + 2.0 * tf2 + eta_f2) * y3
            + 1.0 / (120.0 * nf5 * cos_bf)
                * (5.0 + 28.0 * tf2 + 24.0 * tf4 + 6.0 * eta_f2 + 8.0 * eta_f2 * tf2)
                * y5
            - 1.0 / (5040.0 * nf7 * cos_bf)
                * (61.0 + 662.0 * tf2 + 1320.0 * tf4 + 720.0 * tf6)
                * y7;
        let lat_deg = b * RAD2DEG;
        if !lat_deg.is_finite() || lat_deg.abs() > 84.0 {
            return ERR_INVERSE_LAT_OUT_OF_RANGE;
        }
        let lon_deg = wrap_lon(central_meridian_deg + l * RAD2DEG);
        let base = idx * 2;
        out_lat_lon[base] = lat_deg;
        out_lat_lon[base + 1] = lon_deg;
    }
    ERR_OK
}

/// 批量大地坐标（B°, L°, H m）→ 空间直角坐标（ECEF X, Y, Z m）。
pub fn blh_to_ecef_batch(blh: &[f64], out_xyz: &mut [f64], a: f64, inv_f: f64) -> i32 {
    if !a.is_finite() || a <= 0.0 {
        return ERR_ELLIPSOID_INVALID;
    }
    let (e2, _) = match ellipsoid_e2(inv_f) {
        Ok(v) => v,
        Err(code) => return code,
    };
    for (idx, row) in blh.chunks_exact(3).enumerate() {
        let lat_deg = row[0];
        let lon_deg = row[1];
        let h = row[2];
        if !lat_deg.is_finite() || lat_deg.abs() > 90.0 {
            return ERR_LAT_OUT_OF_RANGE;
        }
        if !lon_deg.is_finite() || lon_deg.abs() > 180.0 {
            return ERR_LON_OUT_OF_RANGE;
        }
        if !h.is_finite() {
            return ERR_COORD_NOT_FINITE;
        }
        let b = lat_deg * DEG2RAD;
        let l = lon_deg * DEG2RAD;
        let sin_b = b.sin();
        let cos_b = b.cos();
        let n = a / (1.0 - e2 * sin_b * sin_b).sqrt();
        let base = idx * 3;
        out_xyz[base] = (n + h) * cos_b * l.cos();
        out_xyz[base + 1] = (n + h) * cos_b * l.sin();
        out_xyz[base + 2] = (n * (1.0 - e2) + h) * sin_b;
    }
    ERR_OK
}

/// 批量空间直角坐标（ECEF X, Y, Z m）→ 大地坐标（B°, L°, H m）。
pub fn ecef_to_blh_batch(xyz: &[f64], out_blh: &mut [f64], a: f64, inv_f: f64) -> i32 {
    if !a.is_finite() || a <= 0.0 {
        return ERR_ELLIPSOID_INVALID;
    }
    let (e2, _) = match ellipsoid_e2(inv_f) {
        Ok(v) => v,
        Err(code) => return code,
    };
    for (idx, row) in xyz.chunks_exact(3).enumerate() {
        let x = row[0];
        let y = row[1];
        let z = row[2];
        if !x.is_finite() || !y.is_finite() || !z.is_finite() {
            return ERR_COORD_NOT_FINITE;
        }
        let p = (x * x + y * y).sqrt();
        let mut b = z.atan2(p * (1.0 - e2));
        for _ in 0..30 {
            let sin_b = b.sin();
            let n = a / (1.0 - e2 * sin_b * sin_b).sqrt();
            let next = (z + n * e2 * sin_b).atan2(p);
            let step = (next - b).abs();
            b = next;
            if step < 1e-12 {
                break;
            }
        }
        let sin_b = b.sin();
        let cos_b = b.cos();
        let w = 1.0 - e2 * sin_b * sin_b;
        let h = p * cos_b + z * sin_b - a * w.sqrt();
        let lon = y.atan2(x);
        let base = idx * 3;
        out_blh[base] = b * RAD2DEG;
        out_blh[base + 1] = lon * RAD2DEG;
        out_blh[base + 2] = h;
    }
    ERR_OK
}

/// 批量施加七参数布尔莎（位置矢量法）变换：`params = [dx, dy, dz, ex_arcsec, ey_arcsec, ez_arcsec, scale_ppm]`。
pub fn helmert7_apply_batch(xyz_in: &[f64], xyz_out: &mut [f64], params: &[f64; 7]) -> i32 {
    if params.iter().any(|v| !v.is_finite()) {
        return ERR_COORD_NOT_FINITE;
    }
    let dx = params[0];
    let dy = params[1];
    let dz = params[2];
    let ex = params[3] * ARCSEC_TO_RAD;
    let ey = params[4] * ARCSEC_TO_RAD;
    let ez = params[5] * ARCSEC_TO_RAD;
    let k = 1.0 + params[6] * 1e-6;
    for (idx, row) in xyz_in.chunks_exact(3).enumerate() {
        let (x, y, z) = (row[0], row[1], row[2]);
        let base = idx * 3;
        xyz_out[base] = dx + k * (x - ez * y + ey * z);
        xyz_out[base + 1] = dy + k * (ez * x + y - ex * z);
        xyz_out[base + 2] = dz + k * (-ey * x + ex * y + z);
    }
    ERR_OK
}

/// 批量施加平面四参数相似变换：`X' = dx + k(cosθ·X - sinθ·Y)`, `Y' = dy + k(sinθ·X + cosθ·Y)`。
pub fn similarity2d_apply_batch(
    xy_in: &[f64],
    xy_out: &mut [f64],
    dx: f64,
    dy: f64,
    scale: f64,
    rotation_rad: f64,
) -> i32 {
    if !dx.is_finite() || !dy.is_finite() || !scale.is_finite() || !rotation_rad.is_finite() {
        return ERR_COORD_NOT_FINITE;
    }
    let c = rotation_rad.cos();
    let s = rotation_rad.sin();
    for (idx, row) in xy_in.chunks_exact(2).enumerate() {
        let (x, y) = (row[0], row[1]);
        let base = idx * 2;
        xy_out[base] = dx + scale * (c * x - s * y);
        xy_out[base + 1] = dy + scale * (s * x + c * y);
    }
    ERR_OK
}

/// FFI 返回的平面四参数相似变换最小二乘拟合结果（ABI v8）。
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiSimilarity2DFitResult {
    /// 状态码：`0` 成功，`-1` 点数不足、重合、共线或非法。
    pub status: i32,
    pub dx: f64,
    pub dy: f64,
    pub scale: f64,
    pub rotation_rad: f64,
    pub rms: f64,
}

/// FFI 返回的七参数布尔莎最小二乘拟合结果（ABI v8）。
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiHelmert7FitResult {
    /// 状态码：`0` 成功，`-1` 点数不足、非法或法方程奇异。
    pub status: i32,
    pub dx: f64,
    pub dy: f64,
    pub dz: f64,
    pub ex_arcsec: f64,
    pub ey_arcsec: f64,
    pub ez_arcsec: f64,
    pub scale_ppm: f64,
    pub rms: f64,
}

fn is_collinear_xy(xy: &[f64]) -> bool {
    let n = xy.len() / 2;
    let mut i0 = 0usize;
    let mut i1 = 1usize;
    let mut best = -1.0_f64;
    for i in 0..n {
        let xi = xy[i * 2];
        let yi = xy[i * 2 + 1];
        for j in (i + 1)..n {
            let dx = xy[j * 2] - xi;
            let dy = xy[j * 2 + 1] - yi;
            let d2 = dx * dx + dy * dy;
            if d2 > best {
                best = d2;
                i0 = i;
                i1 = j;
            }
        }
    }
    if best <= 0.0 {
        return true;
    }
    let len = best.sqrt();
    let x0 = xy[i0 * 2];
    let y0 = xy[i0 * 2 + 1];
    let dx = xy[i1 * 2] - x0;
    let dy = xy[i1 * 2 + 1] - y0;
    let mut max_dev = 0.0_f64;
    for i in 0..n {
        let dev = ((xy[i * 2] - x0) * dy - (xy[i * 2 + 1] - y0) * dx).abs() / len;
        if dev > max_dev {
            max_dev = dev;
        }
    }
    max_dev <= 1e-9 * len
}

/// 平面四参数相似变换最小二乘拟合（ABI v8）。
///
/// 严格对齐 `packages/survey_core/lib/src/projection.dart::_fitSimilarity`。
pub fn fit_similarity2d(
    from_xy: &[f64],
    to_xy: &[f64],
    has_fixed_scale: bool,
    fixed_scale: f64,
    mut out_residuals: Option<&mut [f64]>,
) -> FfiSimilarity2DFitResult {
    let invalid = FfiSimilarity2DFitResult {
        status: ERR_NULL_OR_EMPTY,
        ..Default::default()
    };
    if from_xy.len() != to_xy.len() || from_xy.len() % 2 != 0 {
        return invalid;
    }
    let n = from_xy.len() / 2;
    if n < 2 {
        return invalid;
    }
    if let Some(ref res) = out_residuals {
        if res.len() < n {
            return invalid;
        }
    }
    if has_fixed_scale && (!fixed_scale.is_finite() || fixed_scale <= 0.0) {
        return invalid;
    }
    if from_xy.iter().any(|v| !v.is_finite()) || to_xy.iter().any(|v| !v.is_finite()) {
        return invalid;
    }

    let mut fx = 0.0;
    let mut fy = 0.0;
    let mut tx = 0.0;
    let mut ty = 0.0;
    for i in 0..n {
        fx += from_xy[i * 2];
        fy += from_xy[i * 2 + 1];
        tx += to_xy[i * 2];
        ty += to_xy[i * 2 + 1];
    }
    let nf = n as f64;
    fx /= nf;
    fy /= nf;
    tx /= nf;
    ty /= nf;

    let mut sxx = 0.0;
    let mut c = 0.0;
    let mut d = 0.0;
    let mut r2_max = 0.0_f64;
    for i in 0..n {
        let xc = from_xy[i * 2] - fx;
        let yc = from_xy[i * 2 + 1] - fy;
        let xpc = to_xy[i * 2] - tx;
        let ypc = to_xy[i * 2 + 1] - ty;
        let r2 = xc * xc + yc * yc;
        sxx += r2;
        c += xc * xpc + yc * ypc;
        d += xc * ypc - yc * xpc;
        if r2 > r2_max {
            r2_max = r2;
        }
    }
    if r2_max <= 0.0 {
        return invalid;
    }
    if n >= 3 && is_collinear_xy(from_xy) {
        return invalid;
    }

    let (a, b, scale) = if !has_fixed_scale {
        let a = c / sxx;
        let b = d / sxx;
        (a, b, (a * a + b * b).sqrt())
    } else {
        let theta = d.atan2(c);
        (
            fixed_scale * theta.cos(),
            fixed_scale * theta.sin(),
            fixed_scale,
        )
    };
    if !scale.is_finite() || scale <= 0.0 {
        return invalid;
    }
    let rotation_rad = b.atan2(a);
    let dx = tx - (a * fx - b * fy);
    let dy = ty - (b * fx + a * fy);

    let cos_r = rotation_rad.cos();
    let sin_r = rotation_rad.sin();
    let mut sum_sq = 0.0;
    for i in 0..n {
        let x = from_xy[i * 2];
        let y = from_xy[i * 2 + 1];
        let qx = dx + scale * (cos_r * x - sin_r * y);
        let qy = dy + scale * (sin_r * x + cos_r * y);
        let ex = qx - to_xy[i * 2];
        let ey = qy - to_xy[i * 2 + 1];
        let r = (ex * ex + ey * ey).sqrt();
        if let Some(ref mut res) = out_residuals {
            res[i] = r;
        }
        sum_sq += r * r;
    }

    FfiSimilarity2DFitResult {
        status: ERR_OK,
        dx,
        dy,
        scale,
        rotation_rad,
        rms: (sum_sq / nf).sqrt(),
    }
}

fn solve_linear_4x4(a: [[f64; 4]; 4], b: [f64; 4]) -> Option<[f64; 4]> {
    let mut aug = [[0.0_f64; 5]; 4];
    let mut scale = 0.0_f64;
    for i in 0..4 {
        for j in 0..4 {
            aug[i][j] = a[i][j];
        }
        aug[i][4] = b[i];
        let diag = a[i][i].abs();
        if diag > scale {
            scale = diag;
        }
    }
    if scale <= 0.0 || !scale.is_finite() {
        return None;
    }
    for col in 0..4 {
        let mut pivot = col;
        for r in (col + 1)..4 {
            if aug[r][col].abs() > aug[pivot][col].abs() {
                pivot = r;
            }
        }
        if aug[pivot][col].abs() <= 1e-12 * scale {
            return None;
        }
        if pivot != col {
            aug.swap(col, pivot);
        }
        let pv = aug[col][col];
        for r in (col + 1)..4 {
            let factor = aug[r][col] / pv;
            if factor == 0.0 {
                continue;
            }
            for c in col..5 {
                aug[r][c] -= factor * aug[col][c];
            }
        }
    }
    let mut x = [0.0_f64; 4];
    for i in (0..4).rev() {
        let mut s = aug[i][4];
        for j in (i + 1)..4 {
            s -= aug[i][j] * x[j];
        }
        x[i] = s / aug[i][i];
        if !x[i].is_finite() {
            return None;
        }
    }
    Some(x)
}

/// 七参数布尔莎（位置矢量法）最小二乘拟合（ABI v8）。
///
/// 严格对齐 `packages/survey_core/lib/src/geodesy.dart::fitHelmert7`（10 轮 Gauss-Newton 精化）。
pub fn fit_helmert7(
    from_xyz: &[f64],
    to_xyz: &[f64],
    mut out_residuals: Option<&mut [f64]>,
) -> FfiHelmert7FitResult {
    let invalid = FfiHelmert7FitResult {
        status: ERR_NULL_OR_EMPTY,
        ..Default::default()
    };
    if from_xyz.len() != to_xyz.len() || from_xyz.len() % 3 != 0 {
        return invalid;
    }
    let n = from_xyz.len() / 3;
    if n < 3 {
        return invalid;
    }
    if let Some(ref res) = out_residuals {
        if res.len() < n {
            return invalid;
        }
    }
    if from_xyz.iter().any(|v| !v.is_finite()) || to_xyz.iter().any(|v| !v.is_finite()) {
        return invalid;
    }

    let mut fx = 0.0;
    let mut fy = 0.0;
    let mut fz = 0.0;
    let mut tx = 0.0;
    let mut ty = 0.0;
    let mut tz = 0.0;
    for i in 0..n {
        fx += from_xyz[i * 3];
        fy += from_xyz[i * 3 + 1];
        fz += from_xyz[i * 3 + 2];
        tx += to_xyz[i * 3];
        ty += to_xyz[i * 3 + 1];
        tz += to_xyz[i * 3 + 2];
    }
    let nf = n as f64;
    fx /= nf;
    fy /= nf;
    fz /= nf;
    tx /= nf;
    ty /= nf;
    tz /= nf;

    let mut ex = 0.0;
    let mut ey = 0.0;
    let mut ez = 0.0;
    let mut m = 0.0;
    let mut converged = false;

    for _ in 0..10 {
        let mut ata = [[0.0_f64; 4]; 4];
        let mut atb = [0.0_f64; 4];
        let k = 1.0 + m;
        for i in 0..n {
            let cx = from_xyz[i * 3] - fx;
            let cy = from_xyz[i * 3 + 1] - fy;
            let cz = from_xyz[i * 3 + 2] - fz;
            let rx = cx - ez * cy + ey * cz;
            let ry = ez * cx + cy - ex * cz;
            let rz = -ey * cx + ex * cy + cz;
            let vx = k * rx - (to_xyz[i * 3] - tx);
            let vy = k * ry - (to_xyz[i * 3 + 1] - ty);
            let vz = k * rz - (to_xyz[i * 3 + 2] - tz);
            let jx = [0.0, k * cz, -k * cy, rx];
            let jy = [-k * cz, 0.0, k * cx, ry];
            let jz = [k * cy, -k * cx, 0.0, rz];
            for a in 0..4 {
                atb[a] += jx[a] * vx + jy[a] * vy + jz[a] * vz;
                for b in 0..4 {
                    ata[a][b] += jx[a] * jx[b] + jy[a] * jy[b] + jz[a] * jz[b];
                }
            }
        }
        let neg_atb = [-atb[0], -atb[1], -atb[2], -atb[3]];
        let Some(step) = solve_linear_4x4(ata, neg_atb) else {
            return invalid;
        };
        ex += step[0];
        ey += step[1];
        ez += step[2];
        m += step[3];
        let max_step = step.iter().fold(0.0_f64, |acc, v| acc.max(v.abs()));
        if max_step < 1e-16 {
            converged = true;
            break;
        }
    }

    if !converged && (!ex.is_finite() || !ey.is_finite() || !ez.is_finite() || !m.is_finite()) {
        return invalid;
    }

    let k = 1.0 + m;
    let rx = fx - ez * fy + ey * fz;
    let ry = ez * fx + fy - ex * fz;
    let rz = -ey * fx + ex * fy + fz;
    let dx = tx - k * rx;
    let dy = ty - k * ry;
    let dz = tz - k * rz;
    let ex_arcsec = ex * RAD_TO_ARCSEC;
    let ey_arcsec = ey * RAD_TO_ARCSEC;
    let ez_arcsec = ez * RAD_TO_ARCSEC;
    let scale_ppm = m * 1e6;

    let ex_r = ex_arcsec * ARCSEC_TO_RAD;
    let ey_r = ey_arcsec * ARCSEC_TO_RAD;
    let ez_r = ez_arcsec * ARCSEC_TO_RAD;
    let kk = 1.0 + scale_ppm * 1e-6;
    let mut sum_sq = 0.0;
    for i in 0..n {
        let x = from_xyz[i * 3];
        let y = from_xyz[i * 3 + 1];
        let z = from_xyz[i * 3 + 2];
        let qx = dx + kk * (x - ez_r * y + ey_r * z);
        let qy = dy + kk * (ez_r * x + y - ex_r * z);
        let qz = dz + kk * (-ey_r * x + ex_r * y + z);
        let dxr = qx - to_xyz[i * 3];
        let dyr = qy - to_xyz[i * 3 + 1];
        let dzr = qz - to_xyz[i * 3 + 2];
        let r = (dxr * dxr + dyr * dyr + dzr * dzr).sqrt();
        if let Some(ref mut res) = out_residuals {
            res[i] = r;
        }
        sum_sq += r * r;
    }

    FfiHelmert7FitResult {
        status: ERR_OK,
        dx,
        dy,
        dz,
        ex_arcsec,
        ey_arcsec,
        ez_arcsec,
        scale_ppm,
        rms: (sum_sq / nf).sqrt(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const CGCS2000_A: f64 = 6378137.0;
    const CGCS2000_INV_F: f64 = 298.257222101;

    #[test]
    fn gauss_forward_inverse_roundtrip_sub_nanodegree() {
        let input = [27.7256, 106.9274, 39.9042, 116.4074];
        let mut fwd = [0.0; 8];
        assert_eq!(
            gauss_forward_batch(&input, &mut fwd, 3, CGCS2000_A, CGCS2000_INV_F, 500000.0),
            ERR_OK
        );
        assert_eq!(fwd[2] as i32, 36);
        assert_eq!(fwd[3], 108.0);
        assert_eq!(fwd[6] as i32, 39);
        assert_eq!(fwd[7], 117.0);

        let mut inv1 = [0.0; 2];
        assert_eq!(
            gauss_inverse_batch(&fwd[0..2], &mut inv1, fwd[3], CGCS2000_A, CGCS2000_INV_F, 500000.0),
            ERR_OK
        );
        assert!((inv1[0] - 27.7256).abs() < 1e-9);
        assert!((inv1[1] - 106.9274).abs() < 1e-9);
    }

    #[test]
    fn ecef_and_helmert7_roundtrip() {
        let blh = [30.5, 114.3, 128.45];
        let mut xyz = [0.0; 3];
        let mut back = [0.0; 3];
        assert_eq!(blh_to_ecef_batch(&blh, &mut xyz, CGCS2000_A, CGCS2000_INV_F), ERR_OK);
        assert_eq!(ecef_to_blh_batch(&xyz, &mut back, CGCS2000_A, CGCS2000_INV_F), ERR_OK);
        assert!((back[0] - blh[0]).abs() < 1e-9);
        assert!((back[1] - blh[1]).abs() < 1e-9);
        assert!((back[2] - blh[2]).abs() < 1e-4);

        let params = [10.0, -5.0, 2.5, 1.2, -0.8, 0.5, 3.0];
        let mut shifted = [0.0; 3];
        assert_eq!(helmert7_apply_batch(&xyz, &mut shifted, &params), ERR_OK);
        assert!((shifted[0] - xyz[0]).abs() > 1.0);
    }

    #[test]
    fn similarity2d_and_helmert7_least_squares_fit() {
        let from_xy = [0.0, 0.0, 100.0, 0.0, 100.0, 100.0, 0.0, 100.0];
        let mut to_xy = [0.0; 8];
        let true_rot = 0.05;
        assert_eq!(
            similarity2d_apply_batch(&from_xy, &mut to_xy, 12.5, -7.25, 1.0002, true_rot),
            ERR_OK
        );
        let mut res2d = [0.0; 4];
        let fit2d = fit_similarity2d(&from_xy, &to_xy, false, 1.0, Some(&mut res2d));
        assert_eq!(fit2d.status, ERR_OK);
        assert!((fit2d.dx - 12.5).abs() < 1e-11);
        assert!((fit2d.dy + 7.25).abs() < 1e-11);
        assert!((fit2d.scale - 1.0002).abs() < 1e-12);
        assert!((fit2d.rotation_rad - true_rot).abs() < 1e-12);
        assert!(fit2d.rms < 1e-11);

        let from_xyz = [
            -2177000.0, 4388000.0, 4070000.0,
            -2075000.0, 4490000.0, 4020000.0,
            -2120000.0, 4340000.0, 4172000.0,
            -2240000.0, 4430000.0, 4095000.0,
        ];
        let true_p7 = [12.34, -5.67, 8.91, 1.25, -0.75, 2.1, 4.5];
        let mut to_xyz = [0.0; 12];
        assert_eq!(helmert7_apply_batch(&from_xyz, &mut to_xyz, &true_p7), ERR_OK);
        let mut res7 = [0.0; 4];
        let fit7 = fit_helmert7(&from_xyz, &to_xyz, Some(&mut res7));
        assert_eq!(fit7.status, ERR_OK);
        assert!((fit7.dx - true_p7[0]).abs() < 1e-6);
        assert!((fit7.dy - true_p7[1]).abs() < 1e-6);
        assert!((fit7.dz - true_p7[2]).abs() < 1e-6);
        assert!((fit7.ex_arcsec - true_p7[3]).abs() < 1e-7);
        assert!((fit7.ey_arcsec - true_p7[4]).abs() < 1e-7);
        assert!((fit7.ez_arcsec - true_p7[5]).abs() < 1e-7);
        assert!((fit7.scale_ppm - true_p7[6]).abs() < 1e-6);
        assert!(fit7.rms < 1e-9);
    }
}
