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
  const GlassNavItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// 带背景模糊和边缘高光的悬浮液态玻璃导航栏。
class GlassNavBar extends StatelessWidget {
  const GlassNavBar({
    super.key,
    required this.index,
    required this.items,
    required this.onSelect,
    this.height = 62,
    this.margin = const EdgeInsets.fromLTRB(14, 0, 14, 12),
    this.blurSigma = defaultBlurSigma,
    this.liquidGlass = true,
    this.radius = Radii.pill,
  });

  /// 毛玻璃模糊半径（sigma），兼顾清晰磨砂折射感与安卓高刷帧率。
  static const double defaultBlurSigma = 16;

  /// 浅色主题下的玻璃填充不透明度。
  static const double lightFillAlpha = 0.68;

  /// 深色主题下的玻璃填充不透明度。
  static const double darkFillAlpha = 0.56;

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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final shape = BorderRadius.circular(radius);
    final suspendBlur = GlassBlurSuspensionScope.isSuspended(context);
    final glassActive = liquidGlass && blurSigma > 0;
    final effectiveSigma = (!kIsWeb && Platform.isAndroid)
        ? blurSigma.clamp(0.0, 16.0)
        : blurSigma;
    final useBackdrop = glassActive && !suspendBlur && effectiveSigma > 0;
    final fillAlpha = glassActive
        ? (useBackdrop
            ? (isDark ? darkFillAlpha : lightFillAlpha)
            : (isDark ? 0.84 : 0.88))
        : 0.96;
    final tint = isDark
        ? Color.fromRGBO(28, 30, 36, fillAlpha)
        : Colors.white.withValues(alpha: fillAlpha);
    final borderColor = glassActive
        ? (isDark
            ? Colors.white.withValues(alpha: useBackdrop ? 0.22 : 0.14)
            : Colors.white.withValues(alpha: useBackdrop ? 0.88 : 0.65))
        : IosColors.separator(scheme.brightness);
    final barContent = Container(
      height: height,
      decoration: BoxDecoration(
        color: tint,
        borderRadius: shape,
        gradient: glassActive
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: isDark ? 0.12 : 0.48),
                  Colors.transparent,
                  Colors.black.withValues(alpha: isDark ? 0.14 : 0.04),
                ],
                stops: const [0.0, 0.40, 1.0],
              )
            : null,
        border: Border.all(
          color: borderColor,
          width: 1,
        ),
      ),
      child: SlidingBottomNav(
        selectedIndex: index,
        itemCount: items.length,
        onSelect: (next) {
          SurveyHaptics.selection(context);
          onSelect(next);
        },
        indicatorColor: scheme.secondaryContainer,
        liquidGlass: glassActive,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++)
              _Item(
                item: items[i],
                selected: i == index,
                onTap: () {
                  SurveyHaptics.selection(context);
                  onSelect(i);
                },
              ),
          ],
        ),
      ),
    );
    return Padding(
      padding: margin,
      // 条子自己吃掉区域内的点击（空白处不穿透到下面的卡片）；
      // 胶囊上的点击由内层 InkWell 先赢下手势竞争。
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: shape,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: glassActive
                      ? (isDark ? 0.34 : 0.12)
                      : (isDark ? 0.18 : 0.08),
                ),
                blurRadius: glassActive ? 20 : 12,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: shape,
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                Positioned.fill(
                  child: useBackdrop
                      ? BackdropFilter(
                          filter: ImageFilter.blur(
                            sigmaX: effectiveSigma,
                            sigmaY: effectiveSigma,
                          ),
                          child: const ColoredBox(color: Colors.transparent),
                        )
                      : const SizedBox.shrink(),
                ),
                barContent,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item(
      {required this.item, required this.selected, required this.onTap});

  final GlassNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final fg = selected ? scheme.onSurface : scheme.onSurfaceVariant;
    return Expanded(
      child: Semantics(
        selected: selected,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(Radii.pill),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedScale(
                      scale: selected && !reduceMotion ? 1.06 : 1.0,
                      duration: reduceMotion ? Duration.zero : Motion.quick,
                      curve: Motion.ease,
                      child: OutlineSymbol(
                        selected ? item.selectedIcon : item.icon,
                        size: 20,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 2),
                    AnimatedDefaultTextStyle(
                      duration: reduceMotion ? Duration.zero : Motion.quick,
                      curve: Motion.ease,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.1,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                        color: fg,
                      ),
                      child: Text(context.tr(item.label)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
