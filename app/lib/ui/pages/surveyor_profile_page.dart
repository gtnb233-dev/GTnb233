import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/survey_strings.dart';
import '../../nav/tools.dart';
import '../../state/activity_tracker.dart';
import '../../state/control_points.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../page_scaffold.dart';
import '../widgets/widgets.dart';

enum _HeatmapRange { daily, weekly, cumulative }

/// Offline Surveyor Profile & 365-Day Field Activity Heatmap Page.
///
/// Mirrors the clean stats strip + 365-day dot-matrix heatmap + insights design,
/// tailored for surveying workflows (and synced directly to export report headers).
class SurveyorProfilePage extends StatefulWidget {
  const SurveyorProfilePage({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<SurveyorProfilePage> createState() => _SurveyorProfilePageState();
}

class _SurveyorProfilePageState extends State<SurveyorProfilePage> {
  _HeatmapRange _range = _HeatmapRange.daily;

  @override
  void initState() {
    super.initState();
    unawaited(SurveyActivityTracker.instance.load());
  }

  Future<void> _editProfile(BuildContext context, AppSettings s) async {
    final nameCtrl = TextEditingController(text: s.surveyObserver);
    final teamCtrl = TextEditingController(text: s.surveyorTeam);
    final projCtrl = TextEditingController(text: s.surveyProjectName);
    final instCtrl = TextEditingController(text: s.surveyInstrument);
    final checkerCtrl = TextEditingController(text: s.surveyChecker);

    final ok = await SurveyModal.show<bool>(context,
        title: '编辑测绘员档案',
        subtitle: '保存后将自动带入导出的 Excel / CSV / TXT 成果表头与签字栏',
        maxWidth: 440,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: nameCtrl, decoration: InputDecoration(isDense: true, labelText: context.tr('测绘员 / 观测员'))),
          const SizedBox(height: Insets.s),
          TextField(controller: teamCtrl, decoration: InputDecoration(isDense: true, labelText: context.tr('班组 / 单位'))),
          const SizedBox(height: Insets.s),
          TextField(controller: projCtrl, decoration: InputDecoration(isDense: true, labelText: context.tr('当前工程名称 / 编号'))),
          const SizedBox(height: Insets.s),
          TextField(controller: instCtrl, decoration: InputDecoration(isDense: true, labelText: context.tr('常用仪器型号 / 编号'))),
          const SizedBox(height: Insets.s),
          TextField(controller: checkerCtrl, decoration: InputDecoration(isDense: true, labelText: context.tr('默认复核员'))),
          const SizedBox(height: Insets.m),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.tr('取消'))),
            const SizedBox(width: 8),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(context.tr('保存档案')))
          ])
        ]));
    if (ok == true) {
      await s.updateSurveyHeader(observer: nameCtrl.text.trim(), projectName: projCtrl.text.trim(), instrument: instCtrl.text.trim(), checker: checkerCtrl.text.trim());
      await s.setSurveyorTeam(teamCtrl.text.trim());
      if (context.mounted) SurveyToast.success(context, '测绘员档案已更新，导出报表将自动带入');
    }
    nameCtrl.dispose();
    teamCtrl.dispose();
    projCtrl.dispose();
    instCtrl.dispose();
    checkerCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final cpCount = ControlPointScope.maybeOf(context)?.points.length ?? 0;
    final scheme = Theme.of(context).colorScheme;
    final tracker = SurveyActivityTracker.instance;

    final body = ListenableBuilder(
        listenable: tracker,
        builder: (context, _) {
          final displayName = s.surveyObserver.trim().isEmpty ? context.tr('外业测绘员') : s.surveyObserver.trim();
          final subtitleParts = <String>[
            if (s.surveyorTeam.trim().isNotEmpty) s.surveyorTeam.trim(),
            if (s.surveyProjectName.trim().isNotEmpty) s.surveyProjectName.trim(),
            if (s.surveyInstrument.trim().isNotEmpty) s.surveyInstrument.trim()
          ];
          final passRate = tracker.tolerancePassRate;
          final topTools = tracker.topTools(limit: 3);

          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // Header Avatar & Profile Card
            SurfaceCard(
                padding: const EdgeInsets.all(Insets.l),
                child: Column(children: [
                  CircleAvatar(
                      radius: 28,
                      backgroundColor: scheme.primaryContainer,
                      child: Text(displayName.substring(0, 1).toUpperCase(), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer))),
                  const SizedBox(height: 10),
                  Text(displayName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(subtitleParts.isEmpty ? context.tr('点击右上「编辑档案」完善班组、工程与仪器信息') : subtitleParts.join(' · '),
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                      key: const ValueKey('profile-edit-btn'),
                      onPressed: () => _editProfile(context, s),
                      icon: const Icon(Icons.edit_outlined, size: 15),
                      label: Text(context.tr('编辑档案')))
                ])),
            const SizedBox(height: Insets.m),
            // 5 KPI Strip
            SurfaceCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                child: Wrap(alignment: WrapAlignment.spaceEvenly, spacing: 16, runSpacing: 12, children: [
                  _KpiCell(value: '${tracker.totalCalculations}', label: context.tr('累计计算')),
                  _KpiCell(value: '${tracker.totalStationsProcessed}', label: context.tr('累计测站/点')),
                  _KpiCell(value: '$cpCount', label: context.tr('控制点总数')),
                  _KpiCell(value: '${tracker.currentStreakDays()} 天', label: context.tr('当前连续作业')),
                  _KpiCell(value: '${s.exportHistory.length}', label: context.tr('导出成果数'))
                ])),
            const SizedBox(height: Insets.l),
            // 365-Day Activity Heatmap
            Row(children: [
              Expanded(child: Text(context.tr('测绘作业活动热力图'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
              SegmentedButton<_HeatmapRange>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                      visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap, textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 11.5))),
                  segments: [
                    ButtonSegment(value: _HeatmapRange.daily, label: Text(context.tr('每天'))),
                    ButtonSegment(value: _HeatmapRange.weekly, label: Text(context.tr('每周'))),
                    ButtonSegment(value: _HeatmapRange.cumulative, label: Text(context.tr('累计')))
                  ],
                  selected: {_range},
                  onSelectionChanged: (v) => setState(() => _range = v.first))
            ]),
            const SizedBox(height: Insets.s),
            SurfaceCard(
                padding: const EdgeInsets.all(Insets.m),
                child: SizedBox(
                    height: 112,
                    child: CustomPaint(
                        painter: _ActivityHeatmapPainter(
                            dailyCounts: tracker.dailyCounts,
                            range: _range,
                            accent: scheme.primary,
                            emptyColor: scheme.surfaceContainerHighest,
                            labelColor: scheme.onSurfaceVariant),
                        size: Size.infinite))),
            const SizedBox(height: Insets.l),
            // Insights Section
            Text(context.tr('作业洞察'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: Insets.s),
            SurfaceCard(
                padding: const EdgeInsets.symmetric(horizontal: Insets.l, vertical: Insets.s),
                child: Column(children: [
                  _InsightRow(label: context.tr('已探索工具数'), value: '${tracker.exploredToolCount} / ${kTools.length}'),
                  const Divider(height: 1),
                  _InsightRow(label: context.tr('限差一次性合格率'), value: passRate == null ? context.tr('暂无记录') : '${(passRate * 100).toStringAsFixed(1)}%'),
                  const Divider(height: 1),
                  _InsightRow(label: context.tr('最长连续作业'), value: '${tracker.longestStreakDays()} 天'),
                  const Divider(height: 1),
                  _InsightRow(
                      label: context.tr('最常用测绘工具'),
                      value: topTools.isEmpty ? context.tr('暂无记录') : topTools.map((e) => '${toolById(e.key)?.title ?? e.key} (${e.value})').join(' · '))
                ]))
          ]);
        });

    if (widget.embedded) return body;
    return DetailScaffold(title: '个人测绘档案', subtitle: '本地离线作业热力图与导出签字信息', children: [body]);
  }
}

class _KpiCell extends StatelessWidget {
  const _KpiCell({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text(value, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
      const SizedBox(height: 3),
      Text(label, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant))
    ]);
  }
}

class _InsightRow extends StatelessWidget {
  const _InsightRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          Text(label, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          const SizedBox(width: 12),
          Expanded(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis))
        ]));
  }
}

class _ActivityHeatmapPainter extends CustomPainter {
  _ActivityHeatmapPainter({required this.dailyCounts, required this.range, required this.accent, required this.emptyColor, required this.labelColor});

  final Map<String, int> dailyCounts;
  final _HeatmapRange range;
  final Color accent;
  final Color emptyColor;
  final Color labelColor;

  @override
  void paint(Canvas canvas, Size size) {
    const weeks = 52;
    const rows = 7;
    const bottomLabelH = 18.0;
    final gridH = size.height - bottomLabelH;
    final cellStepX = size.width / weeks;
    final cellStepY = gridH / rows;
    final radius = math.min(cellStepX, cellStepY) * 0.36;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = today.subtract(const Duration(days: weeks * rows - 1));

    var maxVal = 1;
    final values = List<int>.filled(weeks * rows, 0);
    var running = 0;
    for (var i = 0; i < values.length; i++) {
      final dt = start.add(Duration(days: i));
      final c = dailyCounts[SurveyActivityTracker.dayKey(dt)] ?? 0;
      if (range == _HeatmapRange.cumulative) {
        running += c;
        values[i] = running;
      } else if (range == _HeatmapRange.weekly) {
        final wk = i ~/ 7;
        var sum = 0;
        for (var d = wk * 7; d < math.min(values.length, (wk + 1) * 7); d++) {
          sum += dailyCounts[SurveyActivityTracker.dayKey(start.add(Duration(days: d)))] ?? 0;
        }
        values[i] = sum;
      } else {
        values[i] = c;
      }
      if (values[i] > maxVal) maxVal = values[i];
    }

    final paint = Paint()..isAntiAlias = true;
    for (var col = 0; col < weeks; col++) {
      for (var row = 0; row < rows; row++) {
        final idx = col * rows + row;
        final v = values[idx];
        if (v <= 0) {
          paint.color = emptyColor.withValues(alpha: 0.55);
        } else {
          final t = (v / maxVal).clamp(0.25, 1.0);
          paint.color = accent.withValues(alpha: t);
        }
        final cx = col * cellStepX + cellStepX * 0.5;
        final cy = row * cellStepY + cellStepY * 0.5;
        canvas.drawCircle(Offset(cx, cy), radius, paint);
      }
    }

    // Month tick labels along bottom
    var lastMonth = -1;
    for (var col = 0; col < weeks; col += 4) {
      final dt = start.add(Duration(days: col * rows));
      if (dt.month == lastMonth) continue;
      lastMonth = dt.month;
      final tp = TextPainter(text: TextSpan(text: '${dt.month}月', style: TextStyle(fontSize: 10, color: labelColor)), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(col * cellStepX, gridH + 3));
    }
  }

  @override
  bool shouldRepaint(covariant _ActivityHeatmapPainter old) => old.dailyCounts != dailyCounts || old.range != range || old.accent != accent;
}
