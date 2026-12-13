import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/survey_strings.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'apple_icons.dart';
import 'haptics.dart';
import 'overlays.dart';

/// 双端统一的「视觉风格」外观定制面板（对齐参考图：颜色模式缩略图 / 主题预设与导入复制 / 强调色 / 背景 / 前景 / 字体）。
class VisualStyleSettingsPanel extends StatelessWidget {
  const VisualStyleSettingsPanel({super.key, this.desktop = false});

  final bool desktop;

  static const _accentSwatches = <(String, int?)>[
    ('默认', null),
    ('苹果蓝', 0xFF0A84FF),
    ('钴蓝', 0xFF0066FF),
    ('青碧', 0xFF0EA5E9),
    ('翡翠绿', 0xFF10B981),
    ('琥珀橙', 0xFFF59E0B),
    ('珊瑚红', 0xFFEF4444),
    ('靛紫', 0xFF8B5CF6)
  ];

  static const _bgSwatches = <(String, int?)>[
    ('默认', null),
    ('#000000', 0xFF000000),
    ('#121316', 0xFF121316),
    ('#181818', 0xFF181818),
    ('#0E1621', 0xFF0E1621),
    ('#121A16', 0xFF121A16),
    ('#F2F2F7', 0xFFF2F2F7),
    ('#FFFFFF', 0xFFFFFFFF),
    ('#FAF7F2', 0xFFFAF7F2)
  ];

  static const _fgSwatches = <(String, int?)>[
    ('默认', null),
    ('#FFFFFF', 0xFFFFFFFF),
    ('#F1F5F9', 0xFFF1F5F9),
    ('#E5E7EB', 0xFFE5E7EB),
    ('#FEF3C7', 0xFFFEF3C7),
    ('#18181B', 0xFF18181B),
    ('#0F172A', 0xFF0F172A),
    ('#000000', 0xFF000000)
  ];

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    final hairline = scheme.outlineVariant.withValues(alpha: isDark ? 0.24 : 0.42);

    final activeAccent = settings.effectiveAccentColor(brightness);
    final activeBg = settings.effectiveBackgroundColor(brightness) ?? theme.scaffoldBackgroundColor;
    final activeFg = settings.effectiveForegroundColor(brightness) ?? scheme.onSurface;

    final accentLabel = settings.customAccentArgb != null
        ? AppSettings.formatHexRgb(settings.customAccentArgb)!
        : (activeAccent != null ? AppSettings.formatHexRgb(activeAccent.toARGB32())! : context.tr('默认'));
    final bgLabel = AppSettings.formatHexRgb(activeBg.toARGB32()) ?? '#181818';
    final fgLabel = AppSettings.formatHexRgb(activeFg.toARGB32()) ?? '#FFFFFF';

    Widget divider() => Divider(height: 1, thickness: 0.6, color: hairline);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. 颜色模式（三张可视化主题缩略预览卡）
        _AppearanceRow(
            title: context.tr('颜色模式'),
            subtitle: context.tr('使用浅色或深色模式，或跟随系统设置'),
            stackOnNarrow: true,
            control: Row(key: const ValueKey('appearance-color-mode'), mainAxisSize: MainAxisSize.min, children: [
              _ThemePreviewThumb(
                  key: const ValueKey('appearance-mode-system'),
                  mode: ThemeMode.system,
                  label: context.tr('跟随系统'),
                  selected: settings.themeMode == ThemeMode.system,
                  onTap: () {
                    SurveyHaptics.selection(context);
                    unawaited(settings.setThemeMode(ThemeMode.system));
                  }),
              const SizedBox(width: 8),
              _ThemePreviewThumb(
                  key: const ValueKey('appearance-mode-light'),
                  mode: ThemeMode.light,
                  label: context.tr('浅色'),
                  selected: settings.themeMode == ThemeMode.light,
                  onTap: () {
                    SurveyHaptics.selection(context);
                    unawaited(settings.setThemeMode(ThemeMode.light));
                  }),
              const SizedBox(width: 8),
              _ThemePreviewThumb(
                  key: const ValueKey('appearance-mode-dark'),
                  mode: ThemeMode.dark,
                  label: context.tr('深色'),
                  selected: settings.themeMode == ThemeMode.dark,
                  onTap: () {
                    SurveyHaptics.selection(context);
                    unawaited(settings.setThemeMode(ThemeMode.dark));
                  })
            ])),
        divider(),
        // 2. 主题预设（含导入 / 复制 JSON 快捷按钮 + 预设下拉框）
        _AppearanceRow(
            title: context.tr('主题'),
            subtitle: context.tr('先选择一个预设，再调整其颜色和字体'),
            control: Row(mainAxisSize: MainAxisSize.min, children: [
              _MiniIconBtn(
                  key: const ValueKey('appearance-import-theme'),
                  icon: surveyIcon(context, Icons.file_download_outlined),
                  tooltip: context.tr('从剪贴板导入主题 JSON'),
                  onTap: () async {
                    SurveyHaptics.selection(context);
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    final raw = data?.text?.trim() ?? '';
                    if (raw.isEmpty) {
                      if (context.mounted) {
                        SurveyToast.info(context, '剪贴板中暂无主题配置');
                      }
                      return;
                    }
                    final ok = await settings.importAppearanceJson(raw);
                    if (!context.mounted) return;
                    if (ok) {
                      SurveyToast.success(context, '已导入视觉主题配置');
                    } else {
                      SurveyToast.error(context, '主题 JSON 格式无效');
                    }
                  }),
              const SizedBox(width: 4),
              _MiniIconBtn(
                  key: const ValueKey('appearance-copy-theme'),
                  icon: surveyIcon(context, Icons.copy_outlined),
                  tooltip: context.tr('复制主题配置 JSON'),
                  onTap: () async {
                    SurveyHaptics.selection(context);
                    await Clipboard.setData(ClipboardData(text: settings.exportAppearanceJson()));
                    if (context.mounted) {
                      SurveyToast.success(context, '已复制当前主题配置');
                    }
                  }),
              const SizedBox(width: 6),
              _CapsuleDropdown<AppThemePreset>(
                  key: const ValueKey('appearance-theme-preset'),
                  value: settings.themePreset,
                  desktop: desktop,
                  items: [
                    for (final preset in AppThemePreset.values) DropdownMenuItem(value: preset, child: Text(context.tr(preset.label), maxLines: 1, overflow: TextOverflow.ellipsis))
                  ],
                  onChanged: (next) {
                    if (next == null) return;
                    SurveyHaptics.selection(context);
                    unawaited(settings.setThemePreset(next));
                  })
            ])),
        divider(),
        // 3. 强调色
        _AppearanceRow(
            title: context.tr('强调色'),
            subtitle: context.tr('设置高亮显示和选中控件的颜色'),
            control: _ColorPickerPill(
                key: const ValueKey('appearance-accent-pill'),
                color: activeAccent ?? scheme.primary,
                label: accentLabel,
                desktop: desktop,
                onTap: () => _pickColor(context,
                    title: context.tr('强调色'),
                    currentArgb: settings.customAccentArgb,
                    swatches: _accentSwatches,
                    onPicked: (argb) => unawaited(settings.setCustomAccentArgb(argb))))),
        divider(),
        // 4. 背景
        _AppearanceRow(
            title: context.tr('背景'),
            subtitle: context.tr('设置应用内容的背景颜色'),
            control: _ColorPickerPill(
                key: const ValueKey('appearance-bg-pill'),
                color: activeBg,
                label: bgLabel,
                desktop: desktop,
                mono: true,
                onTap: () => _pickColor(context,
                    title: context.tr('背景'),
                    currentArgb: settings.customBackgroundArgb,
                    swatches: _bgSwatches,
                    onPicked: (argb) => unawaited(settings.setCustomBackgroundArgb(argb))))),
        divider(),
        // 5. 前景
        _AppearanceRow(
            title: context.tr('前景'),
            subtitle: context.tr('选择主要文本颜色'),
            control: _ColorPickerPill(
                key: const ValueKey('appearance-fg-pill'),
                color: activeFg,
                label: fgLabel,
                desktop: desktop,
                mono: true,
                onTap: () => _pickColor(context,
                    title: context.tr('前景'),
                    currentArgb: settings.customForegroundArgb,
                    swatches: _fgSwatches,
                    onPicked: (argb) => unawaited(settings.setCustomForegroundArgb(argb))))),
        divider(),
        // 6. 字体
        _AppearanceRow(
            title: context.tr('字体'),
            subtitle: context.tr('设置菜单和控件的字体'),
            control: _CapsuleDropdown<AppFontChoice>(
                key: const ValueKey('appearance-font-choice'),
                value: settings.fontChoice,
                desktop: desktop,
                items: [for (final font in AppFontChoice.values) DropdownMenuItem(value: font, child: Text(context.tr(font.label), maxLines: 1, overflow: TextOverflow.ellipsis))],
                onChanged: (next) {
                  if (next == null) return;
                  SurveyHaptics.selection(context);
                  unawaited(settings.setFontChoice(next));
                })),
        divider(),
        // 7. 界面字号 & 数据表格字号
        _AppearanceRow(
            title: context.tr('界面字号'),
            subtitle: context.tr('调整应用菜单与正文字号 (12–18 px)'),
            control: _PxStepper(
                key: const ValueKey('appearance-ui-font-size'), value: settings.uiFontSizePx, min: 12, max: 18, onChanged: (v) => unawaited(settings.setUiFontSizePx(v)))),
        divider(),
        _AppearanceRow(
            title: context.tr('数据与表格字号'),
            subtitle: context.tr('调整坐标、手簿与成果表等宽数字字号 (11–18 px)'),
            control: _PxStepper(
                key: const ValueKey('appearance-data-font-size'), value: settings.dataFontSizePx, min: 11, max: 18, onChanged: (v) => unawaited(settings.setDataFontSizePx(v)))),
        divider(),
        // 8. 减少动效
        _AppearanceRow(
            title: context.tr('减少动效'),
            subtitle: context.tr('减少界面过渡动画或匹配系统设置'),
            control: SegmentedButton<ReduceMotionMode>(
                key: const ValueKey('appearance-reduce-motion'),
                showSelectedIcon: false,
                style: const ButtonStyle(
                    visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap, textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12))),
                segments: [for (final m in ReduceMotionMode.values) ButtonSegment(value: m, label: Text(context.tr(m.label)))],
                selected: {settings.reduceMotionMode},
                onSelectionChanged: (s) {
                  SurveyHaptics.selection(context);
                  unawaited(settings.setReduceMotionMode(s.first));
                })),
        divider(),
        // 9. 户外强光对比度滑块
        _AppearanceRow(
            title: context.tr('户外强光对比度'),
            subtitle: context.tr('拉高后增强文字与边框反差，适合烈日外业读数'),
            stackOnNarrow: true,
            control: SizedBox(
                width: desktop ? 210 : 180,
                child: Row(children: [
                  Expanded(
                      child: Slider(
                          key: const ValueKey('appearance-contrast-slider'),
                          value: settings.contrastLevel.toDouble(),
                          min: 0,
                          max: 100,
                          divisions: 20,
                          onChanged: (v) => unawaited(settings.setContrastLevel(v.round())))),
                  SizedBox(
                      width: 30,
                      child: Text('${settings.contrastLevel}',
                          textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])))
                ]))),
        divider(),
        // 10. 浅色与深色独立配色 + 全宽显示 + Windows 指针光标
        SwitchListTile.adaptive(
            key: const ValueKey('appearance-separate-light-dark'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: settings.separateLightDarkThemes,
            onChanged: (v) => unawaited(settings.setSeparateLightDarkThemes(v)),
            title: Text(context.tr('分别设置浅色和深色模式'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
            subtitle: Text(context.tr('为浅色与深色模式保留各自独立的配色习惯'), style: const TextStyle(fontSize: 11.5))),
        divider(),
        SwitchListTile.adaptive(
            key: const ValueKey('appearance-full-width'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: settings.fullWidthCanvas,
            onChanged: (v) => unawaited(settings.setFullWidthCanvas(v)),
            title: Text(context.tr('页面全宽显示'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
            subtitle: Text(context.tr('在平板横屏与桌面端充分利用宽屏铺满手簿与图表'), style: const TextStyle(fontSize: 11.5))),
        if (desktop) ...[
          divider(),
          SwitchListTile.adaptive(
              key: const ValueKey('appearance-pointer-cursor'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: settings.usePointerCursor,
              onChanged: (v) => unawaited(settings.setUsePointerCursor(v)),
              title: Text(context.tr('使用指针光标'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
              subtitle: Text(context.tr('悬停交互控件时切换为手型指针光标'), style: const TextStyle(fontSize: 11.5)))
        ],
        divider(),
        // 11. 可选像素测绘仪器小助手（默认关闭）
        _AppearanceRow(
            title: context.tr('测绘像素小助手'),
            subtitle: context.tr('可选悬浮像素测绘仪器徽章，实时指示限差并一键呼出快捷算'),
            control: _CapsuleDropdown<SurveyCompanionBadge>(
                key: const ValueKey('appearance-companion-badge'),
                value: settings.companionBadge,
                desktop: desktop,
                items: [for (final b in SurveyCompanionBadge.values) DropdownMenuItem(value: b, child: Text(context.tr(b.label), maxLines: 1, overflow: TextOverflow.ellipsis))],
                onChanged: (next) {
                  if (next == null) return;
                  SurveyHaptics.selection(context);
                  unawaited(settings.setCompanionBadge(next));
                })),
      ],
    );
  }

  Future<void> _pickColor(BuildContext context,
      {required String title, required int? currentArgb, required List<(String, int?)> swatches, required ValueChanged<int?> onPicked}) async {
    SurveyHaptics.selection(context);
    final hexCtrl = TextEditingController(text: AppSettings.formatHexRgb(currentArgb) ?? '');
    String? errorText;
    final picked =
        await SurveyModal.show<_ColorPickResult>(context, title: title, subtitle: '选择常用色板或输入 6 位十六进制色值（如 #181818）', maxWidth: 420, child: StatefulBuilder(builder: (ctx, setLocal) {
      final scheme = Theme.of(ctx).colorScheme;
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (label, argb) in swatches)
            InkWell(
                borderRadius: BorderRadius.circular(Radii.pill),
                onTap: () => Navigator.of(ctx).pop(_ColorPickResult(argb)),
                child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                        color: currentArgb == argb ? scheme.primary.withValues(alpha: 0.16) : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(Radii.pill),
                        border: Border.all(color: currentArgb == argb ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.5), width: currentArgb == argb ? 1.2 : 0.7)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                              color: argb == null ? scheme.primary : Color(argb), shape: BoxShape.circle, border: Border.all(color: scheme.outlineVariant, width: 0.8)),
                          child: argb == null ? const Icon(Icons.auto_awesome, size: 9, color: Colors.white) : null),
                      const SizedBox(width: 6),
                      Text(ctx.tr(label),
                          style:
                              TextStyle(fontSize: 12, fontWeight: currentArgb == argb ? FontWeight.w700 : FontWeight.w500, fontFamily: label.startsWith('#') ? kSurveyMono : null))
                    ])))
        ]),
        const SizedBox(height: Insets.m),
        TextField(
            controller: hexCtrl,
            decoration: InputDecoration(isDense: true, labelText: ctx.tr('自定义 HEX 色值'), hintText: '#181818', errorText: errorText),
            style: const TextStyle(fontFamily: kSurveyMono, fontSize: 13),
            onSubmitted: (raw) {
              final parsed = AppSettings.parseHexRgb(raw);
              if (parsed == null) {
                setLocal(() => errorText = ctx.tr('请输入 6 位十六进制色值'));
                return;
              }
              Navigator.of(ctx).pop(_ColorPickResult(parsed));
            }),
        const SizedBox(height: Insets.m),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(const _ColorPickResult(null)), child: Text(ctx.tr('恢复默认'))),
          const SizedBox(width: 8),
          FilledButton(
              onPressed: () {
                final raw = hexCtrl.text.trim();
                if (raw.isEmpty) {
                  Navigator.of(ctx).pop(const _ColorPickResult(null));
                  return;
                }
                final parsed = AppSettings.parseHexRgb(raw);
                if (parsed == null) {
                  setLocal(() => errorText = ctx.tr('请输入 6 位十六进制色值'));
                  return;
                }
                Navigator.of(ctx).pop(_ColorPickResult(parsed));
              },
              child: Text(ctx.tr('应用')))
        ])
      ]);
    }));
    hexCtrl.dispose();
    if (picked != null) {
      onPicked(picked.argb);
    }
  }
}

class _ColorPickResult {
  const _ColorPickResult(this.argb);
  final int? argb;
}

class _AppearanceRow extends StatelessWidget {
  const _AppearanceRow({required this.title, required this.subtitle, required this.control, this.stackOnNarrow = false});

  final String title;
  final String subtitle;
  final Widget control;
  final bool stackOnNarrow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, constraints) {
      final narrow = constraints.maxWidth < (stackOnNarrow ? 430 : 340);
      final labelCol = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(subtitle, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant))
      ]);
      if (narrow) {
        return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              labelCol,
              const SizedBox(height: 8),
              Align(alignment: AlignmentDirectional.centerStart, child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: control))
            ]));
      }
      return Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(child: labelCol),
            const SizedBox(width: 10),
            Flexible(
                flex: 0,
                child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.56),
                    child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerEnd, child: control)))
          ]));
    });
  }
}

class _ThemePreviewThumb extends StatelessWidget {
  const _ThemePreviewThumb({super.key, required this.mode, required this.label, required this.selected, required this.onTap});

  final ThemeMode mode;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final border = selected ? Border.all(color: scheme.primary, width: 2) : Border.all(color: scheme.outlineVariant.withValues(alpha: 0.55), width: 1);

    Widget miniUi({required bool dark}) {
      final bg = dark ? const Color(0xFF141518) : const Color(0xFFF6F7F9);
      final bar = dark ? const Color(0xFF2B2E36) : const Color(0xFFE2E5EB);
      final accent = dark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);
      return Container(
          color: bg,
          padding: const EdgeInsets.all(4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            Container(height: 3.5, width: 14, decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 4),
            Align(alignment: Alignment.centerRight, child: Container(height: 4.5, width: 22, decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 3.5),
            Container(height: 3.5, width: 24, decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 3),
            Container(height: 3.5, width: 16, decoration: BoxDecoration(color: bar.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(2)))
          ]));
    }

    return Semantics(
        button: true,
        selected: selected,
        label: label,
        child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedContainer(
                  duration: Motion.quick,
                  width: 58,
                  height: 44,
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      border: border,
                      boxShadow: selected ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.28), blurRadius: 8, offset: const Offset(0, 2))] : null),
                  clipBehavior: Clip.antiAlias,
                  child: switch (mode) {
                    ThemeMode.system => Row(children: [Expanded(child: miniUi(dark: false)), Expanded(child: miniUi(dark: true))]),
                    ThemeMode.light => miniUi(dark: false),
                    ThemeMode.dark => miniUi(dark: true)
                  }),
              const SizedBox(height: 4),
              Text(label, style: TextStyle(fontSize: 10.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? scheme.primary : scheme.onSurfaceVariant))
            ])));
  }
}

class _ColorPickerPill extends StatelessWidget {
  const _ColorPickerPill({super.key, required this.color, required this.label, required this.desktop, required this.onTap, this.mono = false});

  final Color color;
  final String label;
  final bool desktop;
  final VoidCallback onTap;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(desktop ? Radii.chip : Radii.pill);
    return Material(
        color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.04),
        shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: scheme.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.55), width: 0.8)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.8), width: 0.8))),
                  const SizedBox(width: 7),
                  Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, fontFamily: mono ? kSurveyMono : null, color: scheme.onSurface))
                ]))));
  }
}

class _CapsuleDropdown<T> extends StatelessWidget {
  const _CapsuleDropdown({super.key, required this.value, required this.items, required this.onChanged, required this.desktop});

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
            color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(desktop ? Radii.chip : Radii.pill),
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.55), width: 0.8)),
        child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
                value: value,
                isDense: true,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurface),
                icon: Icon(surveyIcon(context, Icons.keyboard_arrow_down_rounded), size: 16, color: scheme.onSurfaceVariant),
                items: items,
                onChanged: onChanged)));
  }
}

class _MiniIconBtn extends StatelessWidget {
  const _MiniIconBtn({super.key, required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
        message: tooltip,
        child: InkWell(
            borderRadius: BorderRadius.circular(Radii.pill), onTap: onTap, child: SizedBox(width: 30, height: 30, child: Icon(icon, size: 16, color: scheme.onSurfaceVariant))));
  }
}

class _PxStepper extends StatelessWidget {
  const _PxStepper({super.key, required this.value, required this.min, required this.max, required this.onChanged});

  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(visualDensity: VisualDensity.compact, iconSize: 18, onPressed: value > min ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove_circle_outline)),
      Container(
          constraints: const BoxConstraints(minWidth: 44),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(6)),
          child: Text('$value px', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]))),
      IconButton(visualDensity: VisualDensity.compact, iconSize: 18, onPressed: value < max ? () => onChanged(value + 1) : null, icon: const Icon(Icons.add_circle_outline))
    ]);
  }
}
