import 'dart:async';

import 'package:flutter/material.dart';
import '../widgets/compact_controls.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../app_info.dart';
import '../../platform/native_bridge_contract.dart';
import '../../state/drafts.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../../theme/workspace_layout.dart';
import '../page_scaffold.dart';
import '../widgets/appearance_settings_panel.dart';
import '../widgets/fps_monitor.dart';
import '../widgets/storage_and_export_panel.dart';
import '../widgets/widgets.dart';
import 'surveyor_profile_page.dart';

/// 设置页：主题、角度格式、小数位与反馈。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, this.fullscreen = false});

  final bool fullscreen;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final drafts = DraftScope.maybeOf(context);
    final savedDraftCount = drafts?.savedCount ?? 0;
    final scheme = Theme.of(context).colorScheme;
    return PageScaffold(
      fullscreen: fullscreen,
      title: '设置',
      // Settings are persisted locally on device.
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InputDecorator(
                  decoration: InputDecoration(labelText: context.tr('语言')),
                  child: DropdownButtonHideUnderline(
                      child: DropdownButton<AppLanguage>(
                          key: const ValueKey('app-language'),
                          value: s.language,
                          isExpanded: true,
                          isDense: true,
                          items: [for (final language in AppLanguage.values) DropdownMenuItem(value: language, child: Text(language.nativeName ?? context.tr('跟随系统')))],
                          onChanged: (language) {
                            if (language != null) s.setLanguage(language);
                          }))),
              // Language preference covers navigation, toolbox, settings, and calculation pages.
            ],
          ),
        ),
        const SizedBox(height: Insets.m),
        SurfaceCard(
            padding: EdgeInsets.zero,
            child: ChoiceTile(
                key: const ValueKey('settings-surveyor-profile-tile'),
                icon: Icons.person_outline_rounded,
                title: s.surveyObserver.trim().isEmpty ? '个人测绘档案与作业热力图' : s.surveyObserver.trim(),
                subtitle: s.surveyProjectName.trim().isEmpty
                    ? '查看 365 天作业热力图、限差合格率并设置导出签字信息'
                    : '${s.surveyorTeam.trim().isNotEmpty ? '${s.surveyorTeam.trim()} · ' : ''}${s.surveyProjectName.trim()}',
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SurveyorProfilePage())))),
        const SizedBox(height: Insets.l),
        const SectionHeader(title: '视觉风格'),
        const SizedBox(height: Insets.s),
        const SurfaceCard(padding: EdgeInsets.symmetric(horizontal: Insets.l, vertical: Insets.xs), child: VisualStyleSettingsPanel(desktop: false)),
        const SizedBox(height: Insets.l),
        const SectionHeader(title: '外观与导航'),
        const SizedBox(height: Insets.s),
        SurfaceCard(
          padding: const EdgeInsets.fromLTRB(Insets.l, Insets.xs, Insets.l, Insets.xs),
          child: Column(
            children: [
              SurveySwitchTile(
                  key: const ValueKey('skip-startup-animation'),
                  contentPadding: EdgeInsets.zero,
                  value: s.skipStartupAnimation,
                  onChanged: s.setSkipStartupAnimation,
                  title: const LocalText('跳过开屏动画（极速启动）')),
              const Divider(height: 1),
              if (WorkspaceHost.isAndroid(context)) ...[
                SurveySwitchTile(
                    key: const ValueKey('android-portrait-glass-nav-setting'),
                    contentPadding: EdgeInsets.zero,
                    value: s.portraitGlassNav,
                    onChanged: s.setPortraitGlassNav,
                    title: const LocalText('竖屏启用液态玻璃底部导航栏'),
                    subtitle: const LocalText('手机与平板竖屏时以底部悬浮胶囊栏替代侧栏导航', style: TextStyle(fontSize: 11.5))),
                const Divider(height: 1)
              ],
              SurveySwitchTile(
                  key: const ValueKey('sidebar-auto-collapse-setting'),
                  contentPadding: EdgeInsets.zero,
                  value: s.sidebarAutoCollapse,
                  onChanged: s.setSidebarAutoCollapse,
                  title: const LocalText('选择工具后自动收起侧边栏'),
                  subtitle: const LocalText('平板与宽屏开启后点选工具自动收起侧栏，关闭时保持展开方便连切', style: TextStyle(fontSize: 11.5))),
              const Divider(height: 1),
              // Translucent backdrop for floating bars, capsules, popovers and modals.
              SurveySwitchTile(
                  key: const ValueKey('settings-liquid-glass-toggle'),
                  contentPadding: EdgeInsets.zero,
                  value: s.floatingGlassNav,
                  onChanged: s.setGlassNav,
                  title: Text(context.tr('液态玻璃'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: const LocalText('开启采用 Apple 液态玻璃规范与苹果图标，关闭采用 Google Material 3 设计语言', style: TextStyle(fontSize: 11.5))),
            ],
          ),
        ),
        const SizedBox(height: Insets.l),
        const SectionHeader(title: '输入与显示'),
        const SizedBox(height: Insets.s),
        SurfaceCard(
            padding: const EdgeInsets.all(Insets.l),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const LocalText('角度输入格式', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                  context.tr(switch (s.angleMode) {
                    AngleInputMode.dmsCompact => '度分秒分格（度°/分′/秒″）：空格或小数点自动跳格，也支持粘贴 GG.MMSS',
                    AngleInputMode.decimalDegrees => '十进制度：90.5 表示 90°30′00″（亦兼容空格或小数点直填度分秒）',
                    AngleInputMode.radians => '弧度：π rad = 180°，请输入数值'
                  }),
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
              const SizedBox(height: Insets.s),
              SurveySegmentedControl<AngleInputMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: AngleInputMode.dmsCompact, label: LocalText('度分秒')),
                    ButtonSegment(value: AngleInputMode.decimalDegrees, label: LocalText('十进制度')),
                    ButtonSegment(value: AngleInputMode.radians, label: LocalText('弧度'))
                  ],
                  selected: {s.angleMode},
                  onSelectionChanged: (v) => s.setAngleMode(v.first)),
              const SizedBox(height: Insets.l),
              const LocalText('长度输入量级', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(context.tr('当前按 {unit} 录入与显示（1 m = 100 cm = 1000 mm 自动换算，默认米制）', {'unit': '${context.tr(s.lengthUnit.label)} (${s.lengthUnit.symbol})'}),
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
              const SizedBox(height: Insets.s),
              SurveySegmentedControl<LengthUnit>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: LengthUnit.meter, label: LocalText('米 (m)')),
                    ButtonSegment(value: LengthUnit.centimeter, label: LocalText('厘米 (cm)')),
                    ButtonSegment(value: LengthUnit.millimeter, label: LocalText('毫米 (mm)'))
                  ],
                  selected: {s.lengthUnit},
                  onSelectionChanged: (v) => s.setLengthUnit(v.first)),
              const SizedBox(height: Insets.l),
              _Stepper(
                  label: '坐标小数位',
                  helper: '长度与坐标的显示位数',
                  value: '${s.coordDigits}',
                  onMinus: s.coordDigits > 0 ? () => s.setCoordDigits(s.coordDigits - 1) : null,
                  onPlus: s.coordDigits < 6 ? () => s.setCoordDigits(s.coordDigits + 1) : null),
              const SizedBox(height: Insets.m),
              _Stepper(
                  label: '角度秒小数位',
                  helper: '秒值显示位数，0–3',
                  value: '${s.angleSecDigits}',
                  onMinus: s.angleSecDigits > 0 ? () => s.setAngleSecDigits(s.angleSecDigits - 1) : null,
                  onPlus: s.angleSecDigits < 3 ? () => s.setAngleSecDigits(s.angleSecDigits + 1) : null),
              const SizedBox(height: Insets.m),
              Divider(color: scheme.outlineVariant.withValues(alpha: 0.5), height: 0.5, thickness: 0.5),
              SurveySwitchTile(
                  key: const ValueKey('settings-auto-advance-input'),
                  contentPadding: EdgeInsets.zero,
                  value: s.autoAdvanceInput,
                  onChanged: s.setAutoAdvanceInput,
                  title: const LocalText('外业手簿录入自动跳格', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: const LocalText('水准 4 位毫米读数及度分秒分/秒满 2 位后自动跳至下一输入框', style: TextStyle(fontSize: 11.5))),
              SurveySwitchTile(
                  key: const ValueKey('settings-half-to-even'),
                  contentPadding: EdgeInsets.zero,
                  value: s.surveyHalfToEvenRounding,
                  onChanged: s.setSurveyHalfToEvenRounding,
                  title: const LocalText('四舍六入五成双修约 (GB/T 8170)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
              const SizedBox(height: Insets.xs),
              InputDecorator(
                  decoration: InputDecoration(isDense: true, labelText: context.tr('国家高程基准预设')),
                  child: DropdownButtonHideUnderline(
                      child: DropdownButton<SurveyHeightDatumPreset>(
                          key: const ValueKey('settings-height-datum'),
                          value: s.heightDatumPreset,
                          isExpanded: true,
                          isDense: true,
                          items: [for (final d in SurveyHeightDatumPreset.values) DropdownMenuItem(value: d, child: LocalText(d.label))],
                          onChanged: (d) {
                            if (d != null) s.setHeightDatumPreset(d);
                          })))
            ])),
        const SizedBox(height: Insets.l),
        const SectionHeader(title: '交互'),
        const SizedBox(height: Insets.s),
        SurfaceCard(
          padding: const EdgeInsets.symmetric(horizontal: Insets.l, vertical: Insets.s),
          child: Column(
            children: [
              // Subtle haptic feedback on button taps and copy actions.
              SurveySwitchTile(
                  contentPadding: EdgeInsets.zero,
                  value: s.haptic,
                  onChanged: s.setHaptic,
                  title: const LocalText('触感反馈', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
              Divider(color: scheme.outlineVariant.withValues(alpha: 0.5), height: 0.5, thickness: 0.5),
              // Keep screen awake for continuous field surveying.
              SurveySwitchTile(
                  contentPadding: EdgeInsets.zero,
                  value: s.keepScreenOn,
                  onChanged: s.setKeepScreenOn,
                  title: const LocalText('外业保持屏幕常亮', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
              Divider(color: scheme.outlineVariant.withValues(alpha: 0.5), height: 0.5, thickness: 0.5),
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: Insets.m),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      const Expanded(child: LocalText('屏幕帧率', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                      ValueListenableBuilder<double?>(
                          valueListenable: NativeWindowBridge.refreshRateListenable,
                          builder: (context, hz, _) {
                            final androidMax = WorkspaceHost.isAndroid(context) && s.highRefreshRate;
                            final modeText = context.tr(androidMax ? '原生最高刷' : '跟随系统');
                            final label = hz != null ? '$modeText · ${hz.round()} Hz' : modeText;
                            return Text(label,
                                key: const ValueKey('android-settings-refresh-rate'),
                                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()]));
                          })
                    ]),
                    if (WorkspaceHost.isAndroid(context)) ...[
                      const SizedBox(height: Insets.s),
                      SurveySegmentedControl<bool>(
                          key: const ValueKey('android-refresh-rate-mode'),
                          showSelectedIcon: false,
                          segments: const [ButtonSegment(value: true, label: LocalText('原生最高刷')), ButtonSegment(value: false, label: LocalText('跟随系统'))],
                          selected: {s.highRefreshRate},
                          onSelectionChanged: (v) {
                            final next = v.first;
                            unawaited(s.setHighRefreshRate(next));
                            unawaited(NativeWindowBridge.syncDisplayRefreshRate(forceMax: next));
                          }),
                      const SizedBox(height: 6),
                      Text(context.tr('锁定屏幕支持的最高原生刷新率（120/144/165Hz），关闭则交由系统动态调度'), style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 4),
                      const SurveyFpsInlineReadout()
                    ]
                  ])),
              Divider(color: scheme.outlineVariant.withValues(alpha: 0.5), height: 0.5, thickness: 0.5),
              SurveySwitchTile(
                  key: const ValueKey('settings-fps-overlay'),
                  contentPadding: EdgeInsets.zero,
                  value: s.showFpsOverlay,
                  onChanged: s.setShowFpsOverlay,
                  title: const LocalText('实测帧率监测', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: Text(context.tr('在屏幕顶部显示实时渲染 FPS 与单帧耗时'), style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant))),
            ],
          ),
        ),
        const SizedBox(height: Insets.l),
        const SectionHeader(title: '设备存储、归档与导出历史'),
        const SizedBox(height: Insets.s),
        const SurfaceCard(padding: EdgeInsets.all(Insets.l), child: StorageAndExportPanel(desktop: false)),
        const SizedBox(height: Insets.l),
        const SectionHeader(title: '数据与提示'),
        const SizedBox(height: Insets.s),
        SurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              SurveyPopconfirm(
                  title: '恢复默认录入参数？',
                  description: '将重置为 米 (m) · 度分秒 · 坐标 3 位 · 秒 1 位',
                  confirmLabel: '恢复默认',
                  onConfirm: () async {
                    await s.resetInputDefaults();
                    if (!context.mounted) return;
                    SurveyToast.success(context, '已恢复默认录入参数');
                  },
                  builder: (ctx, open) =>
                      ChoiceTile(icon: Icons.tune_rounded, iconColor: IosColors.orange(scheme.brightness), title: '恢复默认录入参数', subtitle: '重置长度量级、角度格式与显示小数位', onTap: open)),
              Divider(color: scheme.outlineVariant.withValues(alpha: 0.5), height: 0.5, thickness: 0.5, indent: Insets.l, endIndent: Insets.l),
              ChoiceTile(
                  icon: Icons.cleaning_services_outlined,
                  iconColor: IosColors.red(scheme.brightness),
                  title: '清空全部本地草稿',
                  subtitle: savedDraftCount == 0 ? '当前没有已保存的工具草稿' : context.tr('当前共保存 {count} 个工具页的草稿输入', {'count': savedDraftCount}),
                  onTap: () async {
                    if (drafts == null || savedDraftCount == 0) {
                      SurveyToast.info(context, '当前没有可清空的本地草稿');
                      return;
                    }
                    final confirmed = await SurveyModal.confirm(context,
                        title: '清空全部本地草稿？',
                        subtitle: '不可撤销的本地清理操作',
                        message: context.tr('将删除全部 {count} 个工具页的已保存输入，且无法恢复。', {'count': savedDraftCount}),
                        confirmLabel: '确认清空',
                        destructive: true);
                    if (!confirmed || !context.mounted) return;
                    await drafts.clearAll();
                    if (!context.mounted) return;
                    SurveyToast.success(context, '已清空全部本地草稿');
                  })
            ])),
        const SizedBox(height: Insets.l),
        const SectionHeader(title: '关于'),
        const SizedBox(height: Insets.s),
        SurfaceCard(
            padding: const EdgeInsets.all(Insets.l),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(13)),
                    child: Icon(Icons.architecture, color: scheme.primary, size: 22)),
                const SizedBox(width: Insets.m),
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text(kAppName, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(context.tr('版本 {version} · 离线计算', {'version': kAppVersion}), style: const TextStyle(fontSize: 11.5))
                ])),
                const Flexible(child: Pill(label: 'Android · Windows', tone: PillTone.neutral))
              ]),
              const SizedBox(height: Insets.m),
              Row(children: [
                Flexible(child: Text(context.tr('计算核心引擎'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant))),
                const SizedBox(width: Insets.s),
                Expanded(
                    child: Text('SurveyCore · Rust FFI',
                        textAlign: TextAlign.end,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.primary)))
              ]),
              const SizedBox(height: Insets.m),
              Text(context.tr('包含 {count} 条内置公式，覆盖坐标反算与放样、导线与水准平差、圆曲线与缓和曲线、竖曲线、面积与土方、精度评定与单位换算。所有计算在本地完成，不上传任何数据。计算结果用于辅助作业，正式成果请按规范复核。', {'count': kFormulaLibrary.length}),
                  style: TextStyle(fontSize: 12, height: 1.6, color: scheme.onSurfaceVariant))
            ])),
      ],
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, this.helper, this.onMinus, this.onPlus});

  final String label;
  final String value;
  final String? helper;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(children: [
      Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.tr(label), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        if (helper != null) Text(context.tr(helper!), style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant))
      ])),
      IconButton(onPressed: onMinus, icon: const Icon(Icons.remove_circle_outline, size: 20)),
      SizedBox(
          width: 28,
          child: Text(value, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]))),
      IconButton(onPressed: onPlus, icon: const Icon(Icons.add_circle_outline, size: 20))
    ]);
  }
}
