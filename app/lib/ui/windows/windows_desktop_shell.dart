import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_info.dart';
import '../../export/export_service.dart';
import '../../l10n/survey_strings.dart';
import '../../nav/tools.dart';
import '../../state/control_points.dart';
import '../../state/drafts.dart';
import '../../state/live_plot_controller.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../pages/tools_page.dart';
import '../tool_router.dart';
import '../widgets/command_palette.dart';
import '../widgets/home_all_tools_section.dart';
import '../widgets/page_actions.dart';
import '../widgets/smart_import.dart';
import '../widgets/survey_export_header_modal.dart';
import '../widgets/widgets.dart';
import '../widgets/workspace_commands.dart';
import 'windows_desktop_environment.dart';
import 'windows_caption.dart';
import 'windows_desktop_scope.dart';
import 'windows_release_check.dart';
import 'windows_settings_dialog.dart';

typedef _Destination = ({String name, Object? argument, WidgetBuilder builder});

class WindowsDesktopShell extends StatefulWidget {
  const WindowsDesktopShell(
      {this.fetchRelease = fetchWindowsRelease, super.key});

  final Future<WindowsRelease> Function() fetchRelease;

  @override
  State<WindowsDesktopShell> createState() => _WindowsDesktopShellState();
}

class _WindowsDesktopShellState extends State<WindowsDesktopShell> {
  late final List<_Destination> _history = [
    (name: 'home', argument: null, builder: _home),
  ];
  final _commands = ValueNotifier(const WindowsPageCommands());
  final _keyboardFocus = FocusNode();
  final _workScroll = ScrollController();
  final _sidebarScroll = ScrollController();
  int _index = 0;
  int _visit = 0;
  bool _dragging = false;
  bool _overDivider = false;
  bool _rightDragging = false;
  bool _overRightDivider = false;
  bool _checkingUpdate = false;
  bool _settingsOpen = false;
  bool _plotModalOpen = false;
  DateTime? _savedAt;
  DraftStore? _observedDrafts;

  _Destination get _active => _history[_index];
  bool get _canBack => _index > 0;
  bool get _canForward => _index + 1 < _history.length;
  String? get _draftId => _commands.value.draftId;

  void _go(String name, Object? argument, WidgetBuilder builder) {
    if (_active.name == name && _active.argument == argument) return;
    _history.removeRange(_index + 1, _history.length);
    _history.add((name: name, argument: argument, builder: builder));
    _jump(_history.length - 1);
  }

  void _jump(int index) {
    if (index < 0 || index >= _history.length || index == _index) return;
    _keyboardFocus.requestFocus();
    if (_workScroll.hasClients) _workScroll.jumpTo(0);
    unawaited(DraftScope.read(context).flushAll());
    setState(() {
      _index = index;
      _visit++;
      _commands.value = const WindowsPageCommands();
      _savedAt = null;
    });
    final id = _active.name.split('/').elementAtOrNull(1);
    if (toolById(id ?? '') != null) {
      final draft = _active.argument;
      unawaited(SettingsScope.read(context).setLastTool(id!,
          draftId: draft is String && draft.startsWith('$id/') ? draft : null));
      LivePlotScope.maybeRead(context)?.activateRecentForTool(id);
    }
  }

  void _draftSaved() {
    final id = _draftId;
    if (id == null || !mounted) return;
    final saved = _observedDrafts?.savedAt(id);
    if (saved == null || saved == _savedAt) return;
    _savedAt = saved;
    // 标题旁已内联展示「已保存 HH:mm」，日常录入自动保存静默更新，不弹右下角浮层遮挡成果表。
  }

  void _rememberCurrentSave() {
    final id = _draftId;
    _savedAt = id == null ? null : _observedDrafts?.savedAt(id);
  }

  @override
  void initState() {
    super.initState();
    _commands.addListener(_rememberCurrentSave);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = DraftScope.read(context);
    if (identical(_observedDrafts, next)) return;
    _observedDrafts?.removeListener(_draftSaved);
    _observedDrafts = next..addListener(_draftSaved);
  }

  @override
  void dispose() {
    _keyboardFocus.dispose();
    _workScroll.dispose();
    _sidebarScroll.dispose();
    _observedDrafts?.removeListener(_draftSaved);
    _commands.dispose();
    super.dispose();
  }

  void _goHome() => _go('home', null, _home);
  void _goTools() => _go('library', null, (_) => const ToolsPage());

  Future<void> _openSettings(
      BuildContext workspace, WindowsDesktopPreferences prefs) async {
    if (_settingsOpen) return;
    setState(() => _settingsOpen = true);
    try {
      final draftId = _draftId;
      await showWindowsSettingsDialog(
        workspace,
        preferences: prefs,
        onCheckUpdates: () => unawaited(_checkForUpdates()),
        activeDraftId: draftId,
        onSaveSnapshot: draftId == null
            ? null
            : () => PageActions.runSaveSnapshot(workspace, pageId: draftId),
        onDiffSnapshot: draftId == null
            ? null
            : () => PageActions.runSnapshotDiff(workspace, pageId: draftId),
      );
    } finally {
      if (mounted) setState(() => _settingsOpen = false);
    }
  }

  Widget _workPage() {
    final rawPage = WindowsPageCommandScope(
      key: ValueKey(_visit),
      commands: _commands,
      child: Builder(builder: _active.builder),
    );
    // 桌面端切换工具/首页/前进后退时采用单子组件轻量入场过渡，不并存旧页避免重复 Key 或焦点串跳。
    final page = _visit == 0
        ? rawPage
        : _SubtlePageEntrance(
            key: ValueKey('windows-page-enter-$_visit'),
            child: rawPage,
          );
    if (_active.name == 'home') return page;
    // Preserve form widths at 140% in a minimum-width window.
    // The work area scrolls horizontally while the menu bars stay anchored.
    return LayoutBuilder(builder: (context, bounds) {
      final minimum =
          460 * WindowsDesktopEnvironmentScope.read(context)!.preferences.scale;
      final scrollable = bounds.maxWidth < minimum;
      return Scrollbar(
        controller: _workScroll,
        thumbVisibility: scrollable,
        scrollbarOrientation: ScrollbarOrientation.bottom,
        child: SingleChildScrollView(
          controller: _workScroll,
          scrollDirection: Axis.horizontal,
          physics: scrollable
              ? const ClampingScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          child: SizedBox(
            width: scrollable ? minimum : bounds.maxWidth,
            height: bounds.maxHeight,
            child: page,
          ),
        ),
      );
    });
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    _checkingUpdate = true;
    try {
      final release = await widget.fetchRelease();
      if (!mounted) return;
      if (!isNewerWindowsRelease(release.tag, kAppVersion)) {
        SurveyToast.info(context, '已是最新版本');
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(dialog.tr('有新版本 {version}', {'version': release.tag})),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(child: Text(release.notes.trim())),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const LocalText('关闭')),
            FilledButton(
              onPressed: () async {
                try {
                  final result = await Process.run(
                      'explorer.exe', [release.downloadPage.toString()]);
                  // Explorer may return 1 after handing the URL to the browser.
                  if (result.exitCode > 1 && dialog.mounted) {
                    SurveyToast.error(dialog, '无法打开下载页面');
                  }
                } on ProcessException {
                  if (dialog.mounted) SurveyToast.error(dialog, '无法打开下载页面');
                }
              },
              child: const LocalText('打开下载页面'),
            ),
          ],
        ),
      );
    } on Exception {
      if (mounted) SurveyToast.info(context, '当前离线，无法检查更新');
    } finally {
      _checkingUpdate = false;
    }
  }

  PopupMenuItem<T> _item<T>(T value, String label, [String? shortcut]) =>
      PopupMenuItem<T>(
        value: value,
        height: 34,
        child: Row(children: [
          Expanded(
              child: LocalText(label, style: const TextStyle(fontSize: 13))),
          if (shortcut != null) ...[
            const SizedBox(width: 12),
            Text(shortcut, style: Theme.of(context).textTheme.labelSmall),
          ],
        ]),
      );

  Widget _icon(String label, Widget glyph, VoidCallback? action,
      {Key? key, String? shortcut}) {
    final tip = context.tr(label);
    return Tooltip(
      message: shortcut == null ? tip : '$tip  $shortcut',
      child: Semantics(
        button: true,
        enabled: action != null,
        child: IconButton(
          key: key,
          onPressed: action,
          icon: glyph,
          iconSize: 16,
          style: IconButton.styleFrom(
            fixedSize: const Size(30, 28),
            minimumSize: const Size(30, 28),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _search(
    BuildContext workspace, {
    CommandPaletteScope scope = CommandPaletteScope.all,
  }) =>
      showCommandPalette(workspace, initialScope: scope);

  String _breadcrumbTitle(BuildContext context, DraftStore drafts) {
    if (_active.name == 'home') return context.tr('首页工作台');
    if (_active.name == 'library') return context.tr('工具库');
    if (_active.argument case final String draftId
        when drafts.recentIds.contains(draftId)) {
      return draftTitle(context, drafts, draftId);
    }
    final id = _active.name.split('/').elementAtOrNull(1);
    final tool = toolById(id);
    return tool == null ? context.tr('工作区') : context.tr(tool.title);
  }

  /// 共用左右栏宽度与停靠预算计算，确保顶栏开关状态与主体布局 100% 同步。
  ({
    double leftWidth,
    bool leftShown,
    double rightBudget,
    bool canDockRight,
    double rightMax,
    double rightWidth,
  }) _resolvePaneBudget(double maxWidth, WindowsDesktopPreferences prefs) {
    final leftWidth = (prefs.width * prefs.scale).clamp(
      0.0,
      (maxWidth - 270).clamp(0.0, 360 * prefs.scale),
    );
    final leftShown = !prefs.collapsed && leftWidth >= 200 * prefs.scale;
    final rightMin = 240 * prefs.scale;
    final rightBudget =
        maxWidth - (leftShown ? leftWidth : 0) - 360 * prefs.scale;
    final canDockRight = rightBudget >= rightMin;
    final rightMax = rightBudget.clamp(rightMin, 460 * prefs.scale);
    final rightWidth =
        (prefs.rightWidth * prefs.scale).clamp(rightMin, rightMax);
    return (
      leftWidth: leftWidth,
      leftShown: leftShown,
      rightBudget: rightBudget,
      canDockRight: canDockRight,
      rightMax: rightMax,
      rightWidth: rightWidth,
    );
  }

  Future<void> _openWorkspacePlotModal(BuildContext workspace) async {
    if (_plotModalOpen) return;
    _plotModalOpen = true;
    try {
      await showWorkspacePlot(workspace);
    } finally {
      _plotModalOpen = false;
    }
  }

  /// 反重力风格单行 44px 统一扁平顶栏：取消横穿侧边栏的底分割线，常态无边框扁平按钮，面包屑左对齐右侧工作区画布。
  Widget _topBars(
      BuildContext workspace, WindowsDesktopPreferences prefs, Color line) {
    Widget icon(IconData glyph) => Icon(glyph, size: 16);
    final drafts = DraftScope.of(context);
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (context, barBounds) {
        final panes = _resolvePaneBudget(barBounds.maxWidth, prefs);
        final sbWidth = panes.leftWidth;
        final sbShown = panes.leftShown;
        final rightShown = prefs.rightOpen && panes.canDockRight;

        return ValueListenableBuilder(
          valueListenable: _commands,
          builder: (context, commands, _) {
            final exportFormats = [
              for (final format in ExportFormat.values)
                if (commands.exporters.containsKey(format) &&
                    (format != ExportFormat.dxf ||
                        (commands.supportsDxf?.call() ?? true)))
                  format,
            ];
            final canExport = exportFormats.isNotEmpty;

            return WindowsCaption(
              key: const ValueKey('windows-primary-menu'),
              height: 44,
              menu: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints:
                          BoxConstraints(minWidth: sbShown ? sbWidth + 3 : 0),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // 左上角 [真实 Survey GT 标尺 K 应用图标 ▾] 常态无边框扁平主菜单
                            PopupMenuButton<String>(
                              key: const ValueKey('windows-app-menu'),
                              tooltip: context.tr('文件、视图与版本'),
                              position: PopupMenuPosition.under,
                              itemBuilder: (_) => [
                                _item('new', '新建测量'),
                                const PopupMenuDivider(height: 8),
                                _item('zoom_in', '放大', 'Ctrl+='),
                                _item('zoom_out', '缩小', 'Ctrl+-'),
                                _item('zoom_reset', '重置缩放', 'Ctrl+0'),
                                const PopupMenuDivider(height: 8),
                                PopupMenuItem<String>(
                                  enabled: false,
                                  height: 30,
                                  child: Text(
                                    '${context.tr('版本')} $kAppVersion',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontFamily: kSurveyMono,
                                    ),
                                  ),
                                ),
                                _item('update', '检查更新'),
                              ],
                              onSelected: (action) {
                                switch (action) {
                                  case 'new':
                                    showWorkspaceCreate(workspace);
                                  case 'zoom_in':
                                    prefs.setScale(prefs.scale + .1);
                                  case 'zoom_out':
                                    prefs.setScale(prefs.scale - .1);
                                  case 'zoom_reset':
                                    prefs.setScale(1);
                                  case 'update':
                                    unawaited(_checkForUpdates());
                                }
                              },
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                height: 30,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                                margin: const EdgeInsets.only(right: 2),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const _SurveyAppIcon(size: 18),
                                    const SizedBox(width: 3),
                                    Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      size: 14,
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            _icon(
                              prefs.collapsed ? '展开侧边栏' : '收起侧边栏',
                              icon(Icons.vertical_split_outlined),
                              prefs.toggleSidebar,
                              key: const ValueKey('windows-sidebar-toggle'),
                            ),
                            _icon(
                              '后退',
                              icon(Icons.arrow_back_rounded),
                              _canBack ? () => _jump(_index - 1) : null,
                              key: const ValueKey('windows-back'),
                              shortcut: 'Ctrl+[',
                            ),
                            _icon(
                              '前进',
                              icon(Icons.arrow_forward_rounded),
                              _canForward ? () => _jump(_index + 1) : null,
                              key: const ValueKey('windows-forward'),
                              shortcut: 'Ctrl+]',
                            ),
                            _icon(
                              '搜索',
                              icon(Icons.search_rounded),
                              () => _search(workspace),
                              key: const ValueKey('windows-search'),
                              shortcut: 'Ctrl+K',
                            ),
                            if (!sbShown)
                              Container(
                                width: 1,
                                height: 15,
                                margin:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                color: line,
                              ),
                          ],
                        ),
                      ),
                    ),
                    // 面包屑：左对齐右侧主工作区画布，点击 Survey GT 回首页
                    InkWell(
                      key: const ValueKey('windows-home'),
                      borderRadius: BorderRadius.circular(6),
                      onTap: _goHome,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 4),
                        child: Text(
                          kAppName,
                          style: TextStyle(
                            fontSize: 13,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        '/',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: theme.colorScheme.onSurfaceVariant
                              .withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 280),
                        child: Text(
                          _breadcrumbTitle(context, drafts),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              trailing: Builder(
                builder: (context) {
                  final compactActions = MediaQuery.sizeOf(context).width < 680;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 顶栏并排无边框扁平「导入」「导出」按钮，免去二级菜单翻找
                      Tooltip(
                        message: context.tr('智能导入手簿'),
                        child: InkWell(
                          key: const ValueKey('windows-menu-导入'),
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => showSmartImportFlow(
                            workspace,
                            targetPageId: commands.draftId,
                          ),
                          child: Container(
                            height: 30,
                            padding: EdgeInsets.symmetric(
                              horizontal: compactActions ? 7 : 9,
                            ),
                            margin: const EdgeInsets.only(right: 2),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.file_upload_outlined,
                                  size: 14,
                                  color: theme.colorScheme.onSurface
                                      .withValues(alpha: 0.86),
                                ),
                                if (!compactActions) ...[
                                  const SizedBox(width: 5),
                                  LocalText(
                                    '导入',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: theme.colorScheme.onSurface
                                          .withValues(alpha: 0.9),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      PopupMenuButton<Object>(
                        key: const ValueKey('windows-menu-导出'),
                        tooltip: context.tr('导出成果'),
                        enabled: canExport,
                        position: PopupMenuPosition.under,
                        borderRadius: BorderRadius.circular(6),
                        itemBuilder: (_) => [
                          _item(kExportHeaderMenuValue, '工程表头设置（可选）'),
                          const PopupMenuDivider(height: 8),
                          for (final format in exportFormats)
                            _item(
                              format,
                              format == ExportFormat.dxf
                                  ? '导出为标准 DXF'
                                  : format.label,
                            ),
                        ],
                        onSelected: (value) {
                          if (value == kExportHeaderMenuValue) {
                            showSurveyExportHeaderModal(
                              workspace,
                              exporters: commands.exporters,
                            );
                          } else if (value is ExportFormat) {
                            commands.exporters[value]?.call();
                          }
                        },
                        child: Opacity(
                          opacity: canExport ? 1.0 : 0.38,
                          child: Container(
                            height: 30,
                            padding: EdgeInsets.symmetric(
                              horizontal: compactActions ? 7 : 9,
                            ),
                            margin: const EdgeInsets.only(right: 2),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.ios_share_rounded,
                                  size: 14,
                                  color: theme.colorScheme.onSurface
                                      .withValues(alpha: 0.86),
                                ),
                                if (!compactActions) ...[
                                  const SizedBox(width: 5),
                                  LocalText(
                                    '导出',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: theme.colorScheme.onSurface
                                          .withValues(alpha: 0.9),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      // 扁平无边框右侧手风琴侧边栏开关（与左侧栏图标完全对称，彻底移除冗余 ⋮ 菜单）
                      Tooltip(
                        message: context.tr(
                          panes.canDockRight
                              ? (rightShown ? '收起右侧边栏' : '展开右侧边栏')
                              : '实时坐标图',
                        ),
                        child: Semantics(
                          button: true,
                          selected: rightShown,
                          child: IconButton(
                            key: const ValueKey('windows-liveplot-toggle'),
                            onPressed: () {
                              if (panes.canDockRight) {
                                unawaited(prefs.toggleRightSidebar());
                              } else {
                                unawaited(_openWorkspacePlotModal(workspace));
                              }
                            },
                            icon: icon(Icons.view_sidebar_outlined),
                            iconSize: 16,
                            style: IconButton.styleFrom(
                              fixedSize: const Size(30, 28),
                              minimumSize: const Size(30, 28),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              backgroundColor: rightShown
                                  ? theme.colorScheme.onSurface.withValues(
                                      alpha: theme.brightness == Brightness.dark
                                          ? 0.11
                                          : 0.08,
                                    )
                                  : Colors.transparent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 15,
                        margin: const EdgeInsets.symmetric(horizontal: 5),
                        color: line,
                      ),
                ],
              );
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _home(BuildContext context) => ListenableBuilder(
        listenable: SettingsScope.of(context).toolUsage,
        builder: (context, _) => _homeContent(context),
      );

  Widget _homeContent(BuildContext context) {
    final drafts = DraftScope.of(context);
    final settings = SettingsScope.of(context);
    final recent = drafts.recentIds.firstOrNull;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final starColor = IosColors.orange(theme.brightness);

    // 去重四宫格高频直达：实时同步工具库 ★ 置顶，不足 4 项按使用频率补足。
    final pinnedList = <ToolDef>[
      for (final id in settings.pinnedTools)
        if (toolById(id) case final tool?) tool,
    ];
    final pinnedSet = pinnedList.map((t) => t.id).toSet();
    final fallback = kTools.where((t) => !pinnedSet.contains(t.id)).toList()
      ..sort((a, b) =>
          settings.toolUsageCount(b.id) - settings.toolUsageCount(a.id));
    final quickTools = <ToolDef>[...pinnedList, ...fallback].take(4).toList();

    return LayoutBuilder(
      builder: (context, bounds) => SingleChildScrollView(
        padding:
            EdgeInsets.fromLTRB(28, bounds.maxHeight > 580 ? 44 : 24, 28, 28),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Text(
                        kAppName,
                        style: theme.textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _search(context),
                            icon: const Icon(Icons.search_rounded, size: 16),
                            label: const LocalText('搜工具/点库'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => showSmartImportFlow(context),
                            icon: const Icon(Icons.file_upload_outlined,
                                size: 16),
                            label: const LocalText('导入'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                // 继续上次 Hero 主卡
                SurfaceCard(
                  padding: const EdgeInsets.all(16),
                  onTap: () => recent == null
                      ? showWorkspaceCreate(context)
                      : openWorkspaceDraft(context, recent),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color:
                                        colors.primary.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    context.tr('继续上次'),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: colors.primary,
                                    ),
                                  ),
                                ),
                                if (recent != null) ...[
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      formatRelativeDraftTime(
                                          context, drafts.savedAt(recent)),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              recent == null
                                  ? context.tr('新建测量任务')
                                  : draftTitle(context, drafts, recent),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              context.tr(recent == null
                                  ? '选择测量工具或导入手簿开始计算'
                                  : '点击继续上次自动保存的手簿草稿'),
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Icon(Icons.arrow_forward_rounded,
                            size: 18, color: colors.onPrimary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        context.tr('已置顶 · 高频直达'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      TextButton(
                        onPressed: _goTools,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          context.tr('管理置顶 / 全部 {count} 项 ›',
                              {'count': kTools.length}),
                          style: TextStyle(fontSize: 12, color: colors.primary),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, gridBounds) {
                    final cols = gridBounds.maxWidth >= 560 ? 4 : 2;
                    final rows = <Widget>[];
                    for (var r = 0; r < quickTools.length; r += cols) {
                      final slice = quickTools.sublist(
                        r,
                        (r + cols).clamp(0, quickTools.length),
                      );
                      rows.add(
                        Padding(
                          padding: EdgeInsets.only(
                            bottom: r + cols < quickTools.length ? 10 : 0,
                          ),
                          child: IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (var c = 0; c < cols; c++) ...[
                                  if (c > 0) const SizedBox(width: 10),
                                  Expanded(
                                    child: c < slice.length
                                        ? SurfaceCard(
                                            key: slice[c].id == 'elevation_calc'
                                                ? const ValueKey(
                                                    'windows-home-elevation-calc')
                                                : ValueKey(
                                                    'windows-home-${slice[c].id}'),
                                            padding: const EdgeInsets.all(14),
                                            onTap: () =>
                                                openTool(context, slice[c]),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Container(
                                                      width: 32,
                                                      height: 32,
                                                      decoration: BoxDecoration(
                                                        color: r == 0 && c == 0
                                                            ? colors.primary
                                                                .withValues(
                                                                    alpha: 0.14)
                                                            : colors
                                                                .surfaceContainerHighest,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(8),
                                                      ),
                                                      alignment:
                                                          Alignment.center,
                                                      child: Icon(
                                                        slice[c].icon,
                                                        size: 17,
                                                        color: r == 0 && c == 0
                                                            ? colors.primary
                                                            : colors.onSurface,
                                                      ),
                                                    ),
                                                    const Spacer(),
                                                    if (pinnedSet
                                                        .contains(slice[c].id))
                                                      Icon(Icons.star_rounded,
                                                          size: 14,
                                                          color: starColor),
                                                  ],
                                                ),
                                                const SizedBox(height: 10),
                                                Text(
                                                  context.tr(slice[c].title),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 13.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                const SizedBox(height: 3),
                                                Text(
                                                  context.tr(slice[c].subtitle),
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    height: 1.35,
                                                    color:
                                                        colors.onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    return Column(children: rows);
                  },
                ),
                const SizedBox(height: 24),
                const HomeAllToolsSection(),
                if (drafts.recentIds.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Text(
                    context.tr('最近手簿草稿'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SurfaceCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var i = 0;
                            i < drafts.recentIds.take(5).length;
                            i++) ...[
                          if (i > 0)
                            Divider(
                              height: 0.5,
                              thickness: 0.5,
                              indent: 16,
                              endIndent: 16,
                              color:
                                  colors.outlineVariant.withValues(alpha: .35),
                            ),
                          Builder(builder: (context) {
                            final id = drafts.recentIds[i];
                            return ListTile(
                              dense: true,
                              title: Text(
                                draftTitle(context, drafts, id),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13.5),
                              ),
                              trailing: Text(
                                formatRelativeDraftTime(
                                    context, drafts.savedAt(id)),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: colors.onSurfaceVariant,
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 反重力极简左侧栏：顶部固定导航 + 已置顶工具 + 最近手簿草稿（严格单选高亮、深灰细描边胶囊）+ 底部设置。
  Widget _sidebar(
      BuildContext context, Color line, WindowsDesktopPreferences prefs) {
    final store = DraftScope.of(context);
    final settings = SettingsScope.of(context);
    final points = ControlPointScope.maybeOf(context);
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final activeFill = dark ? const Color(0xFF1C1D20) : Colors.white;
    final activeBorder = dark
        ? Colors.white.withValues(alpha: 0.09)
        : const Color(0xFFD5D8DF);
    final activeText =
        dark ? const Color(0xFFF4F5F7) : const Color(0xFF101828);
    final mutedText = theme.colorScheme.onSurfaceVariant;

    // 严格单选高亮规则：打开具体已保存草稿时仅高亮草稿行，不与上方置顶工具重复高亮。
    final draftActive = _active.argument is String &&
        store.recentIds.contains(_active.argument);

    final pinnedTools = <ToolDef>[
      for (final id in settings.pinnedTools)
        if (toolById(id) case final tool?) tool,
    ];

    Widget navRow({
      required String label,
      IconData? iconData,
      required VoidCallback onTap,
      bool selected = false,
      bool localize = true,
      String? trailingText,
      Key? key,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: key,
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 110),
              curve: Motion.ease,
              height: 33,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: selected ? activeFill : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: selected ? activeBorder : Colors.transparent,
                  width: 0.85,
                ),
              ),
              child: Row(
                children: [
                  if (iconData != null) ...[
                    Icon(
                      iconData,
                      size: 15,
                      color: selected ? activeText : mutedText,
                    ),
                    const SizedBox(width: 9),
                  ],
                  Expanded(
                    child: Text(
                      localize ? context.tr(label) : label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.8,
                        fontWeight:
                            selected ? FontWeight.w500 : FontWeight.w400,
                        color: selected ? activeText : mutedText,
                      ),
                    ),
                  ),
                  if (trailingText != null && trailingText.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      trailingText,
                      style: TextStyle(
                        fontFamily: kSurveyMono,
                        fontSize: 11,
                        color: mutedText.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      key: const ValueKey('windows-sidebar'),
      padding: const EdgeInsets.fromLTRB(9, 8, 7, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('windows-new-measurement'),
            onPressed: () => showWorkspaceCreate(context),
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              backgroundColor:
                  dark ? const Color(0xFF1B1C20) : Colors.white,
              side: BorderSide(color: line),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size.fromHeight(35),
            ),
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const LocalText('新建测量',
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _SoftAutoHideScrollbar(
              controller: _sidebarScroll,
              child: ListView(
                controller: _sidebarScroll,
                padding: const EdgeInsets.fromLTRB(0, 0, 10, 12),
                children: [
                  navRow(
                    key: const ValueKey('windows-nav-home'),
                    label: '首页工作台',
                    iconData: Icons.home_outlined,
                    selected: _active.name == 'home',
                    onTap: _goHome,
                  ),
                  navRow(
                    key: const ValueKey('windows-nav-library'),
                    label: '工具库',
                    iconData: Icons.grid_view_outlined,
                    selected: _active.name == 'library',
                    trailingText: '${kTools.length}',
                    onTap: _goTools,
                  ),
                  if (toolById('control_points') case final cpTool?)
                    navRow(
                      key: const ValueKey('windows-nav-control-points'),
                      label: '控制点库',
                      iconData: Icons.adjust_outlined,
                      selected: !draftActive &&
                          _active.name == 'tool/control_points',
                      trailingText:
                          points == null ? null : '${points.points.length}',
                      onTap: () => openTool(context, cpTool),
                    ),
                  // Section 1: 已置顶工具（悬停显露管理入口）
                  _HoverSectionHeader(
                    title: context.tr('已置顶工具'),
                    actionTooltip: context.tr('在工具库管理置顶'),
                    actionIcon: Icons.tune_rounded,
                    onAction: _goTools,
                  ),
                  if (pinnedTools.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 2, 8, 6),
                      child: Text(
                        context.tr('在工具库点亮星标即可置顶'),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: mutedText.withValues(alpha: 0.7),
                        ),
                      ),
                    )
                  else
                    for (final tool in pinnedTools)
                      navRow(
                        key: ValueKey('windows-tool-${tool.id}'),
                        label: tool.title,
                        iconData: tool.icon,
                        selected:
                            !draftActive && _active.name == 'tool/${tool.id}',
                        onTap: () => openTool(context, tool),
                      ),
                  // Section 2: 最近手簿草稿（带相对时间，悬停显露 + 新建）
                  _HoverSectionHeader(
                    title: context.tr('最近手簿草稿'),
                    actionTooltip: context.tr('新建测量'),
                    actionIcon: Icons.add_rounded,
                    onAction: () => showWorkspaceCreate(context),
                  ),
                  if (store.recentIds.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 2, 8, 6),
                      child: Text(
                        context.tr('暂无已保存草稿'),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: mutedText.withValues(alpha: 0.7),
                        ),
                      ),
                    )
                  else
                    for (final id in store.recentIds)
                      navRow(
                        key: ValueKey('windows-draft-$id'),
                        label: draftTitle(context, store, id),
                        selected: draftActive && _active.argument == id,
                        localize: false,
                        trailingText:
                            formatRelativeDraftTime(context, store.savedAt(id)),
                        onTap: () => openWorkspaceDraft(context, id),
                      ),
                ],
              ),
            ),
          ),
          Divider(height: 8, color: line),
          navRow(
            key: const ValueKey('windows-settings'),
            label: '设置',
            iconData: Icons.settings_outlined,
            selected: _settingsOpen,
            onTap: () => _openSettings(context, prefs),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = WindowsDesktopEnvironmentScope.read(context)!.preferences;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final frame = Color(dark ? 0xFF141517 : 0xFFF1F2F4);
    final canvas = Color(dark ? 0xFF0B0C0E : 0xFFFAFAFB);
    final line = Color(dark ? 0xFF2B2C30 : 0xFFDADCE1);
    return WindowsNavigationScope(
      open: _go,
      child: Builder(
          builder: (workspace) => CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.bracketLeft,
                      control: true): () => _jump(_index - 1),
                  const SingleActivator(LogicalKeyboardKey.bracketRight,
                      control: true): () => _jump(_index + 1),
                  const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                      () => _search(workspace),
                  const SingleActivator(LogicalKeyboardKey.equal,
                      control: true): () => prefs.setScale(prefs.scale + .1),
                  const SingleActivator(LogicalKeyboardKey.minus,
                      control: true): () => prefs.setScale(prefs.scale - .1),
                  const SingleActivator(LogicalKeyboardKey.digit0,
                      control: true): () => prefs.setScale(1),
                  const SingleActivator(LogicalKeyboardKey.comma,
                      control: true): () => _openSettings(workspace, prefs),
                },
                child: Focus(
                  focusNode: _keyboardFocus,
                  autofocus: true,
                  child: ListenableBuilder(
                    listenable: prefs,
                    builder: (context, _) => Material(
                      color: frame,
                      child: SafeArea(
                        child: Column(
                          children: [
                            SkipFocusTraversal(
                                child: _topBars(workspace, prefs, line)),
                            Expanded(
                              child: LayoutBuilder(builder: (context, bounds) {
                                final panes = _resolvePaneBudget(
                                  bounds.maxWidth,
                                  prefs,
                                );
                                final width = panes.leftWidth;
                                final shown = panes.leftShown;
                                final rightShown =
                                    prefs.rightOpen && panes.canDockRight;
                                final rightMax = panes.rightMax;
                                final rightWidth = panes.rightWidth;
                                if (!rightShown &&
                                    (_overRightDivider || _rightDragging)) {
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    if (!mounted) return;
                                    if (_overRightDivider || _rightDragging) {
                                      setState(() {
                                        _overRightDivider = false;
                                        _rightDragging = false;
                                      });
                                    }
                                  });
                                }
                                final controlPointsTool =
                                    toolById('control_points');
                                final reduceMotion =
                                    MediaQuery.disableAnimationsOf(context);
                                final seamActiveColor = dark
                                    ? Colors.white.withValues(
                                        alpha: _rightDragging ? 0.42 : 0.28,
                                      )
                                    : Colors.black.withValues(
                                        alpha: _rightDragging ? 0.30 : 0.18,
                                      );
                                return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      AnimatedContainer(
                                        duration: _dragging || reduceMotion
                                            ? Duration.zero
                                            : Motion.base,
                                        curve: Motion.spring,
                                        width: shown ? width : 0,
                                        clipBehavior: Clip.hardEdge,
                                        decoration: const BoxDecoration(),
                                        child: shown || prefs.collapsed
                                            ? OverflowBox(
                                                alignment: Alignment.centerLeft,
                                                minWidth: width,
                                                maxWidth: width,
                                                child: SkipFocusTraversal(
                                                  child: ExcludeFocus(
                                                    excluding: !shown,
                                                    child: ExcludeSemantics(
                                                      excluding: !shown,
                                                      child: _sidebar(workspace,
                                                          line, prefs),
                                                    ),
                                                  ),
                                                ),
                                              )
                                            : null,
                                      ),
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              3, 0, 6, 6),
                                          child: Container(
                                            key: const ValueKey(
                                                'windows-work-canvas'),
                                            clipBehavior: Clip.antiAlias,
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              color: canvas,
                                              border: Border.all(color: line),
                                            ),
                                            child: Stack(
                                              children: [
                                                Row(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment
                                                          .stretch,
                                                  children: [
                                                    Expanded(
                                                      child: Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .all(1),
                                                        child: Theme(
                                                          data: theme.copyWith(
                                                            scaffoldBackgroundColor:
                                                                canvas,
                                                          ),
                                                          child: _workPage(),
                                                        ),
                                                      ),
                                                    ),
                                                    // 反重力同款单像素极细垂直分割线（无外框、无缝隙）
                                                    if (rightShown)
                                                      AnimatedContainer(
                                                        duration: reduceMotion
                                                            ? Duration.zero
                                                            : const Duration(
                                                                milliseconds:
                                                                    120,
                                                              ),
                                                        width: 1,
                                                        color: (_overRightDivider ||
                                                                _rightDragging)
                                                            ? seamActiveColor
                                                            : line,
                                                      ),
                                                    AnimatedContainer(
                                                      duration: _rightDragging ||
                                                              reduceMotion
                                                          ? Duration.zero
                                                          : Motion.base,
                                                      curve: Motion.spring,
                                                      width: rightShown
                                                          ? rightWidth
                                                          : 0,
                                                      clipBehavior:
                                                          Clip.hardEdge,
                                                      decoration:
                                                          const BoxDecoration(),
                                                      child: rightShown
                                                          ? OverflowBox(
                                                              alignment:
                                                                  Alignment
                                                                      .centerLeft,
                                                              minWidth:
                                                                  rightWidth,
                                                              maxWidth:
                                                                  rightWidth,
                                                              child:
                                                                  SkipFocusTraversal(
                                                                child: Theme(
                                                                  data: theme
                                                                      .copyWith(
                                                                    scaffoldBackgroundColor:
                                                                        canvas,
                                                                  ),
                                                                  child:
                                                                      WorkspaceAccordionSidebar(
                                                                    key: const ValueKey(
                                                                        'windows-right-accordion-sidebar'),
                                                                    onClose: () =>
                                                                        unawaited(
                                                                      prefs.setRightSidebarOpen(
                                                                          false),
                                                                    ),
                                                                    onOpenControlPoints:
                                                                        controlPointsTool ==
                                                                                null
                                                                            ? null
                                                                            : () =>
                                                                                unawaited(
                                                                                  openTool(
                                                                                    workspace,
                                                                                    controlPointsTool,
                                                                                  ),
                                                                                ),
                                                                  ),
                                                                ),
                                                              ),
                                                            )
                                                          : null,
                                                    ),
                                                  ],
                                                ),
                                                if (rightShown)
                                                  Positioned(
                                                    right: (rightWidth - 3)
                                                        .clamp(0.0, double.infinity),
                                                    top: 0,
                                                    bottom: 0,
                                                    width: 7,
                                                    child: MouseRegion(
                                                      cursor: SystemMouseCursors
                                                          .resizeColumn,
                                                      onEnter: (_) => setState(
                                                        () => _overRightDivider =
                                                            true,
                                                      ),
                                                      onExit: (_) => setState(
                                                        () => _overRightDivider =
                                                            false,
                                                      ),
                                                      child: GestureDetector(
                                                        key: const ValueKey(
                                                            'windows-right-sidebar-resize'),
                                                        behavior: HitTestBehavior
                                                            .translucent,
                                                        onHorizontalDragStart:
                                                            (_) => setState(
                                                          () => _rightDragging =
                                                              true,
                                                        ),
                                                        onHorizontalDragUpdate:
                                                            (event) => prefs
                                                                .resizeRight(
                                                          -event.delta.dx /
                                                              prefs.scale,
                                                          maxWidth: rightMax /
                                                              prefs.scale,
                                                        ),
                                                        onHorizontalDragEnd:
                                                            (_) {
                                                          setState(
                                                            () =>
                                                                _rightDragging =
                                                                    false,
                                                          );
                                                          unawaited(prefs
                                                              .saveRightWidth());
                                                        },
                                                        onHorizontalDragCancel:
                                                            () {
                                                          setState(
                                                            () =>
                                                                _rightDragging =
                                                                    false,
                                                          );
                                                          unawaited(prefs
                                                              .saveRightWidth());
                                                        },
                                                      ),
                                                    ),
                                                  ),
                                                Positioned.fill(
                                                  child: IgnorePointer(
                                                    child: AnimatedOpacity(
                                                      opacity: shown &&
                                                              (_overDivider ||
                                                                  _dragging)
                                                          ? 1.0
                                                          : 0.0,
                                                      duration: reduceMotion
                                                          ? Duration.zero
                                                          : const Duration(
                                                              milliseconds:
                                                                  140),
                                                      child: CustomPaint(
                                                        key: const ValueKey(
                                                            'windows-canvas-left-highlight'),
                                                        painter:
                                                            _LeftEdgeHighlightPainter(
                                                          color: dark
                                                              ? Colors.white
                                                                  .withValues(
                                                                      alpha: _dragging
                                                                          ? 0.42
                                                                          : 0.28)
                                                              : Colors.black
                                                                  .withValues(
                                                                      alpha: _dragging
                                                                          ? 0.30
                                                                          : 0.18),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                if (shown)
                                                  Positioned(
                                                    left: 0,
                                                    top: 0,
                                                    bottom: 0,
                                                    width: 6,
                                                    child: MouseRegion(
                                                      cursor: SystemMouseCursors
                                                          .resizeColumn,
                                                      onEnter: (_) => setState(
                                                          () => _overDivider =
                                                              true),
                                                      onExit: (_) => setState(
                                                          () => _overDivider =
                                                              false),
                                                      child: GestureDetector(
                                                        key: const ValueKey(
                                                            'windows-sidebar-resize'),
                                                        behavior: HitTestBehavior
                                                            .translucent,
                                                        onHorizontalDragStart:
                                                            (_) => setState(() =>
                                                                _dragging = true),
                                                        onHorizontalDragUpdate:
                                                            (event) =>
                                                                prefs.resize(event
                                                                        .delta
                                                                        .dx /
                                                                    prefs.scale),
                                                        onHorizontalDragEnd: (_) {
                                                          setState(() =>
                                                              _dragging = false);
                                                          unawaited(
                                                              prefs.saveWidth());
                                                        },
                                                        onHorizontalDragCancel:
                                                            () {
                                                          setState(() =>
                                                              _dragging = false);
                                                          unawaited(
                                                              prefs.saveWidth());
                                                        },
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ]);
                              }),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              )),
    );
  }
}

/// 真实 Survey GT 水准标尺 K 矢量应用图标（高清矢量渲染，适配任意 DPI 缩放）。
class _SurveyAppIcon extends StatelessWidget {
  const _SurveyAppIcon({this.size = 18});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFF121315),
          borderRadius: BorderRadius.circular(size * 0.24),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.14),
            width: 0.7,
          ),
        ),
        child: CustomPaint(
          size: Size.square(size),
          painter: const _SurveyAppIconPainter(),
        ),
      );
}

class _SurveyAppIconPainter extends CustomPainter {
  const _SurveyAppIconPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 64.0;
    final ruler = Paint()..color = const Color(0xFFF1F3F5);
    canvas.drawRect(Rect.fromLTWH(13 * s, 10 * s, 11 * s, 44 * s), ruler);

    final tick = Paint()..color = const Color(0xFF18191C);
    for (final (y, w) in const [
      (16.0, 5.0),
      (23.0, 6.0),
      (30.0, 5.0),
      (37.0, 6.0),
      (44.0, 5.0),
    ]) {
      canvas.drawRect(Rect.fromLTWH(13 * s, y * s, w * s, 2.4 * s), tick);
    }

    final upper = Path()
      ..moveTo(24 * s, 32 * s)
      ..lineTo(39 * s, 10 * s)
      ..lineTo(51 * s, 10 * s)
      ..lineTo(51 * s, 21 * s)
      ..close();
    canvas.drawPath(upper, Paint()..color = const Color(0xFFF4CC3B));

    final lower = Path()
      ..moveTo(24 * s, 32 * s)
      ..lineTo(36 * s, 32 * s)
      ..lineTo(51 * s, 54 * s)
      ..lineTo(39 * s, 54 * s)
      ..close();
    canvas.drawPath(lower, Paint()..color = const Color(0xFFEB6C24));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 侧栏分区标题：常态安静无噪，仅鼠标悬停时轻显右侧微操作按钮（反重力截图 5）。
class _HoverSectionHeader extends StatefulWidget {
  const _HoverSectionHeader({
    required this.title,
    required this.actionTooltip,
    required this.actionIcon,
    required this.onAction,
  });

  final String title;
  final String actionTooltip;
  final IconData actionIcon;
  final VoidCallback onAction;

  @override
  State<_HoverSectionHeader> createState() => _HoverSectionHeaderState();
}

class _HoverSectionHeaderState extends State<_HoverSectionHeader> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 12, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: muted.withValues(alpha: 0.72),
                ),
              ),
            ),
            AnimatedOpacity(
              opacity: _hovered ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 120),
              child: Tooltip(
                message: widget.actionTooltip,
                child: InkWell(
                  borderRadius: BorderRadius.circular(5),
                  onTap: widget.onAction,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(widget.actionIcon, size: 14, color: muted),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LeftEdgeHighlightPainter extends CustomPainter {
  const _LeftEdgeHighlightPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.height <= 24 || size.width <= 12) return;
    const strokeWidth = 2.0;
    const half = strokeWidth / 2;
    const radius = 11.0;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = color;
    final path = Path()
      ..moveTo(radius, half)
      ..arcToPoint(
        const Offset(half, radius),
        radius: const Radius.circular(radius),
        clockwise: false,
      )
      ..lineTo(half, size.height - radius)
      ..arcToPoint(
        Offset(radius, size.height - half),
        radius: const Radius.circular(radius),
        clockwise: false,
      );
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_LeftEdgeHighlightPainter oldDelegate) =>
      color != oldDelegate.color;
}

class _SoftAutoHideScrollbar extends StatefulWidget {
  const _SoftAutoHideScrollbar({
    required this.controller,
    required this.child,
  });

  final ScrollController controller;
  final Widget child;

  @override
  State<_SoftAutoHideScrollbar> createState() => _SoftAutoHideScrollbarState();
}

class _SoftAutoHideScrollbarState extends State<_SoftAutoHideScrollbar> {
  Timer? _idleTimer;
  bool _visible = false;
  bool _hoveringRail = false;
  bool _draggingThumb = false;
  double _pixels = 0;
  double _maxExtent = 0;
  double _viewport = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncFromController);
  }

  @override
  void didUpdateWidget(_SoftAutoHideScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncFromController);
      widget.controller.addListener(_syncFromController);
    }
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    widget.controller.removeListener(_syncFromController);
    super.dispose();
  }

  void _syncFromController() {
    if (!widget.controller.hasClients || !mounted) return;
    final pos = widget.controller.position;
    if (pos.pixels != _pixels ||
        pos.maxScrollExtent != _maxExtent ||
        pos.viewportDimension != _viewport) {
      setState(() {
        _pixels = pos.pixels;
        _maxExtent = pos.maxScrollExtent;
        _viewport = pos.viewportDimension;
      });
    }
  }

  void _reveal({bool scheduleHide = true}) {
    _idleTimer?.cancel();
    if (!_visible && mounted) {
      setState(() => _visible = true);
    }
    if (scheduleHide && !_hoveringRail && !_draggingThumb) {
      _idleTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted && !_hoveringRail && !_draggingThumb) {
          setState(() => _visible = false);
        }
      });
    }
  }

  bool _onNotification(ScrollNotification notification) {
    final m = notification.metrics;
    if (m.axis != Axis.vertical) return false;
    final changed = m.pixels != _pixels ||
        m.maxScrollExtent != _maxExtent ||
        m.viewportDimension != _viewport;
    if (changed && mounted) {
      setState(() {
        _pixels = m.pixels;
        _maxExtent = m.maxScrollExtent;
        _viewport = m.viewportDimension;
      });
    }
    if (notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      _reveal();
    }
    return false;
  }

  void _dragThumbBy(double dy) {
    if (!widget.controller.hasClients || _maxExtent <= 0 || _viewport <= 0) {
      return;
    }
    final trackHeight = (_viewport - 4).clamp(1.0, double.infinity);
    final thumbHeight =
        (_viewport / (_viewport + _maxExtent) * trackHeight).clamp(24.0, trackHeight);
    final scrollableTrack = trackHeight - thumbHeight;
    if (scrollableTrack <= 0) return;
    final deltaPixels = dy / scrollableTrack * _maxExtent;
    final target = (_pixels + deltaPixels).clamp(0.0, _maxExtent);
    widget.controller.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final canScroll = _maxExtent > 0.5 && _viewport > 0;
    final showThumb = canScroll && (_visible || _hoveringRail || _draggingThumb);
    final thick = _hoveringRail || _draggingThumb;
    final pillColor = dark
        ? Colors.white.withValues(alpha: thick ? 0.34 : 0.22)
        : Colors.black.withValues(alpha: thick ? 0.28 : 0.16);

    final trackHeight = (_viewport - 4).clamp(0.0, double.infinity);
    final thumbHeight = canScroll
        ? (_viewport / (_viewport + _maxExtent) * trackHeight)
            .clamp(24.0, trackHeight)
        : 0.0;
    final maxTop = (trackHeight - thumbHeight).clamp(0.0, double.infinity);
    final thumbTop =
        canScroll ? 2.0 + (_pixels / _maxExtent).clamp(0.0, 1.0) * maxTop : 0.0;

    return MouseRegion(
      onEnter: (_) => _reveal(),
      onHover: (_) {
        if (!_visible) _reveal();
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _onNotification,
        child: Stack(
          children: [
            ScrollConfiguration(
              behavior:
                  ScrollConfiguration.of(context).copyWith(scrollbars: false),
              child: widget.child,
            ),
            if (canScroll)
              Positioned(
                top: 0,
                bottom: 0,
                right: 0,
                width: 10,
                child: MouseRegion(
                  onEnter: (_) {
                    setState(() => _hoveringRail = true);
                    _reveal(scheduleHide: false);
                  },
                  onExit: (_) {
                    setState(() => _hoveringRail = false);
                    _reveal();
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onVerticalDragStart: (_) {
                      setState(() => _draggingThumb = true);
                      _reveal(scheduleHide: false);
                    },
                    onVerticalDragUpdate: (d) => _dragThumbBy(d.delta.dy),
                    onVerticalDragEnd: (_) {
                      setState(() => _draggingThumb = false);
                      _reveal();
                    },
                    onVerticalDragCancel: () {
                      setState(() => _draggingThumb = false);
                      _reveal();
                    },
                    child: AnimatedOpacity(
                      opacity: showThumb ? 1.0 : 0.0,
                      duration: reducedMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      child: Stack(
                        children: [
                          Positioned(
                            top: thumbTop,
                            right: 1,
                            child: AnimatedContainer(
                              duration: reducedMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 120),
                              width: thick ? 6.0 : 3.5,
                              height: thumbHeight,
                              decoration: BoxDecoration(
                                color: pillColor,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SubtlePageEntrance extends StatelessWidget {
  const _SubtlePageEntrance({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) return child;
    return TweenAnimationBuilder<double>(
      duration: Motion.enter,
      curve: Motion.spring,
      tween: Tween(begin: 0.0, end: 1.0),
      child: child,
      builder: (context, t, body) => Opacity(
        opacity: (0.35 + 0.65 * t).clamp(0.0, 1.0),
        child: Transform.scale(
          scale: 0.985 + 0.015 * t,
          child: body,
        ),
      ),
    );
  }
}
