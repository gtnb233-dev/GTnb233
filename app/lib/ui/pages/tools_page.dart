import 'package:flutter/material.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../nav/tools.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../page_scaffold.dart';
import '../tool_router.dart';
import '../widgets/compact_controls.dart';
import '../widgets/formula_puzzle.dart';
import '../widgets/haptics.dart';
import '../widgets/tutorial_panel.dart';
import '../widgets/widgets.dart';

/// 工具库：全关键词搜索 + 分类胶囊 + 顶部已置顶专区 + 四模式排序（使用频率/默认分类/最近使用/自定义）。
class ToolsPage extends StatefulWidget {
  const ToolsPage({super.key, this.fullscreen = false});

  final bool fullscreen;

  @override
  State<ToolsPage> createState() => _ToolsPageState();
}

class _ToolsPageState extends State<ToolsPage> {
  final _search = TextEditingController();
  String _query = '';
  ToolGroup? _selectedGroup; // null 表示全部

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ToolDef> _sortTools(List<ToolDef> source, AppSettings? settings) {
    if (settings == null) return source;
    final defaultIndex = <String, int>{
      for (var i = 0; i < kTools.length; i++) kTools[i].id: i,
    };
    final order = settings.customToolOrder;
    final customIndex = <String, int>{
      for (var i = 0; i < order.length; i++) order[i]: i,
    };
    final list = List<ToolDef>.of(source);
    list.sort((a, b) {
      switch (settings.toolSortMode) {
        case ToolSortMode.frequency:
          final diff =
              settings.toolUsageCount(b.id) - settings.toolUsageCount(a.id);
          if (diff != 0) return diff;
          return (defaultIndex[a.id] ?? 0).compareTo(defaultIndex[b.id] ?? 0);
        case ToolSortMode.recent:
          final diff = settings
              .toolLastUsedEpoch(b.id)
              .compareTo(settings.toolLastUsedEpoch(a.id));
          if (diff != 0) return diff;
          final uDiff =
              settings.toolUsageCount(b.id) - settings.toolUsageCount(a.id);
          if (uDiff != 0) return uDiff;
          return (defaultIndex[a.id] ?? 0).compareTo(defaultIndex[b.id] ?? 0);
        case ToolSortMode.custom:
          final ia = customIndex[a.id] ?? (1000 + (defaultIndex[a.id] ?? 0));
          final ib = customIndex[b.id] ?? (1000 + (defaultIndex[b.id] ?? 0));
          return ia.compareTo(ib);
        case ToolSortMode.defaultCategory:
          return (defaultIndex[a.id] ?? 0).compareTo(defaultIndex[b.id] ?? 0);
      }
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.maybeOf(context);
    if (settings == null) return _catalog(context, null);
    return ListenableBuilder(
      listenable: settings.toolCatalog,
      builder: (context, _) => _catalog(context, settings),
    );
  }

  Widget _catalog(BuildContext context, AppSettings? settings) {
    final scheme = Theme.of(context).colorScheme;
    final searching = _query.trim().isNotEmpty;
    final rawMatched = searchTools(_query, strings: SurveyStrings.of(context));
    final matched = (!searching && _selectedGroup != null)
        ? rawMatched.where((t) => t.group == _selectedGroup).toList()
        : rawMatched;

    final pinnedOrder = settings?.pinnedTools ?? const <String>[];
    final pinnedSet = pinnedOrder.toSet();
    final matchedById = <String, ToolDef>{for (final t in matched) t.id: t};
    final pinnedTools = searching
        ? const <ToolDef>[]
        : [
            for (final id in pinnedOrder)
              if (matchedById[id] case final t?) t,
          ];
    final regularTools = searching
        ? matched
        : _sortTools(
            matched.where((t) => !pinnedSet.contains(t.id)).toList(),
            settings,
          );
    final sortMode = settings?.toolSortMode ?? ToolSortMode.frequency;
    final isCustomMode = !searching && sortMode == ToolSortMode.custom;
    final allToolIds = [for (final t in kTools) t.id];

    return PageScaffold(
      fullscreen: widget.fullscreen,
      title: '工具库',
      caption: context.tr('{count} 项测量工具', {'count': kTools.length}),
      trailing: [
        if (settings != null)
          _ToolSortSwitcher(
            mode: sortMode,
            onChanged: (mode) => settings.setToolSortMode(mode),
          ),
      ],
      contentSliver: (width) {
        if (matched.isEmpty) {
          return const SliverToBoxAdapter(
              child: EmptyHint(
            message: '没有匹配的工具',
            icon: Icons.search_off,
            hint: '试试「坐标」「水准」「三角测量」等关键词',
          ));
        }
        final cols = width >= 660 ? 3 : 2;
        final textScale =
            MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
        // 固定自适应行高替代 IntrinsicHeight，消除双遍布局开销并隔离开每行重绘。
        final cardHeight =
            84.0 + 58.0 * textScale + (isCustomMode ? 52.0 : 0.0);
        Widget buildGrid(
          List<ToolDef> items, {
          required bool inPinnedZone,
        }) {
          return SliverList.builder(
            addAutomaticKeepAlives: false,
            itemCount: (items.length + cols - 1) ~/ cols,
            itemBuilder: (rowContext, index) {
              final i = index * cols;
              final rowItems = items.sublist(
                i,
                (i + cols).clamp(0, items.length),
              );
              return Padding(
                padding: EdgeInsets.only(
                  bottom: i + cols < items.length ? 10 : 0,
                ),
                child: SizedBox(
                  height: cardHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var c = 0; c < cols; c++) ...[
                        if (c > 0) const SizedBox(width: 10),
                        Expanded(
                          child: c < rowItems.length
                              ? _ToolGridCard(
                                  tool: rowItems[c],
                                  pinned: pinnedSet.contains(rowItems[c].id),
                                  inPinnedZone: inPinnedZone,
                                  usageCount: settings
                                          ?.toolUsageCount(rowItems[c].id) ??
                                      0,
                                  showUsage: !searching &&
                                      sortMode == ToolSortMode.frequency,
                                  showReorder: isCustomMode,
                                  canMovePrev: (i + c) > 0,
                                  canMoveNext: (i + c) < items.length - 1,
                                  onTogglePin: settings == null
                                      ? null
                                      : () async {
                                          SurveyHaptics.selection(context);
                                          final tool = rowItems[c];
                                          final wasPinned =
                                              pinnedSet.contains(tool.id);
                                          await settings
                                              .togglePinnedTool(tool.id);
                                          if (!context.mounted) return;
                                          SurveyToast.info(
                                            context,
                                            context.tr(
                                              wasPinned
                                                  ? '已取消置顶「{tool}」'
                                                  : '已置顶「{tool}」并同步首页',
                                              {'tool': context.tr(tool.title)},
                                            ),
                                          );
                                        },
                                  onMovePrev: settings == null
                                      ? null
                                      : () => inPinnedZone
                                          ? settings.movePinnedTool(
                                              rowItems[c].id, -1)
                                          : settings.moveCustomTool(
                                              rowItems[c].id, -1, allToolIds),
                                  onMoveNext: settings == null
                                      ? null
                                      : () => inPinnedZone
                                          ? settings.movePinnedTool(
                                              rowItems[c].id, 1)
                                          : settings.moveCustomTool(
                                              rowItems[c].id, 1, allToolIds),
                                  onMoveTop: settings == null
                                      ? null
                                      : () => inPinnedZone
                                          ? settings.movePinnedToolToTop(
                                              rowItems[c].id)
                                          : settings.moveCustomToolToTop(
                                              rowItems[c].id, allToolIds),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          );
        }

        return SliverMainAxisGroup(
          slivers: [
            if (pinnedTools.isNotEmpty) ...[
              SliverToBoxAdapter(
                  child: Row(
                children: [
                  Icon(
                    Icons.star_rounded,
                    size: 14,
                    color: IosColors.orange(Theme.of(context).brightness),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    context.tr('已置顶'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${pinnedTools.length}',
                    style: TextStyle(
                      fontFamily: kSurveyMono,
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    context.tr(isCustomMode ? '点击箭头调序' : '同步首页高频直达'),
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              )),
              SliverPadding(
                padding: const EdgeInsets.only(top: Insets.s, bottom: Insets.l),
                sliver: buildGrid(pinnedTools, inPinnedZone: true),
              ),
            ],
            if (regularTools.isNotEmpty) ...[
              if (!searching)
                SliverToBoxAdapter(
                    child: Padding(
                  padding: const EdgeInsets.only(bottom: Insets.s),
                  child: Row(
                    children: [
                      Text(
                        context.tr(
                          '{section} · {sort}',
                          {
                            'section': context
                                .tr(pinnedTools.isNotEmpty ? '全部工具' : '工具列表'),
                            'sort': context.tr(sortMode.label),
                          },
                        ),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${regularTools.length}',
                        style: TextStyle(
                          fontFamily: kSurveyMono,
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                        ),
                      ),
                    ],
                  ),
                )),
              buildGrid(regularTools, inPinnedZone: false),
            ],
          ],
        );
      },
      children: [
        TextField(
          key: const ValueKey('toolbox-search-input'),
          controller: _search,
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            hintText: context.tr('搜索工具名称、拼音或首字母'),
            prefixIcon: const Icon(Icons.search, size: 19),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      _search.clear();
                      setState(() => _query = '');
                    },
                  ),
          ),
        ),
        const SizedBox(height: Insets.m),
        if (!searching)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _CategoryPill(
                  key: const ValueKey('toolbox-group-all'),
                  label: context.tr('全部'),
                  count: kTools.length,
                  selected: _selectedGroup == null,
                  onTap: () {
                    SurveyHaptics.selection(context);
                    setState(() => _selectedGroup = null);
                  },
                ),
                const SizedBox(width: 6),
                for (final group in ToolGroup.values) ...[
                  _CategoryPill(
                    key: ValueKey<String>('toolbox-group-${group.name}'),
                    label: context.tr(group.label),
                    count: toolsOf(group).length,
                    selected: _selectedGroup == group,
                    onTap: () {
                      SurveyHaptics.selection(context);
                      setState(() => _selectedGroup = group);
                    },
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: Insets.xs),
            child: Text(
              context.tr('搜索命中 {count} 项工具', {'count': matched.length}),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        const SizedBox(height: Insets.m),
      ],
    );
  }
}

class _ToolSortSwitcher extends StatelessWidget {
  const _ToolSortSwitcher({required this.mode, required this.onChanged});

  final ToolSortMode mode;
  final ValueChanged<ToolSortMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<ToolSortMode>(
      key: const ValueKey('toolbox-sort-menu'),
      tooltip: context.tr('排序方式'),
      initialValue: mode,
      position: PopupMenuPosition.under,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final opt in ToolSortMode.values)
          PopupMenuItem<ToolSortMode>(
            value: opt,
            height: 36,
            child: Row(
              children: [
                Icon(
                  opt == mode ? Icons.check_rounded : Icons.sort_rounded,
                  size: 15,
                  color: opt == mode
                      ? scheme.primary
                      : scheme.onSurfaceVariant.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 8),
                Text(
                  context.tr(opt.label),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: opt == mode ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(Radii.field),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort_rounded, size: 14, color: scheme.onSurfaceVariant),
            const SizedBox(width: 5),
            Text(
              context.tr(mode.shortLabel),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down_rounded,
                size: 16, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.pill),
      child: AnimatedContainer(
        duration: Motion.quick,
        curve: Motion.ease,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.14)
              : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(Radii.pill),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.6)
                : scheme.outlineVariant.withValues(alpha: 0.45),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              '$count',
              style: TextStyle(
                fontFamily: kSurveyMono,
                fontSize: 11,
                color: (selected ? scheme.primary : scheme.onSurfaceVariant)
                    .withValues(alpha: 0.78),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolGridCard extends StatelessWidget {
  const _ToolGridCard({
    required this.tool,
    required this.pinned,
    required this.inPinnedZone,
    required this.usageCount,
    required this.showUsage,
    required this.showReorder,
    required this.canMovePrev,
    required this.canMoveNext,
    this.onTogglePin,
    this.onMovePrev,
    this.onMoveNext,
    this.onMoveTop,
  });

  final ToolDef tool;
  final bool pinned;
  final bool inPinnedZone;
  final int usageCount;
  final bool showUsage;
  final bool showReorder;
  final bool canMovePrev;
  final bool canMoveNext;
  final VoidCallback? onTogglePin;
  final VoidCallback? onMovePrev;
  final VoidCallback? onMoveNext;
  final VoidCallback? onMoveTop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final starColor = IosColors.orange(theme.brightness);
    return SurfaceCard(
      key: ValueKey<String>('toolbox-tool-${tool.id}'),
      padding: const EdgeInsets.all(12),
      onTap: () => openTool(context, tool),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: pinned
                      ? scheme.primary.withValues(alpha: 0.14)
                      : scheme.surfaceContainerHighest.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Icon(
                  tool.icon,
                  size: 16,
                  color: pinned ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (showUsage && usageCount > 0)
                Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Text(
                    context.tr('{n}次', {'n': usageCount}),
                    style: TextStyle(
                      fontFamily: kSurveyMono,
                      fontSize: 10.5,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              if (onTogglePin != null)
                IconButton(
                  key: ValueKey<String>('toolbox-pin-${tool.id}'),
                  tooltip: context.tr(pinned ? '取消置顶与收藏' : '置顶并收藏到顶部'),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 26, minHeight: 26),
                  icon: Icon(
                    pinned ? Icons.star_rounded : Icons.star_border_rounded,
                    size: 16,
                    color: pinned
                        ? starColor
                        : scheme.onSurfaceVariant.withValues(alpha: 0.48),
                  ),
                  onPressed: onTogglePin,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            context.tr(tool.title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          Expanded(
            child: Align(
              alignment: Alignment.topLeft,
              child: Text(
                context.tr(tool.subtitle),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          if (showReorder) ...[
            const SizedBox(height: 6),
            Divider(
              height: 1,
              thickness: 0.6,
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _MiniOrderBtn(
                  key: ValueKey<String>('toolbox-move-prev-${tool.id}'),
                  icon: Icons.arrow_back_rounded,
                  tooltip: context.tr('前移'),
                  onPressed: canMovePrev ? onMovePrev : null,
                ),
                _MiniOrderBtn(
                  key: ValueKey<String>('toolbox-move-next-${tool.id}'),
                  icon: Icons.arrow_forward_rounded,
                  tooltip: context.tr('后移'),
                  onPressed: canMoveNext ? onMoveNext : null,
                ),
                _MiniOrderBtn(
                  key: ValueKey<String>('toolbox-move-top-${tool.id}'),
                  icon: Icons.vertical_align_top_rounded,
                  tooltip: context.tr('移到首位'),
                  onPressed: canMovePrev ? onMoveTop : null,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniOrderBtn extends StatelessWidget {
  const _MiniOrderBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 26, minHeight: 24),
      icon: Icon(icon, size: 14),
    );
  }
}

/// 坐标与放样页：只展示坐标类工具，附计算约定说明。
class CoordPage extends StatelessWidget {
  const CoordPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = SettingsScope.of(context);
    final tools = toolsOf(ToolGroup.coordinates);
    return PageScaffold(
      title: '坐标工具',
      caption: '国内测量坐标系：X 为纵轴（北），Y 为横轴（东），方位角自北顺时针',
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.info_outline, size: 17, color: scheme.primary),
                  const SizedBox(width: 6),
                  const LocalText(
                    '计算约定',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: Insets.s),
              Text(
                [
                  context.tr('· 方位角 = atan2(ΔY, ΔX)，取值 0°–360°'),
                  context.tr('· 坐标增量 ΔX = D·cosα，ΔY = D·sinα'),
                  context.tr('· 小数位：{digits} 位；角度：{angle}', {
                    'digits': settings.coordDigits,
                    'angle': context.tr(
                        settings.angleMode == AngleInputMode.dmsCompact
                            ? '度分秒输入'
                            : '十进制度输入'),
                  }),
                ].join('\n'),
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.6,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Insets.l),
        const SectionHeader(title: '可用工具'),
        const SizedBox(height: Insets.s),
        SurfaceCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (final t in tools)
                ChoiceTile(
                  title: t.title,
                  subtitle: t.subtitle,
                  icon: t.icon,
                  onTap: () => openTool(context, t),
                  dense: true,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 公式计算页：自定义表达式 + 内置公式库。
class FormulaPage extends StatefulWidget {
  const FormulaPage({super.key, this.embedded = false, this.inline = false});

  /// true = 作为二级页面（带返回按钮）从工具库打开。
  final bool embedded;

  /// true = 直接内嵌在「工程计算器」第三页签中，不再套外层 Scaffold。
  final bool inline;

  @override
  State<FormulaPage> createState() => _FormulaPageState();
}

class _FormulaPageState extends State<FormulaPage> {
  FormulaInputMode _mode = FormulaInputMode.diagram;
  final _expr = TextEditingController();
  final _vars = TextEditingController();
  String? _result;
  String? _error;

  @override
  void dispose() {
    _expr.dispose();
    _vars.dispose();
    super.dispose();
  }

  Map<String, double> _parseVars() {
    final map = <String, double>{};
    for (final part in _vars.text.split(RegExp(r'[,，;；\n]+'))) {
      final t = part.trim();
      if (t.isEmpty) continue;
      final idx = t.indexOf('=');
      if (idx <= 0) continue;
      final key = t.substring(0, idx).trim();
      final value = double.tryParse(t.substring(idx + 1).trim());
      if (value != null) map[key] = value;
    }
    return map;
  }

  void _compute({bool notify = false}) {
    if (!mounted || _expr.text.trim().isEmpty) return;
    final settings = SettingsScope.read(context);
    try {
      final v = ExpressionEvaluator.evaluate(
        _expr.text,
        variables: _parseVars(),
        unit: TrigUnit.degrees,
      );
      setState(() {
        _result = fmt(v, 6);
        _error = null;
      });
      if (notify) {
        SurveyToast.calcSuccess(context, '表达式计算成功');
      }
      // 角度模式不影响表达式求值单位，这里读取一次以保证依赖关系。
      assert(settings.angleMode.index >= 0);
    } on FormulaException catch (e) {
      setState(() {
        _error = e.message;
        _result = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final children = <Widget>[
      PageTutorial(id: 'formula', workedSteps: [
        if (_result case final value?) ...[
          if (_vars.text.trim().isNotEmpty) _vars.text,
          '${_expr.text} = $value',
        ],
      ]),
      SurveySegmentedControl<FormulaInputMode>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(
            value: FormulaInputMode.diagram,
            label: LocalText('图解填槽'),
          ),
          ButtonSegment(
            value: FormulaInputMode.blocks,
            label: LocalText('积木拼图'),
          ),
          ButtonSegment(
            value: FormulaInputMode.free,
            label: LocalText('自由输入'),
          ),
        ],
        selected: {_mode},
        onSelectionChanged: (v) => setState(() => _mode = v.first),
      ),
      const SizedBox(height: Insets.m),
      if (_mode == FormulaInputMode.diagram)
        const FormulaDiagramSlotsView()
      else if (_mode == FormulaInputMode.blocks)
        const FormulaBlockBuilderView()
      else ...[
        Wrap(children: [
          for (final sample in [true, false])
            TextButton(
                child: LocalText(sample ? '填入示例' : '清空'),
                onPressed: () => setState(() {
                      _expr.text = sample ? 'sqrt((x2-x1)^2 + (y2-y1)^2)' : '';
                      _vars.text =
                          sample ? 'x1=1000, y1=2000, x2=1100, y2=2050' : '';
                      _result = _error = null;
                      if (sample) _compute();
                    }))
        ]),
        InputCard(
          title: '表达式计算',
          caption: '支持 + − × ÷ ^ 与 sqrt、sin、cos、tan、atan2、abs、ln 等函数；'
              '三角函数按「度」解释，反三角函数返回弧度（用 deg(...) 转度）。',
          fields: [
            TextField(
              controller: _expr,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                labelText: context.tr('表达式'),
                hintText: context.tr('例如 sqrt((x2-x1)^2 + (y2-y1)^2)'),
              ),
              onSubmitted: (_) => _compute(notify: true),
            ),
            TextField(
              controller: _vars,
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                labelText: context.tr('变量（可选，逗号分隔）'),
                hintText: 'x1=0, y1=0',
              ),
              onSubmitted: (_) => _compute(notify: true),
            ),
            if (_result != null && _error == null)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  LocalText(
                    '结果',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  SelectableText(
                    _result!,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            if (_error != null)
              Row(
                children: [
                  Icon(Icons.error_outline, size: 16, color: scheme.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      context.tr(_error!),
                      style: TextStyle(fontSize: 12.5, color: scheme.error),
                    ),
                  ),
                ],
              ),
          ],
          action: PrimaryAction(
            label: '计算',
            icon: Icons.play_arrow_rounded,
            onPressed: () => _compute(notify: true),
          ),
        ),
        const SizedBox(height: Insets.l),
        const SectionHeader(
          title: '内置公式',
          caption: '点开即用，填写参数后实时出结果',
        ),
        const SizedBox(height: Insets.s),
        for (final category in formulaCategories()) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(Insets.xs, Insets.s, 0, 4),
            child: Text(
              context.tr(category),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          SurfaceCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final f
                    in kFormulaLibrary.where((e) => e.category == category))
                  ChoiceTile(
                    title: f.name,
                    subtitle: f.expression,
                    icon: Icons.functions,
                    onTap: () => openWorkspacePage(
                      context,
                      name: 'tool/formula/detail',
                      argument: f.id,
                      builder: (_) => FormulaDetailPage(formula: f),
                    ),
                    dense: true,
                  ),
              ],
            ),
          ),
          const SizedBox(height: Insets.s),
        ],
      ],
    ];
    if (widget.inline) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }
    if (widget.embedded) {
      return DetailScaffold(
        title: '公式计算',
        subtitle: '表达式求值 · 内置测量公式',
        children: children,
      );
    }
    return PageScaffold(
      title: '计算',
      caption: '表达式求值 · 内置测量公式',
      children: children,
    );
  }
}

/// 工具库入口：带返回按钮的公式计算页。
class FormulaToolPage extends StatelessWidget {
  const FormulaToolPage({super.key});

  @override
  Widget build(BuildContext context) => const FormulaPage(embedded: true);
}

/// 单个内置公式的填写与实时计算。
class FormulaDetailPage extends StatefulWidget {
  const FormulaDetailPage({super.key, required this.formula});

  final FormulaDef formula;

  @override
  State<FormulaDetailPage> createState() => _FormulaDetailPageState();
}

class _FormulaDetailPageState extends State<FormulaDetailPage> {
  late final Map<String, TextEditingController> _controllers;
  String? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final v in widget.formula.variables) v.key: TextEditingController(),
    };
    WidgetsBinding.instance.addPostFrameCallback((_) => _compute());
  }

  static String _trim(double v) {
    if (v == v.roundToDouble() && v.abs() < 1e15) {
      return v.toInt().toString();
    }
    return v.toString();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _compute() {
    if (!mounted) return;
    final vars = <String, double>{};
    for (final e in _controllers.entries) {
      final t = e.value.text.trim();
      if (t.isEmpty || t == '-' || t == '.') continue;
      final v = double.tryParse(t);
      if (v != null) vars[e.key] = v;
    }
    if (vars.length != _controllers.length) {
      setState(() {
        _result = _error = null;
      });
      return;
    }
    try {
      final v = ExpressionEvaluator.evaluate(
        widget.formula.expression,
        variables: vars,
      );
      setState(() {
        _result = fmt(v, widget.formula.resultDigits);
        _error = null;
      });
    } on FormulaException catch (e) {
      setState(() {
        _error = e.message;
        _result = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.formula;
    final scheme = Theme.of(context).colorScheme;
    return DetailScaffold(
      title: f.name,
      subtitle: f.category,
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                f.expression,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'monospace',
                  color: scheme.primary,
                ),
              ),
              if (f.description != null) ...[
                const SizedBox(height: Insets.s),
                Text(
                  context.tr(f.description!),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: Insets.l),
        Wrap(children: [
          for (final sample in [true, false])
            TextButton(
                onPressed: () {
                  for (final v in f.variables) {
                    _controllers[v.key]!.text = sample && v.defaultValue != null
                        ? _trim(v.defaultValue!)
                        : '';
                  }
                  _compute();
                },
                child: LocalText(sample ? '填入示例' : '清空'))
        ]),
        for (final v in f.variables) ...[
          FieldShell(
            label: v.label,
            helper: v.hint,
            child: TextField(
              controller: _controllers[v.key],
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              onChanged: (_) => _compute(),
              decoration: InputDecoration(suffixText: v.unit),
            ),
          ),
          const SizedBox(height: Insets.m),
        ],
        const SizedBox(height: Insets.s),
        SurfaceCard(
          tone: CardTone.raised,
          padding: const EdgeInsets.all(Insets.l),
          child: Row(
            children: [
              LocalText(
                '结果',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: Insets.m),
              Expanded(
                child: _error != null
                    ? Text(
                        context.tr(_error!),
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 13, color: scheme.error),
                      )
                    : Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _result ?? '—',
                                style: TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                  letterSpacing: -0.8,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              if (f.resultUnit != null) ...[
                                const SizedBox(width: 4),
                                Text(
                                  f.resultUnit!,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
