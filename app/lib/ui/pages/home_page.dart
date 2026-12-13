import 'package:flutter/material.dart';

import '../../app_info.dart';
import '../../l10n/survey_strings.dart';
import '../../nav/tools.dart';
import '../../state/drafts.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../page_scaffold.dart';
import '../tool_router.dart';
import '../widgets/command_palette.dart';
import '../widgets/haptics.dart';
import '../widgets/home_all_tools_section.dart';
import '../widgets/outline_symbol.dart';
import '../widgets/smart_import.dart';
import '../widgets/widgets.dart';
import '../widgets/workspace_commands.dart';
import '../widgets/workspace_sidebar_control.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.onNavigate,
    required this.onOpenSettings,
    this.onLivePlot,
  });

  final ValueChanged<int> onNavigate;
  final VoidCallback onOpenSettings;
  final VoidCallback? onLivePlot;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _allToolsExpanded = true;
  ToolGroup? _selectedToolGroup;

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    return ListenableBuilder(
      listenable: settings.toolCatalog,
      builder: (context, _) => _buildContent(context, settings),
    );
  }

  Widget _buildContent(BuildContext context, AppSettings settings) {
    final drafts = DraftScope.maybeOf(context);
    final sidebar = WorkspaceSidebarScope.maybeOf(context);
    final dockedSidebar = sidebar != null &&
        (sidebar.persistentRail || (sidebar.open && !sidebar.overlay));
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final draftId = settings.lastDraftId ??
        settings.lastTool ??
        ((drafts?.recentIds.isNotEmpty ?? false)
            ? drafts!.recentIds.first
            : null);
    final saved = draftId == null ? null : drafts?.savedAt(draftId);
    final station =
        draftId == null ? null : drafts?.value(draftId, 'lastStation');
    final draftTool =
        draftId == null ? null : toolById(draftId.split('/').first);

    // 去重四宫格高频直达：直接由工具库 ★ 置顶列表驱动，不足 4 项时按高频补足。
    final pinnedList = <ToolDef>[
      for (final id in settings.pinnedTools)
        if (toolById(id) case final tool?) tool,
    ];
    final pinnedIds = pinnedList.map((t) => t.id).toSet();
    final fallback = kTools.where((t) => !pinnedIds.contains(t.id)).toList()
      ..sort((a, b) =>
          settings.toolUsageCount(b.id) - settings.toolUsageCount(a.id));
    final quickTools = <ToolDef>[...pinnedList, ...fallback].take(4).toList();
    final recentDraftIds = (drafts?.recentIds ?? const <String>[]).take(4);

    return PageScaffold(
      // 宽屏展开侧栏时左侧已有 Survey GT 品牌头，右侧标题切为「首页工作台」消除双标题割裂感。
      title: dockedSidebar ? '首页工作台' : kAppName,
      trailing: [
        IconButton(
          key: const ValueKey('android-home-search'),
          tooltip: context.tr('搜索工具、草稿或控制点'),
          onPressed: () {
            SurveyHaptics.selection(context);
            showCommandPalette(context);
          },
          icon: const OutlineSymbol(Icons.search),
        ),
        IconButton(
          key: const ValueKey('android-home-import'),
          tooltip: context.tr('数据导入'),
          onPressed: () {
            SurveyHaptics.selection(context);
            showSmartImportFlow(context);
          },
          icon: const OutlineSymbol(Icons.file_upload_outlined),
        ),
        if (widget.onLivePlot != null)
          IconButton(
            key: const ValueKey('workspace-liveplot-toggle'),
            tooltip: 'LivePlot',
            onPressed: () {
              SurveyHaptics.selection(context);
              widget.onLivePlot!();
            },
            icon: const OutlineSymbol(Icons.polyline_outlined),
          ),
        if (!dockedSidebar)
          IconButton(
            tooltip: context.tr('设置'),
            onPressed: () {
              SurveyHaptics.selection(context);
              widget.onOpenSettings();
            },
            icon: const OutlineSymbol(Icons.more_horiz),
          ),
      ],
      contentSliver: (width) => SliverMainAxisGroup(
        slivers: [
          if (_allToolsExpanded)
            buildHomeAllToolsSliver(
              context,
              width: width,
              selectedGroup: _selectedToolGroup,
              settings: settings,
            ),
          if (recentDraftIds.isNotEmpty)
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: Insets.l),
                  const SectionHeader(title: '最近草稿与手簿'),
                  const SizedBox(height: Insets.xs),
                  SurfaceCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var i = 0; i < recentDraftIds.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 0.5,
                              thickness: 0.5,
                              indent: 16,
                              endIndent: 16,
                              color:
                                  scheme.outlineVariant.withValues(alpha: 0.35),
                            ),
                          Builder(builder: (context) {
                            final id = recentDraftIds.elementAt(i);
                            final savedAt = drafts?.savedAt(id);
                            final t = toolById(id.split('/').first);
                            return ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 2,
                              ),
                              leading: Icon(
                                t?.icon ?? Icons.description_outlined,
                                size: 18,
                                color: scheme.onSurfaceVariant,
                              ),
                              title: Text(
                                draftTitle(context, drafts, id),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              trailing: Text(
                                formatRelativeDraftTime(context, savedAt),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              onTap: () => openWorkspaceDraft(context, id),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      children: [
        // Hero 继续上次主卡（零重复、单步进入）
        SurfaceCard(
          key: const ValueKey('home-resume'),
          padding: const EdgeInsets.all(16),
          onTap: () => draftId == null
              ? showWorkspaceCreate(context)
              : openWorkspaceDraft(context, draftId),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                alignment: Alignment.center,
                child: Icon(
                  draftTool?.icon ?? Icons.add_rounded,
                  size: 21,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              context.tr('继续上次'),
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
                        if (saved != null) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              formatRelativeDraftTime(context, saved),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      draftId == null
                          ? context.tr('暂无最近草稿')
                          : draftTitle(context, drafts, draftId),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      station != null
                          ? context.tr('最近测站 {station}', {'station': station})
                          : context.tr(
                              draftId == null ? '点击快速新建测量手簿' : '点击继续上次外业手簿',
                            ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.arrow_forward_rounded,
                  size: 18,
                  color: scheme.onPrimary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Insets.l),
        // 已置顶 · 高频直达（四宫格，同步工具库 ★）
        Row(
          children: [
            Expanded(
              child: Text(
                context.tr('已置顶 · 高频直达'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              key: const ValueKey('home-tool-library'),
              onPressed: () {
                SurveyHaptics.selection(context);
                widget.onNavigate(3);
              },
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                context.tr('全部 {count} 项 ›', {'count': kTools.length}),
                style: TextStyle(fontSize: 12, color: scheme.primary),
              ),
            ),
          ],
        ),
        const SizedBox(height: Insets.s),
        LayoutBuilder(
          builder: (context, bounds) {
            final cols = bounds.maxWidth >= 660 ? 4 : 2;
            final rows = <Widget>[];
            for (var i = 0; i < quickTools.length; i += cols) {
              final slice = quickTools.sublist(
                i,
                (i + cols).clamp(0, quickTools.length),
              );
              rows.add(
                Padding(
                  padding: EdgeInsets.only(
                    bottom: i + cols < quickTools.length ? 10 : 0,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var c = 0; c < cols; c++) ...[
                        if (c > 0) const SizedBox(width: 10),
                        Expanded(
                          child: c < slice.length
                              ? _HomeQuickCard(
                                  key: slice[c].id == 'elevation_calc'
                                      ? const ValueKey('home-elevation-calc')
                                      : ValueKey('home-tool-${slice[c].id}'),
                                  tool: slice[c],
                                  accent: i == 0 && c == 0,
                                  pinned: pinnedIds.contains(slice[c].id),
                                  onTap: () => openTool(context, slice[c]),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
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
        const SizedBox(height: Insets.l),
        HomeAllToolsControls(
          expanded: _allToolsExpanded,
          selectedGroup: _selectedToolGroup,
          onToggleExpanded: () =>
              setState(() => _allToolsExpanded = !_allToolsExpanded),
          onSelectGroup: (group) => setState(() => _selectedToolGroup = group),
        ),
      ],
    );
  }
}

class _HomeQuickCard extends StatelessWidget {
  const _HomeQuickCard({
    super.key,
    required this.tool,
    required this.accent,
    required this.pinned,
    required this.onTap,
  });

  final ToolDef tool;
  final bool accent;
  final bool pinned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.all(13),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 96),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: accent
                        ? scheme.primary.withValues(alpha: 0.14)
                        : scheme.surfaceContainerHighest.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    tool.icon,
                    size: 17,
                    color: accent ? scheme.primary : scheme.onSurface,
                  ),
                ),
                const Spacer(),
                if (pinned)
                  Icon(
                    Icons.push_pin_outlined,
                    size: 13,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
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
            Text(
              context.tr(tool.subtitle),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.3,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
