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
import '../../state/settings.dart';
import '../pages/tools_page.dart';
import '../tool_router.dart';
import '../widgets/input_focus_traversal.dart';
import '../widgets/overlays.dart';
import '../widgets/page_actions.dart';
import '../widgets/smart_import.dart';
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
  bool _checkingUpdate = false;
  bool _settingsOpen = false;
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
    }
  }

  void _draftSaved() {
    final id = _draftId;
    if (id == null || !mounted) return;
    final saved = _observedDrafts?.savedAt(id);
    if (saved == null || saved == _savedAt) return;
    _savedAt = saved;
    SurveyToast.success(context, '草稿已保存');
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
    final page = WindowsPageCommandScope(
      key: ValueKey(_visit),
      commands: _commands,
      child: Builder(builder: _active.builder),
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

  PopupMenuButton<T> _menu<T>(
    String label,
    List<PopupMenuEntry<T>> Function(BuildContext) items,
    ValueChanged<T> select, {
    bool enabled = true,
  }) =>
      PopupMenuButton<T>(
        key: ValueKey('windows-menu-$label'),
        tooltip: '',
        enabled: enabled,
        position: PopupMenuPosition.under,
        itemBuilder: items,
        onSelected: select,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: Center(
              child: LocalText(label,
                  style: enabled
                      ? null
                      : TextStyle(color: Theme.of(context).disabledColor))),
        ),
      );

  PopupMenuItem<T> _item<T>(T value, String label, [String? shortcut]) =>
      PopupMenuItem<T>(
        value: value,
        height: 38,
        child: Row(children: [
          Expanded(child: LocalText(label)),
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
          iconSize: 17,
          style: IconButton.styleFrom(
            fixedSize: const Size(44, 36),
            minimumSize: const Size(44, 36),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ),
    );
  }

  Future<void> _search(BuildContext workspace) async {
    final points = ControlPointScope.read(workspace);
    if (!points.loaded) await points.load();
    if (!workspace.mounted) return;
    final result = await showDialog<Object>(
      context: workspace,
      builder: (_) => _WindowsSearch(points: points.points),
    );
    if (!workspace.mounted) return;
    if (result is ToolDef) {
      await openTool(workspace, result);
    } else if (result is ControlPoint) {
      await openTool(workspace, toolById('control_points')!);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(result.name),
          content: SelectableText([
            'X  ${result.x.toStringAsFixed(3)} m',
            'Y  ${result.y.toStringAsFixed(3)} m',
            if (result.h != null) 'H  ${result.h!.toStringAsFixed(3)} m',
          ].join('\n')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const LocalText('关闭')),
          ],
        ),
      );
    }
  }

  Widget _topBars(BuildContext workspace, WindowsDesktopPreferences prefs) {
    Widget icon(IconData icon) => Icon(icon, size: 17);
    return ValueListenableBuilder(
      valueListenable: _commands,
      builder: (context, commands, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WindowsCaption(
            key: const ValueKey('windows-primary-menu'),
            menu: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DefaultTextStyle.merge(
                style: Theme.of(context).textTheme.labelLarge,
                child: Row(children: [
                  _menu(
                      kAppName,
                      (_) => [
                            _item('update', '检查更新'),
                            _item('about', '关于'),
                          ], (action) {
                    if (action == 'update') {
                      unawaited(_checkForUpdates());
                    } else {
                      showAboutDialog(
                          context: context,
                          applicationName: kAppName,
                          applicationVersion: kAppVersion);
                    }
                  }),
                  TextButton(
                    key: const ValueKey('windows-menu-import'),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.onSurface,
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => showSmartImportFlow(workspace,
                        targetPageId: commands.draftId),
                    child: const LocalText('导入'),
                  ),
                  _menu(
                      '导出',
                      (_) => [
                            for (final format in ExportFormat.values)
                              if (commands.exporters.containsKey(format) &&
                                  (format != ExportFormat.dxf ||
                                      (commands.supportsDxf?.call() ?? true)))
                                _item(
                                    format,
                                    format == ExportFormat.dxf
                                        ? '导出为标准 DXF'
                                        : format.label),
                          ],
                      (format) => commands.exporters[format]?.call(),
                      enabled: commands.exporters.isNotEmpty),
                  _menu(
                      '视图',
                      (_) => [
                            _item(1, '放大', 'Ctrl+='),
                            _item(-1, '缩小', 'Ctrl+-'),
                            _item(0, '重置缩放', 'Ctrl+0'),
                          ],
                      (value) => prefs
                          .setScale(value == 0 ? 1 : prefs.scale + value / 10)),
                ]),
              ),
            ),
          ),
          SizedBox(
            key: const ValueKey('windows-secondary-toolbar'),
            height: (38 * prefs.scale).clamp(34, 48),
            child: Row(children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    _icon('首页', const _SurveyK(), _goHome,
                        key: const ValueKey('windows-home')),
                    _icon(
                        prefs.collapsed ? '展开侧边栏' : '收起侧边栏',
                        icon(Icons.vertical_split_outlined),
                        prefs.toggleSidebar,
                        key: const ValueKey('windows-sidebar-toggle')),
                    _icon('后退', icon(Icons.arrow_back),
                        _canBack ? () => _jump(_index - 1) : null,
                        key: const ValueKey('windows-back'),
                        shortcut: 'Ctrl+['),
                    _icon('前进', icon(Icons.arrow_forward),
                        _canForward ? () => _jump(_index + 1) : null,
                        key: const ValueKey('windows-forward'),
                        shortcut: 'Ctrl+]'),
                    _icon('搜索', icon(Icons.search), () => _search(workspace),
                        key: const ValueKey('windows-search'),
                        shortcut: 'Ctrl+K'),
                  ]),
                ),
              ),
              PopupMenuButton<String>(
                key: const ValueKey('windows-more'),
                tooltip: context.tr('更多操作'),
                icon: icon(Icons.more_vert),
                padding: EdgeInsets.zero,
                position: PopupMenuPosition.under,
                itemBuilder: (_) => [
                  if (commands.draftId != null) ...[
                    _item('save', '保存版本快照'),
                    _item('diff', '版本快照对比'),
                  ],
                  _item('plot', '实时坐标图'),
                  _item('library', '工具库'),
                ],
                onSelected: (action) {
                  final id = commands.draftId;
                  switch (action) {
                    case 'save':
                      if (id != null) {
                        PageActions.runSaveSnapshot(workspace, pageId: id);
                      }
                    case 'diff':
                      if (id != null) {
                        PageActions.runSnapshotDiff(workspace, pageId: id);
                      }
                    case 'plot':
                      showWorkspacePlot(workspace);
                    case 'library':
                      _goTools();
                  }
                },
              ),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _home(BuildContext context) {
    final drafts = DraftScope.of(context);
    final recent = drafts.recentIds.firstOrNull;
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, bounds) => SingleChildScrollView(
        padding:
            EdgeInsets.fromLTRB(28, bounds.maxHeight > 580 ? 68 : 24, 28, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(kAppName,
                    style: Theme.of(context)
                        .textTheme
                        .headlineLarge
                        ?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 26),
                Wrap(spacing: 12, runSpacing: 10, children: [
                  OutlinedButton.icon(
                    onPressed: () => showWorkspaceCreate(context),
                    icon: const Icon(Icons.add, size: 18),
                    label: const LocalText('新建测量'),
                  ),
                  if (toolById('elevation_calc') case final elevTool?)
                    OutlinedButton.icon(
                      key: const ValueKey('windows-home-elevation-calc'),
                      onPressed: () => openTool(context, elevTool),
                      icon: Icon(elevTool.icon, size: 17),
                      label: LocalText(elevTool.title),
                    ),
                  OutlinedButton.icon(
                      onPressed: _goTools,
                      icon: const Icon(Icons.grid_view, size: 17),
                      label: const LocalText('工具库')),
                  OutlinedButton.icon(
                      onPressed: () => showWorkspacePlot(context),
                      icon: const Icon(Icons.polyline_outlined, size: 17),
                      label: const Text('LivePlot')),
                ]),
                const SizedBox(height: 34),
                if (recent != null) ...[
                  const LocalText('继续上次'),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.description_outlined),
                    title: Text(draftTitle(context, drafts, recent)),
                    trailing: const Icon(Icons.arrow_forward, size: 16),
                    onTap: () => openWorkspaceDraft(context, recent),
                  ),
                  Divider(height: 24, color: colors.outlineVariant),
                ],
                const LocalText('常用工具'),
                const SizedBox(height: 8),
                for (final id in {'elevation_calc', ...SettingsScope.of(context).pinnedTools})
                  if (toolById(id) case final tool?)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(tool.icon, size: 18),
                      title: LocalText(tool.title),
                      trailing: const Icon(Icons.chevron_right, size: 16),
                      onTap: () => openTool(context, tool),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sidebar(
      BuildContext context, Color line, WindowsDesktopPreferences prefs) {
    final store = DraftScope.of(context);
    Widget entry(String label, IconData icon, VoidCallback clicked,
            {bool selected = false, bool localize = true, Key? key}) =>
        ListTile(
          key: key,
          dense: true,
          minTileHeight: 36,
          minLeadingWidth: 18,
          contentPadding: const EdgeInsets.symmetric(horizontal: 9),
          visualDensity: VisualDensity.compact,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          selected: selected,
          selectedTileColor:
              Theme.of(context).colorScheme.onSurface.withValues(alpha: .08),
          leading: Icon(icon, size: 16),
          title: Text(localize ? context.tr(label) : label,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: clicked,
        );
    return Padding(
      key: const ValueKey('windows-sidebar'),
      padding: const EdgeInsets.fromLTRB(9, 4, 7, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('windows-new-measurement'),
            onPressed: () => showWorkspaceCreate(context),
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              side: BorderSide(color: line),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            icon: const Icon(Icons.add, size: 17),
            label: const LocalText('新建测量',
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: _SoftAutoHideScrollbar(
              controller: _sidebarScroll,
              child: ListView(
                controller: _sidebarScroll,
                // Right padding separates group arrows from the overlay rail;
                // bottom padding keeps the last recent draft unclipped.
                padding: const EdgeInsets.fromLTRB(0, 0, 10, 12),
                children: [
                  for (final group in ToolGroup.values)
                    ListTileTheme.merge(
                      minLeadingWidth: 18,
                      child: ExpansionTile(
                        key: PageStorageKey(group),
                        initiallyExpanded: group == ToolGroup.coordinates ||
                            group == ToolGroup.network,
                        iconColor:
                            Theme.of(context).colorScheme.onSurfaceVariant,
                        collapsedIconColor:
                            Theme.of(context).colorScheme.onSurfaceVariant,
                        dense: true,
                        minTileHeight: 34,
                        visualDensity: VisualDensity.compact,
                        shape: const Border(),
                        collapsedShape: const Border(),
                        tilePadding: const EdgeInsets.symmetric(horizontal: 9),
                        childrenPadding: const EdgeInsets.only(left: 12),
                        leading: Icon(
                          group.icon,
                          size: 16,
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        title: LocalText(group.label,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        children: [
                          for (final tool
                              in kTools.where((tool) => tool.group == group))
                            entry(tool.title, tool.icon,
                                () => openTool(context, tool),
                                selected: _active.name == 'tool/${tool.id}',
                                key: ValueKey('windows-tool-${tool.id}')),
                        ],
                      ),
                    ),
                  const Divider(height: 14),
                  Padding(
                      padding: const EdgeInsets.fromLTRB(9, 4, 0, 2),
                      child: LocalText('最近草稿',
                          style: Theme.of(context).textTheme.labelSmall)),
                  for (final id in store.recentIds)
                    entry(
                        draftTitle(context, store, id),
                        Icons.description_outlined,
                        () => openWorkspaceDraft(context, id),
                        selected: _active.argument == id,
                        localize: false),
                ],
              ),
            ),
          ),
          Divider(height: 8, color: line),
          entry('设置', Icons.settings_outlined,
              () => _openSettings(context, prefs),
              selected: _settingsOpen,
              key: const ValueKey('windows-settings')),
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
                            SkipFocusTraversal(child: _topBars(workspace, prefs)),
                            Expanded(
                              child: LayoutBuilder(builder: (context, bounds) {
                                final width = (prefs.width * prefs.scale).clamp(
                                    0.0,
                                    (bounds.maxWidth - 270)
                                        .clamp(0.0, 360 * prefs.scale));
                                final shown = !prefs.collapsed &&
                                    width >= 200 * prefs.scale;
                                return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      AnimatedContainer(
                                        duration: _dragging ||
                                                MediaQuery.disableAnimationsOf(
                                                    context)
                                            ? Duration.zero
                                            : const Duration(milliseconds: 180),
                                        curve: Curves.easeOutCubic,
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
                                              Padding(
                                                padding:
                                                    const EdgeInsets.all(1),
                                                child: Theme(
                                                  data: theme.copyWith(
                                                      scaffoldBackgroundColor:
                                                          canvas),
                                                  child: _workPage(),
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
                                                    duration: MediaQuery
                                                            .disableAnimationsOf(
                                                                context)
                                                        ? Duration.zero
                                                        : const Duration(
                                                            milliseconds: 140),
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

class _SurveyK extends StatelessWidget {
  const _SurveyK();

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: const Size.square(16),
        painter: _SurveyKPainter(IconTheme.of(context).color ??
            Theme.of(context).colorScheme.onSurface),
      );
}

class _SurveyKPainter extends CustomPainter {
  const _SurveyKPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(3, 2), const Offset(3, 14), stroke);
    canvas.drawLine(const Offset(4, 8.5), const Offset(12, 2), stroke);
    canvas.drawLine(const Offset(6.4, 6.7), const Offset(13, 14), stroke);
  }

  @override
  bool shouldRepaint(_SurveyKPainter oldDelegate) => color != oldDelegate.color;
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

class _WindowsSearch extends StatefulWidget {
  const _WindowsSearch({required this.points});
  final List<ControlPoint> points;

  @override
  State<_WindowsSearch> createState() => _WindowsSearchState();
}

class _WindowsSearchState extends State<_WindowsSearch> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final strings = SurveyStrings.of(context);
    final tools = searchTools(_query, strings: strings);
    final points = searchControlPoints(_query, widget.points);
    final results = <Object>[...tools, ...points];
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.fromLTRB(20, 58, 20, 20),
      child: SizedBox(
        width: 480,
        height: 400,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            TextField(
              key: const ValueKey('windows-search-input'),
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: context.tr('搜索工具或控制点'),
              ),
              onChanged: (value) => setState(() => _query = value),
              onSubmitted: (_) {
                if (results.isNotEmpty) Navigator.pop(context, results.first);
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: results.isEmpty
                  ? const Center(child: LocalText('没有匹配结果'))
                  : ListView.builder(
                      itemCount: results.length,
                      itemBuilder: (context, index) {
                        final result = results[index];
                        final tool = result is ToolDef ? result : null;
                        final point = result is ControlPoint ? result : null;
                        return ListTile(
                          dense: true,
                          leading:
                              Icon(tool?.icon ?? Icons.location_on_outlined),
                          title: Text(tool == null
                              ? point!.name
                              : context.tr(tool.title)),
                          subtitle: tool != null
                              ? Text(
                                  context.tr(tool.subtitle),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : Text(
                                  'X=${point!.x.toStringAsFixed(3)}  Y=${point.y.toStringAsFixed(3)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          trailing:
                              tool == null ? const LocalText('控制点库') : null,
                          onTap: () => Navigator.pop(context, result),
                        );
                      },
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}
