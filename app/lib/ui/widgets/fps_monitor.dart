import 'dart:collection';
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
  });

  static const empty = SurveyFpsStats(
    fps: 0,
    avgBuildMs: 0,
    avgRasterMs: 0,
    sampleCount: 0,
  );

  final double fps;
  final double avgBuildMs;
  final double avgRasterMs;
  final int sampleCount;

  double get avgTotalMs => avgBuildMs + avgRasterMs;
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

  static void retain() {
    _subscribers++;
    if (!_attached) {
      _attached = true;
      _window.clear();
      _lastPublishMs = 0;
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
    }
  }

  static void release() {
    if (_subscribers > 0) _subscribers--;
    if (_subscribers == 0 && _attached) {
      _attached = false;
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
      _window.clear();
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
    if (nowMs - _lastPublishMs < 320 || _window.isEmpty) return;
    _lastPublishMs = nowMs;

    var sumBuild = 0.0;
    var sumRaster = 0.0;
    for (final s in _window) {
      sumBuild += s.buildMs;
      sumRaster += s.rasterMs;
    }
    final count = _window.length;
    double fps;
    if (count >= 2) {
      final spanUs = _window.last.vsyncUs - _window.first.vsyncUs;
      if (spanUs > 50000) {
        fps = ((count - 1) * 1000000.0 / spanUs).clamp(1.0, 240.0);
      } else {
        final avgMs = (sumBuild + sumRaster) / count;
        fps = avgMs > 0.1 ? (1000.0 / avgMs).clamp(1.0, 240.0) : 60.0;
      }
    } else {
      final avgMs = sumBuild + sumRaster;
      fps = avgMs > 0.1 ? (1000.0 / avgMs).clamp(1.0, 240.0) : 60.0;
    }

    stats.value = SurveyFpsStats(
      fps: fps,
      avgBuildMs: sumBuild / count,
      avgRasterMs: sumRaster / count,
      sampleCount: count,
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
    if (!widget.enabled) return widget.child;
    return Stack(
      children: [
        widget.child,
        Positioned(
          top: MediaQuery.viewPaddingOf(context).top + 6,
          right: 12,
          child: IgnorePointer(
            child: RepaintBoundary(
              child: ValueListenableBuilder<SurveyFpsStats>(
                valueListenable: SurveyFpsMonitor.stats,
                builder: (context, s, _) {
                  final fpsInt = s.hasSamples ? s.fps.round() : 0;
                  final toneColor = !s.hasSamples
                      ? const Color(0xFF94A3B8)
                      : fpsInt >= 88
                          ? const Color(0xFF34D399)
                          : fpsInt >= 55
                              ? const Color(0xFFFBBF24)
                              : const Color(0xFFF87171);
                  final label = s.hasSamples
                      ? '$fpsInt FPS · ${s.avgTotalMs.toStringAsFixed(1)}ms'
                      : '-- FPS';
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
                        horizontal: 9,
                        vertical: 4,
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
                          const SizedBox(width: 6),
                          Text(
                            label,
                            style: const TextStyle(
                              fontFamily: kSurveyMono,
                              fontSize: 11,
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
