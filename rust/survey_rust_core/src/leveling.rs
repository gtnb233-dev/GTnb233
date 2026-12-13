//! 二/三/四等水准测量（光学双面尺 + 电子直读单面尺 K=0）与路线平差内核。
//!
//! 数学口径与 `packages/survey_core/lib/src/leveling.dart` 逐项一致：
//! - 测站检核支持自定义常数差限差（二等 0.4 mm / 三等 1.0~2.0 mm / 四等 3.0 mm）、
//!   视距差限差、累计视距差限差（二等 3.0/6.0 m / 三等 5.0 m / 四等 10.0 m）、
//!   视线长度限差、高差之差限差与最小视线高（二等 300 mm / 三四等 200 mm）；
//! - 路线平差由最后一站吸收浮点残差，保证 `Σv == -fh` 严格成立，末点配平回已知高程。

use crate::FfiLevelingStation;

/// 测站超限与状态位掩码常量。
pub const ISSUE_BACK_CONSTANT: u32 = 1 << 0;
pub const ISSUE_FRONT_CONSTANT: u32 = 1 << 1;
pub const ISSUE_DISTANCE_DIFF: u32 = 1 << 2;
pub const ISSUE_CUMULATIVE_DIFF: u32 = 1 << 3;
pub const ISSUE_SIGHT_LENGTH: u32 = 1 << 4;
pub const ISSUE_HEIGHT_DIFF: u32 = 1 << 5;
pub const ISSUE_SIGHT_HEIGHT: u32 = 1 << 6;
pub const FLAG_CUM_STADIA_WARNING: u32 = 1 << 7;
pub const FLAG_ELECTRONIC_MODE: u32 = 1 << 8;

/// FFI 返回的水准路线平差汇总结果。
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FfiLevelingRouteSummary {
    /// 实测高差之和 Σh（mm）。
    pub sum_diff_mm: f64,
    /// 理论高差（mm）：闭合为 0，附合为 `(H终 - H起) × 1000`。
    pub expected_diff_mm: f64,
    /// 高差闭合差 `fh = Σh - 理论值`（mm）。
    pub misclosure_mm: f64,
    /// 闭合差限差（mm，正值）。
    pub limit_mm: f64,
    /// 路线总长（m）。
    pub total_distance_m: f64,
    /// 闭合差是否合格（`1` 合格，`0` 超限）。
    pub ok: u32,
}

/// ABI v7 通用水准测站检核（覆盖二/三/四等、光学双面尺与电子直读 K=0）。
///
/// 每站 14 个 `f64` 布局与 ABI v5 完全一致：
/// `[back_distance, front_distance, back_black, back_red, front_black, front_red,
///   k_back, k_front, back_upper, back_lower, front_upper, front_lower,
///   has_back_direct, has_front_direct]`。
pub fn check_leveling_stations_v2(
    input: &[f64],
    output: &mut [FfiLevelingStation],
    constant_tolerance_mm: f64,
    distance_limit: f64,
    cumulative_tolerance_m: f64,
    sight_limit: f64,
    height_limit: f64,
    min_sight_height_mm: f64,
) {
    let mut cumulative_diff = 0.0;
    for (index, values) in input.chunks_exact(14).enumerate() {
        if index >= output.len() {
            break;
        }
        let back_distance = values[0];
        let front_distance = values[1];
        let back_black = values[2];
        let back_red = values[3];
        let front_black = values[4];
        let front_red = values[5];
        let k_back = values[6];
        let k_front = values[7];
        let back_upper = values[8];
        let back_lower = values[9];
        let front_upper = values[10];
        let front_lower = values[11];
        let has_back_direct = values[12] > 0.5;
        let has_front_direct = values[13] > 0.5;

        let distance_diff = back_distance - front_distance;
        cumulative_diff += distance_diff;
        let back_constant = k_back + back_black - back_red;
        let front_constant = k_front + front_black - front_red;
        let black_diff = back_black - front_black;
        let red_diff = back_red - front_red;
        let mean_diff = (black_diff + red_diff - (k_back - k_front)) / 2.0;

        let back_sight_height_ok = back_black > min_sight_height_mm
            && back_red > min_sight_height_mm
            && (has_back_direct
                || (back_lower > min_sight_height_mm && back_upper > min_sight_height_mm));
        let front_sight_height_ok = front_black > min_sight_height_mm
            && front_red > min_sight_height_mm
            && (has_front_direct
                || (front_lower > min_sight_height_mm && front_upper > min_sight_height_mm));

        let cumulative_ok = cumulative_diff.abs() <= cumulative_tolerance_m + 1e-9;
        let cum_stadia_warning =
            cumulative_ok && cumulative_diff.abs() > cumulative_tolerance_m * 0.7;
        let electronic = k_back == 0.0 && k_front == 0.0 && (has_back_direct || has_front_direct);

        let mut issues = 0u32;
        if back_constant.abs() > constant_tolerance_mm + 1e-9 {
            issues |= ISSUE_BACK_CONSTANT;
        }
        if front_constant.abs() > constant_tolerance_mm + 1e-9 {
            issues |= ISSUE_FRONT_CONSTANT;
        }
        if distance_diff.abs() > distance_limit + 1e-9 {
            issues |= ISSUE_DISTANCE_DIFF;
        }
        if !cumulative_ok {
            issues |= ISSUE_CUMULATIVE_DIFF;
        }
        if back_distance > sight_limit + 1e-9 || front_distance > sight_limit + 1e-9 {
            issues |= ISSUE_SIGHT_LENGTH;
        }
        if (black_diff - red_diff + k_back - k_front).abs() > height_limit + 1e-9 {
            issues |= ISSUE_HEIGHT_DIFF;
        }
        if !(back_sight_height_ok && front_sight_height_ok) {
            issues |= ISSUE_SIGHT_HEIGHT;
        }
        if cum_stadia_warning {
            issues |= FLAG_CUM_STADIA_WARNING;
        }
        if electronic {
            issues |= FLAG_ELECTRONIC_MODE;
        }

        output[index] = FfiLevelingStation {
            back_distance,
            front_distance,
            distance_diff,
            cumulative_diff,
            back_constant,
            front_constant,
            black_diff,
            red_diff,
            mean_diff,
            issues,
        };
    }
}

/// 水准路线闭合差平差与高程推算（与 `levelingRoute` 逐项等价）。
///
/// - `out_corrections_mm` / `out_corrected_diffs_mm` 长度须至少为 `n`；
/// - `out_heights_m` 长度须至少为 `n + 1`（含起点高程）。
pub fn adjust_leveling_route(
    mean_diffs_mm: &[f64],
    distances_m: &[f64],
    start_height_m: f64,
    has_end_height: bool,
    end_height_m: f64,
    distribute_by_distance: bool,
    limit_coeff: f64,
    out_corrections_mm: &mut [f64],
    out_corrected_diffs_mm: &mut [f64],
    out_heights_m: &mut [f64],
) -> FfiLevelingRouteSummary {
    let n = mean_diffs_mm.len().min(distances_m.len());
    let sum_diff_mm: f64 = mean_diffs_mm[..n].iter().copied().sum();
    let total_distance_m: f64 = distances_m[..n].iter().copied().sum();
    let is_closed = !has_end_height;
    let expected_diff_mm = if is_closed {
        0.0
    } else {
        (end_height_m - start_height_m) * 1000.0
    };
    let misclosure_mm = sum_diff_mm - expected_diff_mm;
    let weight = if distribute_by_distance {
        (total_distance_m / 1000.0).max(0.0)
    } else {
        n as f64
    };
    let limit_mm = if weight == 0.0 {
        0.0
    } else {
        limit_coeff * weight.sqrt()
    };

    if n > 0 {
        if distribute_by_distance && total_distance_m > 0.0 {
            let mut acc = 0.0;
            for i in 0..(n - 1) {
                let v = -misclosure_mm * (distances_m[i] / total_distance_m);
                out_corrections_mm[i] = v;
                acc += v;
            }
            out_corrections_mm[n - 1] = -misclosure_mm - acc;
        } else {
            let share = -misclosure_mm / (n as f64);
            for i in 0..(n - 1) {
                out_corrections_mm[i] = share;
            }
            out_corrections_mm[n - 1] = -misclosure_mm - share * ((n - 1) as f64);
        }
        for i in 0..n {
            out_corrected_diffs_mm[i] = mean_diffs_mm[i] + out_corrections_mm[i];
        }
    }

    if !out_heights_m.is_empty() {
        out_heights_m[0] = start_height_m;
        for i in 0..n {
            out_heights_m[i + 1] = out_heights_m[i] + out_corrected_diffs_mm[i] / 1000.0;
        }
        if n > 0 {
            out_heights_m[n] = if is_closed {
                start_height_m
            } else {
                end_height_m
            };
        }
    }

    FfiLevelingRouteSummary {
        sum_diff_mm,
        expected_diff_mm,
        misclosure_mm,
        limit_mm,
        total_distance_m,
        ok: if misclosure_mm.abs() <= limit_mm { 1 } else { 0 },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn second_order_electronic_pass_and_fail() {
        // 站 1：2026-07-07 实测第 1 站（合格）；站 2：2025-12-28 第 5 站（后尺差 -4.04mm、高差差 -3.99mm 超限）
        let input = [
            49.1, 49.4, 1293.10, 1293.07, 1365.44, 1365.39, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.0,
            10.9, 10.5, 581.47, 585.51, 1485.64, 1485.69, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.0,
        ];
        let mut out = [FfiLevelingStation {
            back_distance: 0.0,
            front_distance: 0.0,
            distance_diff: 0.0,
            cumulative_diff: 0.0,
            back_constant: 0.0,
            front_constant: 0.0,
            black_diff: 0.0,
            red_diff: 0.0,
            mean_diff: 0.0,
            issues: 0,
        }; 2];
        check_leveling_stations_v2(&input, &mut out, 0.4, 1.5, 6.0, 50.0, 0.6, 300.0);

        assert!((out[0].mean_diff - (-72.33)).abs() < 1e-6);
        assert_eq!(out[0].issues & 0x7F, 0);
        assert_ne!(out[0].issues & FLAG_ELECTRONIC_MODE, 0);

        assert_ne!(out[1].issues & ISSUE_BACK_CONSTANT, 0);
        assert_ne!(out[1].issues & ISSUE_HEIGHT_DIFF, 0);
        assert_ne!(out[1].issues & FLAG_ELECTRONIC_MODE, 0);
    }

    #[test]
    fn route_adjust_exact_closure_and_residual_absorption() {
        let diffs = [3.0, 2.0, 4.0, -1.0];
        let dists = [100.0, 100.0, 100.0, 100.0];
        let mut corr = [0.0; 4];
        let mut cdiff = [0.0; 4];
        let mut heights = [0.0; 5];
        let summary = adjust_leveling_route(
            &diffs,
            &dists,
            50.0,
            false,
            0.0,
            true,
            20.0,
            &mut corr,
            &mut cdiff,
            &mut heights,
        );
        assert_eq!(summary.ok, 1);
        assert!((summary.misclosure_mm - 8.0).abs() < 1e-12);
        let sum_corr: f64 = corr.iter().sum();
        assert!((sum_corr + summary.misclosure_mm).abs() < 1e-12);
        assert_eq!(heights[0], 50.0);
        assert_eq!(heights[4], 50.0);
    }
}
