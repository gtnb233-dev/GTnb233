import 'dart:async' show Timer;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation, Tolerance;

import '../../theme/tokens.dart';
import 'haptics.dart';
import 'liquid_glass.dart';

/// 底部悬浮液态玻璃栏的实时交互物理态（回拉偏移、果冻微拉伸、触摸光斑与滑块折射位置）。
class BottomNavGlassState {
  const BottomNavGlassState({this.pull = Offset.zero, this.scaleX = 1.0, this.scaleY = 1.0, this.touchNorm, this.glow = 0.0, this.dragSlot});

  static const idle = BottomNavGlassState();

  final Offset pull;
  final double scaleX;
  final double scaleY;
  final Offset? touchNorm;
  final double glow;
  final double? dragSlot;

  bool get isIdle => pull == Offset.zero && scaleX == 1.0 && scaleY == 1.0 && glow <= 0.004 && dragSlot == null;
}

/// Previews a destination while dragging across the bar and selects it on release.
class SlidingBottomNav extends StatefulWidget {
  const SlidingBottomNav(
      {super.key,
      required this.selectedIndex,
      required this.itemCount,
      required this.onSelect,
      required this.indicatorColor,
      required this.child,
      this.liquidGlass = false,
      this.glassStateNotifier})
      : assert(itemCount > 0);

  static const indicatorKey = ValueKey('bottom-nav-slide-indicator');

  final int selectedIndex;
  final int itemCount;
  final ValueChanged<int> onSelect;
  final Color indicatorColor;
  final Widget child;
  final bool liquidGlass;
  final ValueNotifier<BottomNavGlassState>? glassStateNotifier;

  @override
  State<SlidingBottomNav> createState() => _SlidingBottomNavState();
}

class _SlidingBottomNavState extends State<SlidingBottomNav> with SingleTickerProviderStateMixin {
  double? _dragIndex;
  double? _pressedIndex;
  bool _pressing = false;
  int? _lastHapticSlot;
  int? _activePointer;
  Offset? _downGlobal;
  Timer? _tapHoldTimer;
  AnimationController? _springCtrl;
  BottomNavGlassState _springFrom = BottomNavGlassState.idle;

  static final SpringDescription _returnSpring = SpringDescription.withDampingRatio(mass: 1.0, stiffness: 560.0, ratio: 0.82);

  static const Tolerance _springTolerance = Tolerance(distance: 0.012, velocity: 0.06);

  AnimationController _ensureSpringCtrl() {
    final existing = _springCtrl;
    if (existing != null) return existing;
    final ctrl = AnimationController.unbounded(vsync: this)..addListener(_onSpringTick);
    _springCtrl = ctrl;
    return ctrl;
  }

  void _onSpringTick() {
    final ctrl = _springCtrl;
    final notifier = widget.glassStateNotifier;
    if (ctrl == null || notifier == null) return;
    final t = ctrl.value;
    final fade = 1.0 - t.clamp(0.0, 1.0);
    notifier.value = BottomNavGlassState(
        pull: Offset(lerpDouble(_springFrom.pull.dx, 0.0, t) ?? 0.0, lerpDouble(_springFrom.pull.dy, 0.0, t) ?? 0.0),
        scaleX: lerpDouble(_springFrom.scaleX, 1.0, t) ?? 1.0,
        scaleY: lerpDouble(_springFrom.scaleY, 1.0, t) ?? 1.0,
        touchNorm: _springFrom.touchNorm,
        glow: _springFrom.glow * fade,
        dragSlot: _dragIndex ?? _pressedIndex);
    if (!ctrl.isAnimating && (1.0 - t).abs() < 0.02) {
      notifier.value = BottomNavGlassState(dragSlot: _dragIndex ?? _pressedIndex);
    }
  }

  void _publishGlassState(BottomNavGlassState next) {
    final notifier = widget.glassStateNotifier;
    if (notifier == null) return;
    notifier.value = next;
  }

  void _springBack() {
    final notifier = widget.glassStateNotifier;
    if (notifier == null) return;
    final current = notifier.value;
    if (current.isIdle) {
      notifier.value = BottomNavGlassState.idle;
      return;
    }
    _springFrom = BottomNavGlassState(pull: current.pull, scaleX: current.scaleX, scaleY: current.scaleY, touchNorm: current.touchNorm, glow: current.glow);
    _ensureSpringCtrl().animateWith(SpringSimulation(_returnSpring, 0.0, 1.0, 0.0, tolerance: _springTolerance));
  }

  void _clearDrag() {
    _tapHoldTimer?.cancel();
    _tapHoldTimer = null;
    if (_dragIndex != null || _pressing || _pressedIndex != null) {
      setState(() {
        _dragIndex = null;
        _pressedIndex = null;
        _pressing = false;
        _lastHapticSlot = null;
      });
    }
    _activePointer = null;
    _downGlobal = null;
    if (widget.liquidGlass) {
      _springBack();
    } else {
      _publishGlassState(BottomNavGlassState.idle);
    }
  }

  @override
  void dispose() {
    _tapHoldTimer?.cancel();
    _springCtrl?.removeListener(_onSpringTick);
    _springCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    // 默认静止态完全透明（不在当前页签上多叠一层突兀的悬浮玻璃气泡，仅靠蓝色图标与文字标识选中）；
    // 一旦手指点按或横向滑动，第 0 帧立刻在触摸点位浮现高透棱镜液态玻璃水滴 + 触摸点光影照射。
    final activePointerSlot = _dragIndex ?? _pressedIndex;
    final expanded = widget.liquidGlass && (_pressing || _dragIndex != null) && !reduceMotion;

    final rim = Colors.white.withValues(alpha: isDark ? 0.68 : 0.98);
    final dropletTint = isDark ? Colors.white.withValues(alpha: 0.14) : Colors.white.withValues(alpha: 0.30);
    final lensRadius = BorderRadius.circular(Radii.pill);

    final lens = BoxDecoration(
        borderRadius: lensRadius,
        color: widget.liquidGlass ? (expanded ? null : Colors.transparent) : widget.indicatorColor,
        gradient: widget.liquidGlass && expanded
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.white.withValues(alpha: isDark ? 0.38 : 0.78), dropletTint, Colors.white.withValues(alpha: isDark ? 0.12 : 0.24)],
                stops: const [0, 0.38, 1])
            : null,
        border: widget.liquidGlass && expanded ? Border.all(color: rim, width: 1.2) : null,
        boxShadow: widget.liquidGlass && expanded ? [BoxShadow(color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.16), blurRadius: 14, offset: const Offset(0, 4))] : null);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final slotWidth = width / widget.itemCount;
        final rtl = Directionality.of(context) == TextDirection.rtl;
        final index = activePointerSlot ?? widget.selectedIndex.toDouble();
        final inset = (slotWidth * 0.13).clamp(0.0, 12.0);
        final sideInset = inset * (expanded ? 0.20 : 1.0);

        Offset normLocal(Offset local) {
          if (width <= 0 || height <= 0) return Offset.zero;
          return Offset(((local.dx / width) * 2.0 - 1.0).clamp(-1.35, 1.35), ((local.dy / height) * 2.0 - 1.0).clamp(-1.35, 1.35));
        }

        double slotFor(Offset local) {
          final dx = rtl ? width - local.dx : local.dx;
          return (dx / slotWidth - 0.5).clamp(0.0, widget.itemCount - 1.0);
        }

        void updatePhysics(Offset local, {Offset? globalPosition, double? activeSlot}) {
          if (!widget.liquidGlass || reduceMotion) return;
          final dx = rtl ? width - local.dx : local.dx;
          final minEdge = slotWidth * 0.5;
          final maxEdge = width - slotWidth * 0.5;
          final overX = dx < minEdge ? dx - minEdge : (dx > maxEdge ? dx - maxEdge : 0.0);
          final pullX = liquidGlassRubberBand(rtl ? -overX : overX, maxPull: 13.0, stiffness: 58.0);
          final rawDy = (globalPosition != null && _downGlobal != null) ? (globalPosition.dy - _downGlobal!.dy) : 0.0;
          final pullY = liquidGlassRubberBand(rawDy, maxPull: 8.5, stiffness: 64.0);
          final ratioX = (pullX.abs() / 13.0).clamp(0.0, 1.0);
          final ratioY = (pullY.abs() / 8.5).clamp(0.0, 1.0);
          final baseScale = activeSlot != null ? 1.016 : 1.012;
          final sx = baseScale + 0.036 * ratioX - 0.018 * ratioY;
          final sy = baseScale + 0.032 * ratioY - 0.016 * ratioX;
          _publishGlassState(BottomNavGlassState(pull: Offset(pullX, pullY), scaleX: sx, scaleY: sy, touchNorm: normLocal(local), glow: 1.0, dragSlot: activeSlot));
        }

        void track(Offset local, {Offset? globalPosition}) {
          final target = slotFor(local);
          final rounded = target.round();
          if (_lastHapticSlot != null && _lastHapticSlot != rounded) {
            SurveyHaptics.selection(context);
          }
          _lastHapticSlot = rounded;
          if (_dragIndex != target || !_pressing) {
            setState(() {
              _pressing = true;
              _dragIndex = target;
              _pressedIndex = target;
            });
          }
          updatePhysics(local, globalPosition: globalPosition, activeSlot: target);
        }

        return Listener(
          onPointerDown: (e) {
            if (!widget.liquidGlass || reduceMotion) return;
            _tapHoldTimer?.cancel();
            _tapHoldTimer = null;
            _springCtrl?.stop();
            _activePointer = e.pointer;
            _downGlobal = e.position;
            final touchedSlot = slotFor(e.localPosition).roundToDouble();
            _lastHapticSlot = touchedSlot.round();
            setState(() {
              _pressing = true;
              _pressedIndex = touchedSlot;
            });
            _publishGlassState(BottomNavGlassState(scaleX: 1.014, scaleY: 1.014, touchNorm: normLocal(e.localPosition), glow: 1.0, dragSlot: touchedSlot));
          },
          onPointerMove: (e) {
            if (!widget.liquidGlass || reduceMotion || _activePointer != e.pointer) {
              return;
            }
            if (_dragIndex == null) {
              updatePhysics(e.localPosition, globalPosition: e.position, activeSlot: _pressedIndex);
            }
          },
          onPointerUp: (e) {
            if (_activePointer == e.pointer && _dragIndex == null) {
              _activePointer = null;
              _downGlobal = null;
              // 轻点后保留 140ms 光学水滴回落余韵，让点击「计算器 / 设置」等项时清晰呈现液态玻璃照射反馈。
              _tapHoldTimer?.cancel();
              _tapHoldTimer = Timer(const Duration(milliseconds: 140), () {
                if (mounted) _clearDrag();
              });
            }
          },
          // An accepted Flutter drag also calls onDragEnd on pointer cancel.
          onPointerCancel: (_) => _clearDrag(),
          child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onHorizontalDragStart: (details) => track(details.localPosition, globalPosition: details.globalPosition),
              onHorizontalDragUpdate: (details) => track(details.localPosition, globalPosition: details.globalPosition),
              onHorizontalDragCancel: _clearDrag,
              onHorizontalDragEnd: (_) {
                final target = _dragIndex?.round();
                _clearDrag();
                if (target != null && target != widget.selectedIndex) {
                  widget.onSelect(target);
                }
              },
              child: Stack(children: [
                AnimatedPositionedDirectional(
                    duration: _dragIndex != null || reduceMotion ? Duration.zero : const Duration(milliseconds: 160),
                    curve: Motion.spring,
                    start: index * slotWidth + sideInset,
                    width: slotWidth - 2 * sideInset,
                    top: expanded ? 2 : 7,
                    bottom: expanded ? 2 : 7,
                    child: IgnorePointer(
                        child: DecoratedBox(
                            key: SlidingBottomNav.indicatorKey,
                            decoration: lens,
                            child: expanded ? CustomPaint(painter: OpticalGlassRimPainter(borderRadius: lensRadius, isDark: isDark, intensity: 1.0, prismatic: true)) : null))),
                widget.child
              ])),
        );
      },
    );
  }
}
