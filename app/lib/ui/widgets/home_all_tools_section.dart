import 'package:flutter/material.dart';

import '../../l10n/survey_strings.dart';
import '../../nav/tools.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../tool_router.dart';
import 'foundation.dart';
import 'haptics.dart';

/// 首页内嵌的可展开「全部工具」分类网格（桌面端与安卓端共用）。
///
/// 默认展开，让用户打开首页第一眼就能看到全部 23 项测量工具，
/// 支持按测量专业分类筛选与星标一键置顶，也可一键收起。
class HomeAllToolsSection extends StatefulWidget {
  const HomeAllToolsSection({super.key});

  @override
  State<HomeAllToolsSection> createState() => _HomeAllToolsSectionState();
}

class _HomeAllToolsSectionState extends State<HomeAllToolsSection> {
  bool _expanded = true;
  ToolGroup? _selectedGroup;

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final starColor = IosColors.orange(theme.brightness);
    final pinnedSet = settings.pinnedTools.toSet();

    final visibleTools = _selectedGroup == null
        ? kTools
        : kTools.where((t) => t.group == _selectedGroup).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.apps_rounded, size: 16, color: scheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                context.tr('全部 {count} 项工具', {'count': kTools.length}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              key: const ValueKey('home-inline-tools-toggle'),
              onPressed: () {
                SurveyHaptics.selection(context);
                setState(() => _expanded = !_expanded);
              },
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(
                _expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 16,
              ),
              label: Text(
                context.tr(_expanded ? '收起' : '展开全部'),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
        if (_expanded) ...[
          const SizedBox(height: Insets.s),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  key: const ValueKey('home-inline-group-all'),
                  label: Text(
                    '${context.tr('全部')} (${kTools.length})',
                    style: const TextStyle(fontSize: 12),
                  ),
                  visualDensity: VisualDensity.compact,
                  selected: _selectedGroup == null,
                  onSelected: (_) {
                    SurveyHaptics.selection(context);
                    setState(() => _selectedGroup = null);
                  },
                ),
                for (final group in ToolGroup.values) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    key: ValueKey('home-inline-group-${group.name}'),
                    avatar: Icon(
                      group.icon,
                      size: 14,
                      color: _selectedGroup == group
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                    label: Text(
                      context.tr(group.label),
                      style: const TextStyle(fontSize: 12),
                    ),
                    visualDensity: VisualDensity.compact,
                    selected: _selectedGroup == group,
                    onSelected: (_) {
                      SurveyHaptics.selection(context);
                      setState(
                        () => _selectedGroup =
                            _selectedGroup == group ? null : group,
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: Insets.s),
          LayoutBuilder(
            builder: (context, bounds) {
              final cols = bounds.maxWidth >= 660
                  ? 4
                  : (bounds.maxWidth >= 460 ? 3 : 2);
              final textScale =
                  MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
              // 固定自适应行高替代 IntrinsicHeight，消除多卡片双遍 dryLayout 卡顿。
              final cardHeight = 68.0 + 38.0 * textScale;
              final rows = <Widget>[];
              for (var i = 0; i < visibleTools.length; i += cols) {
                final slice = visibleTools.sublist(
                  i,
                  (i + cols).clamp(0, visibleTools.length),
                );
                rows.add(
                  RepaintBoundary(
                    child: Padding(
                      padding: EdgeInsets.only(
                        bottom: i + cols < visibleTools.length ? 8 : 0,
                      ),
                      child: SizedBox(
                        height: cardHeight,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var c = 0; c < cols; c++) ...[
                              if (c > 0) const SizedBox(width: 8),
                              Expanded(
                                child: c < slice.length
                                    ? _InlineToolCard(
                                        key: ValueKey(
                                            'home-all-tool-${slice[c].id}'),
                                        tool: slice[c],
                                        pinned:
                                            pinnedSet.contains(slice[c].id),
                                        starColor: starColor,
                                        onTap: () =>
                                            openTool(context, slice[c]),
                                        onTogglePin: () => settings
                                            .togglePinnedTool(slice[c].id),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rows,
              );
            },
          ),
        ],
      ],
    );
  }
}

class _InlineToolCard extends StatelessWidget {
  const _InlineToolCard({
    super.key,
    required this.tool,
    required this.pinned,
    required this.starColor,
    required this.onTap,
    required this.onTogglePin,
  });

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(7),
                ),
                alignment: Alignment.center,
                child: Icon(tool.icon, size: 15, color: scheme.onSurface),
              ),
              const Spacer(),
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () {
                  SurveyHaptics.selection(context);
                  onTogglePin();
                },
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    pinned ? Icons.star_rounded : Icons.star_outline_rounded,
                    size: 15,
                    color: pinned
                        ? starColor
                        : scheme.onSurfaceVariant.withValues(alpha: 0.45),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            context.tr(tool.title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Flexible(
            child: Text(
              context.tr(tool.subtitle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.3,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
