import 'package:flutter/material.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';
import '../../theme/workspace_layout.dart';
import 'compact_controls.dart';
import 'haptics.dart';
import 'liquid_glass.dart';
import 'value_reveal.dart';

/// 卡片基调。
enum CardTone {
  /// 常规：与页面底色浅差一层。
  normal,

  /// 抬升：更亮一档，浅色下带极轻阴影。
  raised,

  /// 强调：主色轻染，用于首要信息。
  accent,
}

/// 通用卡片。FlClash 的卡片靠底色分层与细边框，而不是投影。
class SurfaceCard extends StatefulWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Insets.l),
    this.onTap,
    this.tone = CardTone.normal,
    this.radius = Radii.card,
    this.margin,
    this.innerGlow,
    this.glowCenter = const Alignment(0.92, -0.8),
    this.glowOpacity = 0.24,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final CardTone tone;
  final double radius;
  final EdgeInsetsGeometry? margin;
  final Color? innerGlow;
  final Alignment glowCenter;
  final double glowOpacity;

  @override
  State<SurfaceCard> createState() => _SurfaceCardState();
}

class _SurfaceCardState extends State<SurfaceCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    // 卡片底色跟着主题的 cardTheme 走，而不是写死白色：
    // 经典风格 cardTheme 是白（FlClash 的观感），Miuix / Material 是 tonal 容器色，
    // 这样莫奈换种子时浅色下卡片也会跟着染色。
    final cardColor = theme.cardTheme.color ?? scheme.surfaceContainerLow;
    final plainCard = cardColor == Colors.white;
    final bg = switch (widget.tone) {
      CardTone.normal => cardColor,
      CardTone.raised =>
        isLight && plainCard ? Colors.white : scheme.surfaceContainerHigh,
      CardTone.accent => isLight
          ? scheme.primaryContainer.withValues(alpha: 0.55)
          : scheme.primaryContainer.withValues(alpha: 0.22),
    };
    final shapeSide = theme.cardTheme.shape is OutlinedBorder
        ? (theme.cardTheme.shape! as OutlinedBorder).side
        : BorderSide.none;
    final baseBorder = shapeSide != BorderSide.none
        ? shapeSide
        : BorderSide(
            color: scheme.outlineVariant,
            width: 1.0,
          );
    final interactive = widget.onTap != null;
    final activeHover = interactive && _hovered;
    final border = activeHover
        ? baseBorder.copyWith(
            color: Color.alphaBlend(
              scheme.primary.withValues(alpha: isLight ? 0.32 : 0.40),
              baseBorder.color,
            ),
          )
        : baseBorder;
    final compact = usesWorkspaceControls(context);
    final radiusBorder = BorderRadius.circular(widget.radius);
    final decoration = BoxDecoration(
      color: bg,
      borderRadius: radiusBorder,
      // 桌面端与安卓端统一保留 1px 细线描边，确保深色 Graphite 卡片层次清晰。
      border: Border.fromBorderSide(border),
      boxShadow: [
        if (isLight && !compact)
          BoxShadow(
            color: Colors.black.withValues(alpha: activeHover ? 0.08 : 0.04),
            blurRadius:
                activeHover ? 10 : (widget.tone == CardTone.raised ? 8 : 2),
            offset: Offset(
                0, activeHover ? 3 : (widget.tone == CardTone.raised ? 2 : 1)),
          ),
      ],
    );
    final content = Padding(padding: widget.padding, child: widget.child);
    if (!interactive) {
      return Container(
        margin: widget.margin,
        decoration: decoration,
        // 有内边距的卡片免除每帧抗锯齿圆角模板裁剪（MSAA stencil），仅零内边距列表卡保留硬裁剪。
        clipBehavior:
            widget.padding == EdgeInsets.zero ? Clip.hardEdge : Clip.none,
        child: content,
      );
    }
    final android = WorkspaceHost.isAndroid(context);
    final inkChild = Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: radiusBorder,
        onTap: () {
          SurveyHaptics.selection(context);
          widget.onTap?.call();
        },
        child: content,
      ),
    );
    final innerCard = android || reduceMotion
        ? Container(
            margin: widget.margin,
            decoration: decoration,
            clipBehavior:
                widget.padding == EdgeInsets.zero ? Clip.hardEdge : Clip.none,
            child: inkChild,
          )
        : AnimatedContainer(
            duration: Motion.quick,
            curve: Motion.ease,
            margin: widget.margin,
            decoration: decoration,
            clipBehavior: Clip.antiAlias,
            child: inkChild,
          );
    final card = android
        ? innerCard
        : MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: innerCard,
          );
    return SpringPress(
      scaleDown: .985,
      duration: const Duration(milliseconds: 80),
      enabled: true,
      child: card,
    );
  }
}

/// 区块标题：小号全大写风格 + 可选说明与右侧动作。
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.caption,
    this.trailing,
    this.actions,
  });

  final String title;
  final String? caption;
  final Widget? trailing;

  /// 右侧动作组（与 [trailing] 二选一，多个按钮时用这个）。
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr(title),
          style: theme.textTheme.titleMedium?.copyWith(
            color: IosColors.labelPrimary(brightness),
            fontWeight: FontWeight.w500,
            letterSpacing: 0,
          ),
        ),
        if (caption != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              context.tr(caption!),
              style: theme.textTheme.bodySmall?.copyWith(
                color: IosColors.labelSecondary(brightness),
                fontSize: 12,
              ),
            ),
          ),
      ],
    );
    final controls = trailing ??
        (actions == null || actions!.isEmpty
            ? null
            : Wrap(
                alignment: WrapAlignment.end,
                spacing: Insets.xs,
                runSpacing: Insets.xs,
                children: actions!,
              ));
    return Padding(
      padding:
          const EdgeInsets.fromLTRB(Insets.xs, Insets.s, Insets.xs, Insets.s),
      child: controls == null
          ? heading
          : LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 360 && (actions?.length ?? 0) > 1) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      heading,
                      const SizedBox(height: Insets.xs),
                      Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: controls),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: heading),
                    const SizedBox(width: Insets.xs),
                    ConstrainedBox(
                      constraints:
                          BoxConstraints(maxWidth: constraints.maxWidth * .66),
                      child: controls,
                    ),
                  ],
                );
              },
            ),
    );
  }
}

/// 语义胶囊：合格 / 超限 / 提示。
enum PillTone { neutral, success, warning, danger, info }

class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.label,
    this.tone = PillTone.neutral,
    this.icon,
  });

  final String label;
  final PillTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final b = scheme.brightness;
    final isDark = b == Brightness.dark;
    final base = switch (tone) {
      PillTone.neutral => scheme.onSurfaceVariant,
      PillTone.success => IosColors.green(b),
      PillTone.warning => IosColors.orange(b),
      PillTone.danger => IosColors.red(b),
      PillTone.info => IosColors.blue(b),
    };
    final fg = isDark ? base.withValues(alpha: 0.95) : base;
    final flatDesktop = theme.platform == TargetPlatform.windows;
    final badge = Container(
      padding: EdgeInsets.symmetric(
        horizontal: flatDesktop ? 8 : 10,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: base.withValues(alpha: isDark ? 0.14 : 0.09),
        borderRadius:
            BorderRadius.circular(flatDesktop ? Radii.chip : Radii.pill),
        border: Border.all(
          color: base.withValues(alpha: isDark ? 0.24 : 0.18),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ] else
            Container(
              width: 5,
              height: 5,
              margin: const EdgeInsets.only(right: 5),
              decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
            ),
          // 标签必须可收缩：胶囊常放进 Row / Wrap 里，长标签在 320dp 屏上
          // 会把外层 RenderFlex 撑溢出（首页「角度 度分秒 (GG.MMSS)」就是）。
          Flexible(
            child: Text(
              context.tr(label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: fg,
                letterSpacing: 0,
              ),
            ),
          ),
        ],
      ),
    );
    return tone == PillTone.neutral || tone == PillTone.info
        ? badge
        : ValueReveal(
            value: tone, fromOpacity: 1, fromScale: .92, child: badge);
  }
}

/// 底部主操作按钮，带忙碌态。
class PrimaryAction extends StatelessWidget {
  const PrimaryAction({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.busy = false,
    this.tone,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool busy;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final child = busy
        ? const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
                strokeWidth: 2.2, color: Colors.white),
          )
        : Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 19),
                const SizedBox(width: 8),
              ],
              Flexible(
                  child: Text(context.tr(label), textAlign: TextAlign.center)),
            ],
          );
    return SpringPress(
      scaleDown: .985,
      duration: const Duration(milliseconds: 80),
      enabled: !busy && onPressed != null,
      child: SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: busy ? null : onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: tone ?? scheme.primary,
            foregroundColor: scheme.onPrimary,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 空态提示。
class EmptyHint extends StatelessWidget {
  const EmptyHint({
    super.key,
    required this.message,
    this.icon = Icons.straighten_outlined,
    this.hint,
  });

  final String message;
  final IconData icon;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
          vertical: Insets.xxl, horizontal: Insets.l),
      child: Column(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: scheme.onSurfaceVariant, size: 26),
          ),
          const SizedBox(height: Insets.m),
          Text(
            context.tr(message),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(
              context.tr(hint!),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 设置项 / 功能入口行。
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.onTap,
    this.trailing,
    this.iconColor,
    this.dense = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Color? iconColor;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: Radii.concentricBorder(Radii.card, Insets.xs),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: dense ? 44 : 52),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: Insets.m,
            vertical: dense ? Insets.s : Insets.m,
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                Container(
                  width: dense ? 29 : 34,
                  height: dense ? 29 : 34,
                  decoration: BoxDecoration(
                    color:
                        (iconColor ?? scheme.primary).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(
                      Radii.concentric(Radii.field, dense ? 2 : 0),
                    ),
                  ),
                  child: Icon(
                    icon,
                    size: dense ? 16 : 18,
                    color: iconColor ?? scheme.primary,
                  ),
                ),
                const SizedBox(width: Insets.m),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      context.tr(title),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                        color: IosColors.labelPrimary(theme.brightness),
                      ),
                    ),
                    if (subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          context.tr(subtitle!),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: IosColors.labelSecondary(theme.brightness),
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              trailing ??
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 19,
                    color: IosColors.labelMuted(theme.brightness),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 宽屏去卡片化参数分组容器：宽屏下渲染无边框分组标题与左缩进 1px 分隔线，窄屏下回退为 [SurfaceCard]。
class WideParamSurface extends StatelessWidget {
  const WideParamSurface({
    super.key,
    this.title,
    this.trailing,
    required this.children,
    this.breakpoint = 840,
    this.cardPadding = const EdgeInsets.all(Insets.l),
  });

  final String? title;
  final Widget? trailing;
  final List<Widget> children;
  final double breakpoint;
  final EdgeInsetsGeometry cardPadding;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final wide = MediaQuery.sizeOf(context).width >= breakpoint;

    final header = (title != null || trailing != null)
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (title != null)
                Expanded(
                  child: Text(
                    context.tr(title!),
                    style: TextStyle(
                      fontSize: wide ? ToolTextScale.meta : 15,
                      fontWeight: FontWeight.w600,
                      color: wide
                          ? IosColors.labelSecondary(brightness)
                          : IosColors.labelPrimary(brightness),
                    ),
                  ),
                )
              else
                const Spacer(),
              if (trailing != null) trailing!,
            ],
          )
        : null;

    if (!wide) {
      return SurfaceCard(
        padding: cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (header != null) ...[
              header,
              if (children.isNotEmpty) const SizedBox(height: Insets.m),
            ],
            ...children,
          ],
        ),
      );
    }

    final separator = Padding(
      padding: const EdgeInsets.only(left: Insets.l),
      child: Container(
        height: 1,
        color: IosColors.separator(brightness),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: Insets.s),
            child: header,
          ),
        ],
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) ...[
            const SizedBox(height: Insets.s),
            separator,
            const SizedBox(height: Insets.s),
          ],
          children[i],
        ],
      ],
    );
  }
}
