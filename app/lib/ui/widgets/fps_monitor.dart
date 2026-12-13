import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' show FontFeature, FramePhase, FrameTiming;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';

/// 实时渲染帧率快照（基于 Flutter `SchedulerBinding.addTimingsCallback` 原始帧耗时）。
class SurveyFpsStats {
  const SurveyFpsStats({
    required this.fps,
    required this.avgBuildMs,
    required this.avgRasterMs,
    required this.sampleCount,
    this.avgIntervalMs = 0,
    this.idle = false,
  });

  static const empty = SurveyFpsStats(
    fps: 0,
    avgBuildMs: 0,
    avgRasterMs: 0,
    sampleCount: 0,
    avgIntervalMs: 0,
    idle: true,
  );

  final double fps;
  final double avgBuildMs;
  final double avgRasterMs;
  final int sampleCount;
  final double avgIntervalMs;
  final bool idle;

  /// Flutter UI 与光栅线程流水线并行执行，单帧有效耗时取两线程较大值而非简单相加。
  double get avgTotalMs => math.max(avgBuildMs, avgRasterMs);
  bool get hasSamples => sampleCount > 0 && fps > 0;
}

/// 按需启停的渲染帧率统计器：仅在开启浮标或设置页订阅时挂载 `addTimingsCallback`，
/// 未启用时零回调、零额外开销。
class SurveyFpsMonitor {
  SurveyFpsMonitor._();

  static final ValueNotifier<SurveyFpsStats> stats =
      ValueNotifier<SurveyFpsStats>(SurveyFpsStats.empty);

  static int _subscribers = 0;
  static bool _attached = false;
  static final Queue<_FrameSample> _window = Queue<_FrameSample>();
  static int _lastPublishMs = 0;
  static bool _hasActiveReading = false;

  static void retain() {
    _subscribers++;
    if (!_attached) {
      _attached = true;
      _window.clear();
      _lastPublishMs = 0;
      _hasActiveReading = false;
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
    }
  }

  static void release() {
    if (_subscribers > 0) _subscribers--;
    if (_subscribers == 0 && _attached) {
      _attached = false;
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
      _window.clear();
      _hasActiveReading = false;
      stats.value = SurveyFpsStats.empty;
    }
  }

  static void _onTimings(List<FrameTiming> timings) {
    if (!_attached || timings.isEmpty) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final t in timings) {
      final buildMs = t.buildDuration.inMicroseconds / 1000.0;
      final rasterMs = t.rasterDuration.inMicroseconds / 1000.0;
      final vsyncUs = t.timestampInMicroseconds(FramePhase.vsyncStart);
      _window.addLast(_FrameSample(
        wallMs: nowMs,
        vsyncUs: vsyncUs,
        buildMs: buildMs,
        rasterMs: rasterMs,
      ));
    }
    // 仅保留最近 1200ms 内的帧样本。
    final cutoffMs = nowMs - 1200;
    while (_window.isNotEmpty && _window.first.wallMs < cutoffMs) {
      _window.removeFirst();
    }
    while (_window.length > 240) {
      _window.removeFirst();
    }
    if (nowMs - _lastPublishMs < 240 || _window.isEmpty) return;
    _lastPublishMs = nowMs;

    final computed = _computeStatsFromSamples(_window);
    if (computed != null) {
      _hasActiveReading = true;
      stats.value = computed;
      return;
    }

    // 静止阶段若已有活跃读数则直接保持，不触发浮标自绘循环也不覆写为 1 FPS。
    if (_hasActiveReading) return;

    var sumBuild = 0.0;
    var sumRaster = 0.0;
    for (final s in _window) {
      sumBuild += s.buildMs;
      sumRaster += s.rasterMs;
    }
    final count = _window.length;
    stats.value = SurveyFpsStats(
      fps: 0,
      avgBuildMs: sumBuild / count,
      avgRasterMs: sumRaster / count,
      avgIntervalMs: 0,
      sampleCount: count,
      idle: true,
    );
  }

  /// 纯函数：从一组帧时间戳与耗时样本计算连续活跃帧 FPS（自动剔除 >100ms 静止空档）。
  /// 无有效连续帧间隔时返回 null。
  static SurveyFpsStats? computeStatsFromRaw(
    Iterable<({int vsyncUs, double buildMs, double rasterMs})> samples,
  ) {
    return _computeStatsFromSamples([
      for (final s in samples)
        _FrameSample(
          wallMs: 0,
          vsyncUs: s.vsyncUs,
          buildMs: s.buildMs,
          rasterMs: s.rasterMs,
        ),
    ]);
  }

  static SurveyFpsStats? _computeStatsFromSamples(
    Iterable<_FrameSample> samples,
  ) {
    var activeSpanUs = 0;
    var activeIntervals = 0;
    var activeBuildSum = 0.0;
    var activeRasterSum = 0.0;
    var activeFrameCount = 0;
    _FrameSample? prev;
    var prevCounted = false;
    for (final s in samples) {
      if (prev != null) {
        final deltaUs = s.vsyncUs - prev.vsyncUs;
        if (deltaUs >= 2000 && deltaUs <= 100000) {
          activeSpanUs += deltaUs;
          activeIntervals++;
          if (!prevCounted) {
            activeBuildSum += prev.buildMs;
            activeRasterSum += prev.rasterMs;
            activeFrameCount++;
          }
          activeBuildSum += s.buildMs;
          activeRasterSum += s.rasterMs;
          activeFrameCount++;
          prevCounted = true;
        } else {
          prevCounted = false;
        }
      }
      prev = s;
    }
    if (activeIntervals < 1 || activeSpanUs <= 0 || activeFrameCount <= 0) {
      return null;
    }
    final fps = (activeIntervals * 1000000.0 / activeSpanUs).clamp(1.0, 240.0);
    final avgIntervalMs = (activeSpanUs / activeIntervals) / 1000.0;
    return SurveyFpsStats(
      fps: fps,
      avgBuildMs: activeBuildSum / activeFrameCount,
      avgRasterMs: activeRasterSum / activeFrameCount,
      avgIntervalMs: avgIntervalMs,
      sampleCount: activeFrameCount,
      idle: false,
    );
  }
}

class _FrameSample {
  const _FrameSample({
    required this.wallMs,
    required this.vsyncUs,
    required this.buildMs,
    required this.rasterMs,
  });

  final int wallMs;
  final int vsyncUs;
  final double buildMs;
  final double rasterMs;
}

/// 顶层无遮挡实时 FPS 监测胶囊（默认关闭，开启后在顶部安全区右上轻显实测 FPS 与帧耗时）。
class SurveyFpsOverlay extends StatefulWidget {
  const SurveyFpsOverlay({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  State<SurveyFpsOverlay> createState() => _SurveyFpsOverlayState();
}

class _SurveyFpsOverlayState extends State<SurveyFpsOverlay> {
  bool _retained = false;

  void _syncRetain() {
    if (widget.enabled && !_retained) {
      _retained = true;
      SurveyFpsMonitor.retain();
    } else if (!widget.enabled && _retained) {
      _retained = false;
      SurveyFpsMonitor.release();
    }
  }

  @override
  void initState() {
    super.initState();
    _syncRetain();
  }

  @override
  void didUpdateWidget(covariant SurveyFpsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) {
      _syncRetain();
    }
  }

  @override
  void dispose() {
    if (_retained) {
      _retained = false;
      SurveyFpsMonitor.release();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 始终保持外层 Stack 结构恒定，开关切换时绝不重挂载 widget.child，
    // 防止重置顶层 Navigator / AppShell 把用户从设置页踢回首页。
    return Stack(
      children: [
        widget.child,
        if (widget.enabled)
          Positioned(
          top: math.max(2.0, MediaQuery.viewPaddingOf(context).top + 2),
          right: 12,
          child: IgnorePointer(
            child: RepaintBoundary(
              child: ValueListenableBuilder<SurveyFpsStats>(
                valueListenable: SurveyFpsMonitor.stats,
                builder: (context, s, _) {
                  final fpsInt = s.hasSamples ? s.fps.round() : 0;
                  final displayMs =
                      s.avgIntervalMs > 0 ? s.avgIntervalMs : s.avgTotalMs;
                  final toneColor = !s.hasSamples
                      ? const Color(0xFF94A3B8)
                      : fpsInt >= 88
                          ? const Color(0xFF34D399)
                          : fpsInt >= 55
                              ? const Color(0xFFFBBF24)
                              : const Color(0xFFF87171);
                  final label = s.hasSamples
                      ? '$fpsInt FPS · ${displayMs.toStringAsFixed(1)}ms'
                      : (s.sampleCount > 0
                          ? '-- FPS · ${displayMs.toStringAsFixed(1)}ms'
                          : '-- FPS');
                  return DecoratedBox(
                    key: const ValueKey('fps-monitor-overlay'),
                    decoration: BoxDecoration(
                      color: const Color(0xCC0F1115),
                      borderRadius: BorderRadius.circular(Radii.pill),
                      border: Border.all(
                        color: toneColor.withValues(alpha: 0.55),
                        width: 0.8,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: toneColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            label,
                            style: const TextStyle(
                              fontFamily: kSurveyMono,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                              decoration: TextDecoration.none,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 设置页内嵌实测帧率读数行（挂载时订阅，离开设置页自动释放）。
class SurveyFpsInlineReadout extends StatefulWidget {
  const SurveyFpsInlineReadout({super.key});

  @override
  State<SurveyFpsInlineReadout> createState() => _SurveyFpsInlineReadoutState();
}

class _SurveyFpsInlineReadoutState extends State<SurveyFpsInlineReadout> {
  @override
  void initState() {
    super.initState();
    SurveyFpsMonitor.retain();
  }

  @override
  void dispose() {
    SurveyFpsMonitor.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<SurveyFpsStats>(
      valueListenable: SurveyFpsMonitor.stats,
      builder: (context, s, _) {
        final text = s.hasSamples
            ? context.tr(
                '实测 {fps} FPS · 构建 {build}ms / 光栅 {raster}ms',
                {
                  'fps': s.fps.round(),
                  'build': s.avgBuildMs.toStringAsFixed(1),
                  'raster': s.avgRasterMs.toStringAsFixed(1),
                },
              )
            : context.tr('滑动页面后显示实测 FPS 与单帧耗时');
        return Text(
          text,
          key: const ValueKey('settings-fps-readout'),
          style: TextStyle(
            fontFamily: kSurveyMono,
            fontSize: 11.5,
            color: scheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
      },
    );
  }
}
