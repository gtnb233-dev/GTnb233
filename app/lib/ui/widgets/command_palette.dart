import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../nav/tools.dart';
import '../../state/control_points.dart';
import '../../state/drafts.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../pages/tools_page.dart' show FormulaDetailPage;
import '../tool_router.dart';
import 'overlays.dart';
import 'workspace_commands.dart';

/// 悬浮全局搜索的检索范围（反重力样式：左侧胶囊一键过滤）。
enum CommandPaletteScope {
  all('全部'),
  tools('工具'),
  drafts('草稿'),
  points('控制点'),
  formulas('公式');

  const CommandPaletteScope(this.label);

  final String label;
}

/// 弹出全局居中悬浮搜索浮层（支持范围筛选胶囊、中文/拼音/首字母检索、↑/↓ 选择、Enter 直达、不跳转离页）。
Future<void> showCommandPalette(
  BuildContext context, {
  String initialQuery = '',
  CommandPaletteScope initialScope = CommandPaletteScope.all,
}) async {
  final workspace = Navigator.of(context);
  final pointStore = ControlPointScope.maybeRead(context);
  final draftStore = DraftScope.maybeRead(context);
  final settings = SettingsScope.maybeRead(context);
  if (pointStore != null && !pointStore.loaded) {
    await pointStore.load();
  }
  if (!context.mounted) return;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return SurveyModal.showAsymmetricDialog<void>(
    context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: isDark ? 0.54 : 0.34),
    enterDuration: Motion.base,
    exitDuration: const Duration(milliseconds: 120),
    beginScale: 0.96,
    beginOffsetY: -0.02,
    pageBuilder: (_, __, ___) => _CommandPaletteDialog(
      initialQuery: initialQuery,
      initialScope: initialScope,
      hostContext: context,
      workspace: workspace,
      points: pointStore?.points ?? const <ControlPoint>[],
      draftStore: draftStore,
      settings: settings,
    ),
  );
}

class _PaletteEntry {
  const _PaletteEntry.tool(this.tool, {required this.pinned})
      : formula = null,
        point = null,
        draftId = null,
        draftTitleText = null,
        draftSavedAt = null;
  const _PaletteEntry.formula(this.formula)
      : tool = null,
        pinned = false,
        point = null,
        draftId = null,
        draftTitleText = null,
        draftSavedAt = null;
  const _PaletteEntry.point(this.point)
      : tool = null,
        pinned = false,
        formula = null,
        draftId = null,
        draftTitleText = null,
        draftSavedAt = null;
  const _PaletteEntry.draft({
    required this.draftId,
    required this.draftTitleText,
    required this.draftSavedAt,
  })  : tool = null,
        pinned = false,
        formula = null,
        point = null;

  final ToolDef? tool;
  final bool pinned;
  final FormulaDef? formula;
  final ControlPoint? point;
  final String? draftId;
  final String? draftTitleText;
  final DateTime? draftSavedAt;

  String get title =>
      tool?.title ?? draftTitleText ?? point?.name ?? formula!.name;

  String subtitle(BuildContext context) {
    if (tool != null) return context.tr(tool!.subtitle);
    if (draftId != null) {
      final base = toolById(draftId!.split('/').first);
      return base == null ? context.tr('手簿草稿') : context.tr(base.title);
    }
    if (point != null) {
      final p = point!;
      final hText = p.h == null ? '' : '  H=${p.h!.toStringAsFixed(3)} m';
      return 'X=${p.x.toStringAsFixed(3)}  Y=${p.y.toStringAsFixed(3)}$hText';
    }
    return '${context.tr(formula!.category)} · ${formula!.expression}';
  }

  IconData get icon =>
      tool?.icon ??
      (draftId != null
          ? Icons.description_outlined
          : point != null
              ? Icons.location_on_outlined
              : Icons.functions);
}

class _CommandPaletteDialog extends StatefulWidget {
  const _CommandPaletteDialog({
    required this.initialQuery,
    required this.initialScope,
    required this.hostContext,
    required this.workspace,
    required this.points,
    required this.draftStore,
    required this.settings,
  });

  final String initialQuery;
  final CommandPaletteScope initialScope;
  final BuildContext hostContext;
  final NavigatorState workspace;
  final List<ControlPoint> points;
  final DraftStore? draftStore;
  final AppSettings? settings;

  @override
  State<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<_CommandPaletteDialog> {
  late final TextEditingController _query =
      TextEditingController(text: widget.initialQuery);
  late CommandPaletteScope _scope = widget.initialScope;
  final FocusNode _inputFocus = FocusNode();
  int _selected = 0;

  @override
  void dispose() {
    _query.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  List<_PaletteEntry> get _matches {
    final raw = _query.text;
    final tokens = tokenizeSearchQuery(raw);
    final strings = SurveyStrings.of(context);
    final pinnedIds = widget.settings?.pinnedTools ?? const <String>[];
    final pinnedSet = pinnedIds.toSet();
    final result = <_PaletteEntry>[];

    if (_scope == CommandPaletteScope.all ||
        _scope == CommandPaletteScope.tools) {
      final found = searchTools(raw, strings: strings);
      final ordered = tokens.isEmpty
          ? [
              for (final id in pinnedIds)
                ...found.where((t) => t.id == id),
              ...found.where((t) => !pinnedSet.contains(t.id)),
            ]
          : found;
      result.addAll(
        ordered.map(
          (t) => _PaletteEntry.tool(t, pinned: pinnedSet.contains(t.id)),
        ),
      );
    }

    if ((_scope == CommandPaletteScope.all ||
            _scope == CommandPaletteScope.drafts) &&
        widget.draftStore != null) {
      for (final id in widget.draftStore!.recentIds) {
        final name = draftTitle(context, widget.draftStore, id);
        final baseTitle = toolById(id.split('/').first)?.title ?? '';
        final hay =
            '${name.toLowerCase()} ${baseTitle.toLowerCase()} ${id.toLowerCase()} 草稿 手簿 draft';
        if (tokens.isEmpty || tokens.every((tok) => hay.contains(tok))) {
          result.add(
            _PaletteEntry.draft(
              draftId: id,
              draftTitleText: name,
              draftSavedAt: widget.draftStore!.savedAt(id),
            ),
          );
        }
      }
    }

    if (_scope == CommandPaletteScope.all ||
        _scope == CommandPaletteScope.points) {
      result.addAll(
        searchControlPoints(raw, widget.points)
            .take(_scope == CommandPaletteScope.points ? 24 : 6)
            .map(_PaletteEntry.point),
      );
    }

    if (_scope == CommandPaletteScope.all ||
        _scope == CommandPaletteScope.formulas) {
      final formulas = tokens.isEmpty
          ? kFormulaLibrary
              .take(_scope == CommandPaletteScope.formulas ? 16 : 4)
          : kFormulaLibrary.where((f) {
              final fields = <String>[
                strings.translate(f.name).toLowerCase(),
                f.name.toLowerCase(),
                strings.translate(f.category).toLowerCase(),
                f.category.toLowerCase(),
                if (f.description != null)
                  strings.translate(f.description!).toLowerCase(),
                if (f.description != null) f.description!.toLowerCase(),
                f.expression.toLowerCase(),
              ];
              return tokens.every(
                (token) => fields.any((field) => field.contains(token)),
              );
            });
      result.addAll(formulas.map(_PaletteEntry.formula));
    }

    return result.take(20).toList(growable: false);
  }

  void _activate(_PaletteEntry entry) {
    Navigator.of(context).pop();
    final targetContext = widget.hostContext.mounted
        ? widget.hostContext
        : (widget.workspace.mounted ? widget.workspace.context : null);
    if (targetContext == null) return;
    if (entry.tool != null) {
      openTool(targetContext, entry.tool!);
    } else if (entry.draftId != null) {
      openWorkspaceDraft(targetContext, entry.draftId!);
    } else if (entry.point != null) {
      final p = entry.point!;
      final cpTool = toolById('control_points');
      if (cpTool != null) openTool(targetContext, cpTool);
      showDialog<void>(
        context: targetContext,
        builder: (dialogContext) => AlertDialog(
          title: Text(p.name),
          content: SelectableText(
            'X  ${p.x.toStringAsFixed(3)} m\n'
            'Y  ${p.y.toStringAsFixed(3)} m'
            '${p.h == null ? '' : '\nH  ${p.h!.toStringAsFixed(3)} m'}',
            style: const TextStyle(fontFamily: kSurveyMono, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const LocalText('确定'),
            ),
          ],
        ),
      );
    } else if (entry.formula != null) {
      openWorkspacePage(
        targetContext,
        name: 'tool/formula/detail',
        argument: entry.formula!.id,
        builder: (_) => FormulaDetailPage(formula: entry.formula!),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final starColor = IosColors.orange(theme.brightness);
    final items = _matches;
    final activeIdx = items.isEmpty ? 0 : _selected.clamp(0, items.length - 1);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 44),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.55),
          width: 0.8,
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 480),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () {
              final current = _matches;
              if (current.isNotEmpty) {
                setState(() => _selected = (activeIdx + 1) % current.length);
              }
            },
            const SingleActivator(LogicalKeyboardKey.arrowUp): () {
              final current = _matches;
              if (current.isNotEmpty) {
                setState(
                  () => _selected =
                      (activeIdx - 1 + current.length) % current.length,
                );
              }
            },
            const SingleActivator(LogicalKeyboardKey.enter): () {
              final current = _matches;
              if (current.isNotEmpty) {
                _activate(current[_selected.clamp(0, current.length - 1)]);
              }
            },
            const SingleActivator(LogicalKeyboardKey.escape): () {
              Navigator.of(context).pop();
            },
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: scheme.primary.withValues(alpha: 0.75),
                      width: 1.3,
                    ),
                  ),
                  child: Row(
                    children: [
                      PopupMenuButton<CommandPaletteScope>(
                        key: const ValueKey('command-palette-scope'),
                        tooltip: context.tr('搜索范围'),
                        initialValue: _scope,
                        position: PopupMenuPosition.under,
                        onSelected: (scope) {
                          setState(() {
                            _scope = scope;
                            _selected = 0;
                          });
                          _inputFocus.requestFocus();
                        },
                        itemBuilder: (_) => [
                          for (final s in CommandPaletteScope.values)
                            PopupMenuItem<CommandPaletteScope>(
                              value: s,
                              height: 34,
                              child: Text(
                                context.tr(s.label),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: s == _scope
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                        ],
                        child: Container(
                          height: 26,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(
                            color: scheme.surface,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color:
                                  scheme.outlineVariant.withValues(alpha: 0.5),
                              width: 0.7,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                context.tr(_scope.label),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.arrow_drop_down_rounded,
                                size: 15,
                                color: scheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('windows-search-input'),
                          controller: _query,
                          focusNode: _inputFocus,
                          autofocus: true,
                          style: const TextStyle(fontSize: 13.5),
                          decoration: InputDecoration(
                            hintText: context.tr('搜索工具、草稿或控制点'),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            isDense: true,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 6),
                          ),
                          onChanged: (_) => setState(() => _selected = 0),
                          onSubmitted: (_) {
                            final current = _matches;
                            if (current.isNotEmpty) {
                              _activate(
                                current[_selected.clamp(0, current.length - 1)],
                              );
                            }
                          },
                        ),
                      ),
                      if (_query.text.isNotEmpty)
                        IconButton(
                          key: const ValueKey('windows-search-clear'),
                          tooltip: context.tr('清空'),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints:
                              const BoxConstraints(minWidth: 28, minHeight: 28),
                          onPressed: () {
                            _query.clear();
                            setState(() => _selected = 0);
                          },
                          icon: const Icon(Icons.close_rounded, size: 16),
                        ),
                    ],
                  ),
                ),
              ),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(Insets.xxl),
                  child: LocalText(
                    '没有匹配的工具、草稿或控制点',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    itemCount: items.length,
                    itemBuilder: (context, i) {
                      final entry = items[i];
                      final active = i == activeIdx;
                      final reduceMotion =
                          MediaQuery.disableAnimationsOf(context);
                      return MouseRegion(
                        onEnter: (_) {
                          if (_selected != i) setState(() => _selected = i);
                        },
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => _activate(entry),
                          child: AnimatedContainer(
                            duration: reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 100),
                            curve: Motion.ease,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: active
                                  ? scheme.primary.withValues(alpha: 0.14)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  entry.icon,
                                  size: 17,
                                  color: active
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        entry.point != null ||
                                                entry.draftId != null
                                            ? entry.title
                                            : context.tr(entry.title),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: active
                                              ? scheme.primary
                                              : scheme.onSurface,
                                        ),
                                      ),
                                      Text(
                                        entry.subtitle(context),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: active
                                              ? scheme.primary
                                                  .withValues(alpha: 0.88)
                                              : scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (entry.pinned)
                                  Icon(
                                    Icons.star_rounded,
                                    size: 14,
                                    color: starColor,
                                  )
                                else if (entry.draftId != null)
                                  Text(
                                    formatRelativeDraftTime(
                                      context,
                                      entry.draftSavedAt,
                                    ),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  )
                                else if (entry.point != null ||
                                    entry.formula != null)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      context.tr(
                                        entry.point != null ? '控制点' : '公式',
                                      ),
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
