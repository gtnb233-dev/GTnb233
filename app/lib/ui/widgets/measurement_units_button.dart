import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'liquid_glass.dart';
import 'overlays.dart';

class MeasurementUnitsButton extends StatelessWidget {
  const MeasurementUnitsButton({
    super.key,
    this.onLengthChanged,
    this.onAngleChanged,
    this.tight = false,
  });

  final VoidCallback? onLengthChanged;
  final VoidCallback? onAngleChanged;
  final bool tight;

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.maybeOf(context);
    if (settings == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final flatDesktop = theme.platform == TargetPlatform.windows;
    final child = Material(
      type: MaterialType.transparency,
      child: Row(
        children: [
          _segment(
            key: const ValueKey('measurement-length-segment'),
            label: settings.lengthUnit.symbol,
            tooltip: context.tr('切换长度输入量级（当前：{unit}）',
                {'unit': context.tr(settings.lengthUnit.label)}),
            onTap: () => _cycleLength(context, settings),
          ),
          Container(width: 1, height: 15, color: scheme.outlineVariant),
          _segment(
            key: const ValueKey('measurement-angle-segment'),
            label: settings.angleMode.symbol,
            tooltip: context.tr('点击切换角度输入格式（度分秒 / 十进制度 / 弧度）'),
            onTap: () => _cycleAngle(context, settings),
          ),
        ],
      ),
    );
    if (flatDesktop) {
      return Container(
        key: const ValueKey('measurement-units-button'),
        width: tight ? 76 : 90,
        height: 36,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(Radii.chip),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.75),
            width: 0.8,
          ),
        ),
        child: child,
      );
    }
    return LiquidGlassSurface(
      key: const ValueKey('measurement-units-button'),
      borderRadius: BorderRadius.circular(Radii.pill),
      elevated: false,
      blurSigma: 12,
      width: tight ? 76 : 94,
      height: 46,
      child: child,
    );
  }

  Widget _segment({
    required Key key,
    required String label,
    required String tooltip,
    required VoidCallback onTap,
  }) =>
      Expanded(
        child: Builder(
          builder: (context) {
            final reduceMotion = MediaQuery.disableAnimationsOf(context);
            return Tooltip(
              message: tooltip,
              child: SpringPress(
                scaleDown: 0.94,
                duration: const Duration(milliseconds: 70),
                child: InkWell(
                  key: key,
                  onTap: onTap,
                  child: SizedBox.expand(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: AnimatedSwitcher(
                            duration:
                                reduceMotion ? Duration.zero : Motion.quick,
                            switchInCurve: Motion.ease,
                            switchOutCurve: Motion.exitCurve,
                            transitionBuilder: (child, animation) {
                              if (reduceMotion) return child;
                              final slide = Tween<Offset>(
                                begin: const Offset(0, 0.28),
                                end: Offset.zero,
                              ).animate(animation);
                              return FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                    position: slide, child: child),
                              );
                            },
                            child: Text(
                              label,
                              key: ValueKey(label),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );

  void _cycleLength(BuildContext context, AppSettings settings) {
    final units = LengthUnit.values;
    final next = units[(settings.lengthUnit.index + 1) % units.length];
    unawaited(settings.setLengthUnit(next));
    _feedback(context, settings, next.symbol, onLengthChanged);
  }

  void _cycleAngle(BuildContext context, AppSettings settings) {
    final modes = AngleInputMode.values;
    final next = modes[(settings.angleMode.index + 1) % modes.length];
    unawaited(settings.setAngleMode(next));
    _feedback(context, settings, next.symbol, onAngleChanged);
  }

  void _feedback(BuildContext context, AppSettings settings, String symbol,
      VoidCallback? onChanged) {
    if (settings.haptic) unawaited(HapticFeedback.selectionClick());
    SurveyToast.info(context, symbol,
        duration: const Duration(milliseconds: 500));
    if (onChanged != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) onChanged();
      });
    }
  }
}

/// 就近内联长度量级切换胶囊（`m | cm | mm`），直接摆在坐标/边长/距离小标题右侧。
class InlineLengthUnitChip extends StatelessWidget {
  const InlineLengthUnitChip({
    super.key,
    this.onChanged,
  });

  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.maybeOf(context);
    if (settings == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final current = settings.lengthUnit;

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerEnd,
      child: Container(
        key: const ValueKey('inline-length-unit-chip'),
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: isDark
              ? IosColors.darkTertiary
              : scheme.surfaceContainerHighest.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.55),
            width: 0.7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final unit in LengthUnit.values)
              Tooltip(
                message: context.tr(unit.label),
                child: InkWell(
                  key: ValueKey('inline-length-${unit.symbol}'),
                  borderRadius: BorderRadius.circular(5),
                  onTap: () {
                    if (unit == current) return;
                    unawaited(settings.setLengthUnit(unit));
                    if (settings.haptic) {
                      unawaited(HapticFeedback.selectionClick());
                    }
                    SurveyToast.info(
                      context,
                      unit.symbol,
                      duration: const Duration(milliseconds: 500),
                    );
                    if (onChanged != null) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (context.mounted) onChanged!();
                      });
                    }
                  },
                  child: AnimatedContainer(
                    duration: Motion.quick,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: unit == current
                          ? scheme.primary
                              .withValues(alpha: isDark ? 0.28 : 0.16)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      unit.symbol,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight:
                            unit == current ? FontWeight.w700 : FontWeight.w500,
                        fontFamily: kSurveyMono,
                        fontFamilyFallback: const ['Noto Sans SC'],
                        color: unit == current
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 就近内联角度格式切换胶囊（`DMS | DEG | RAD`），直接摆在角度/方位角小标题右侧。
class InlineAngleModeChip extends StatelessWidget {
  const InlineAngleModeChip({
    super.key,
    this.onChanged,
  });

  final VoidCallback? onChanged;

  static String _shortLabel(AngleInputMode mode) => switch (mode) {
        AngleInputMode.dmsCompact => 'DMS',
        AngleInputMode.decimalDegrees => 'DEG',
        AngleInputMode.radians => 'RAD',
      };

  static String _tooltip(BuildContext context, AngleInputMode mode) =>
      switch (mode) {
        AngleInputMode.dmsCompact => context.tr('度分秒 (度/分/秒)'),
        AngleInputMode.decimalDegrees => context.tr('十进制度'),
        AngleInputMode.radians => context.tr('弧度'),
      };

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.maybeOf(context);
    if (settings == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final current = settings.angleMode;

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerEnd,
      child: Container(
        key: const ValueKey('inline-angle-mode-chip'),
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: isDark
              ? IosColors.darkTertiary
              : scheme.surfaceContainerHighest.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.55),
            width: 0.7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final mode in AngleInputMode.values)
              Tooltip(
                message: _tooltip(context, mode),
                child: InkWell(
                  key: ValueKey('inline-angle-${mode.name}'),
                  borderRadius: BorderRadius.circular(5),
                  onTap: () {
                    if (mode == current) return;
                    unawaited(settings.setAngleMode(mode));
                    if (settings.haptic) {
                      unawaited(HapticFeedback.selectionClick());
                    }
                    SurveyToast.info(
                      context,
                      mode.symbol,
                      duration: const Duration(milliseconds: 500),
                    );
                    if (onChanged != null) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (context.mounted) onChanged!();
                      });
                    }
                  },
                  child: AnimatedContainer(
                    duration: Motion.quick,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 5.5, vertical: 2),
                    decoration: BoxDecoration(
                      color: mode == current
                          ? scheme.primary
                              .withValues(alpha: isDark ? 0.28 : 0.16)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      _shortLabel(mode),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight:
                            mode == current ? FontWeight.w700 : FontWeight.w500,
                        fontFamily: kSurveyMono,
                        fontFamilyFallback: const ['Noto Sans SC'],
                        color: mode == current
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
