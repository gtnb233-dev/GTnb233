import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, lerpDouble;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation, Tolerance;

import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'apple_icons.dart';
import 'haptics.dart';

/// Apple Liquid Glass 外拉弹性阻尼函数：`sign(d) * maxPull * (1 - exp(-|d| / stiffness))`。
double liquidGlassRubberBand(double delta, {double maxPull = 8.0, double stiffness = 68.0}) {
  if (delta == 0.0 || maxPull <= 0.0 || stiffness <= 0.0) return 0.0;
  final sign = delta < 0 ? -1.0 : 1.0;
  return sign * maxPull * (1.0 - math.exp(-delta.abs() / stiffness));
}

/// Suspends expensive [BackdropFilter] blurs during route or drawer animations.
class GlassBlurSuspensionScope extends InheritedWidget {
  const GlassBlurSuspensionScope({super.key, required this.suspended, required super.child});

  final bool suspended;

  static bool isSuspended(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<GlassBlurSuspensionScope>();
    return scope?.suspended ?? false;
  }

  @override
  bool updateShouldNotify(covariant GlassBlurSuspensionScope oldWidget) => oldWidget.suspended != suspended;
}

/// Apple Liquid Glass（iOS 26/27 HIG）高透光学玻璃表面容器。
///
/// 开启模糊且非 Windows 桌面端时呈现清透光学玻璃（低乳雾遮罩 + 适度光学柔焦 + Fresnel 对角镜面高光边），
/// 可通过 [interactive] 启用触摸点光影跟随与外拉弹性回拉物理；Windows 端始终退回纯平桌面材质。
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface(
      {super.key,
      required this.child,
      this.width,
      this.height,
      this.borderRadius = const BorderRadius.all(Radius.circular(Radii.field)),
      this.outerRadius,
      this.insetPadding = 1.0,
      this.padding,
      this.margin,
      this.blurSigma = 0.0,
      this.progress = 1.0,
      this.tintColor,
      this.elevated = true,
      this.interactiveHighlight = false,
      this.interactive = false,
      this.maxPull = 8.0});

  final Widget child;
  final double? width;
  final double? height;
  final BorderRadius borderRadius;
  final double? outerRadius;
  final double insetPadding;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blurSigma;

  /// 入场/退场进度（`0.0..1.0`）：同步缩放模糊半径、玻璃透明度与内部内容不透明度，
  /// 避免在 `BackdropFilter` 外层套 `Opacity`/`FadeTransition` 触发离屏 `saveLayer`
  /// 导致动画期间无模糊、末帧才突然跳变重绘成液态玻璃。
  final double progress;
  final Color? tintColor;
  final bool elevated;
  final bool interactiveHighlight;

  /// 启用 Apple `.glassEffect(.regular.interactive())`：按住外拉弹性回拉 + 触摸点光影跟随。
  final bool interactive;
  final double maxPull;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final p = progress.clamp(0.0, 1.0);
    final resolvedOuter = outerRadius ?? borderRadius.topLeft.x;
    final effectiveBorderRadius = outerRadius != null ? BorderRadius.circular(outerRadius!) : borderRadius;
    final innerBorderRadius = resolvedOuter > 0 ? Radii.concentricBorder(resolvedOuter, insetPadding) : BorderRadius.zero;

    Widget content = child;
    if (padding != null) {
      content = Padding(padding: padding!, child: content);
    }

    // Windows 桌面端严格不使用液态玻璃，直接退回纯平桌面材质。
    final useGlass = blurSigma > 0 && !isWindowsDesktopContext(context);
    final suspendBlur = GlassBlurSuspensionScope.isSuspended(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final translucent = useGlass && !suspendBlur;
    // 清透光学玻璃：安卓端收敛至 sigma <= 8.0（避免 12-16 过重发雾），兼顾通透折射与 165Hz 满帧。
    final maxSigma = useGlass ? ((!kIsWeb && Platform.isAndroid) ? blurSigma.clamp(0.0, 8.0) : blurSigma.clamp(0.0, 10.0)) : 0.0;
    final effectiveSigma = maxSigma * p;
    final showBackdrop = translucent && effectiveSigma > 0.05;
    final sharedBackdropKey = showBackdrop ? BackdropGroup.of(context)?.backdropKey : null;

    final BoxDecoration outerDecoration;
    final BoxDecoration innerDecoration;
    if (useGlass) {
      // 高透基底填充：深色 0.22 / 浅色 0.36（高对比度无障碍自动抬升），彻底去除厚重灰雾感。
      final baseAlpha = highContrast ? (isDark ? 0.84 : 0.88) : (isDark ? (translucent ? 0.22 : 0.78) : (translucent ? 0.36 : 0.86));
      final glassAlpha = baseAlpha * p;
      final glassFill =
          tintColor != null ? tintColor!.withValues(alpha: glassAlpha) : (isDark ? Color.fromRGBO(28, 28, 34, glassAlpha) : Color.fromRGBO(255, 255, 255, glassAlpha));
      final specularTop = (isDark ? 0.14 : 0.42) * p;
      outerDecoration = BoxDecoration(
          color: Colors.transparent,
          borderRadius: effectiveBorderRadius,
          boxShadow: elevated && p > 0.01
              ? [BoxShadow(color: Colors.black.withValues(alpha: (isDark ? 0.34 : 0.11) * p), blurRadius: isDark ? 22 : 16, offset: const Offset(0, 6))]
              : null);
      innerDecoration = BoxDecoration(
          color: glassFill,
          borderRadius: innerBorderRadius,
          gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Colors.white.withValues(alpha: specularTop), Colors.transparent, Colors.white.withValues(alpha: (isDark ? 0.05 : 0.16) * p)],
              stops: const [0.0, 0.45, 1.0]));
    } else {
      final baseFill = tintColor ?? (isDark ? (interactiveHighlight ? IosColors.darkQuaternary : IosColors.darkCard) : (interactiveHighlight ? IosColors.lightFill : Colors.white));
      final fill = p < 1.0 ? baseFill.withValues(alpha: baseFill.a * p) : baseFill;
      final baseBorderColor = IosColors.separator(brightness);
      outerDecoration = BoxDecoration(
          color: fill,
          borderRadius: effectiveBorderRadius,
          border: Border.all(color: p < 1.0 ? baseBorderColor.withValues(alpha: baseBorderColor.a * p) : baseBorderColor, width: 1.0),
          boxShadow: elevated && !isDark && p > 0.01 ? [BoxShadow(color: Colors.black.withValues(alpha: 0.05 * p), blurRadius: 6, offset: const Offset(0, 2))] : null);
      innerDecoration = const BoxDecoration();
    }

    // 固定 Stack 槽位：模糊层独立位于 Positioned.fill 底层，
    // Opacity 仅作用于内层 content（opacity==1.0 时零 saveLayer），
    // Fresnel 光学亮边叠于最上层，切换模糊/入场进度绝不重挂载子状态。
    final surface = Container(
        width: width,
        height: height,
        margin: margin,
        decoration: outerDecoration,
        clipBehavior: Clip.antiAlias,
        child: Stack(fit: StackFit.passthrough, children: [
          Positioned.fill(
              child: showBackdrop
                  ? BackdropFilter(
                      backdropGroupKey: sharedBackdropKey,
                      filter: ImageFilter.blur(sigmaX: effectiveSigma, sigmaY: effectiveSigma),
                      child: const ColoredBox(color: Colors.transparent))
                  : const SizedBox.shrink()),
          DecoratedBox(decoration: innerDecoration, child: Opacity(opacity: p, child: content)),
          if (useGlass && p > 0.01)
            Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: OpticalGlassRimPainter(borderRadius: effectiveBorderRadius, isDark: isDark, intensity: p))))
        ]));
    if (!interactive || !useGlass) return surface;
    return LiquidGlassInteractive(borderRadius: effectiveBorderRadius, maxPull: maxPull, child: surface);
  }
}

/// Fresnel 对角镜面边缘高光画笔：模拟真实曲面光学玻璃左上/右下折射亮边与微棱镜轮廓。
class OpticalGlassRimPainter extends CustomPainter {
  const OpticalGlassRimPainter({required this.borderRadius, required this.isDark, required this.intensity, this.prismatic = false});

  final BorderRadius borderRadius;
  final bool isDark;
  final double intensity;
  final bool prismatic;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || intensity <= 0.01) return;
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect).deflate(0.5);
    final gradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                Colors.white.withValues(alpha: (prismatic ? 0.72 : 0.44) * intensity),
                const Color(0xFF67E8F9).withValues(alpha: (prismatic ? 0.34 : 0.16) * intensity),
                prismatic ? const Color(0xFFFDE68A).withValues(alpha: 0.24 * intensity) : Colors.white.withValues(alpha: 0.08 * intensity),
                Colors.white.withValues(alpha: (prismatic ? 0.56 : 0.28) * intensity)
              ]
            : [
                Colors.white.withValues(alpha: 0.98 * intensity),
                const Color(0xFF38BDF8).withValues(alpha: (prismatic ? 0.34 : 0.18) * intensity),
                prismatic ? const Color(0xFFF59E0B).withValues(alpha: 0.20 * intensity) : Colors.black.withValues(alpha: 0.07 * intensity),
                Colors.white.withValues(alpha: (prismatic ? 0.92 : 0.84) * intensity)
              ],
        stops: const [0.0, 0.32, 0.68, 1.0]);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = prismatic ? 1.35 : 1.0
      ..shader = gradient.createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(OpticalGlassRimPainter oldDelegate) =>
      borderRadius != oldDelegate.borderRadius || isDark != oldDelegate.isDark || intensity != oldDelegate.intensity || prismatic != oldDelegate.prismatic;
}

class _GlassTouchState {
  const _GlassTouchState({this.offset = Offset.zero, this.scaleX = 1.0, this.scaleY = 1.0, this.touchNorm, this.glow = 0.0});

  static const idle = _GlassTouchState();

  final Offset offset;
  final double scaleX;
  final double scaleY;
  final Offset? touchNorm;
  final double glow;

  bool get isIdle => offset == Offset.zero && scaleX == 1.0 && scaleY == 1.0 && glow <= 0.004;
}

/// Apple Liquid Glass 交互物理包装器：
/// - 按住胶囊向外拉产生指数阻尼回拉偏移 + 体积守恒微拉伸，松手弹簧回弹复位；
/// - 触摸点实时驱动径向镜面光斑与局部边缘高光跟随手指移动；
/// - 全程由 ValueNotifier + Transform 合成，零 setState 重建、不抢占外层滚动或内层点击。
class LiquidGlassInteractive extends StatefulWidget {
  const LiquidGlassInteractive(
      {super.key,
      required this.child,
      this.borderRadius = const BorderRadius.all(Radius.circular(Radii.pill)),
      this.enabled = true,
      this.maxPull = 8.0,
      this.stiffness = 68.0,
      this.maxStretch = 0.055,
      this.allowVerticalPull = true});

  final Widget child;
  final BorderRadius borderRadius;
  final bool enabled;
  final double maxPull;
  final double stiffness;
  final double maxStretch;
  final bool allowVerticalPull;

  @override
  State<LiquidGlassInteractive> createState() => _LiquidGlassInteractiveState();
}

class _LiquidGlassInteractiveState extends State<LiquidGlassInteractive> with SingleTickerProviderStateMixin {
  final ValueNotifier<_GlassTouchState> _state = ValueNotifier<_GlassTouchState>(_GlassTouchState.idle);
  AnimationController? _returnCtrl;
  Offset? _anchorGlobal;
  int? _activePointer;
  _GlassTouchState _releaseFrom = _GlassTouchState.idle;

  static final SpringDescription _returnSpring = SpringDescription.withDampingRatio(mass: 1.0, stiffness: 580.0, ratio: 0.84);

  static const Tolerance _springTolerance = Tolerance(distance: 0.012, velocity: 0.06);

  AnimationController _ensureReturnCtrl() {
    final existing = _returnCtrl;
    if (existing != null) return existing;
    final ctrl = AnimationController.unbounded(vsync: this)..addListener(_onReturnTick);
    _returnCtrl = ctrl;
    return ctrl;
  }

  void _onReturnTick() {
    final ctrl = _returnCtrl;
    if (ctrl == null) return;
    final t = ctrl.value;
    final clampedGlow = (1.0 - t.clamp(0.0, 1.0));
    _state.value = _GlassTouchState(
        offset: Offset(lerpDouble(_releaseFrom.offset.dx, 0.0, t) ?? 0.0, lerpDouble(_releaseFrom.offset.dy, 0.0, t) ?? 0.0),
        scaleX: lerpDouble(_releaseFrom.scaleX, 1.0, t) ?? 1.0,
        scaleY: lerpDouble(_releaseFrom.scaleY, 1.0, t) ?? 1.0,
        touchNorm: _releaseFrom.touchNorm,
        glow: _releaseFrom.glow * clampedGlow);
    if (!ctrl.isAnimating && (1.0 - t).abs() < 0.02) {
      _state.value = _GlassTouchState.idle;
    }
  }

  Offset _normalizeLocal(Offset local) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || box.size.isEmpty) {
      return Offset.zero;
    }
    final nx = ((local.dx / box.size.width) * 2.0 - 1.0).clamp(-1.35, 1.35);
    final ny = ((local.dy / box.size.height) * 2.0 - 1.0).clamp(-1.35, 1.35);
    return Offset(nx, ny);
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!widget.enabled || !mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    _returnCtrl?.stop();
    _activePointer = event.pointer;
    _anchorGlobal = event.position;
    _state.value = _GlassTouchState(offset: Offset.zero, scaleX: 1.022, scaleY: 1.022, touchNorm: _normalizeLocal(event.localPosition), glow: 1.0);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!widget.enabled || _activePointer != event.pointer) return;
    final anchor = _anchorGlobal;
    if (anchor == null) return;
    final delta = event.position - anchor;
    final pullX = liquidGlassRubberBand(delta.dx, maxPull: widget.maxPull, stiffness: widget.stiffness);
    final pullY = widget.allowVerticalPull ? liquidGlassRubberBand(delta.dy, maxPull: widget.maxPull * 0.85, stiffness: widget.stiffness) : 0.0;
    final ratioX = widget.maxPull > 0 ? (pullX.abs() / widget.maxPull).clamp(0.0, 1.0) : 0.0;
    final ratioY = widget.maxPull > 0 ? (pullY.abs() / widget.maxPull).clamp(0.0, 1.0) : 0.0;
    final sx = 1.022 + widget.maxStretch * ratioX - widget.maxStretch * 0.42 * ratioY;
    final sy = 1.022 + widget.maxStretch * ratioY - widget.maxStretch * 0.42 * ratioX;
    _state.value = _GlassTouchState(offset: Offset(pullX, pullY), scaleX: sx, scaleY: sy, touchNorm: _normalizeLocal(event.localPosition), glow: 1.0);
  }

  void _release(int pointer) {
    if (_activePointer != pointer) return;
    _activePointer = null;
    _anchorGlobal = null;
    if (!mounted) return;
    if (_state.value.isIdle) return;
    _releaseFrom = _state.value;
    final ctrl = _ensureReturnCtrl();
    ctrl.animateWith(SpringSimulation(_returnSpring, 0.0, 1.0, 0.0, tolerance: _springTolerance));
  }

  @override
  void dispose() {
    _returnCtrl?.removeListener(_onReturnTick);
    _returnCtrl?.dispose();
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || isWindowsDesktopContext(context)) {
      return widget.child;
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: (e) => _release(e.pointer),
        onPointerCancel: (e) => _release(e.pointer),
        child: ValueListenableBuilder<_GlassTouchState>(
            valueListenable: _state,
            child: widget.child,
            builder: (context, s, child) {
              final matrix = Matrix4.identity()
                ..translateByDouble(s.offset.dx, s.offset.dy, 0.0, 1.0)
                ..scaleByDouble(s.scaleX, s.scaleY, 1.0, 1.0);
              return Transform(
                  alignment: Alignment.center,
                  transform: matrix,
                  child: Stack(fit: StackFit.passthrough, children: [
                    child!,
                    if (s.glow > 0.005 && s.touchNorm != null)
                      Positioned.fill(
                          child: IgnorePointer(
                              child: CustomPaint(painter: TouchIlluminationPainter(borderRadius: widget.borderRadius, touchNorm: s.touchNorm!, intensity: s.glow, isDark: isDark))))
                  ]));
            }));
  }
}

/// 触摸点实时光影画笔：在按住的胶囊表面绘出跟随手指中心的径向镜面高光与局部亮边。
class TouchIlluminationPainter extends CustomPainter {
  const TouchIlluminationPainter({required this.borderRadius, required this.touchNorm, required this.intensity, required this.isDark});

  final BorderRadius borderRadius;
  final Offset touchNorm;
  final double intensity;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || intensity <= 0.005) return;
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect);
    final cx = (touchNorm.dx * 0.5 + 0.5) * size.width;
    final cy = (touchNorm.dy * 0.5 + 0.5) * size.height;
    final center = Offset(cx, cy);
    final radius = math.max(size.width, size.height) * 0.72;

    canvas.save();
    canvas.clipRRect(rrect);
    final glowPaint = Paint()
      ..shader = RadialGradient(
          center: Alignment(touchNorm.dx.clamp(-1.2, 1.2), touchNorm.dy.clamp(-1.2, 1.2)),
          radius: 0.92,
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: 0.46 * intensity),
                  const Color(0xFF7DD3FC).withValues(alpha: 0.22 * intensity),
                  Colors.white.withValues(alpha: 0.06 * intensity),
                  Colors.transparent
                ]
              : [
                  Colors.white.withValues(alpha: 0.90 * intensity),
                  const Color(0xFF38BDF8).withValues(alpha: 0.24 * intensity),
                  Colors.white.withValues(alpha: 0.14 * intensity),
                  Colors.transparent
                ],
          stops: const [0.0, 0.34, 0.68, 1.0]).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawRect(rect, glowPaint);
    canvas.restore();

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..shader = RadialGradient(center: Alignment(touchNorm.dx.clamp(-1.2, 1.2), touchNorm.dy.clamp(-1.2, 1.2)), radius: 0.88, colors: [
        Colors.white.withValues(alpha: (isDark ? 0.92 : 1.0) * intensity),
        const Color(0xFF7DD3FC).withValues(alpha: 0.35 * intensity),
        Colors.white.withValues(alpha: 0.0)
      ], stops: const [
        0.0,
        0.42,
        1.0
      ]).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawRRect(rrect.deflate(0.6), rimPaint);
  }

  @override
  bool shouldRepaint(TouchIlluminationPainter oldDelegate) =>
      borderRadius != oldDelegate.borderRadius || touchNorm != oldDelegate.touchNorm || intensity != oldDelegate.intensity || isDark != oldDelegate.isDark;
}

/// 遵循 Apple 官方 Liquid Glass HIG：内容层画布保持纯净分组底色（#000000 / #F2F2F7），
/// 不额外叠加背景光效，把液态玻璃折射留给悬浮导航与交互浮层；Windows 端同样为空实现。
class LiquidGlassCanvasGlow extends StatelessWidget {
  const LiquidGlassCanvasGlow({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 克制的按压微缩反馈包装器（`0.98` 平滑减速，无弹簧过冲）。
class SpringPress extends StatefulWidget {
  const SpringPress({super.key, required this.child, this.onTap, this.scaleDown = 0.98, this.duration = Motion.quick, this.enabled = true});

  final Widget child;
  final VoidCallback? onTap;
  final double scaleDown;
  final Duration duration;
  final bool enabled;

  @override
  State<SpringPress> createState() => _SpringPressState();
}

class _SpringPressState extends State<SpringPress> with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _scale = ValueNotifier<double>(1.0);
  AnimationController? _controller;
  Offset? _downPos;

  void _syncScale() {
    final ctrl = _controller;
    if (ctrl == null || ctrl.value <= 0.0) {
      if (_scale.value != 1.0) _scale.value = 1.0;
      return;
    }
    final curve = ctrl.status == AnimationStatus.reverse ? Motion.exitCurve : Motion.ease;
    _scale.value = 1.0 - (1.0 - widget.scaleDown) * curve.transform(ctrl.value);
  }

  AnimationController _ensureController() {
    final existing = _controller;
    if (existing != null) return existing;
    final created = AnimationController(vsync: this, duration: widget.duration, reverseDuration: Motion.exit)..addListener(_syncScale);
    _controller = created;
    return created;
  }

  void _pressDown(PointerDownEvent event) {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    _downPos = event.position;
    final ctrl = _ensureController();
    ctrl.duration = widget.duration;
    // 通过常驻 ValueNotifier 驱动缩放，按下第 0 帧零 setState 重建，避免滑动起手抖动。
    ctrl.forward();
  }

  void _pressMove(PointerMoveEvent event) {
    final start = _downPos;
    if (start == null) return;
    final dx = event.position.dx - start.dx;
    final dy = event.position.dy - start.dy;
    // 手指移动超过 8dp 判定为页面滚动，立即释放微缩并停止动画，消除滚动首帧额外开销。
    if (dx * dx + dy * dy > 64.0) {
      _downPos = null;
      _controller?.reverse();
    }
  }

  void _pressUp() {
    _downPos = null;
    if (!mounted) return;
    _controller?.reverse();
  }

  @override
  void dispose() {
    _controller?.removeListener(_syncScale);
    _controller?.dispose();
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final inner = widget.onTap == null ? widget.child : GestureDetector(behavior: HitTestBehavior.translucent, onTap: widget.onTap, child: widget.child);
    // 固定 Listener -> ValueListenableBuilder -> Transform.scale -> inner 结构：
    // 静止与滚动零控制器、按下零 setState、永不重挂载子手势识别器。
    return Listener(
        onPointerDown: _pressDown,
        onPointerMove: _pressMove,
        onPointerUp: (_) => _pressUp(),
        onPointerCancel: (_) => _pressUp(),
        child: ValueListenableBuilder<double>(valueListenable: _scale, child: inner, builder: (context, scale, child) => Transform.scale(scale: scale, child: child)));
  }
}

/// 安静的圆角方形图标按钮（如二级页面左上角 `36×36` 返回键）。
class GlassIconOrb extends StatefulWidget {
  const GlassIconOrb({super.key, required this.icon, required this.onPressed, this.tooltip, this.size = 36, this.iconSize = 18, this.color});

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double iconSize;
  final Color? color;

  @override
  State<GlassIconOrb> createState() => _GlassIconOrbState();
}

/// A 40 dp circular surface with a 48 dp button target.
class WorkspaceGlassButton extends StatelessWidget {
  const WorkspaceGlassButton({super.key, required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final glassOn = SettingsScope.maybeOf(context)?.floatingGlassNav ?? true;
    final isAndroid = !isWindowsDesktopContext(context);
    void trigger() {
      SurveyHaptics.selection(context);
      onPressed();
    }

    return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: isAndroid ? trigger : null,
        child: IconButton(
            tooltip: label,
            onPressed: trigger,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            icon: LiquidGlassSurface(
                width: 40,
                height: 40,
                borderRadius: BorderRadius.circular(20),
                elevated: glassOn,
                blurSigma: glassOn ? 8 : 0,
                interactive: glassOn,
                child: Center(child: Icon(surveyIcon(context, icon), size: 18)))));
  }
}

class _GlassIconOrbState extends State<GlassIconOrb> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final fg = widget.color ?? IosColors.labelPrimary(brightness);

    Widget button = MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
              _hovered = false;
              _pressed = false;
            }),
        cursor: widget.onPressed != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.onPressed == null ? null : (_) => setState(() => _pressed = true),
            onTapUp: widget.onPressed == null ? null : (_) => setState(() => _pressed = false),
            onTapCancel: widget.onPressed == null ? null : () => setState(() => _pressed = false),
            onTap: widget.onPressed,
            child: AnimatedScale(
                scale: _pressed && !reduceMotion ? 0.98 : 1.0,
                duration: reduceMotion ? Duration.zero : (_pressed ? Motion.quick : Motion.exit),
                curve: _pressed ? Motion.ease : Motion.exitCurve,
                child: LiquidGlassSurface(
                    width: widget.size,
                    height: widget.size,
                    borderRadius: BorderRadius.circular(Radii.field),
                    elevated: false,
                    interactiveHighlight: _hovered || _pressed,
                    child: Center(child: Icon(widget.icon, size: widget.iconSize, color: fg))))));

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }
    return Semantics(button: true, label: widget.tooltip, child: button);
  }
}

/// Soft separation where scroll content passes underneath a floating control.
class ScrollEdgeFade extends StatelessWidget {
  const ScrollEdgeFade({super.key, required this.color, this.progress = 1, this.atTop = false});

  final Color color;
  final double progress;
  final bool atTop;

  @override
  Widget build(BuildContext context) => IgnorePointer(
      child: DecoratedBox(
          decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: atTop ? Alignment.topCenter : Alignment.bottomCenter,
                  end: atTop ? Alignment.bottomCenter : Alignment.topCenter,
                  colors: [color.withValues(alpha: progress), color.withValues(alpha: progress * .86), color.withValues(alpha: 0)],
                  stops: const [0, .48, 1]))));
}

/// Extends the route readiness check to transitions between cached pages.
class WorkspaceEntranceScope extends InheritedWidget {
  const WorkspaceEntranceScope({super.key, required this.pending, required super.child});

  final bool pending;

  static bool isPending(BuildContext context) => context.dependOnInheritedWidgetOfExactType<WorkspaceEntranceScope>()?.pending ?? false;

  @override
  bool updateShouldNotify(WorkspaceEntranceScope oldWidget) => pending != oldWidget.pending;
}

/// A static, theme-matched frame for deferred chart content.
class ChartLoadingPlaceholder extends StatelessWidget {
  const ChartLoadingPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
        child: DecoratedBox(
            decoration: BoxDecoration(color: colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(Radii.card)),
            child: Align(
                child: FractionallySizedBox(
                    widthFactor: .84,
                    heightFactor: .64,
                    child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: List.generate(4, (_) => Divider(height: 1, thickness: 1, color: colors.outlineVariant.withValues(alpha: .36))))))));
  }
}

/// Mounts heavy content after the route and any cached-page transition settle.
class DeferredTransitionChild extends StatefulWidget {
  const DeferredTransitionChild({super.key, required this.child, this.placeholderHeight = 180, this.placeholder, this.afterFrame = false, this.fadeIn = false});

  final Widget child;
  final double placeholderHeight;
  final Widget? placeholder;
  final bool afterFrame;
  final bool fadeIn;

  @override
  State<DeferredTransitionChild> createState() => _DeferredTransitionChildState();
}

class _DeferredTransitionChildState extends State<DeferredTransitionChild> {
  Animation<double>? _animation;
  bool _waited = false;
  bool _ready = false;
  bool _fading = false;
  bool _visible = false;
  bool _queued = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final pending = WorkspaceEntranceScope.isPending(context);
    final animation = ModalRoute.of(context)?.animation;
    if (reduceMotion) {
      _reveal();
    } else if (pending) {
      _detach();
      _waited = true;
    } else if (animation == null || animation.isCompleted) {
      if (!_queued) _reveal();
    } else {
      _waited = true;
      if (!identical(_animation, animation)) {
        _detach();
        _animation = animation;
        animation.addStatusListener(_onStatusChanged);
      }
    }
  }

  void _onStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _detach();
    if (widget.afterFrame) {
      _queued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _ready) return;
        _queued = false;
        if (!WorkspaceEntranceScope.isPending(context)) setState(_reveal);
      });
    } else {
      setState(_reveal);
    }
  }

  void _reveal() {
    _detach();
    _ready = true;
    _fading = _waited && widget.fadeIn && !MediaQuery.disableAnimationsOf(context);
    if (_fading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _visible = true);
      });
    }
  }

  void _detach() {
    _animation?.removeStatusListener(_onStatusChanged);
    _animation = null;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = widget.placeholder ?? SizedBox(height: widget.placeholderHeight);
    if (!_ready) return placeholder;
    if (!_fading && !_visible) return widget.child;
    return Stack(fit: StackFit.passthrough, children: [
      if (_fading) Positioned.fill(key: const ValueKey('chart-fade-placeholder'), child: placeholder),
      AnimatedOpacity(
          key: const ValueKey('chart-reveal'),
          opacity: _visible ? 1 : 0,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          onEnd: () => setState(() => _fading = false),
          child: widget.child)
    ]);
  }
}
