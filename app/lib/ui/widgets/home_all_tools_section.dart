import 'package:flutter/material.dart';

import '../../l10n/survey_strings.dart';
import '../../nav/tools.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../tool_router.dart';
import 'apple_icons.dart';
import 'compact_controls.dart';
import 'foundation.dart';
import 'haptics.dart';
import 'liquid_glass.dart';

/// 首页内嵌的可展开「全部工具」分类网格（桌面端与安卓端共用）。
///
/// 默认展开，让用户打开首页第一眼就能看到全部 23 项测量工具，
/// 支持按测量专业分类筛选与星标一键置顶，也可一键收起。
class HomeAllToolsSection extends StatefulWidget {
  const HomeAllToolsSection({super.key});

  @override
  State<HomeAllToolsSection> createState() => _HomeAllToolsSectionState();
}

/// 头部控制栏与分类胶囊（供 [HomeAllToolsSection] 与首页懒加载 Sliver 共用）。
class HomeAllToolsControls extends StatelessWidget {
  const HomeAllToolsControls({super.key, required this.expanded, required this.selectedGroup, required this.onToggleExpanded, required this.onSelectGroup});

  final bool expanded;
  final ToolGroup? selectedGroup;
  final VoidCallback onToggleExpanded;
  final ValueChanged<ToolGroup?> onSelectGroup;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final appleGlass = usesAppleLiquidGlass(context);

    Widget buildGlassChip({required Key key, required String label, required bool selected, required VoidCallback onTap, IconData? icon}) {
      // 选中态强高亮：饱满系统强调色胶囊 + 白色高对比文字图标 + 柔和发光投影，一眼辨认选中项。
      final pill = selected
          ? Container(
              key: key,
              decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(Radii.pill),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.42), width: 0.9),
                  boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: 0.34), blurRadius: 10, offset: const Offset(0, 2))]),
              child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                      borderRadius: BorderRadius.circular(Radii.pill),
                      onTap: onTap,
                      child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (icon != null) ...[Icon(surveyIcon(context, icon), size: 14, color: Colors.white), const SizedBox(width: 5)],
                            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white))
                          ])))))
          : LiquidGlassSurface(
              key: key,
              borderRadius: BorderRadius.circular(Radii.pill),
              blurSigma: 7,
              elevated: false,
              interactive: true,
              maxPull: 5.0,
              child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                      borderRadius: BorderRadius.circular(Radii.pill),
                      onTap: onTap,
                      child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (icon != null) ...[Icon(surveyIcon(context, icon), size: 14, color: scheme.onSurfaceVariant), const SizedBox(width: 5)],
                            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: scheme.onSurface))
                          ])))));
      return Semantics(
          selected: selected, button: true, child: selected ? LiquidGlassInteractive(borderRadius: BorderRadius.circular(Radii.pill), maxPull: 5.0, child: pill) : pill);
    }

    final toggleButton = appleGlass
        ? LiquidGlassSurface(
            key: const ValueKey('home-inline-tools-toggle'),
            borderRadius: BorderRadius.circular(Radii.pill),
            blurSigma: 7,
            elevated: false,
            interactive: true,
            maxPull: 5.5,
            tintColor: scheme.primary,
            child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                    borderRadius: BorderRadius.circular(Radii.pill),
                    onTap: () {
                      SurveyHaptics.selection(context);
                      onToggleExpanded();
                    },
                    child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(surveyIcon(context, expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded), size: 16, color: scheme.primary),
                          const SizedBox(width: 4),
                          Text(context.tr(expanded ? '收起' : '展开全部'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.primary))
                        ])))))
        : FilledButton.tonalIcon(
            key: const ValueKey('home-inline-tools-toggle'),
            onPressed: () {
              SurveyHaptics.selection(context);
              onToggleExpanded();
            },
            style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            icon: Icon(surveyIcon(context, expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded), size: 16),
            label: Text(context.tr(expanded ? '收起' : '展开全部'), style: const TextStyle(fontSize: 12)));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(surveyIcon(context, Icons.apps_rounded), size: 16, color: scheme.primary),
        const SizedBox(width: 6),
        Expanded(
            child: Text(context.tr('全部 {count} 项工具', {'count': kTools.length}),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: scheme.onSurface))),
        const SizedBox(width: 8),
        toggleButton
      ]),
      if (expanded) ...[
        const SizedBox(height: Insets.s),
        () {
          final selectedIdx = selectedGroup == null ? 0 : ToolGroup.values.indexOf(selectedGroup!) + 1;
          final strip = SlidingPillStrip(
              itemCount: ToolGroup.values.length + 1,
              selectedIndex: selectedIdx,
              onSelect: (idx) {
                if (idx == 0) {
                  onSelectGroup(null);
                } else {
                  onSelectGroup(ToolGroup.values[idx - 1]);
                }
              },
              itemBuilder: (context, idx, isActive) {
                if (idx == 0) {
                  if (appleGlass) {
                    return buildGlassChip(
                        key: const ValueKey('home-inline-group-all'),
                        label: '${context.tr('全部')} (${kTools.length})',
                        selected: isActive,
                        onTap: () {
                          SurveyHaptics.selection(context);
                          onSelectGroup(null);
                        });
                  }
                  return ChoiceChip(
                      key: const ValueKey('home-inline-group-all'),
                      label: Text('${context.tr('全部')} (${kTools.length})', style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      selected: isActive,
                      onSelected: (_) {
                        SurveyHaptics.selection(context);
                        onSelectGroup(null);
                      });
                }
                final group = ToolGroup.values[idx - 1];
                if (appleGlass) {
                  return buildGlassChip(
                      key: ValueKey('home-inline-group-${group.name}'),
                      icon: group.icon,
                      label: context.tr(group.label),
                      selected: isActive,
                      onTap: () {
                        SurveyHaptics.selection(context);
                        onSelectGroup(selectedGroup == group ? null : group);
                      });
                }
                return ChoiceChip(
                    key: ValueKey('home-inline-group-${group.name}'),
                    avatar: Icon(group.icon, size: 14, color: isActive ? scheme.primary : scheme.onSurfaceVariant),
                    label: Text(context.tr(group.label), style: const TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    selected: isActive,
                    onSelected: (_) {
                      SurveyHaptics.selection(context);
                      onSelectGroup(selectedGroup == group ? null : group);
                    });
              });
          return appleGlass ? BackdropGroup(child: strip) : strip;
        }()
      ]
    ]);
  }
}

/// 按行懒加载的首页「全部工具」Sliver 网格，仅构建视口附近卡片，避免首页一次性挂载 23 张卡造成滚动掉帧。
Widget buildHomeAllToolsSliver(BuildContext context, {required double width, required ToolGroup? selectedGroup, required AppSettings settings}) {
  final visibleTools = selectedGroup == null ? kTools : kTools.where((t) => t.group == selectedGroup).toList();
  final pinnedSet = settings.pinnedTools.toSet();
  final starColor = IosColors.orange(Theme.of(context).brightness);
  final cols = width >= 660 ? 4 : (width >= 460 ? 3 : 2);
  final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
  final cardHeight = 68.0 + 38.0 * textScale;
  final rowCount = (visibleTools.length + cols - 1) ~/ cols;

  return SliverList.builder(
      addAutomaticKeepAlives: false,
      itemCount: rowCount,
      itemBuilder: (rowContext, rowIndex) {
        final i = rowIndex * cols;
        final slice = visibleTools.sublist(i, (i + cols).clamp(0, visibleTools.length));
        return Padding(
            padding: EdgeInsets.only(bottom: i + cols < visibleTools.length ? 8 : 0),
            child: SizedBox(
                height: cardHeight,
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var c = 0; c < cols; c++) ...[
                    if (c > 0) const SizedBox(width: 8),
                    Expanded(
                        child: c < slice.length
                            ? _InlineToolCard(
                                key: ValueKey('home-all-tool-${slice[c].id}'),
                                tool: slice[c],
                                pinned: pinnedSet.contains(slice[c].id),
                                starColor: starColor,
                                onTap: () => openTool(rowContext, slice[c]),
                                onTogglePin: () => settings.togglePinnedTool(slice[c].id))
                            : const SizedBox.shrink())
                  ]
                ])));
      });
}

class _HomeAllToolsSectionState extends State<HomeAllToolsSection> {
  bool _expanded = true;
  ToolGroup? _selectedGroup;

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final theme = Theme.of(context);
    final starColor = IosColors.orange(theme.brightness);
    final pinnedSet = settings.pinnedTools.toSet();

    final visibleTools = _selectedGroup == null ? kTools : kTools.where((t) => t.group == _selectedGroup).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeAllToolsControls(
            expanded: _expanded,
            selectedGroup: _selectedGroup,
            onToggleExpanded: () => setState(() => _expanded = !_expanded),
            onSelectGroup: (group) => setState(() => _selectedGroup = group)),
        if (_expanded) ...[
          const SizedBox(height: Insets.s),
          LayoutBuilder(
            builder: (context, bounds) {
              final cols = bounds.maxWidth >= 660 ? 4 : (bounds.maxWidth >= 460 ? 3 : 2);
              final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
              // 固定自适应行高替代 IntrinsicHeight，消除多卡片双遍 dryLayout 卡顿。
              final cardHeight = 68.0 + 38.0 * textScale;
              final rows = <Widget>[];
              for (var i = 0; i < visibleTools.length; i += cols) {
                final slice = visibleTools.sublist(i, (i + cols).clamp(0, visibleTools.length));
                rows.add(RepaintBoundary(
                    child: Padding(
                        padding: EdgeInsets.only(bottom: i + cols < visibleTools.length ? 8 : 0),
                        child: SizedBox(
                            height: cardHeight,
                            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              for (var c = 0; c < cols; c++) ...[
                                if (c > 0) const SizedBox(width: 8),
                                Expanded(
                                    child: c < slice.length
                                        ? _InlineToolCard(
                                            key: ValueKey('home-all-tool-${slice[c].id}'),
                                            tool: slice[c],
                                            pinned: pinnedSet.contains(slice[c].id),
                                            starColor: starColor,
                                            onTap: () => openTool(context, slice[c]),
                                            onTogglePin: () => settings.togglePinnedTool(slice[c].id))
                                        : const SizedBox.shrink())
                              ]
                            ])))));
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
            },
          ),
        ],
      ],
    );
  }
}

class _InlineToolCard extends StatelessWidget {
  const _InlineToolCard({super.key, required this.tool, required this.pinned, required this.starColor, required this.onTap, required this.onTogglePin});

  final ToolDef tool;
  final bool pinned;
  final Color starColor;
  final VoidCallback onTap;
  final VoidCallback onTogglePin;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
        padding: const EdgeInsets.fromLTRB(11, 10, 8, 10),
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(7)),
                alignment: Alignment.center,
                child: Icon(surveyIcon(context, tool.icon), size: 15, color: scheme.onSurface)),
            const Spacer(),
            InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () {
                  SurveyHaptics.selection(context);
                  onTogglePin();
                },
                child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(surveyIcon(context, pinned ? Icons.star_rounded : Icons.star_outline_rounded),
                        size: 15, color: pinned ? starColor : scheme.onSurfaceVariant.withValues(alpha: 0.45))))
          ]),
          const SizedBox(height: 8),
          Text(context.tr(tool.title), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Flexible(
              child: Text(context.tr(tool.subtitle), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, height: 1.3, color: scheme.onSurfaceVariant)))
        ]));
  }
}
