import 'dart:async';
import 'dart:io' show Platform, Process;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:survey_core/survey_core.dart';

import '../../app_info.dart';
import '../../export/export_service.dart';
import '../../l10n/survey_strings.dart';
import '../../platform/native_bridge_contract.dart';
import '../../state/drafts.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../widgets/overlays.dart';
import 'windows_desktop_environment.dart';

const String _kIssuesUrl = 'https://github.com/gtnb233-dev/GTnb233/issues';

/// Opens the centered Windows desktop dual-pane settings modal.
Future<void> showWindowsSettingsDialog(
  BuildContext context, {
  required WindowsDesktopPreferences preferences,
  required VoidCallback onCheckUpdates,
  String? activeDraftId,
  VoidCallback? onSaveSnapshot,
  VoidCallback? onDiffSnapshot,
}) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: isDark ? 0.56 : 0.36),
    transitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
    pageBuilder: (dialogContext, _, __) => _WindowsSettingsModal(
      preferences: preferences,
      onCheckUpdates: onCheckUpdates,
      activeDraftId: activeDraftId,
      onSaveSnapshot: onSaveSnapshot,
      onDiffSnapshot: onDiffSnapshot,
    ),
    transitionBuilder: (dialogContext, animation, _, child) {
      if (reduceMotion) return child;
      // Enter uses easeOutCubic fade + subtle scale (0.96 -> 1.0);
      // exit uses easeIn quick fade without bounce.
      final isClosing = animation.status == AnimationStatus.reverse;
      final fade = CurvedAnimation(
        parent: animation,
        curve: isClosing ? Curves.easeIn : Curves.easeOutCubic,
      );
      if (isClosing) {
        return FadeTransition(opacity: fade, child: child);
      }
      final scale = Tween<double>(begin: 0.96, end: 1.0).animate(fade);
      return FadeTransition(
        opacity: fade,
        child: ScaleTransition(scale: scale, child: child),
      );
    },
  );
}

enum _SettingsSection {
  general('general', '通用常规', Icons.tune_rounded),
  appearance('appearance', '外观显示', Icons.palette_outlined),
  standards('standards', '测量规范', Icons.straighten_rounded),
  io('io', '导入与导出', Icons.swap_horiz_rounded),
  shortcuts('shortcuts', '快捷键', Icons.keyboard_outlined),
  about('about', '关于与更新', Icons.info_outline_rounded);

  const _SettingsSection(this.id, this.label, this.icon);

  final String id;
  final String label;
  final IconData icon;
}

class _WindowsSettingsModal extends StatefulWidget {
  const _WindowsSettingsModal({
    required this.preferences,
    required this.onCheckUpdates,
    this.activeDraftId,
    this.onSaveSnapshot,
    this.onDiffSnapshot,
  });

  final WindowsDesktopPreferences preferences;
  final VoidCallback onCheckUpdates;
  final String? activeDraftId;
  final VoidCallback? onSaveSnapshot;
  final VoidCallback? onDiffSnapshot;

  @override
  State<_WindowsSettingsModal> createState() => _WindowsSettingsModalState();
}

class _WindowsSettingsModalState extends State<_WindowsSettingsModal> {
  _SettingsSection _section = _SettingsSection.general;

  Future<void> _openIssues() async {
    if (!Platform.isWindows) return;
    try {
      await Process.start('explorer.exe', const [_kIssuesUrl]);
    } catch (_) {
      // Ignore launcher failures in sandboxed or headless test environments.
    }
  }

  Future<void> _confirmClearDrafts(
    BuildContext context,
    DraftStore? drafts,
    int savedDraftCount,
  ) async {
    if (drafts == null || savedDraftCount == 0) {
      SurveyToast.info(context, '当前没有可清空的本地草稿');
      return;
    }
    final confirmed = await SurveyModal.confirm(
      context,
      title: '清空全部本地草稿？',
      subtitle: '不可撤销的本地清理操作',
      message: context.tr(
        '将删除全部 {count} 个工具页的已保存输入，且无法恢复。',
        {'count': savedDraftCount},
      ),
      confirmLabel: '确认清空',
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await drafts.clearAll();
    if (!context.mounted) return;
    SurveyToast.success(context, '已清空全部本地草稿');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final viewport = MediaQuery.sizeOf(context);
    final maxW = math.max(0.0, viewport.width - 24.0);
    final maxH = math.max(0.0, viewport.height - 24.0);
    final dialogWidth = (viewport.width * 0.76).clamp(760.0, 960.0).clamp(0.0, maxW);
    final dialogHeight = (viewport.height * 0.82).clamp(540.0, 700.0).clamp(0.0, maxH);

    final borderColor = isDark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : scheme.outlineVariant.withValues(alpha: 0.85);
    final railColor = isDark
        ? Color.alphaBlend(
            Colors.black.withValues(alpha: 0.22),
            scheme.surfaceContainerLow,
          )
        : Color.alphaBlend(
            Colors.black.withValues(alpha: 0.03),
            scheme.surfaceContainerLow,
          );
    final paneColor = isDark ? scheme.surface : scheme.surfaceContainerLowest;

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          key: const ValueKey('windows-settings-dialog'),
          width: dialogWidth,
          height: dialogHeight,
          decoration: BoxDecoration(
            color: paneColor,
            borderRadius: BorderRadius.circular(Radii.sheet),
            border: Border.all(color: borderColor, width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
                blurRadius: 32,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              _buildLeftRail(context, railColor, borderColor),
              VerticalDivider(width: 1, thickness: 1, color: borderColor),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildPaneHeader(context, borderColor),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(28),
                        child: Builder(
                          builder: (context) {
                            final reduceMotion =
                                MediaQuery.disableAnimationsOf(context);
                            final body = _buildSectionBody(context, borderColor);
                            if (reduceMotion) return body;
                            return TweenAnimationBuilder<double>(
                              key: ValueKey('settings-pane-${_section.id}'),
                              duration: Motion.quick,
                              curve: Motion.ease,
                              tween: Tween(begin: 0.0, end: 1.0),
                              child: body,
                              builder: (context, t, child) => Opacity(
                                opacity: t.clamp(0.0, 1.0),
                                child: Transform.translate(
                                  offset: Offset(0, (1 - t) * 3.0),
                                  child: child,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLeftRail(
    BuildContext context,
    Color railColor,
    Color borderColor,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 200,
      color: railColor,
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 14),
            child: Text(
              context.tr('设置'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (final section in _SettingsSection.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: _RailNavItem(
                      key: ValueKey('windows-settings-nav-${section.id}'),
                      icon: section.icon,
                      label: context.tr(section.label),
                      selected: _section == section,
                      onTap: () => setState(() => _section = section),
                    ),
                  ),
              ],
            ),
          ),
          Divider(height: 16, thickness: 1, color: borderColor),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Text(
                  kAppVersionLabel,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: InkWell(
                      key: const ValueKey('windows-settings-github-issues'),
                      onTap: _openIssues,
                      borderRadius: BorderRadius.circular(Radii.chip),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Text(
                          context.tr('GitHub 反馈'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w500,
                                  ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPaneHeader(BuildContext context, Color borderColor) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 56,
      padding: const EdgeInsets.fromLTRB(28, 0, 14, 0),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: borderColor, width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : Motion.quick,
              switchInCurve: Motion.ease,
              switchOutCurve: Motion.exitCurve,
              layoutBuilder: (currentChild, previousChildren) => Stack(
                alignment: Alignment.centerLeft,
                children: [
                  ...previousChildren,
                  if (currentChild != null) currentChild,
                ],
              ),
              child: Text(
                context.tr(_section.label),
                key: ValueKey('settings-title-${_section.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ),
          Semantics(
            button: true,
            label: context.tr('关闭'),
            child: Tooltip(
              message: context.tr('关闭'),
              child: InkWell(
                key: const ValueKey('windows-settings-close'),
                onTap: () => Navigator.of(context).pop(),
                borderRadius: BorderRadius.circular(Radii.field),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionBody(BuildContext context, Color borderColor) {
    return switch (_section) {
      _SettingsSection.general => _buildGeneralSection(context, borderColor),
      _SettingsSection.appearance =>
        _buildAppearanceSection(context, borderColor),
      _SettingsSection.standards =>
        _buildStandardsSection(context, borderColor),
      _SettingsSection.io => _buildIoSection(context, borderColor),
      _SettingsSection.shortcuts =>
        _buildShortcutsSection(context, borderColor),
      _SettingsSection.about => _buildAboutSection(context, borderColor),
    };
  }

  Widget _buildGeneralSection(BuildContext context, Color borderColor) {
    final settings = SettingsScope.of(context);
    final drafts = DraftScope.maybeOf(context);
    final draftCount = drafts?.savedCount ?? 0;

    return _SettingsGroupCard(
      borderColor: borderColor,
      children: [
        _SettingsRow(
          label: context.tr('语言'),
          control: _DesktopDropdownPill<AppLanguage>(
            key: const ValueKey('windows-settings-language'),
            value: settings.language,
            items: [
              for (final lang in AppLanguage.values)
                DropdownMenuItem(
                  value: lang,
                  child: Text(
                    lang.nativeName ?? context.tr('跟随系统'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (lang) {
              if (lang != null) unawaited(settings.setLanguage(lang));
            },
          ),
        ),
        _SettingsRow(
          label: context.tr('跳过开屏动画'),
          control: Switch(
            key: const ValueKey('windows-settings-skip-startup'),
            value: settings.skipStartupAnimation,
            onChanged: (v) => unawaited(settings.setSkipStartupAnimation(v)),
          ),
        ),
        _SettingsRow(
          label: context.tr('本地草稿管理'),
          control: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                draftCount == 0
                    ? context.tr('0 份草稿')
                    : context.tr('{count} 份草稿', {'count': draftCount}),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(width: 12),
              _CompactOutlinedButton(
                key: const ValueKey('windows-settings-clear-drafts'),
                label: context.tr('清空全部本地草稿'),
                destructive: true,
                onPressed: () =>
                    _confirmClearDrafts(context, drafts, draftCount),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAppearanceSection(BuildContext context, Color borderColor) {
    final settings = SettingsScope.of(context);
    final prefs = widget.preferences;

    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) => _SettingsGroupCard(
        borderColor: borderColor,
        children: [
          _SettingsRow(
            label: context.tr('主题模式'),
            control: _DesktopSegmentedPill<ThemeMode>(
              key: const ValueKey('windows-settings-theme'),
              selected: settings.themeMode,
              options: [
                (value: ThemeMode.system, label: context.tr('跟随系统')),
                (value: ThemeMode.light, label: context.tr('浅色')),
                (value: ThemeMode.dark, label: context.tr('深色')),
              ],
              onChanged: (mode) => unawaited(settings.setThemeMode(mode)),
            ),
          ),
          _SettingsRow(
            label: context.tr('液态玻璃'),
            control: Switch(
              key: const ValueKey('windows-settings-glass-nav'),
              value: settings.floatingGlassNav,
              onChanged: (v) => unawaited(settings.setGlassNav(v)),
            ),
          ),
          _SettingsRow(
            label: context.tr('屏幕帧率'),
            control: ValueListenableBuilder<double?>(
              valueListenable: NativeWindowBridge.refreshRateListenable,
              builder: (context, hz, _) {
                final text = hz != null
                    ? '${context.tr('跟随系统')} · ${hz.round()} Hz'
                    : context.tr('跟随系统');
                return Text(
                  text,
                  key: const ValueKey('windows-settings-refresh-rate'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                );
              },
            ),
          ),
          _SettingsRow(
            label: context.tr('界面缩放'),
            control: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _CompactStepper(
                  decrementKey: const ValueKey('windows-settings-scale-down'),
                  incrementKey: const ValueKey('windows-settings-scale-up'),
                  valueLabel: '${(prefs.scale * 100).round()}%',
                  canDecrement: prefs.scale > 0.805,
                  canIncrement: prefs.scale < 1.395,
                  onDecrement: () => unawaited(prefs.setScale(prefs.scale - 0.1)),
                  onIncrement: () => unawaited(prefs.setScale(prefs.scale + 0.1)),
                ),
                const SizedBox(width: 8),
                _CompactOutlinedButton(
                  key: const ValueKey('windows-settings-scale-reset'),
                  label: context.tr('重置'),
                  onPressed: () => unawaited(prefs.setScale(1.0)),
                ),
              ],
            ),
          ),
          _SettingsRow(
            label: context.tr('侧边栏宽度'),
            control: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${prefs.width.round()} dp',
                  key: const ValueKey('windows-settings-sidebar-width-value'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
                const SizedBox(width: 12),
                _CompactOutlinedButton(
                  key: const ValueKey('windows-settings-sidebar-width-reset'),
                  label: context.tr('重置宽度'),
                  onPressed: () {
                    prefs.resize(252 - prefs.width);
                    unawaited(prefs.saveWidth());
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStandardsSection(BuildContext context, Color borderColor) {
    final settings = SettingsScope.of(context);
    return _SettingsGroupCard(
      borderColor: borderColor,
      children: [
        _SettingsRow(
          label: context.tr('默认四等水准视距差限差'),
          control: _DesktopSegmentedPill<double>(
            key: const ValueKey('windows-settings-four-order-limit'),
            selected: settings.defaultFourOrderDistanceLimitM,
            options: const [
              (value: 5.0, label: '5 m'),
              (value: 3.0, label: '3 m'),
            ],
            onChanged: (limit) =>
                unawaited(settings.setDefaultFourOrderDistanceLimitM(limit)),
          ),
        ),
        _SettingsRow(
          label: context.tr('长度输入量级'),
          control: _DesktopSegmentedPill<LengthUnit>(
            key: const ValueKey('windows-settings-length-unit'),
            selected: settings.lengthUnit,
            options: const [
              (value: LengthUnit.meter, label: 'm'),
              (value: LengthUnit.centimeter, label: 'cm'),
              (value: LengthUnit.millimeter, label: 'mm'),
            ],
            onChanged: (unit) => unawaited(settings.setLengthUnit(unit)),
          ),
        ),
        _SettingsRow(
          label: context.tr('角度输入格式'),
          control: _DesktopSegmentedPill<AngleInputMode>(
            key: const ValueKey('windows-settings-angle-mode'),
            selected: settings.angleMode,
            options: [
              (value: AngleInputMode.dmsCompact, label: context.tr('度分秒')),
              (value: AngleInputMode.decimalDegrees, label: context.tr('十进制度')),
              (value: AngleInputMode.radians, label: context.tr('弧度')),
            ],
            onChanged: (mode) => unawaited(settings.setAngleMode(mode)),
          ),
        ),
        _SettingsRow(
          label: context.tr('坐标小数位'),
          control: _CompactStepper(
            decrementKey: const ValueKey('windows-settings-coord-digits-down'),
            incrementKey: const ValueKey('windows-settings-coord-digits-up'),
            valueLabel: '${settings.coordDigits}',
            canDecrement: settings.coordDigits > 0,
            canIncrement: settings.coordDigits < 6,
            onDecrement: () =>
                unawaited(settings.setCoordDigits(settings.coordDigits - 1)),
            onIncrement: () =>
                unawaited(settings.setCoordDigits(settings.coordDigits + 1)),
          ),
        ),
        _SettingsRow(
          label: context.tr('角度秒小数位'),
          control: _CompactStepper(
            decrementKey: const ValueKey('windows-settings-angle-digits-down'),
            incrementKey: const ValueKey('windows-settings-angle-digits-up'),
            valueLabel: '${settings.angleSecDigits}',
            canDecrement: settings.angleSecDigits > 0,
            canIncrement: settings.angleSecDigits < 3,
            onDecrement: () => unawaited(
                settings.setAngleSecDigits(settings.angleSecDigits - 1)),
            onIncrement: () => unawaited(
                settings.setAngleSecDigits(settings.angleSecDigits + 1)),
          ),
        ),
        _SettingsRow(
          label: context.tr('恢复默认录入参数'),
          control: _CompactOutlinedButton(
            key: const ValueKey('windows-settings-reset-defaults'),
            label: context.tr('恢复默认录入参数'),
            onPressed: () {
              unawaited(settings.resetInputDefaults());
              SurveyToast.success(context, '已恢复默认录入参数');
            },
          ),
        ),
      ],
    );
  }

  Widget _buildIoSection(BuildContext context, Color borderColor) {
    final settings = SettingsScope.of(context);
    final hasDraft = widget.activeDraftId != null;

    return _SettingsGroupCard(
      borderColor: borderColor,
      children: [
        _SettingsRow(
          label: context.tr('默认导出格式'),
          control: _DesktopDropdownPill<ExportFormat>(
            key: const ValueKey('windows-settings-export-format'),
            value: settings.defaultExportFormat,
            items: [
              for (final format in ExportFormat.values)
                DropdownMenuItem(
                  value: format,
                  child: Text(format.ext.toUpperCase()),
                ),
            ],
            onChanged: (format) {
              if (format != null) {
                unawaited(settings.setDefaultExportFormat(format));
              }
            },
          ),
        ),
        _SettingsRow(
          label: context.tr('导入默认方式'),
          control: _DesktopSegmentedPill<bool>(
            key: const ValueKey('windows-settings-import-mode'),
            selected: settings.defaultImportOverwrite,
            options: [
              (value: false, label: context.tr('追加')),
              (value: true, label: context.tr('覆盖')),
            ],
            onChanged: (overwrite) =>
                unawaited(settings.setDefaultImportOverwrite(overwrite)),
          ),
        ),
        _SettingsRow(
          label: context.tr('版本快照'),
          control: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _CompactOutlinedButton(
                key: const ValueKey('windows-settings-save-snapshot'),
                label: context.tr('保存版本快照'),
                onPressed: hasDraft ? widget.onSaveSnapshot : null,
              ),
              const SizedBox(width: 8),
              _CompactOutlinedButton(
                key: const ValueKey('windows-settings-diff-snapshot'),
                label: context.tr('版本快照对比'),
                onPressed: hasDraft ? widget.onDiffSnapshot : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildShortcutsSection(BuildContext context, Color borderColor) {
    final shortcuts = <(String, String)>[
      ('Ctrl+,', context.tr('打开设置')),
      ('Ctrl+K', context.tr('全局搜索')),
      ('Ctrl+[', context.tr('后退')),
      ('Ctrl+]', context.tr('前进')),
      ('Ctrl+=', context.tr('放大视图')),
      ('Ctrl+-', context.tr('缩小视图')),
      ('Ctrl+0', context.tr('重置缩放')),
      ('Esc', context.tr('关闭弹窗')),
    ];

    return _SettingsGroupCard(
      borderColor: borderColor,
      children: [
        for (final entry in shortcuts)
          _SettingsRow(
            label: entry.$2,
            control: _KeycapBadge(label: entry.$1),
          ),
      ],
    );
  }

  Widget _buildAboutSection(BuildContext context, Color borderColor) {
    final scheme = Theme.of(context).colorScheme;
    return _SettingsGroupCard(
      borderColor: borderColor,
      children: [
        _SettingsRow(
          label: kAppName,
          control: Text(
            '${context.tr('版本')} $kAppVersion',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
        ),
        _SettingsRow(
          label: context.tr('计算引擎'),
          control: Text(
            'SurveyCore · Rust FFI',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
        ),
        _SettingsRow(
          label: context.tr('本地离线计算'),
          control: _CompactOutlinedButton(
            key: const ValueKey('windows-settings-check-updates'),
            label: context.tr('检查更新'),
            onPressed: widget.onCheckUpdates,
          ),
        ),
      ],
    );
  }
}

class _RailNavItem extends StatelessWidget {
  const _RailNavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = selected
        ? scheme.primary.withValues(
            alpha: scheme.brightness == Brightness.dark ? 0.2 : 0.12,
          )
        : Colors.transparent;
    final fg = selected ? scheme.primary : scheme.onSurface;

    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Radii.field),
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(Radii.field),
          ),
          child: Row(
            children: [
              SizedBox(
                width: kSidebarIconSlotWidth,
                child: Icon(icon, size: 17, color: fg),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: fg,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsGroupCard extends StatelessWidget {
  const _SettingsGroupCard({
    required this.borderColor,
    required this.children,
  });

  final Color borderColor;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final cardBg =
        isDark ? scheme.surfaceContainerLow : scheme.surfaceContainerLowest;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: borderColor, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1)
              Divider(height: 1, thickness: 1, color: borderColor),
          ],
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.label,
    required this.control,
  });

  final String label;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
          const SizedBox(width: 16),
          Flexible(
            flex: 0,
            child: control,
          ),
        ],
      ),
    );
  }
}

class _DesktopDropdownPill<T> extends StatelessWidget {
  const _DesktopDropdownPill({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final borderColor = scheme.outlineVariant.withValues(
      alpha: scheme.brightness == Brightness.dark ? 0.55 : 0.85,
    );
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          borderRadius: BorderRadius.circular(Radii.card),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w500,
              ),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _DesktopSegmentedPill<T> extends StatelessWidget {
  const _DesktopSegmentedPill({
    super.key,
    required this.selected,
    required this.options,
    required this.onChanged,
  });

  final T selected;
  final List<({T value, String label})> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final borderColor =
        scheme.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.85);
    final trackColor =
        scheme.surfaceContainerHighest.withValues(alpha: isDark ? 0.55 : 0.7);
    final activeColor =
        isDark ? scheme.primary.withValues(alpha: 0.24) : scheme.surface;
    final activeTextColor = isDark ? scheme.primary : scheme.onSurface;

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in options)
            _SegmentButton(
              label: option.label,
              selected: option.value == selected,
              activeColor: activeColor,
              activeTextColor: activeTextColor,
              onTap: () => onChanged(option.value),
            ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.label,
    required this.selected,
    required this.activeColor,
    required this.activeTextColor,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color activeColor;
  final Color activeTextColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Radii.pill),
        child: Container(
          constraints: const BoxConstraints(minHeight: 30),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? activeColor : Colors.transparent,
            borderRadius: BorderRadius.circular(Radii.pill),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: selected ? activeTextColor : scheme.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
          ),
        ),
      ),
    );
  }
}

class _CompactOutlinedButton extends StatelessWidget {
  const _CompactOutlinedButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = destructive ? scheme.error : scheme.onSurface;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        side: BorderSide(
          color: (destructive && onPressed != null
                  ? scheme.error
                  : scheme.outlineVariant)
              .withValues(alpha: 0.75),
          width: 1,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.field),
        ),
        textStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w500,
            ),
      ),
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

class _CompactStepper extends StatelessWidget {
  const _CompactStepper({
    required this.decrementKey,
    required this.incrementKey,
    required this.valueLabel,
    required this.canDecrement,
    required this.canIncrement,
    required this.onDecrement,
    required this.onIncrement,
  });

  final Key decrementKey;
  final Key incrementKey;
  final String valueLabel;
  final bool canDecrement;
  final bool canIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final borderColor = scheme.outlineVariant.withValues(
      alpha: scheme.brightness == Brightness.dark ? 0.55 : 0.85,
    );
    return Container(
      height: 34,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.field),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _StepperButton(
            key: decrementKey,
            icon: Icons.remove_rounded,
            onPressed: canDecrement ? onDecrement : null,
          ),
          Container(
            width: 1,
            height: 20,
            color: borderColor,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              valueLabel,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ),
          Container(
            width: 1,
            height: 20,
            color: borderColor,
          ),
          _StepperButton(
            key: incrementKey,
            icon: Icons.add_rounded,
            onPressed: canIncrement ? onIncrement : null,
          ),
        ],
      ),
    );
  }
}

class _StepperButton extends StatelessWidget {
  const _StepperButton({
    super.key,
    required this.icon,
    required this.onPressed,
  });

  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(Radii.field),
      child: SizedBox(
        width: 32,
        height: 32,
        child: Icon(
          icon,
          size: 16,
          color: onPressed == null
              ? scheme.onSurface.withValues(alpha: 0.3)
              : scheme.onSurface,
        ),
      ),
    );
  }
}

class _KeycapBadge extends StatelessWidget {
  const _KeycapBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final borderColor = scheme.outlineVariant.withValues(
      alpha: scheme.brightness == Brightness.dark ? 0.55 : 0.85,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(Radii.chip),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
      ),
    );
  }
}
