import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';
import '../windows/windows_desktop_scope.dart';
import 'apple_icons.dart';
import 'haptics.dart';
import 'liquid_glass.dart';
import 'workspace_commands.dart';

bool usesWorkspaceControls(BuildContext context) => WorkspaceCommandsEnabled.of(context);

/// Windows 桌面端采用 6px 纯平微圆角无阴影控件，Android 端采用 999px 全圆胶囊控件。
bool usesFlatDesktopControls(BuildContext context) => WindowsNavigationScope.read(context) != null || Theme.of(context).platform == TargetPlatform.windows;

/// Keep the same selection contract across compact and desktop controls.
class SurveySegmentedControl<T> extends StatelessWidget {
  const SurveySegmentedControl(
      {super.key, required this.segments, required this.selected, required this.onSelectionChanged, this.showSelectedIcon = false, this.alwaysSlide = false, this.style});

  final List<ButtonSegment<T>> segments;
  final Set<T> selected;
  final ValueChanged<Set<T>>? onSelectionChanged;
  final bool showSelectedIcon;
  final bool alwaysSlide;
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context) {
    if (!usesWorkspaceControls(context) && !alwaysSlide && !usesAppleLiquidGlass(context)) {
      return SegmentedButton<T>(segments: segments, selected: selected, onSelectionChanged: onSelectionChanged, showSelectedIcon: showSelectedIcon, style: style);
    }
    return _AtriumSlidingSegmented<T>(segments: segments, selected: selected, onSelectionChanged: onSelectionChanged);
  }
}

class _AtriumSlidingSegmented<T> extends StatefulWidget {
  const _AtriumSlidingSegmented({required this.segments, required this.selected, required this.onSelectionChanged});

  final List<ButtonSegment<T>> segments;
  final Set<T> selected;
  final ValueChanged<Set<T>>? onSelectionChanged;

  @override
  State<_AtriumSlidingSegmented<T>> createState() => _AtriumSlidingSegmentedState<T>();
}

class _AtriumSlidingSegmentedState<T> extends State<_AtriumSlidingSegmented<T>> {
  double? _dragIndex;
  int? _lastHapticIndex;

  void _clearDrag() {
    if (_dragIndex != null) {
      setState(() {
        _dragIndex = null;
        _lastHapticIndex = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final segments = widget.segments;
    if (segments.isEmpty) return const SizedBox.shrink();
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final currentIndex = segments.indexWhere((segment) => widget.selected.contains(segment.value));
    final effectiveIndex = _dragIndex ?? (currentIndex < 0 ? 0.0 : currentIndex.toDouble());
    final alignX = segments.length <= 1 ? 0.0 : -1.0 + 2.0 * effectiveIndex / (segments.length - 1);

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final flatDesktop = usesFlatDesktopControls(context);
    final googleM3 = usesGoogleMaterial3(context);
    final appleGlass = usesAppleLiquidGlass(context);
    final scheme = Theme.of(context).colorScheme;
    final outerR = flatDesktop ? Radii.chip : Radii.pill;
    final innerBorder = flatDesktop ? BorderRadius.circular(4.5) : BorderRadius.circular(Radii.pill);
    final trackColor = googleM3
        ? scheme.surfaceContainerHighest
        : appleGlass
            ? (isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA))
            : (isDark ? IosColors.darkTertiary : const Color(0xFFEFEFF4));
    // 选中胶囊清晰突出：Apple Liquid Glass 采用鲜明系统蓝高亮胶囊 + 白色高对比字；
    // Material 3 采用 primary 高亮胶囊；桌面纯平保留克制高对比滑块。
    final prominentAccent = !flatDesktop && (appleGlass || googleM3);
    final thumbColor = prominentAccent ? scheme.primary : (isDark ? IosColors.darkQuaternary : Colors.white);
    final activeIndex = _dragIndex?.round() ?? currentIndex;
    final canDrag = widget.onSelectionChanged != null && segments.length > 1;

    void handleDrag(Offset localPos, double width, bool rtl) {
      if (!canDrag || width <= 0) return;
      final dx = rtl ? width - localPos.dx : localPos.dx;
      final slotW = width / segments.length;
      final target = (dx / slotW - 0.5).clamp(0.0, segments.length - 1.0);
      final rounded = target.round();
      if (_lastHapticIndex != null && _lastHapticIndex != rounded) {
        SurveyHaptics.selection(context);
      }
      _lastHapticIndex = rounded;
      if (_dragIndex != target) {
        setState(() => _dragIndex = target);
      }
    }

    final inner = Builder(builder: (boxContext) {
      final rtl = Directionality.of(boxContext) == TextDirection.rtl;
      return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: canDrag
              ? (d) {
                  final box = boxContext.findRenderObject() as RenderBox?;
                  if (box != null) {
                    handleDrag(d.localPosition, box.size.width, rtl);
                  }
                }
              : null,
          onHorizontalDragUpdate: canDrag
              ? (d) {
                  final box = boxContext.findRenderObject() as RenderBox?;
                  if (box != null) {
                    handleDrag(d.localPosition, box.size.width, rtl);
                  }
                }
              : null,
          onHorizontalDragCancel: _clearDrag,
          onHorizontalDragEnd: canDrag
              ? (_) {
                  final idx = _dragIndex?.round();
                  _clearDrag();
                  if (idx != null && idx >= 0 && idx < segments.length && segments[idx].enabled) {
                    final seg = segments[idx];
                    if (!widget.selected.contains(seg.value)) {
                      SurveyHaptics.selection(context);
                      widget.onSelectionChanged?.call({seg.value});
                    }
                  }
                }
              : null,
          child: IntrinsicWidth(
              child: Stack(children: [
            if (currentIndex >= 0 || _dragIndex != null)
              Positioned.fill(
                  child: AnimatedAlign(
                      alignment: Alignment(alignX, 0),
                      duration: (_dragIndex != null || reduceMotion) ? Duration.zero : Motion.base,
                      curve: Motion.ease,
                      child: FractionallySizedBox(
                          widthFactor: 1 / segments.length,
                          heightFactor: 1,
                          child: Container(
                              decoration: BoxDecoration(
                                  color: thumbColor,
                                  borderRadius: innerBorder,
                                  border: prominentAccent
                                      ? Border.all(color: Colors.white.withValues(alpha: isDark ? 0.34 : 0.65), width: 0.85)
                                      : Border.all(color: IosColors.separator(brightness), width: flatDesktop ? 0.8 : 0.6),
                                  boxShadow: [
                                if (prominentAccent)
                                  BoxShadow(color: scheme.primary.withValues(alpha: isDark ? 0.36 : 0.28), blurRadius: 10, offset: const Offset(0, 2))
                                else if (!isDark && !flatDesktop)
                                  BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 6, offset: const Offset(0, 2))
                              ]))))),
            Row(mainAxisSize: MainAxisSize.min, children: [
              for (final (index, segment) in segments.indexed)
                Expanded(
                    child: _SegmentItem<T>(
                        segment: segment,
                        isSelected: index == activeIndex,
                        prominentOnPrimary: prominentAccent,
                        brightness: brightness,
                        reduceMotion: reduceMotion,
                        onSelectionChanged: widget.onSelectionChanged))
            ])
          ])));
    });

    if (appleGlass) {
      return LiquidGlassSurface(
          padding: const EdgeInsets.all(3), borderRadius: BorderRadius.circular(Radii.pill), blurSigma: 7, elevated: false, interactive: true, maxPull: 6.0, child: inner);
    }

    return Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
            color: trackColor, borderRadius: BorderRadius.circular(outerR), border: googleM3 ? Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6), width: 0.8) : null),
        child: inner);
  }
}

/// 并列胶囊手指滑选条：
/// 当整排胶囊未溢出视口时支持直接横向滑选，当发生横向滚动溢出时支持按住滑动切换，
/// 保证在平板横屏与窄屏手机上既能自由滑选相邻胶囊、又不与水平滚动冲突。
class SlidingPillStrip extends StatefulWidget {
  const SlidingPillStrip({super.key, required this.itemCount, required this.selectedIndex, required this.onSelect, required this.itemBuilder, this.spacing = 6.0});

  final int itemCount;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final Widget Function(BuildContext context, int index, bool selected) itemBuilder;
  final double spacing;

  @override
  State<SlidingPillStrip> createState() => _SlidingPillStripState();
}

class _SlidingPillStripState extends State<SlidingPillStrip> {
  final ScrollController _scroll = ScrollController();
  late List<GlobalKey> _itemKeys;
  int? _hoverIndex;

  @override
  void initState() {
    super.initState();
    _itemKeys = List.generate(widget.itemCount, (_) => GlobalKey());
  }

  @override
  void didUpdateWidget(covariant SlidingPillStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemCount != widget.itemCount) {
      _itemKeys = List.generate(widget.itemCount, (_) => GlobalKey());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int? _hitIndex(Offset globalPos) {
    for (var i = 0; i < _itemKeys.length; i++) {
      final ctx = _itemKeys[i].currentContext;
      final box = ctx?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final topLeft = box.localToGlobal(Offset.zero);
      final rect = topLeft & box.size;
      if (globalPos.dx >= rect.left - widget.spacing * 0.5 && globalPos.dx <= rect.right + widget.spacing * 0.5) {
        return i;
      }
    }
    return null;
  }

  void _selectAt(Offset globalPos) {
    final hit = _hitIndex(globalPos);
    if (hit == null) return;
    if (_hoverIndex != hit) {
      setState(() => _hoverIndex = hit);
      if (hit != widget.selectedIndex) {
        SurveyHaptics.selection(context);
        widget.onSelect(hit);
      }
    }
  }

  void _endSlide() {
    if (_hoverIndex != null) {
      setState(() => _hoverIndex = null);
    }
  }

  bool get _canScroll => _scroll.hasClients && _scroll.position.maxScrollExtent > 1.0;

  @override
  Widget build(BuildContext context) {
    final active = _hoverIndex ?? widget.selectedIndex;
    return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (d) {
          if (!_canScroll) _selectAt(d.globalPosition);
        },
        onHorizontalDragUpdate: (d) {
          if (!_canScroll) _selectAt(d.globalPosition);
        },
        onHorizontalDragEnd: (_) => _endSlide(),
        onHorizontalDragCancel: _endSlide,
        onLongPressStart: (d) => _selectAt(d.globalPosition),
        onLongPressMoveUpdate: (d) => _selectAt(d.globalPosition),
        onLongPressEnd: (_) => _endSlide(),
        onLongPressCancel: _endSlide,
        child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (var i = 0; i < widget.itemCount; i++) ...[
                if (i > 0) SizedBox(width: widget.spacing),
                KeyedSubtree(key: _itemKeys[i], child: widget.itemBuilder(context, i, i == active))
              ]
            ])));
  }
}

class _SegmentItem<T> extends StatefulWidget {
  const _SegmentItem(
      {required this.segment, required this.isSelected, required this.prominentOnPrimary, required this.brightness, required this.reduceMotion, required this.onSelectionChanged});

  final ButtonSegment<T> segment;
  final bool isSelected;
  final bool prominentOnPrimary;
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
            ? (widget.prominentOnPrimary ? Colors.white : IosColors.labelPrimary(b))
            : (_hovered ? IosColors.labelPrimary(b).withValues(alpha: 0.85) : IosColors.labelSecondary(b)))
        : IosColors.labelMuted(b);
    final hoverTint = !widget.isSelected && _hovered && enabled ? (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04)) : Colors.transparent;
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
                decoration: BoxDecoration(color: hoverTint, borderRadius: Radii.concentricBorder(Radii.field, 3)),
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
                                    fontSize: 13, fontWeight: widget.isSelected ? FontWeight.w600 : FontWeight.w500, leadingDistribution: TextLeadingDistribution.even, color: fg),
                                child: widget.segment.label ?? widget.segment.icon ?? const SizedBox())))))));
  }
}

class SurveySwitchTile extends StatelessWidget {
  const SurveySwitchTile({super.key, required this.value, required this.onChanged, required this.title, this.subtitle, this.contentPadding});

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
    final appleGlass = usesAppleLiquidGlass(context);
    final googleM3 = usesGoogleMaterial3(context);
    if (!usesWorkspaceControls(context) && !appleGlass && !googleM3) {
      return SwitchListTile.adaptive(value: value, onChanged: (next) => _handleChanged(context, next), title: title, subtitle: subtitle, contentPadding: contentPadding);
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MergeSemantics(
        child: ListTile(
            contentPadding: contentPadding,
            title: title,
            subtitle: subtitle,
            onTap: () => _handleChanged(context, !value),
            trailing: googleM3 || usesFlatDesktopControls(context)
                ? Switch(value: value, onChanged: (next) => _handleChanged(context, next))
                : CupertinoSwitch(value: value, activeTrackColor: isDark ? const Color(0xFF30D158) : const Color(0xFF34C759), onChanged: (next) => _handleChanged(context, next))));
  }
}

/// 统一「单行参数摘要 + 弹簧折叠抽屉」，用于收纳导线/曲线/投影/土方等页面的非常用规范参数，
/// 保持首屏直达核心观测输入框，同时随时可一键展开调整。
class CollapsibleSpecDrawer extends StatefulWidget {
  const CollapsibleSpecDrawer(
      {super.key,
      required this.badge,
      required this.summary,
      required this.child,
      this.expandLabel = '高级参数',
      this.collapseLabel = '收起参数',
      this.initiallyExpanded = false,
      this.toggleKey});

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
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.45), width: 0.7)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
              key: widget.toggleKey,
              borderRadius: BorderRadius.circular(Radii.field),
              onTap: () {
                SurveyHaptics.selection(context);
                setState(() => _expanded = !_expanded);
              },
              child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  child: Row(children: [
                    ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 110),
                        child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(4)),
                            child: Text(context.tr(widget.badge),
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.primary)))),
                    const SizedBox(width: 6),
                    Expanded(
                        child: Text(widget.summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: scheme.onSurface, fontFeatures: const [FontFeature.tabularFigures()]))),
                    const SizedBox(width: 4),
                    Tooltip(
                        message: context.tr(_expanded ? widget.collapseLabel : widget.expandLabel),
                        child: AnimatedRotation(
                            turns: _expanded ? 0.5 : 0.0,
                            duration: reduceMotion ? Duration.zero : Motion.base,
                            curve: Motion.spring,
                            child: Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: scheme.onSurfaceVariant)))
                  ]))),
          AnimatedCrossFade(
              firstChild: const SizedBox.shrink(),
              secondChild: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [Divider(height: 12, thickness: 0.6, color: scheme.outlineVariant.withValues(alpha: 0.45)), widget.child])),
              crossFadeState: _expanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
              duration: reduceMotion ? Duration.zero : Motion.base,
              sizeCurve: Motion.spring)
        ]));
  }
}
