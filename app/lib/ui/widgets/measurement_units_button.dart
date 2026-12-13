import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'apple_icons.dart';
import 'liquid_glass.dart';
import 'overlays.dart';

class MeasurementUnitsButton extends StatelessWidget {
  const MeasurementUnitsButton({super.key, this.onLengthChanged, this.onAngleChanged, this.tight = false});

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
        child: Row(children: [
          _segment(
              key: const ValueKey('measurement-length-segment'),
              label: settings.lengthUnit.symbol,
              tooltip: context.tr('切换长度输入量级（当前：{unit}）', {'unit': context.tr(settings.lengthUnit.label)}),
              onTap: () => _cycleLength(context, settings)),
          Container(width: 1, height: 15, color: scheme.outlineVariant),
          _segment(
              key: const ValueKey('measurement-angle-segment'),
              label: settings.angleMode.symbol,
              tooltip: context.tr('点击切换角度输入格式（度分秒 / 十进制度 / 弧度）'),
              onTap: () => _cycleAngle(context, settings))
        ]));
    if (flatDesktop) {
      return Container(
          key: const ValueKey('measurement-units-button'),
          width: tight ? 76 : 90,
          height: 36,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(Radii.chip),
              border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.75), width: 0.8)),
          child: child);
    }
    final glassOn = usesAppleLiquidGlass(context);
    return LiquidGlassSurface(
        key: const ValueKey('measurement-units-button'),
        borderRadius: BorderRadius.circular(Radii.pill),
        elevated: glassOn,
        blurSigma: glassOn ? 8 : 0,
        interactive: glassOn,
        maxPull: 6.5,
        width: tight ? 76 : 94,
        height: 46,
        child: child);
  }

  Widget _segment({required Key key, required String label, required String tooltip, required VoidCallback onTap}) => Expanded(child: Builder(builder: (context) {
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
                                        duration: reduceMotion ? Duration.zero : Motion.quick,
                                        switchInCurve: Motion.ease,
                                        switchOutCurve: Motion.exitCurve,
                                        transitionBuilder: (child, animation) {
                                          if (reduceMotion) return child;
                                          final slide = Tween<Offset>(begin: const Offset(0, 0.28), end: Offset.zero).animate(animation);
                                          return FadeTransition(opacity: animation, child: SlideTransition(position: slide, child: child));
                                        },
                                        child: Text(label, key: ValueKey(label), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))))))))));
      }));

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

  void _feedback(BuildContext context, AppSettings settings, String symbol, VoidCallback? onChanged) {
    if (settings.haptic) unawaited(HapticFeedback.selectionClick());
    SurveyToast.info(context, symbol, duration: const Duration(milliseconds: 500));
    if (onChanged != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) onChanged();
      });
    }
  }
}

/// 就近内联长度量级切换胶囊（`m | cm | mm`），直接摆在坐标/边长/距离小标题右侧。
class InlineLengthUnitChip extends StatelessWidget {
  const InlineLengthUnitChip({super.key, this.onChanged});

  final VoidCallback? onChanged;

  Widget _buildInteractiveChipRow(BuildContext context, {required int count, required int currentIndex, required ValueChanged<int> onSelectIndex, required Widget child}) {
    return Builder(builder: (boxContext) {
      final rtl = Directionality.of(boxContext) == TextDirection.rtl;
      void selectAt(Offset localPos) {
        final box = boxContext.findRenderObject() as RenderBox?;
        if (box == null || box.size.width <= 0 || count <= 1) return;
        final dx = rtl ? box.size.width - localPos.dx : localPos.dx;
        final idx = (dx / (box.size.width / count)).floor().clamp(0, count - 1);
        if (idx != currentIndex) onSelectIndex(idx);
      }

      return GestureDetector(
          behavior: HitTestBehavior.translucent, onHorizontalDragStart: (d) => selectAt(d.localPosition), onHorizontalDragUpdate: (d) => selectAt(d.localPosition), child: child);
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.maybeOf(context);
    if (settings == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final current = settings.lengthUnit;

    final appleGlass = usesAppleLiquidGlass(context);
    final isAndroid = !isWindowsDesktopContext(context);

    void selectUnit(LengthUnit unit) {
      if (unit == current) return;
      unawaited(settings.setLengthUnit(unit));
      if (settings.haptic) {
        unawaited(HapticFeedback.selectionClick());
      }
      SurveyToast.info(context, unit.symbol, duration: const Duration(milliseconds: 500));
      if (onChanged != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) onChanged!();
        });
      }
    }

    final row = _buildInteractiveChipRow(context,
        count: LengthUnit.values.length,
        currentIndex: current.index,
        onSelectIndex: (idx) => selectUnit(LengthUnit.values[idx]),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final unit in LengthUnit.values)
            Tooltip(
                message: isAndroid ? '' : context.tr(unit.label),
                child: InkWell(
                    key: ValueKey('inline-length-${unit.symbol}'),
                    borderRadius: BorderRadius.circular(appleGlass ? Radii.pill : 5),
                    onTap: () => selectUnit(unit),
                    child: AnimatedContainer(
                        duration: Motion.quick,
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                            color: unit == current ? (isAndroid ? scheme.primary : scheme.primary.withValues(alpha: isDark ? 0.28 : 0.16)) : Colors.transparent,
                            borderRadius: BorderRadius.circular(appleGlass ? Radii.pill : 5),
                            boxShadow: unit == current && isAndroid ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.30), blurRadius: 6, offset: const Offset(0, 1))] : null),
                        child: Text(unit.symbol,
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: unit == current ? FontWeight.w700 : FontWeight.w500,
                                fontFamily: kSurveyMono,
                                fontFamilyFallback: const ['Noto Sans SC'],
                                color: unit == current ? (isAndroid ? Colors.white : scheme.primary) : scheme.onSurfaceVariant)))))
        ]));

    return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerEnd,
        child: appleGlass
            ? LiquidGlassSurface(
                key: const ValueKey('inline-length-unit-chip'),
                padding: const EdgeInsets.all(2),
                borderRadius: BorderRadius.circular(Radii.pill),
                blurSigma: 7,
                elevated: false,
                interactive: true,
                maxPull: 5.0,
                child: Material(type: MaterialType.transparency, child: row))
            : Container(
                key: const ValueKey('inline-length-unit-chip'),
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                    color: isDark ? IosColors.darkTertiary : scheme.surfaceContainerHighest.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.55), width: 0.7)),
                child: row));
  }
}

/// 就近内联角度格式切换胶囊（`DMS | DEG | RAD`），直接摆在角度/方位角小标题右侧。
class InlineAngleModeChip extends StatelessWidget {
  const InlineAngleModeChip({super.key, this.onChanged});

  final VoidCallback? onChanged;

  static String _shortLabel(AngleInputMode mode) => switch (mode) { AngleInputMode.dmsCompact => 'DMS', AngleInputMode.decimalDegrees => 'DEG', AngleInputMode.radians => 'RAD' };

  static String _tooltip(BuildContext context, AngleInputMode mode) =>
      switch (mode) { AngleInputMode.dmsCompact => context.tr('度分秒 (度/分/秒)'), AngleInputMode.decimalDegrees => context.tr('十进制度'), AngleInputMode.radians => context.tr('弧度') };

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.maybeOf(context);
    if (settings == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final current = settings.angleMode;

    final appleGlass = usesAppleLiquidGlass(context);
    final isAndroid = !isWindowsDesktopContext(context);

    void selectMode(AngleInputMode mode) {
      if (mode == current) return;
      unawaited(settings.setAngleMode(mode));
      if (settings.haptic) {
        unawaited(HapticFeedback.selectionClick());
      }
      SurveyToast.info(context, mode.symbol, duration: const Duration(milliseconds: 500));
      if (onChanged != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) onChanged!();
        });
      }
    }

    final row = Builder(builder: (boxContext) {
      final rtl = Directionality.of(boxContext) == TextDirection.rtl;
      void selectAt(Offset localPos) {
        final box = boxContext.findRenderObject() as RenderBox?;
        if (box == null || box.size.width <= 0) return;
        final dx = rtl ? box.size.width - localPos.dx : localPos.dx;
        final idx = (dx / (box.size.width / AngleInputMode.values.length)).floor().clamp(0, AngleInputMode.values.length - 1);
        selectMode(AngleInputMode.values[idx]);
      }

      return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (d) => selectAt(d.localPosition),
          onHorizontalDragUpdate: (d) => selectAt(d.localPosition),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final mode in AngleInputMode.values)
              Tooltip(
                  message: isAndroid ? '' : _tooltip(context, mode),
                  child: InkWell(
                      key: ValueKey('inline-angle-${mode.name}'),
                      borderRadius: BorderRadius.circular(appleGlass ? Radii.pill : 5),
                      onTap: () => selectMode(mode),
                      child: AnimatedContainer(
                          duration: Motion.quick,
                          padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
                          decoration: BoxDecoration(
                              color: mode == current ? (isAndroid ? scheme.primary : scheme.primary.withValues(alpha: isDark ? 0.28 : 0.16)) : Colors.transparent,
                              borderRadius: BorderRadius.circular(appleGlass ? Radii.pill : 5),
                              boxShadow:
                                  mode == current && isAndroid ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.30), blurRadius: 6, offset: const Offset(0, 1))] : null),
                          child: Text(_shortLabel(mode),
                              style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: mode == current ? FontWeight.w700 : FontWeight.w500,
                                  fontFamily: kSurveyMono,
                                  fontFamilyFallback: const ['Noto Sans SC'],
                                  color: mode == current ? (isAndroid ? Colors.white : scheme.primary) : scheme.onSurfaceVariant)))))
          ]));
    });

    return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerEnd,
        child: appleGlass
            ? LiquidGlassSurface(
                key: const ValueKey('inline-angle-mode-chip'),
                padding: const EdgeInsets.all(2),
                borderRadius: BorderRadius.circular(Radii.pill),
                blurSigma: 7,
                elevated: false,
                interactive: true,
                maxPull: 5.0,
                child: Material(type: MaterialType.transparency, child: row))
            : Container(
                key: const ValueKey('inline-angle-mode-chip'),
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                    color: isDark ? IosColors.darkTertiary : scheme.surfaceContainerHighest.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.55), width: 0.7)),
                child: row));
  }
}
