import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../theme/tokens.dart';
import 'workspace_commands.dart';

bool usesWorkspaceControls(BuildContext context) =>
    WorkspaceCommandsEnabled.of(context);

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

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isDark ? IosColors.darkTertiary : const Color(0xFFEFEFF4),
        borderRadius: BorderRadius.circular(Radii.field),
      ),
      child: IntrinsicWidth(
        child: Stack(
          children: [
            if (currentIndex >= 0)
              Positioned.fill(
                child: AnimatedAlign(
                  alignment: Alignment(alignX, 0),
                  duration: Motion.enter,
                  curve: Motion.ease,
                  child: FractionallySizedBox(
                    widthFactor: 1 / segments.length,
                    heightFactor: 1,
                    child: Container(
                      decoration: BoxDecoration(
                        color: isDark ? IosColors.darkQuaternary : Colors.white,
                        borderRadius: Radii.concentricBorder(Radii.field, 3),
                        border: Border.all(
                          color: IosColors.separator(brightness),
                          width: 1.0,
                        ),
                        boxShadow: [
                          if (!isDark)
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
                    child: _buildSegmentItem(
                      context,
                      segment: segment,
                      isSelected: index == currentIndex,
                      brightness: brightness,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentItem(
    BuildContext context, {
    required ButtonSegment<T> segment,
    required bool isSelected,
    required Brightness brightness,
  }) {
    final enabled = segment.enabled && onSelectionChanged != null;
    final fg = enabled
        ? (isSelected
            ? IosColors.labelPrimary(brightness)
            : IosColors.labelSecondary(brightness))
        : IosColors.labelMuted(brightness);
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onSelectionChanged?.call({segment.value}) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: DefaultTextStyle.merge(
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  leadingDistribution: TextLeadingDistribution.even,
                  color: fg,
                ),
                child: segment.label ?? segment.icon ?? const SizedBox(),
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

  @override
  Widget build(BuildContext context) {
    if (!usesWorkspaceControls(context)) {
      return SwitchListTile.adaptive(
        value: value,
        onChanged: onChanged,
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
        onTap: () => onChanged(!value),
        trailing: CupertinoSwitch(
          value: value,
          onChanged: onChanged,
        ),
      ),
    );
  }
}
