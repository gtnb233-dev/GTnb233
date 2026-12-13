pub mod curve;
pub mod dxf_parser;
pub mod dxf_writer;
pub mod earthwork;
pub mod geodesy_proj;
pub mod intersection;
pub mod leveling;
pub mod spatial_index;
pub mod tin_earthwork;
pub mod traverse;

use std::ffi::CStr;
use std::os::raw::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};

use curve::{
    circular_curve, circular_curve_offset, clothoid_curve, clothoid_offset, vertical_curve,
    vertical_elevation_at, FfiCircularCurveResult, FfiClothoidCurveResult, FfiCurveOffsetResult,
    FfiVerticalCurveResult, CURVE_ERR_VALUE_NOT_FINITE,
};
use dxf_parser::{parse_ascii_dxf, summarize_dxf};
use dxf_writer::{generate_layered_dxf, DxfPointSpec, DxfPolylineSpec};
use earthwork::{
    compute_grid_earthwork, compute_polygon_metrics, FfiGridCellVolume, FfiGridVolumeSummary,
    FfiPolygonMetrics,
};
use geodesy_proj::{
    blh_to_ecef_batch, ecef_to_blh_batch, fit_helmert7, fit_similarity2d, gauss_forward_batch,
    gauss_inverse_batch, helmert7_apply_batch, similarity2d_apply_batch, FfiHelmert7FitResult,
    FfiSimilarity2DFitResult, ERR_NULL_OR_EMPTY,
};
use intersection::{
    angular_resection, distance_intersection, forward_intersection, FfiDistanceIntersectionResult,
    FfiForwardIntersectionResult, FfiPoint2Result, DIST_INTERSECT_ERR_COINCIDENT,
    INTERSECT_ERR_INVALID,
};
use leveling::{
    adjust_leveling_route, check_leveling_stations_v2, diagnose_leveling_blunder,
    FfiLevelingBlunder, FfiLevelingRouteSummary,
};
use spatial_index::find_nearest_point_2d;
use tin_earthwork::{compute_tin_volume, TinPoint};
use traverse::{
    adjust_traverse, diagnose_traverse_blunder, FfiTraverseBlunder, FfiTraverseSummary,
    TRAVERSE_ERR_INVALID,
};

/// FFI 返回的 DXF 实体统计结构。
#[repr(C)]
pub struct FfiDxfCounts {
    /// 点实体数量。
    pub point_count: u32,
    /// 直线实体数量。
    pub line_count: u32,
    /// 多段线实体数量。
    pub polyline_count: u32,
    /// 总顶点数。
    pub total_vertices: u32,
}

/// FFI 返回的 TIN 土方量计算结果（单位 m³ / m²）。
#[repr(C)]
pub struct FfiEarthworkResult {
    /// 挖方总量（m³）。
    pub cut_volume: f64,
    /// 填方总量（m³）。
    pub fill_volume: f64,
    /// 净方量（挖方 − 填方，m³）。
    pub net_volume: f64,
    /// 平面投影总面积（m²）。
    pub plan_area: f64,
}

/// 返回当前 Rust FFI 内核的 ABI 版本号（当前为 `9`）。
#[no_mangle]
pub extern "C" fn survey_rust_abi_version() -> u32 {
    9
}

/// 对交错排列的 `(dx, dy, length)` 导线边长行分配坐标闭合差。
///
/// 按边长比例或坐标增量绝对值比例（`by_component != 0` 且两方向总绝对增量均大于 0）分配，
/// 并由最后一条边吸收浮点残差，确保平差后增量之和严格等于 `(target_x, target_y)`。
///
/// # Safety
/// `input` 与 `output` 必须互不重叠，且分别指向至少 `count × 3` 与 `count × 2` 个有效 `f64`。
#[no_mangle]
pub unsafe extern "C" fn survey_traverse_distribute(
    input: *const f64,
    output: *mut f64,
    count: u32,
    fx: f64,
    fy: f64,
    target_x: f64,
    target_y: f64,
    by_component: u32,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if input.is_null() || output.is_null() || count == 0 {
            return;
        }
        let Some(input_len) = (count as usize).checked_mul(3) else {
            return;
        };
        if (count as usize).checked_mul(2).is_none() {
            return;
        }
        let input = unsafe { std::slice::from_raw_parts(input, input_len) };
        let (sum_x, sum_y, sum_length) = input
            .chunks_exact(3)
            .fold((0.0, 0.0, 0.0), |(x, y, length), row| {
                (x + row[0].abs(), y + row[1].abs(), length + row[2])
            });
        let use_component = by_component != 0 && sum_x > 0.0 && sum_y > 0.0;
        let mut placed_x = 0.0;
        let mut placed_y = 0.0;
        for (index, row) in input.chunks_exact(3).take(count as usize - 1).enumerate() {
            let share = if sum_length <= 0.0 {
                0.0
            } else {
                row[2] / sum_length
            };
            let x = row[0]
                - fx * if use_component {
                    row[0].abs() / sum_x
                } else {
                    share
                };
            let y = row[1]
                - fy * if use_component {
                    row[1].abs() / sum_y
                } else {
                    share
                };
            unsafe {
                output.add(index * 2).write(x);
                output.add(index * 2 + 1).write(y);
            }
            placed_x += x;
            placed_y += y;
        }
        let last = (count as usize - 1) * 2;
        unsafe {
            output.add(last).write(target_x - placed_x);
            output.add(last + 1).write(target_y - placed_y);
        }
    }));
}

/// FFI 返回的单个双面尺水准测站计算与检核结果。
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiLevelingStation {
    /// 后视距（m）。
    pub back_distance: f64,
    /// 前视距（m）。
    pub front_distance: f64,
    /// 本站视距差（m）。
    pub distance_diff: f64,
    /// 累计视距差（m）。
    pub cumulative_diff: f64,
    /// 后尺常数差 `K + 黑 − 红`（mm）。
    pub back_constant: f64,
    /// 前尺常数差 `K + 黑 − 红`（mm）。
    pub front_constant: f64,
    /// 黑面高差（mm）。
    pub black_diff: f64,
    /// 红面高差（mm）。
    pub red_diff: f64,
    /// 高差中数（mm）。
    pub mean_diff: f64,
    /// 超限标志位掩码（见 `survey_leveling_check`）。
    pub issues: u32,
}

/// 计算并检核四等水准双面尺整条路线（ABI v5）。
///
/// 每行输入包含 14 个 `f64`：
/// `[back_distance, front_distance, back_black, back_red, front_black, front_red,
///   k_back, k_front, back_upper, back_lower, front_upper, front_lower,
///   has_back_direct, has_front_direct]`。
///
/// `issues` 位掩码含义：
/// - bit 0：后尺 `|K+黑−红| > 3.0 mm`
/// - bit 1：前尺 `|K+黑−红| > 3.0 mm`
/// - bit 2：单站视距差 `|d| > distance_limit`
/// - bit 3：累计视距差 `|Σd| > 10.0 m`
/// - bit 4：视线长度超限（`> sight_limit`）
/// - bit 5：红黑面高差之差超限（`> height_limit`）
/// - bit 6：视线高过低（`<= min_sight_height_mm`，默认 `200 mm` 即 `0.2 m`）
/// - bit 7：累计视距差接近限差预警（`7.0 < |Σd| <= 10.0`）
///
/// # Safety
/// `input` 与 `output` 必须互不重叠，且分别指向至少 `count × 14` 个 `f64` 与 `count` 个 `FfiLevelingStation`。
#[no_mangle]
pub unsafe extern "C" fn survey_leveling_check(
    input: *const f64,
    output: *mut FfiLevelingStation,
    count: u32,
    distance_limit: f64,
    sight_limit: f64,
    height_limit: f64,
    min_sight_height_mm: f64,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if input.is_null() || output.is_null() || count == 0 {
            return;
        }
        let Some(input_len) = (count as usize).checked_mul(14) else {
            return;
        };
        let input = unsafe { std::slice::from_raw_parts(input, input_len) };
        let mut cumulative_diff = 0.0;
        for (index, values) in input.chunks_exact(14).enumerate() {
            let [back_distance, front_distance, back_black, back_red, front_black, front_red, k_back, k_front, back_upper, back_lower, front_upper, front_lower, has_back_direct, has_front_direct] =
                values
            else {
                unreachable!()
            };
            let distance_diff = back_distance - front_distance;
            cumulative_diff += distance_diff;
            let back_constant = k_back + back_black - back_red;
            let front_constant = k_front + front_black - front_red;
            let black_diff = back_black - front_black;
            let red_diff = back_red - front_red;
            let mean_diff = (black_diff + red_diff - (k_back - k_front)) / 2.0;

            let back_sight_height_ok = *back_black > min_sight_height_mm
                && *back_red > min_sight_height_mm
                && (*has_back_direct > 0.5
                    || (*back_lower > min_sight_height_mm && *back_upper > min_sight_height_mm));
            let front_sight_height_ok = *front_black > min_sight_height_mm
                && *front_red > min_sight_height_mm
                && (*has_front_direct > 0.5
                    || (*front_lower > min_sight_height_mm && *front_upper > min_sight_height_mm));

            let cumulative_ok = cumulative_diff.abs() <= 10.0 + 1e-9;
            let cum_stadia_warning = cumulative_ok && cumulative_diff.abs() > 7.0;

            let limits = [
                back_constant.abs() <= 3.0,
                front_constant.abs() <= 3.0,
                distance_diff.abs() <= distance_limit + 1e-9,
                cumulative_ok,
                *back_distance <= sight_limit + 1e-9 && *front_distance <= sight_limit + 1e-9,
                (black_diff - red_diff + k_back - k_front).abs() <= height_limit,
                back_sight_height_ok && front_sight_height_ok,
            ];
            let mut issues = limits.iter().enumerate().fold(
                0u32,
                |mask, (bit, ok)| if *ok { mask } else { mask | (1 << bit) },
            );
            if cum_stadia_warning {
                issues |= 1 << 7;
            }
            unsafe {
                output.add(index).write(FfiLevelingStation {
                    back_distance: *back_distance,
                    front_distance: *front_distance,
                    distance_diff,
                    cumulative_diff,
                    back_constant,
                    front_constant,
                    black_diff,
                    red_diff,
                    mean_diff,
                    issues,
                })
            };
        }
    }));
}

/// 统计 UTF-8 编码的 ASCII DXF 文本中的实体数量。
///
/// # Safety
/// `dxf_utf8` 为空指针时返回全零；非空时必须是以 NUL 结尾的有效 C 字符串指针。
#[no_mangle]
pub unsafe extern "C" fn survey_dxf_count_entities(dxf_utf8: *const c_char) -> FfiDxfCounts {
    let zero = FfiDxfCounts {
        point_count: 0,
        line_count: 0,
        polyline_count: 0,
        total_vertices: 0,
    };
    catch_unwind(AssertUnwindSafe(|| {
        if dxf_utf8.is_null() {
            return zero;
        }
        let text = unsafe { CStr::from_ptr(dxf_utf8) }.to_string_lossy();
        let entities = parse_ascii_dxf(&text);
        let summary = summarize_dxf(&entities);
        FfiDxfCounts {
            point_count: summary.point_count as u32,
            line_count: summary.line_count as u32,
            polyline_count: summary.polyline_count as u32,
            total_vertices: summary.total_vertices as u32,
        }
    }))
    .unwrap_or(FfiDxfCounts {
        point_count: 0,
        line_count: 0,
        polyline_count: 0,
        total_vertices: 0,
    })
}

/// 计算平坦 `xyz` 点集与三角形索引缓冲区构成的不规则三角网（TIN）挖填方量。
///
/// # Safety
/// `xyz_ptr` 须指向至少 `point_count * 3` 个 `f64`，`tri_ptr` 须指向至少 `tri_count * 3` 个 `u32`。
#[no_mangle]
pub unsafe extern "C" fn survey_tin_compute_volume(
    xyz_ptr: *const f64,
    point_count: u32,
    tri_ptr: *const u32,
    tri_count: u32,
    design_z: f64,
) -> FfiEarthworkResult {
    let zero = FfiEarthworkResult {
        cut_volume: 0.0,
        fill_volume: 0.0,
        net_volume: 0.0,
        plan_area: 0.0,
    };
    catch_unwind(AssertUnwindSafe(|| {
        if xyz_ptr.is_null() || tri_ptr.is_null() || point_count == 0 || tri_count == 0 {
            return zero;
        }
        let (Some(xyz_len), Some(tri_len)) = (
            (point_count as usize).checked_mul(3),
            (tri_count as usize).checked_mul(3),
        ) else {
            return zero;
        };
        let xyz = unsafe { std::slice::from_raw_parts(xyz_ptr, xyz_len) };
        let tris_raw = unsafe { std::slice::from_raw_parts(tri_ptr, tri_len) };

        let points: Vec<TinPoint> = xyz
            .chunks_exact(3)
            .map(|c| TinPoint {
                x: c[0],
                y: c[1],
                z: c[2],
            })
            .collect();
        let tris: Vec<[usize; 3]> = tris_raw
            .chunks_exact(3)
            .map(|t| [t[0] as usize, t[1] as usize, t[2] as usize])
            .collect();

        let res = compute_tin_volume(&points, &tris, design_z);
        FfiEarthworkResult {
            cut_volume: res.cut_volume,
            fill_volume: res.fill_volume,
            net_volume: res.net_volume,
            plan_area: res.plan_area,
        }
    }))
    .unwrap_or(FfiEarthworkResult {
        cut_volume: 0.0,
        fill_volume: 0.0,
        net_volume: 0.0,
        plan_area: 0.0,
    })
}

/// 在 `(xs, ys)` 平面点集中查找距离 `(target_x, target_y)` 最近的点下标；为空或超限时返回 `-1`。
///
/// # Safety
/// `xs_ptr` 与 `ys_ptr` 必须至少指向 `count` 个 `f64`。
#[no_mangle]
pub unsafe extern "C" fn survey_spatial_nearest_2d(
    xs_ptr: *const f64,
    ys_ptr: *const f64,
    count: u32,
    target_x: f64,
    target_y: f64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if xs_ptr.is_null() || ys_ptr.is_null() || count == 0 {
            return -1;
        }
        let xs = unsafe { std::slice::from_raw_parts(xs_ptr, count as usize) };
        let ys = unsafe { std::slice::from_raw_parts(ys_ptr, count as usize) };
        find_nearest_point_2d(xs, ys, target_x, target_y)
            .and_then(|m| i32::try_from(m.index).ok())
            .unwrap_or(-1)
    }))
    .unwrap_or(-1)
}

/// 解析 ASCII DXF 实体并返回 UTF-8 JSON 字符串。调用方负责且仅可调用一次 `survey_string_free` 释放。
///
/// # Safety
/// `source` 必须是指向以 NUL 结尾的有效 UTF-8 字符串的指针（可为空指针）。
#[no_mangle]
pub unsafe extern "C" fn survey_dxf_parse_json(source: *const c_char) -> *mut c_char {
    use dxf_parser::DxfEntity;
    use serde_json::json;
    use std::ffi::CString;

    catch_unwind(AssertUnwindSafe(|| {
        if source.is_null() {
            return std::ptr::null_mut();
        }
        let Ok(source) = unsafe { CStr::from_ptr(source) }.to_str() else {
            return std::ptr::null_mut();
        };
        let rows: Vec<_> = parse_ascii_dxf(source)
            .into_iter()
            .map(|entity| match entity {
                DxfEntity::Point { layer, x, y, z } => json!(["point", layer, x, y, z]),
                DxfEntity::Line {
                    layer,
                    x1,
                    y1,
                    z1,
                    x2,
                    y2,
                    z2,
                } => json!(["line", layer, x1, y1, z1, x2, y2, z2]),
                DxfEntity::LwPolyline {
                    layer,
                    closed,
                    vertices,
                } => json!(["polyline", layer, closed, vertices]),
            })
            .collect();
        CString::new(serde_json::Value::Array(rows).to_string())
            .map(CString::into_raw)
            .unwrap_or(std::ptr::null_mut())
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// 释放由 `survey_dxf_parse_json` 或 `survey_dxf_generate` 分配并返回的 C 字符串。
///
/// # Safety
/// `value` 必须为空指针，或由本库分配并返回且尚未释放的指针。
#[no_mangle]
pub unsafe extern "C" fn survey_string_free(value: *mut c_char) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !value.is_null() {
            drop(unsafe { std::ffi::CString::from_raw(value) });
        }
    }));
}

/// 根据 JSON 描述的点集与多段线生成分层 ASCII DXF 文本（返回指针需由 `survey_string_free` 释放）。
///
/// 输入 JSON 结构：
/// `{"points": [{"name": "P1", "x": 100.0, "y": 200.0, "z": 10.0, "layer": "POINTS"}], "polylines": [{"vertices": [[100.0, 200.0]], "closed": false, "layer": "TRAVERSE"}]}`。
///
/// # Safety
/// `payload_utf8` 必须为空指针或以 NUL 结尾的有效 UTF-8 C 字符串指针。
#[no_mangle]
pub unsafe extern "C" fn survey_dxf_generate(payload_utf8: *const c_char) -> *mut c_char {
    use serde_json::Value;
    use std::ffi::CString;

    catch_unwind(AssertUnwindSafe(|| {
        if payload_utf8.is_null() {
            return std::ptr::null_mut();
        }
        let Ok(raw) = unsafe { CStr::from_ptr(payload_utf8) }.to_str() else {
            return std::ptr::null_mut();
        };
        let Ok(root) = serde_json::from_str::<Value>(raw) else {
            return std::ptr::null_mut();
        };

        let mut points = Vec::new();
        if let Some(arr) = root.get("points").and_then(|v| v.as_array()) {
            for item in arr {
                let Some(x) = item.get("x").and_then(|v| v.as_f64()) else {
                    continue;
                };
                let Some(y) = item.get("y").and_then(|v| v.as_f64()) else {
                    continue;
                };
                let z = item.get("z").and_then(|v| v.as_f64());
                let name = item
                    .get("name")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                let layer = item
                    .get("layer")
                    .and_then(|v| v.as_str())
                    .unwrap_or("POINTS")
                    .to_string();
                points.push(DxfPointSpec {
                    name,
                    x,
                    y,
                    z,
                    layer,
                });
            }
        }

        let mut polylines = Vec::new();
        if let Some(arr) = root.get("polylines").and_then(|v| v.as_array()) {
            for item in arr {
                let closed = item
                    .get("closed")
                    .and_then(|v| v.as_bool())
                    .unwrap_or(false);
                let layer = item
                    .get("layer")
                    .and_then(|v| v.as_str())
                    .unwrap_or("TRAVERSE")
                    .to_string();
                let mut vertices = Vec::new();
                if let Some(verts) = item.get("vertices").and_then(|v| v.as_array()) {
                    for v in verts {
                        if let Some(pair) = v.as_array() {
                            if pair.len() >= 2 {
                                if let (Some(vx), Some(vy)) =
                                    (pair[0].as_f64(), pair[1].as_f64())
                                {
                                    vertices.push((vx, vy));
                                }
                            }
                        }
                    }
                }
                if !vertices.is_empty() {
                    polylines.push(DxfPolylineSpec {
                        vertices,
                        closed,
                        layer,
                    });
                }
            }
        }

        let dxf = generate_layered_dxf(&points, &polylines);
        CString::new(dxf)
            .map(CString::into_raw)
            .unwrap_or(std::ptr::null_mut())
    }))
    .unwrap_or(std::ptr::null_mut())
}

// ═════════════════════════ ABI v7：水准 / 投影 / 大地 / 土方 ═════════════════════════

/// ABI v7 通用水准测站检核（支持二/三/四等、光学双面尺与电子直读 K=0）。
///
/// # Safety
/// `input` 须指向至少 `count * 14` 个 `f64`，`output` 须指向至少 `count` 个 `FfiLevelingStation`。
#[no_mangle]
pub unsafe extern "C" fn survey_leveling_check_v2(
    input: *const f64,
    output: *mut FfiLevelingStation,
    count: u32,
    constant_tolerance_mm: f64,
    distance_limit: f64,
    cumulative_tolerance_m: f64,
    sight_limit: f64,
    height_limit: f64,
    min_sight_height_mm: f64,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if input.is_null() || output.is_null() || count == 0 {
            return;
        }
        let Some(input_len) = (count as usize).checked_mul(14) else {
            return;
        };
        let in_slice = unsafe { std::slice::from_raw_parts(input, input_len) };
        let out_slice = unsafe { std::slice::from_raw_parts_mut(output, count as usize) };
        check_leveling_stations_v2(
            in_slice,
            out_slice,
            constant_tolerance_mm,
            distance_limit,
            cumulative_tolerance_m,
            sight_limit,
            height_limit,
            min_sight_height_mm,
        );
    }));
}

/// ABI v7 水准路线闭合差平差与各点高程推算。
///
/// # Safety
/// `mean_diffs_mm`/`distances_m`/`out_corrections_mm`/`out_corrected_diffs_mm` 至少指向 `count` 个 `f64`，
/// `out_heights_m` 至少指向 `count + 1` 个 `f64`。
#[no_mangle]
pub unsafe extern "C" fn survey_leveling_route_adjust(
    mean_diffs_mm: *const f64,
    distances_m: *const f64,
    count: u32,
    start_height_m: f64,
    has_end_height: u32,
    end_height_m: f64,
    distribute_by_distance: u32,
    limit_coeff: f64,
    out_corrections_mm: *mut f64,
    out_corrected_diffs_mm: *mut f64,
    out_heights_m: *mut f64,
) -> FfiLevelingRouteSummary {
    catch_unwind(AssertUnwindSafe(|| {
        if out_heights_m.is_null() {
            return FfiLevelingRouteSummary::default();
        }
        let n = count as usize;
        if n == 0 {
            unsafe {
                out_heights_m.write(start_height_m);
            }
            return adjust_leveling_route(
                &[],
                &[],
                start_height_m,
                has_end_height != 0,
                end_height_m,
                distribute_by_distance != 0,
                limit_coeff,
                &mut [],
                &mut [],
                unsafe { std::slice::from_raw_parts_mut(out_heights_m, 1) },
            );
        }
        if mean_diffs_mm.is_null()
            || distances_m.is_null()
            || out_corrections_mm.is_null()
            || out_corrected_diffs_mm.is_null()
        {
            return FfiLevelingRouteSummary::default();
        }
        let diffs = unsafe { std::slice::from_raw_parts(mean_diffs_mm, n) };
        let dists = unsafe { std::slice::from_raw_parts(distances_m, n) };
        let corr = unsafe { std::slice::from_raw_parts_mut(out_corrections_mm, n) };
        let cdiff = unsafe { std::slice::from_raw_parts_mut(out_corrected_diffs_mm, n) };
        let heights = unsafe { std::slice::from_raw_parts_mut(out_heights_m, n + 1) };
        adjust_leveling_route(
            diffs,
            dists,
            start_height_m,
            has_end_height != 0,
            end_height_m,
            distribute_by_distance != 0,
            limit_coeff,
            corr,
            cdiff,
            heights,
        )
    }))
    .unwrap_or_default()
}

/// ABI v7 批量高斯-克吕格投影正算：输入 `count * 2` 个 `f64`，输出 `count * 4` 个 `f64`。
#[no_mangle]
pub unsafe extern "C" fn survey_gauss_forward_batch(
    lat_lon_ptr: *const f64,
    out_ptr: *mut f64,
    count: u32,
    zone_width: i32,
    a: f64,
    inv_f: f64,
    false_easting: f64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if lat_lon_ptr.is_null() || out_ptr.is_null() || count == 0 {
            return ERR_NULL_OR_EMPTY;
        }
        let (Some(in_len), Some(out_len)) =
            ((count as usize).checked_mul(2), (count as usize).checked_mul(4))
        else {
            return ERR_NULL_OR_EMPTY;
        };
        let input = unsafe { std::slice::from_raw_parts(lat_lon_ptr, in_len) };
        let output = unsafe { std::slice::from_raw_parts_mut(out_ptr, out_len) };
        gauss_forward_batch(input, output, zone_width, a, inv_f, false_easting)
    }))
    .unwrap_or(ERR_NULL_OR_EMPTY)
}

/// ABI v7 批量高斯-克吕格投影反算：输入 `count * 2` 个 `f64`，输出 `count * 2` 个 `f64`。
#[no_mangle]
pub unsafe extern "C" fn survey_gauss_inverse_batch(
    xy_ptr: *const f64,
    out_ptr: *mut f64,
    count: u32,
    central_meridian_deg: f64,
    a: f64,
    inv_f: f64,
    false_easting: f64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if xy_ptr.is_null() || out_ptr.is_null() || count == 0 {
            return ERR_NULL_OR_EMPTY;
        }
        let Some(len) = (count as usize).checked_mul(2) else {
            return ERR_NULL_OR_EMPTY;
        };
        let input = unsafe { std::slice::from_raw_parts(xy_ptr, len) };
        let output = unsafe { std::slice::from_raw_parts_mut(out_ptr, len) };
        gauss_inverse_batch(input, output, central_meridian_deg, a, inv_f, false_easting)
    }))
    .unwrap_or(ERR_NULL_OR_EMPTY)
}

/// ABI v7 批量大地坐标（B,L,H）→ 空间直角坐标（ECEF X,Y,Z）。
#[no_mangle]
pub unsafe extern "C" fn survey_blh_to_ecef_batch(
    blh_ptr: *const f64,
    out_xyz_ptr: *mut f64,
    count: u32,
    a: f64,
    inv_f: f64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if blh_ptr.is_null() || out_xyz_ptr.is_null() || count == 0 {
            return ERR_NULL_OR_EMPTY;
        }
        let Some(len) = (count as usize).checked_mul(3) else {
            return ERR_NULL_OR_EMPTY;
        };
        let input = unsafe { std::slice::from_raw_parts(blh_ptr, len) };
        let output = unsafe { std::slice::from_raw_parts_mut(out_xyz_ptr, len) };
        blh_to_ecef_batch(input, output, a, inv_f)
    }))
    .unwrap_or(ERR_NULL_OR_EMPTY)
}

/// ABI v7 批量空间直角坐标（ECEF X,Y,Z）→ 大地坐标（B,L,H）。
#[no_mangle]
pub unsafe extern "C" fn survey_ecef_to_blh_batch(
    xyz_ptr: *const f64,
    out_blh_ptr: *mut f64,
    count: u32,
    a: f64,
    inv_f: f64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if xyz_ptr.is_null() || out_blh_ptr.is_null() || count == 0 {
            return ERR_NULL_OR_EMPTY;
        }
        let Some(len) = (count as usize).checked_mul(3) else {
            return ERR_NULL_OR_EMPTY;
        };
        let input = unsafe { std::slice::from_raw_parts(xyz_ptr, len) };
        let output = unsafe { std::slice::from_raw_parts_mut(out_blh_ptr, len) };
        ecef_to_blh_batch(input, output, a, inv_f)
    }))
    .unwrap_or(ERR_NULL_OR_EMPTY)
}

/// ABI v7 批量七参数布尔莎变换（`params7_ptr` 指向 7 个 `f64`）。
#[no_mangle]
pub unsafe extern "C" fn survey_helmert7_apply_batch(
    xyz_in_ptr: *const f64,
    xyz_out_ptr: *mut f64,
    count: u32,
    params7_ptr: *const f64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if xyz_in_ptr.is_null() || xyz_out_ptr.is_null() || params7_ptr.is_null() || count == 0 {
            return ERR_NULL_OR_EMPTY;
        }
        let Some(len) = (count as usize).checked_mul(3) else {
            return ERR_NULL_OR_EMPTY;
        };
        let input = unsafe { std::slice::from_raw_parts(xyz_in_ptr, len) };
        let output = unsafe { std::slice::from_raw_parts_mut(xyz_out_ptr, len) };
        let params_slice = unsafe { std::slice::from_raw_parts(params7_ptr, 7) };
        let params: [f64; 7] = [
            params_slice[0],
            params_slice[1],
            params_slice[2],
            params_slice[3],
            params_slice[4],
            params_slice[5],
            params_slice[6],
        ];
        helmert7_apply_batch(input, output, &params)
    }))
    .unwrap_or(ERR_NULL_OR_EMPTY)
}

/// ABI v7 批量平面四参数相似变换。
#[no_mangle]
pub unsafe extern "C" fn survey_similarity2d_apply_batch(
    xy_in_ptr: *const f64,
    xy_out_ptr: *mut f64,
    count: u32,
    dx: f64,
    dy: f64,
    scale: f64,
    rotation_rad: f64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if xy_in_ptr.is_null() || xy_out_ptr.is_null() || count == 0 {
            return ERR_NULL_OR_EMPTY;
        }
        let Some(len) = (count as usize).checked_mul(2) else {
            return ERR_NULL_OR_EMPTY;
        };
        let input = unsafe { std::slice::from_raw_parts(xy_in_ptr, len) };
        let output = unsafe { std::slice::from_raw_parts_mut(xy_out_ptr, len) };
        similarity2d_apply_batch(input, output, dx, dy, scale, rotation_rad)
    }))
    .unwrap_or(ERR_NULL_OR_EMPTY)
}

/// ABI v7 多边形面积、周长与形心计算。
#[no_mangle]
pub unsafe extern "C" fn survey_polygon_metrics(
    xy_ptr: *const f64,
    count: u32,
) -> FfiPolygonMetrics {
    catch_unwind(AssertUnwindSafe(|| {
        if xy_ptr.is_null() || count == 0 {
            return FfiPolygonMetrics::default();
        }
        let Some(len) = (count as usize).checked_mul(2) else {
            return FfiPolygonMetrics::default();
        };
        let xy = unsafe { std::slice::from_raw_parts(xy_ptr, len) };
        compute_polygon_metrics(xy)
    }))
    .unwrap_or_default()
}

/// ABI v7 方格网土方量计算（含跨零线三角形/梯形细分）。
///
/// `out_cells_ptr` 可为空指针；非空时须指向至少 `(rows - 1) * (cols - 1)` 个 `FfiGridCellVolume`。
#[no_mangle]
pub unsafe extern "C" fn survey_grid_earthwork(
    heights_ptr: *const f64,
    rows: u32,
    cols: u32,
    cell_size: f64,
    out_cells_ptr: *mut FfiGridCellVolume,
) -> FfiGridVolumeSummary {
    catch_unwind(AssertUnwindSafe(|| {
        if heights_ptr.is_null() || rows < 2 || cols < 2 {
            return FfiGridVolumeSummary::default();
        }
        let r = rows as usize;
        let c = cols as usize;
        let Some(len) = r.checked_mul(c) else {
            return FfiGridVolumeSummary::default();
        };
        let heights = unsafe { std::slice::from_raw_parts(heights_ptr, len) };
        let out_cells = if out_cells_ptr.is_null() {
            None
        } else {
            let Some(cell_len) = (r - 1).checked_mul(c - 1) else {
                return FfiGridVolumeSummary::default();
            };
            Some(unsafe { std::slice::from_raw_parts_mut(out_cells_ptr, cell_len) })
        };
        compute_grid_earthwork(heights, r, c, cell_size, out_cells)
    }))
    .unwrap_or_default()
}

// ═════════════════════════ ABI v8：导线 / 交会 / 曲线 / 参数拟合 ═════════════════════════

/// ABI v8 导线全流程平差（闭合与附合、左/右角、按边长或坐标分量比例分配）。
///
/// # Safety
/// 各输入与输出指针须非空且互不重叠，缓冲区长度须满足：
/// `angles_ptr` / `out_corrected_angles` ≥ `angle_count`；
/// `distances_ptr` / `out_azimuths` / `out_dx` / `out_dy` / `out_closed_dx` / `out_closed_dy` ≥ `dist_count`；
/// `out_points_xy` ≥ `(dist_count + 1) * 2`。
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn survey_traverse_adjust(
    start_x: f64,
    start_y: f64,
    has_end: u32,
    end_x: f64,
    end_y: f64,
    start_azimuth_deg: f64,
    has_end_azimuth: u32,
    end_azimuth_deg: f64,
    angles_ptr: *const f64,
    angle_count: u32,
    distances_ptr: *const f64,
    dist_count: u32,
    left_angles: u32,
    closed: u32,
    forced_convention: i32,
    angle_limit_coeff: f64,
    relative_limit_denom: f64,
    by_component: u32,
    out_corrected_angles: *mut f64,
    out_azimuths: *mut f64,
    out_dx: *mut f64,
    out_dy: *mut f64,
    out_closed_dx: *mut f64,
    out_closed_dy: *mut f64,
    out_points_xy: *mut f64,
) -> FfiTraverseSummary {
    let invalid = FfiTraverseSummary {
        status: TRAVERSE_ERR_INVALID,
        ..Default::default()
    };
    catch_unwind(AssertUnwindSafe(|| {
        if angles_ptr.is_null()
            || distances_ptr.is_null()
            || out_corrected_angles.is_null()
            || out_azimuths.is_null()
            || out_dx.is_null()
            || out_dy.is_null()
            || out_closed_dx.is_null()
            || out_closed_dy.is_null()
            || out_points_xy.is_null()
            || angle_count == 0
            || dist_count == 0
        {
            return invalid;
        }
        let n = angle_count as usize;
        let m = dist_count as usize;
        let Some(pts_len) = m.checked_add(1).and_then(|v| v.checked_mul(2)) else {
            return invalid;
        };
        let angles = unsafe { std::slice::from_raw_parts(angles_ptr, n) };
        let dists = unsafe { std::slice::from_raw_parts(distances_ptr, m) };
        let ca = unsafe { std::slice::from_raw_parts_mut(out_corrected_angles, n) };
        let az = unsafe { std::slice::from_raw_parts_mut(out_azimuths, m) };
        let dx = unsafe { std::slice::from_raw_parts_mut(out_dx, m) };
        let dy = unsafe { std::slice::from_raw_parts_mut(out_dy, m) };
        let cdx = unsafe { std::slice::from_raw_parts_mut(out_closed_dx, m) };
        let cdy = unsafe { std::slice::from_raw_parts_mut(out_closed_dy, m) };
        let pts = unsafe { std::slice::from_raw_parts_mut(out_points_xy, pts_len) };
        adjust_traverse(
            start_x,
            start_y,
            has_end != 0,
            end_x,
            end_y,
            start_azimuth_deg,
            has_end_azimuth != 0,
            end_azimuth_deg,
            angles,
            dists,
            left_angles != 0,
            closed != 0,
            forced_convention,
            angle_limit_coeff,
            relative_limit_denom,
            by_component != 0,
            ca,
            az,
            dx,
            dy,
            cdx,
            cdy,
            pts,
        )
    }))
    .unwrap_or(invalid)
}

/// ABI v8 三点测角后方交会。
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub extern "C" fn survey_angular_resection(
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
    catch_unwind(AssertUnwindSafe(|| {
        angular_resection(ax, ay, bx, by, cx, cy, ab_turn_deg, bc_turn_deg)
    }))
    .unwrap_or(invalid)
}

/// ABI v8 前方交会（余切式）。
#[no_mangle]
pub extern "C" fn survey_forward_intersection(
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
    catch_unwind(AssertUnwindSafe(|| {
        forward_intersection(ax, ay, bx, by, alpha_deg, beta_deg)
    }))
    .unwrap_or(invalid)
}

/// ABI v8 距离交会（测边交会）。
#[no_mangle]
pub extern "C" fn survey_distance_intersection(
    ax: f64,
    ay: f64,
    bx: f64,
    by: f64,
    distance_ap: f64,
    distance_bp: f64,
) -> FfiDistanceIntersectionResult {
    let invalid = FfiDistanceIntersectionResult {
        status: DIST_INTERSECT_ERR_COINCIDENT,
        ..Default::default()
    };
    catch_unwind(AssertUnwindSafe(|| {
        distance_intersection(ax, ay, bx, by, distance_ap, distance_bp)
    }))
    .unwrap_or(invalid)
}

/// ABI v8 圆曲线要素计算。
#[no_mangle]
pub extern "C" fn survey_circular_curve(
    alpha_deg: f64,
    radius: f64,
    jd_station: f64,
) -> FfiCircularCurveResult {
    let invalid = FfiCircularCurveResult {
        status: CURVE_ERR_VALUE_NOT_FINITE,
        ..Default::default()
    };
    catch_unwind(AssertUnwindSafe(|| circular_curve(alpha_deg, radius, jd_station)))
        .unwrap_or(invalid)
}

/// ABI v8 圆曲线切线支距计算。
#[no_mangle]
pub extern "C" fn survey_circular_curve_offset(
    radius: f64,
    arc_length: f64,
) -> FfiCurveOffsetResult {
    let invalid = FfiCurveOffsetResult {
        status: CURVE_ERR_VALUE_NOT_FINITE,
        ..Default::default()
    };
    catch_unwind(AssertUnwindSafe(|| circular_curve_offset(radius, arc_length))).unwrap_or(invalid)
}

/// ABI v8 缓和曲线（基本型平曲线）要素计算。
#[no_mangle]
pub extern "C" fn survey_clothoid_curve(
    alpha_deg: f64,
    radius: f64,
    transition_length: f64,
    jd_station: f64,
) -> FfiClothoidCurveResult {
    let invalid = FfiClothoidCurveResult {
        status: CURVE_ERR_VALUE_NOT_FINITE,
        ..Default::default()
    };
    catch_unwind(AssertUnwindSafe(|| {
        clothoid_curve(alpha_deg, radius, transition_length, jd_station)
    }))
    .unwrap_or(invalid)
}

/// ABI v8 缓和曲线段切线支距计算。
#[no_mangle]
pub extern "C" fn survey_clothoid_offset(
    radius: f64,
    transition_length: f64,
    arc_length: f64,
) -> FfiCurveOffsetResult {
    let invalid = FfiCurveOffsetResult {
        status: CURVE_ERR_VALUE_NOT_FINITE,
        ..Default::default()
    };
    catch_unwind(AssertUnwindSafe(|| {
        clothoid_offset(radius, transition_length, arc_length)
    }))
    .unwrap_or(invalid)
}

/// ABI v8 竖曲线要素计算。
#[no_mangle]
pub extern "C" fn survey_vertical_curve(
    grade_in: f64,
    grade_out: f64,
    radius: f64,
    vpi_station: f64,
    vpi_elevation: f64,
) -> FfiVerticalCurveResult {
    catch_unwind(AssertUnwindSafe(|| {
        vertical_curve(grade_in, grade_out, radius, vpi_station, vpi_elevation)
    }))
    .unwrap_or_default()
}

/// ABI v8 竖曲线设计高程内插。
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub extern "C" fn survey_vertical_elevation_at(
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
    catch_unwind(AssertUnwindSafe(|| {
        vertical_elevation_at(
            grade_in,
            grade_out,
            grade_change,
            curve_length,
            vpi_station,
            vpi_elevation,
            bvc_station,
            bvc_elevation,
            evc_station,
            station,
        )
    }))
    .unwrap_or(f64::NAN)
}

/// ABI v8 平面四参数相似变换最小二乘拟合（`out_residuals` 可为空指针）。
///
/// # Safety
/// `from_xy_ptr` / `to_xy_ptr` 须指向至少 `count * 2` 个 `f64`；`out_residuals` 非空时须指向至少 `count` 个 `f64`。
#[no_mangle]
pub unsafe extern "C" fn survey_fit_similarity2d(
    from_xy_ptr: *const f64,
    to_xy_ptr: *const f64,
    count: u32,
    has_fixed_scale: u32,
    fixed_scale: f64,
    out_residuals: *mut f64,
) -> FfiSimilarity2DFitResult {
    let invalid = FfiSimilarity2DFitResult {
        status: ERR_NULL_OR_EMPTY,
        ..Default::default()
    };
    catch_unwind(AssertUnwindSafe(|| {
        if from_xy_ptr.is_null() || to_xy_ptr.is_null() || count < 2 {
            return invalid;
        }
        let n = count as usize;
        let Some(len) = n.checked_mul(2) else {
            return invalid;
        };
        let from_xy = unsafe { std::slice::from_raw_parts(from_xy_ptr, len) };
        let to_xy = unsafe { std::slice::from_raw_parts(to_xy_ptr, len) };
        let residuals = if out_residuals.is_null() {
            None
        } else {
            Some(unsafe { std::slice::from_raw_parts_mut(out_residuals, n) })
        };
        fit_similarity2d(from_xy, to_xy, has_fixed_scale != 0, fixed_scale, residuals)
    }))
    .unwrap_or(invalid)
}

/// ABI v8 七参数布尔莎最小二乘拟合（`out_residuals` 可为空指针）。
///
/// # Safety
/// `from_xyz_ptr` / `to_xyz_ptr` 须指向至少 `count * 3` 个 `f64`；`out_residuals` 非空时须指向至少 `count` 个 `f64`。
#[no_mangle]
pub unsafe extern "C" fn survey_fit_helmert7(
    from_xyz_ptr: *const f64,
    to_xyz_ptr: *const f64,
    count: u32,
    out_residuals: *mut f64,
) -> FfiHelmert7FitResult {
    let invalid = FfiHelmert7FitResult {
        status: ERR_NULL_OR_EMPTY,
        ..Default::default()
    };
    catch_unwind(AssertUnwindSafe(|| {
        if from_xyz_ptr.is_null() || to_xyz_ptr.is_null() || count < 3 {
            return invalid;
        }
        let n = count as usize;
        let Some(len) = n.checked_mul(3) else {
            return invalid;
        };
        let from_xyz = unsafe { std::slice::from_raw_parts(from_xyz_ptr, len) };
        let to_xyz = unsafe { std::slice::from_raw_parts(to_xyz_ptr, len) };
        let residuals = if out_residuals.is_null() {
            None
        } else {
            Some(unsafe { std::slice::from_raw_parts_mut(out_residuals, n) })
        };
        fit_helmert7(from_xyz, to_xyz, residuals)
    }))
    .unwrap_or(invalid)
}

/// ABI v9: 批量极坐标放样直算（单次 FFI 零拷贝计算全部目标点的平距、目标方位角与顺时针拨角）。
///
/// `targets_xy`: 长度为 `count * 2`，交错存储 `[x0, y0, x1, y1, ...]`。
/// `out_triples`: 长度为 `count * 3`，交错输出 `[distance, target_azimuth_deg, horizontal_turn_deg, ...]`。
/// 返回实际写入点数；参数无效返回 0。
#[no_mangle]
pub unsafe extern "C" fn survey_batch_stakeout_bulk(
    station_x: f64,
    station_y: f64,
    backsight_x: f64,
    backsight_y: f64,
    targets_xy: *const f64,
    out_triples: *mut f64,
    count: u32,
) -> u32 {
    catch_unwind(AssertUnwindSafe(|| {
        if targets_xy.is_null() || out_triples.is_null() || count == 0 {
            return 0;
        }
        let n = count as usize;
        let Some(in_len) = n.checked_mul(2) else {
            return 0;
        };
        let Some(out_len) = n.checked_mul(3) else {
            return 0;
        };
        let inp = unsafe { std::slice::from_raw_parts(targets_xy, in_len) };
        let out = unsafe { std::slice::from_raw_parts_mut(out_triples, out_len) };

        let bdx = backsight_x - station_x;
        let bdy = backsight_y - station_y;
        let mut back_az = bdy.atan2(bdx).to_degrees();
        if back_az < 0.0 {
            back_az += 360.0;
        }

        for i in 0..n {
            let dx = inp[i * 2] - station_x;
            let dy = inp[i * 2 + 1] - station_y;
            let dist = dx.hypot(dy);
            let mut az = dy.atan2(dx).to_degrees();
            if az < 0.0 {
                az += 360.0;
            }
            let mut turn = (az - back_az) % 360.0;
            if turn < 0.0 {
                turn += 360.0;
            }
            let base = i * 3;
            out[base] = dist;
            out[base + 1] = az;
            out[base + 2] = turn;
        }
        count
    }))
    .unwrap_or(0)
}

/// ABI v9: 水准超限粗差自动定位诊断。
#[no_mangle]
pub unsafe extern "C" fn survey_diagnose_leveling_blunder(
    black_diffs_ptr: *const f64,
    red_diffs_ptr: *const f64,
    k_diffs_ptr: *const f64,
    count: u32,
    misclosure_mm: f64,
) -> FfiLevelingBlunder {
    let empty = FfiLevelingBlunder {
        kind: 0,
        station_index: 0,
        estimated_blunder_mm: 0.0,
        confidence: 0.0,
    };
    catch_unwind(AssertUnwindSafe(|| {
        if black_diffs_ptr.is_null()
            || red_diffs_ptr.is_null()
            || k_diffs_ptr.is_null()
            || count == 0
        {
            return empty;
        }
        let n = count as usize;
        let black = unsafe { std::slice::from_raw_parts(black_diffs_ptr, n) };
        let red = unsafe { std::slice::from_raw_parts(red_diffs_ptr, n) };
        let kd = unsafe { std::slice::from_raw_parts(k_diffs_ptr, n) };
        diagnose_leveling_blunder(black, red, kd, misclosure_mm)
    }))
    .unwrap_or(empty)
}

/// ABI v9: 导线超限粗差自动定位诊断。
#[no_mangle]
pub unsafe extern "C" fn survey_diagnose_traverse_blunder(
    azimuths_deg_ptr: *const f64,
    edge_count: u32,
    points_xy_ptr: *const f64,
    point_count: u32,
    fx: f64,
    fy: f64,
    angle_misclosure_sec: f64,
    left_angles: u32,
) -> FfiTraverseBlunder {
    let empty = FfiTraverseBlunder {
        kind: 0,
        index: 0,
        estimated_error: 0.0,
        residual_m: 0.0,
        confidence: 0.0,
    };
    catch_unwind(AssertUnwindSafe(|| {
        if azimuths_deg_ptr.is_null() || points_xy_ptr.is_null() || edge_count == 0 {
            return empty;
        }
        let m = edge_count as usize;
        let Some(pt_len) = (point_count as usize).checked_mul(2) else {
            return empty;
        };
        let azs = unsafe { std::slice::from_raw_parts(azimuths_deg_ptr, m) };
        let pts = unsafe { std::slice::from_raw_parts(points_xy_ptr, pt_len) };
        diagnose_traverse_blunder(azs, pts, fx, fy, angle_misclosure_sec, left_angles != 0)
    }))
    .unwrap_or(empty)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ffi_null_and_zero_count_guards() {
        unsafe {
            survey_traverse_distribute(std::ptr::null(), std::ptr::null_mut(), 0, 0.0, 0.0, 0.0, 0.0, 0);
            survey_leveling_check(std::ptr::null(), std::ptr::null_mut(), 0, 5.0, 100.0, 5.0, 200.0);
            let counts = survey_dxf_count_entities(std::ptr::null());
            assert_eq!(counts.total_vertices, 0);
            let tin = survey_tin_compute_volume(std::ptr::null(), 0, std::ptr::null(), 0, 10.0);
            assert_eq!(tin.plan_area, 0.0);
            assert_eq!(survey_spatial_nearest_2d(std::ptr::null(), std::ptr::null(), 0, 0.0, 0.0), -1);
            assert!(survey_dxf_parse_json(std::ptr::null()).is_null());
            survey_string_free(std::ptr::null_mut());
            assert_eq!(survey_rust_abi_version(), 9);
            let tr = survey_traverse_adjust(
                0.0,
                0.0,
                0,
                0.0,
                0.0,
                0.0,
                0,
                0.0,
                std::ptr::null(),
                0,
                std::ptr::null(),
                0,
                1,
                1,
                0,
                40.0,
                4000.0,
                0,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
            );
            assert_eq!(tr.status, TRAVERSE_ERR_INVALID);
            let s2 = survey_fit_similarity2d(
                std::ptr::null(),
                std::ptr::null(),
                0,
                0,
                1.0,
                std::ptr::null_mut(),
            );
            assert_eq!(s2.status, ERR_NULL_OR_EMPTY);
            let h7 = survey_fit_helmert7(
                std::ptr::null(),
                std::ptr::null(),
                0,
                std::ptr::null_mut(),
            );
            assert_eq!(h7.status, ERR_NULL_OR_EMPTY);
        }
    }

    #[test]
    fn ffi_tin_skips_degenerate_and_out_of_bounds() {
        let xyz = [0.0, 0.0, 10.0, 10.0, 0.0, 12.0, 20.0, 0.0, 14.0];
        let tris = [0u32, 1, 2, 0, 1, 99];
        let res = unsafe { survey_tin_compute_volume(xyz.as_ptr(), 3, tris.as_ptr(), 2, 10.0) };
        assert_eq!(res.plan_area, 0.0);
        assert_eq!(res.net_volume, 0.0);
    }

    #[test]
    fn ffi_v9_batch_stakeout_and_blunder_diagnostics() {
        let targets = [600.0, 600.0, 500.0, 700.0];
        let mut out = [0.0; 6];
        let written = unsafe {
            survey_batch_stakeout_bulk(
                500.0,
                500.0,
                600.0,
                500.0,
                targets.as_ptr(),
                out.as_mut_ptr(),
                2,
            )
        };
        assert_eq!(written, 2);
        assert!((out[0] - 20000.0_f64.sqrt()).abs() < 1e-9);
        assert!((out[2] - 45.0).abs() < 1e-9);
        assert!((out[3] - 200.0).abs() < 1e-9);
        assert!((out[5] - 90.0).abs() < 1e-9);

        // Leveling blunder: station 2 (index 1) has -36mm black-face blunder -> mean off by -18mm
        let black = [300.0, 264.0, -150.0];
        let red = [400.0, 400.0, -50.0];
        let kd = [100.0, 100.0, 100.0];
        let lb = unsafe {
            survey_diagnose_leveling_blunder(black.as_ptr(), red.as_ptr(), kd.as_ptr(), 3, -18.0)
        };
        assert_eq!(lb.kind, 1);
        assert_eq!(lb.station_index, 1);
        assert!((lb.estimated_blunder_mm - (-18.0)).abs() < 1e-6);

        // Traverse distance blunder: edge 1 (az=90°) has +0.42m distance error -> fx=0, fy=+0.42
        let azs = [0.0, 90.0, 180.0, 270.0];
        let pts = [0.0, 0.0, 100.0, 0.0, 100.0, 100.42, 0.0, 100.42, 0.0, 0.42];
        let tb = unsafe {
            survey_diagnose_traverse_blunder(
                azs.as_ptr(),
                4,
                pts.as_ptr(),
                5,
                0.0,
                0.42,
                0.0,
                1,
            )
        };
        assert_eq!(tb.kind, 1);
        assert_eq!(tb.index, 1);
        assert!((tb.estimated_error - 0.42).abs() < 1e-6);
    }
}
