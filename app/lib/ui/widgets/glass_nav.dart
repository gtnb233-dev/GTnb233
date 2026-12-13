import 'dart:io' show Platform;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';
import 'haptics.dart';
import 'liquid_glass.dart';
import 'outline_symbol.dart';
import 'sliding_bottom_nav.dart';

/// 玻璃导航的一项。
class GlassNavItem {
  const GlassNavItem({required this.label, required this.icon, required this.selectedIcon});

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// 带高透光学折射、Fresnel 镜面边缘、外拉弹性回拉与触摸点光影跟随的悬浮液态玻璃导航栏。
class GlassNavBar extends StatefulWidget {
  const GlassNavBar(
      {super.key,
      required this.index,
      required this.items,
      required this.onSelect,
      this.height = 62,
      this.margin = const EdgeInsets.fromLTRB(14, 0, 14, 12),
      this.blurSigma = defaultBlurSigma,
      this.liquidGlass = true,
      this.radius = Radii.pill});

  /// 光学毛玻璃模糊半径（sigma），清透折射不发雾，同时锁定安卓 165Hz 满帧。
  static const double defaultBlurSigma = 8;

  /// 浅色主题下的清透玻璃填充不透明度。
  static const double lightFillAlpha = 0.34;

  /// 深色主题下的清透玻璃填充不透明度。
  static const double darkFillAlpha = 0.20;

  /// 底部为导航浮动条预留的高度（shell 用它给 body 让位）。
  static const double bottomReserve = 96;

  final int index;
  final List<GlassNavItem> items;
  final ValueChanged<int> onSelect;
  final double height;
  final EdgeInsetsGeometry margin;
  final double blurSigma;
  final bool liquidGlass;
  final double radius;

  @override
  State<GlassNavBar> createState() => _GlassNavBarState();
}

class _GlassNavBarState extends State<GlassNavBar> {
  final ValueNotifier<BottomNavGlassState> _glassState = ValueNotifier<BottomNavGlassState>(BottomNavGlassState.idle);

  @override
  void dispose() {
    _glassState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final shape = BorderRadius.circular(widget.radius);
    final suspendBlur = GlassBlurSuspensionScope.isSuspended(context);
    final glassActive = widget.liquidGlass && widget.blurSigma > 0;
    final effectiveSigma = (!kIsWeb && Platform.isAndroid) ? widget.blurSigma.clamp(0.0, 8.0) : widget.blurSigma;
    final useBackdrop = glassActive && !suspendBlur && effectiveSigma > 0;
    final sharedBackdropKey = useBackdrop ? BackdropGroup.of(context)?.backdropKey : null;
    final fillAlpha =
        glassActive ? (highContrast ? (isDark ? 0.84 : 0.88) : (useBackdrop ? (isDark ? GlassNavBar.darkFillAlpha : GlassNavBar.lightFillAlpha) : (isDark ? 0.80 : 0.86))) : 1.0;
    // 开启液态玻璃：官方 Apple Liquid Glass 清透悬浮胶囊；
    // 关闭液态玻璃：官方 Google Material 3 tonal surfaceContainer 容器与 secondaryContainer 胶囊指示器。
    final tint = glassActive ? (isDark ? Color.fromRGBO(24, 24, 30, fillAlpha) : Colors.white.withValues(alpha: fillAlpha)) : scheme.surfaceContainer;
    final borderColor = glassActive ? Colors.transparent : scheme.outlineVariant.withValues(alpha: isDark ? 0.45 : 0.65);

    final barContent = Container(
        height: widget.height,
        decoration: BoxDecoration(
            color: tint,
            borderRadius: shape,
            gradient: glassActive
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Colors.white.withValues(alpha: isDark ? 0.12 : 0.42), Colors.transparent, Colors.white.withValues(alpha: isDark ? 0.04 : 0.14)],
                    stops: const [0.0, 0.45, 1.0])
                : null,
            border: glassActive ? null : Border.all(color: borderColor, width: 1)),
        child: SlidingBottomNav(
            selectedIndex: widget.index,
            itemCount: widget.items.length,
            onSelect: (next) {
              SurveyHaptics.selection(context);
              widget.onSelect(next);
            },
            indicatorColor: scheme.secondaryContainer,
            liquidGlass: glassActive,
            glassStateNotifier: glassActive ? _glassState : null,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < widget.items.length; i++)
                _Item(
                    slotIndex: i,
                    item: widget.items[i],
                    selected: i == widget.index,
                    liquidGlass: glassActive,
                    glassStateNotifier: glassActive ? _glassState : null,
                    onTap: () {
                      SurveyHaptics.selection(context);
                      widget.onSelect(i);
                    })
            ])));

    final dockSurface = DecoratedBox(
        decoration: BoxDecoration(borderRadius: shape, boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: glassActive ? (isDark ? 0.38 : 0.14) : (isDark ? 0.18 : 0.08)),
              blurRadius: glassActive ? 24 : 12,
              offset: Offset(0, glassActive ? 7 : 5))
        ]),
        child: ClipRRect(
            borderRadius: shape,
            child: Stack(fit: StackFit.passthrough, children: [
              Positioned.fill(
                  child: useBackdrop
                      ? BackdropFilter(
                          backdropGroupKey: sharedBackdropKey,
                          filter: ImageFilter.blur(sigmaX: effectiveSigma, sigmaY: effectiveSigma),
                          child: const ColoredBox(color: Colors.transparent))
                      : const SizedBox.shrink()),
              barContent,
              if (glassActive) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: OpticalGlassRimPainter(borderRadius: shape, isDark: isDark, intensity: 1.0)))),
              if (glassActive)
                Positioned.fill(
                    child: IgnorePointer(
                        child: ValueListenableBuilder<BottomNavGlassState>(
                            valueListenable: _glassState,
                            builder: (context, s, _) {
                              if (s.glow <= 0.005 || s.touchNorm == null) {
                                return const SizedBox.shrink();
                              }
                              return CustomPaint(painter: TouchIlluminationPainter(borderRadius: shape, touchNorm: s.touchNorm!, intensity: s.glow, isDark: isDark));
                            })))
            ])));

    return Padding(
      padding: widget.margin,
      // 条子自己吃掉区域内的点击（空白处不穿透到下面的卡片）；
      // 胶囊上的点击由内层 InkWell 先赢下手势竞争。
      child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: glassActive
              ? ValueListenableBuilder<BottomNavGlassState>(
                  valueListenable: _glassState,
                  child: dockSurface,
                  builder: (context, s, child) => Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()
                        ..translateByDouble(s.pull.dx, s.pull.dy, 0.0, 1.0)
                        ..scaleByDouble(s.scaleX, s.scaleY, 1.0, 1.0),
                      child: child))
              : dockSurface),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.slotIndex, required this.item, required this.selected, required this.liquidGlass, required this.glassStateNotifier, required this.onTap});

  final int slotIndex;
  final GlassNavItem item;
  final bool selected;
  final bool liquidGlass;
  final ValueNotifier<BottomNavGlassState>? glassStateNotifier;
  final VoidCallback onTap;

  Widget _buildContent(BuildContext context, {required bool reduceMotion, required double lensProximity}) {
    final scheme = Theme.of(context).colorScheme;
    final activeFg = liquidGlass ? scheme.primary : scheme.onSecondaryContainer;
    final inactiveFg = scheme.onSurfaceVariant;
    final fg = lensProximity > 0.01 ? (Color.lerp(selected ? activeFg : inactiveFg, activeFg, lensProximity) ?? activeFg) : (selected ? activeFg : inactiveFg);
    final baseScale = selected && !reduceMotion ? 1.06 : 1.0;
    final magnifiedScale = !reduceMotion && lensProximity > 0.01 ? (baseScale + 0.12 * lensProximity) : baseScale;
    final showSelectedIcon = selected || lensProximity > 0.55;

    return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              AnimatedScale(
                  scale: magnifiedScale,
                  duration: (reduceMotion || lensProximity > 0.01) ? Duration.zero : Motion.quick,
                  curve: Motion.ease,
                  child: OutlineSymbol(showSelectedIcon ? item.selectedIcon : item.icon, size: 20, color: fg)),
              const SizedBox(height: 2),
              AnimatedDefaultTextStyle(
                  duration: reduceMotion ? Duration.zero : Motion.quick,
                  curve: Motion.ease,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10.5, height: 1.1, fontWeight: showSelectedIcon ? FontWeight.w600 : FontWeight.w500, color: fg),
                  child: Text(context.tr(item.label)))
            ])));
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final notifier = glassStateNotifier;
    return Expanded(
        child: Semantics(
            selected: selected,
            child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(Radii.pill),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                    onTap: onTap,
                    splashColor: liquidGlass ? Colors.transparent : null,
                    highlightColor: liquidGlass ? Colors.transparent : null,
                    child: notifier == null
                        ? _buildContent(context, reduceMotion: reduceMotion, lensProximity: 0.0)
                        : ValueListenableBuilder<BottomNavGlassState>(
                            valueListenable: notifier,
                            builder: (context, s, _) {
                              final drag = s.dragSlot;
                              final proximity = drag == null ? 0.0 : (1.0 - (drag - slotIndex).abs() / 0.85).clamp(0.0, 1.0);
                              return _buildContent(context, reduceMotion: reduceMotion, lensProximity: proximity);
                            })))));
  }
}
