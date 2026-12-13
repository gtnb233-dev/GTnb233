import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';
import '../windows/windows_desktop_scope.dart';
import 'haptics.dart';
import 'workspace_commands.dart';

bool usesWorkspaceControls(BuildContext context) =>
    WorkspaceCommandsEnabled.of(context);

/// Windows 桌面端采用 6px 纯平微圆角无阴影控件，Android 端采用 999px 全圆胶囊控件。
bool usesFlatDesktopControls(BuildContext context) =>
    WindowsNavigationScope.read(context) != null ||
    Theme.of(context).platform == TargetPlatform.windows;

/// Keep the same selection contract across compact and desktop controls.
class SurveySegmentedControl<T> extends StatelessWidget {
  const SurveySegmentedControl({
    super.key,
    required this.segments,
    required this.selected,
    required this.onSelectionChanged,
    this.showSelectedIcon = false,
    this.alwaysSlide = false,
    this.style,
  });

  final List<ButtonSegment<T>> segments;
  final Set<T> selected;
  final ValueChanged<Set<T>>? onSelectionChanged;
  final bool showSelectedIcon;
  final bool alwaysSlide;
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context) {
    if (!usesWorkspaceControls(context) && !alwaysSlide) {
      return SegmentedButton<T>(
        segments: segments,
        selected: selected,
        onSelectionChanged: onSelectionChanged,
        showSelectedIcon: showSelectedIcon,
        style: style,
      );
    }
    return _AtriumSlidingSegmented<T>(
      segments: segments,
      selected: selected,
      onSelectionChanged: onSelectionChanged,
    );
  }
}

class _AtriumSlidingSegmented<T> extends StatelessWidget {
  const _AtriumSlidingSegmented({
    required this.segments,
    required this.selected,
    required this.onSelectionChanged,
  });

  final List<ButtonSegment<T>> segments;
  final Set<T> selected;
  final ValueChanged<Set<T>>? onSelectionChanged;

  @override
  Widget build(BuildContext context) {
    if (segments.isEmpty) return const SizedBox.shrink();
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final currentIndex = segments.indexWhere(
      (segment) => selected.contains(segment.value),
    );
    final alignX = currentIndex < 0 || segments.length <= 1
        ? 0.0
        : -1.0 + 2.0 * currentIndex / (segments.length - 1);

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final flatDesktop = usesFlatDesktopControls(context);
    final outerR = flatDesktop ? Radii.chip : Radii.pill;
    final innerBorder = flatDesktop
        ? BorderRadius.circular(4.5)
        : BorderRadius.circular(Radii.pill);

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isDark ? IosColors.darkTertiary : const Color(0xFFEFEFF4),
        borderRadius: BorderRadius.circular(outerR),
      ),
      child: IntrinsicWidth(
        child: Stack(
          children: [
            if (currentIndex >= 0)
              Positioned.fill(
                child: AnimatedAlign(
                  alignment: Alignment(alignX, 0),
                  duration: reduceMotion ? Duration.zero : Motion.base,
                  curve: Motion.ease,
                  child: FractionallySizedBox(
                    widthFactor: 1 / segments.length,
                    heightFactor: 1,
                    child: Container(
                      decoration: BoxDecoration(
                        color: isDark ? IosColors.darkQuaternary : Colors.white,
                        borderRadius: innerBorder,
                        border: Border.all(
                          color: IosColors.separator(brightness),
                          width: flatDesktop ? 0.8 : 1.0,
                        ),
                        boxShadow: [
                          if (!isDark && !flatDesktop)
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 3,
                              offset: const Offset(0, 1),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, segment) in segments.indexed)
                  Expanded(
                    child: _SegmentItem<T>(
                      segment: segment,
                      isSelected: index == currentIndex,
                      brightness: brightness,
                      reduceMotion: reduceMotion,
                      onSelectionChanged: onSelectionChanged,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentItem<T> extends StatefulWidget {
  const _SegmentItem({
    required this.segment,
    required this.isSelected,
    required this.brightness,
    required this.reduceMotion,
    required this.onSelectionChanged,
  });

  final ButtonSegment<T> segment;
  final bool isSelected;
  final Brightness brightness;
  final bool reduceMotion;
  final ValueChanged<Set<T>>? onSelectionChanged;

  @override
  State<_SegmentItem<T>> createState() => _SegmentItemState<T>();
}

class _SegmentItemState<T> extends State<_SegmentItem<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.segment.enabled && widget.onSelectionChanged != null;
    final b = widget.brightness;
    final isDark = b == Brightness.dark;
    final fg = enabled
        ? (widget.isSelected
            ? IosColors.labelPrimary(b)
            : (_hovered
                ? IosColors.labelPrimary(b).withValues(alpha: 0.85)
                : IosColors.labelSecondary(b)))
        : IosColors.labelMuted(b);
    final hoverTint = !widget.isSelected && _hovered && enabled
        ? (isDark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.black.withValues(alpha: 0.04))
        : Colors.transparent;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
      onExit: enabled ? (_) => setState(() => _hovered = false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                if (!widget.isSelected) SurveyHaptics.selection(context);
                widget.onSelectionChanged?.call({widget.segment.value});
              }
            : null,
        child: AnimatedContainer(
          duration: widget.reduceMotion ? Duration.zero : Motion.quick,
          curve: Motion.ease,
          decoration: BoxDecoration(
            color: hoverTint,
            borderRadius: Radii.concentricBorder(Radii.field, 3),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: AnimatedDefaultTextStyle(
                  duration: widget.reduceMotion ? Duration.zero : Motion.quick,
                  curve: Motion.ease,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        widget.isSelected ? FontWeight.w600 : FontWeight.w500,
                    leadingDistribution: TextLeadingDistribution.even,
                    color: fg,
                  ),
                  child: widget.segment.label ??
                      widget.segment.icon ??
                      const SizedBox(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SurveySwitchTile extends StatelessWidget {
  const SurveySwitchTile({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.contentPadding,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final Widget title;
  final Widget? subtitle;
  final EdgeInsetsGeometry? contentPadding;

  void _handleChanged(BuildContext context, bool next) {
    SurveyHaptics.light(context);
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    if (!usesWorkspaceControls(context)) {
      return SwitchListTile.adaptive(
        value: value,
        onChanged: (next) => _handleChanged(context, next),
        title: title,
        subtitle: subtitle,
        contentPadding: contentPadding,
      );
    }
    return MergeSemantics(
      child: ListTile(
        contentPadding: contentPadding,
        title: title,
        subtitle: subtitle,
        onTap: () => _handleChanged(context, !value),
        trailing: CupertinoSwitch(
          value: value,
          onChanged: (next) => _handleChanged(context, next),
        ),
      ),
    );
  }
}

/// 统一「单行参数摘要 + 弹簧折叠抽屉」，用于收纳导线/曲线/投影/土方等页面的非常用规范参数，
/// 保持首屏直达核心观测输入框，同时随时可一键展开调整。
class CollapsibleSpecDrawer extends StatefulWidget {
  const CollapsibleSpecDrawer({
    super.key,
    required this.badge,
    required this.summary,
    required this.child,
    this.expandLabel = '高级参数',
    this.collapseLabel = '收起参数',
    this.initiallyExpanded = false,
    this.toggleKey,
  });

  final String badge;
  final String summary;
  final Widget child;
  final String expandLabel;
  final String collapseLabel;
  final bool initiallyExpanded;
  final Key? toggleKey;

  @override
  State<CollapsibleSpecDrawer> createState() => _CollapsibleSpecDrawerState();
}

class _CollapsibleSpecDrawerState extends State<CollapsibleSpecDrawer> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(Radii.field),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
          width: 0.7,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: widget.toggleKey,
            borderRadius: BorderRadius.circular(Radii.field),
            onTap: () {
              SurveyHaptics.selection(context);
              setState(() => _expanded = !_expanded);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        context.tr(widget.badge),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Tooltip(
                    message: context.tr(
                      _expanded ? widget.collapseLabel : widget.expandLabel,
                    ),
                    child: AnimatedRotation(
                      turns: _expanded ? 0.5 : 0.0,
                      duration: reduceMotion ? Duration.zero : Motion.base,
                      curve: Motion.spring,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Divider(
                    height: 12,
                    thickness: 0.6,
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                  widget.child,
                ],
              ),
            ),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: reduceMotion ? Duration.zero : Motion.base,
            sizeCurve: Motion.spring,
          ),
        ],
      ),
    );
  }
}
