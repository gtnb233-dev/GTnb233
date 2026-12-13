import 'dart:async';

import 'package:flutter/material.dart';

import '../../export/export_service.dart';
import '../../l10n/survey_strings.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'overlays.dart';

/// 导出弹窗中使用的工程表头哨兵值。
const String kExportHeaderMenuValue = '__export_header__';

/// 打开可选的「工程表头设置」弹窗（导出 Excel / PNG / TXT / CSV 时自动写入并记住上次内容）。
Future<void> showSurveyExportHeaderModal(
  BuildContext context, {
  Map<ExportFormat, FutureOr<void> Function()>? exporters,
}) {
  return SurveyModal.show<void>(
    context,
    title: '工程表头设置',
    subtitle: '导出时将自动写入表头，平时自动记住上次填写内容',
    icon: Icons.assignment_outlined,
    tone: ModalTone.info,
    maxWidth: 480,
    child: _SurveyExportHeaderEditor(exporters: exporters),
  );
}

class _SurveyExportHeaderEditor extends StatefulWidget {
  const _SurveyExportHeaderEditor({this.exporters});

  final Map<ExportFormat, FutureOr<void> Function()>? exporters;

  @override
  State<_SurveyExportHeaderEditor> createState() =>
      _SurveyExportHeaderEditorState();
}

class _SurveyExportHeaderEditorState extends State<_SurveyExportHeaderEditor> {
  late final TextEditingController _projectCtrl;
  late final TextEditingController _instCtrl;
  late final TextEditingController _obsCtrl;
  late final TextEditingController _chkCtrl;
  late final TextEditingController _dateCtrl;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _projectCtrl = TextEditingController();
    _instCtrl = TextEditingController();
    _obsCtrl = TextEditingController();
    _chkCtrl = TextEditingController();
    _dateCtrl = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final s = SettingsScope.maybeRead(context);
    if (s != null) {
      _projectCtrl.text = s.surveyProjectName;
      _instCtrl.text = s.surveyInstrument;
      _obsCtrl.text = s.surveyObserver;
      _chkCtrl.text = s.surveyChecker;
      if (s.surveyDate.trim().isEmpty) {
        final now = DateTime.now();
        final m = now.month.toString().padLeft(2, '0');
        final d = now.day.toString().padLeft(2, '0');
        _dateCtrl.text = '${now.year}-$m-$d';
      } else {
        _dateCtrl.text = s.surveyDate;
      }
    }
  }

  @override
  void dispose() {
    _projectCtrl.dispose();
    _instCtrl.dispose();
    _obsCtrl.dispose();
    _chkCtrl.dispose();
    _dateCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final s = SettingsScope.maybeRead(context);
    if (s == null) return;
    await s.updateSurveyHeader(
      projectName: _projectCtrl.text,
      instrument: _instCtrl.text,
      observer: _obsCtrl.text,
      checker: _chkCtrl.text,
      date: _dateCtrl.text,
    );
  }

  Widget _field({
    required Key fieldKey,
    required String label,
    required TextEditingController controller,
    String? hint,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.tr(label),
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 5),
        TextField(
          key: fieldKey,
          controller: controller,
          onChanged: (_) => unawaited(_save()),
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            hintText: hint == null ? null : context.tr(hint),
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.maybeOf(context);
    final scheme = Theme.of(context).colorScheme;
    final exporters = widget.exporters;
    final formats = exporters == null
        ? const <ExportFormat>[]
        : ExportFormat.values.where(exporters.containsKey).toList();

    return Column(
      key: const ValueKey('csms-survey-header-bar'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(
          fieldKey: const ValueKey('csms-header-input-project'),
          label: '工程名称',
          controller: _projectCtrl,
          hint: '可选',
        ),
        const SizedBox(height: Insets.s),
        Row(
          children: [
            Expanded(
              child: _field(
                fieldKey: const ValueKey('csms-header-input-instrument'),
                label: '仪器型号',
                controller: _instCtrl,
                hint: '可选',
              ),
            ),
            const SizedBox(width: Insets.s),
            Expanded(
              child: _field(
                fieldKey: const ValueKey('csms-header-input-date'),
                label: '日期',
                controller: _dateCtrl,
              ),
            ),
          ],
        ),
        const SizedBox(height: Insets.s),
        Row(
          children: [
            Expanded(
              child: _field(
                fieldKey: const ValueKey('csms-header-input-observer'),
                label: '观测',
                controller: _obsCtrl,
                hint: '可选',
              ),
            ),
            const SizedBox(width: Insets.s),
            Expanded(
              child: _field(
                fieldKey: const ValueKey('csms-header-input-checker'),
                label: '校核',
                controller: _chkCtrl,
                hint: '可选',
              ),
            ),
          ],
        ),
        if (s != null) ...[
          const SizedBox(height: Insets.m),
          Text(
            context.tr('坐标系与高程基准'),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: Insets.xs,
            runSpacing: Insets.xs,
            children: [
              for (final preset in WorkspaceCoordinatePreset.values)
                ChoiceChip(
                  label: Text(
                    context.tr(preset.label),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  visualDensity: VisualDensity.compact,
                  selected: s.workspaceCoordinatePreset == preset,
                  onSelected: (_) => s.setWorkspaceCoordinatePreset(preset),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: Insets.xs,
            runSpacing: Insets.xs,
            children: [
              for (final datum in SurveyHeightDatumPreset.values)
                ChoiceChip(
                  label: Text(
                    context.tr(datum.label),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  visualDensity: VisualDensity.compact,
                  selected: s.heightDatumPreset == datum,
                  onSelected: (_) => s.setHeightDatumPreset(datum),
                ),
            ],
          ),
        ],
        if (formats.isNotEmpty) ...[
          const SizedBox(height: Insets.m),
          Divider(
            height: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.35),
          ),
          const SizedBox(height: Insets.s),
          Text(
            context.tr('立即导出'),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: Insets.xs,
            runSpacing: Insets.xs,
            children: [
              for (final f in formats)
                OutlinedButton.icon(
                  onPressed: () async {
                    await _save();
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    await exporters![f]?.call();
                  },
                  icon: Icon(
                    switch (f) {
                      ExportFormat.xlsx => Icons.grid_on_outlined,
                      ExportFormat.png => Icons.image_outlined,
                      ExportFormat.csv => Icons.table_chart_outlined,
                      ExportFormat.txt => Icons.description_outlined,
                      ExportFormat.dxf => Icons.layers_outlined,
                    },
                    size: 15,
                  ),
                  label: Text(
                    context.tr(f.label),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: Insets.m),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            key: const ValueKey('csms-header-done'),
            onPressed: () async {
              await _save();
              if (!context.mounted) return;
              Navigator.of(context).pop();
              SurveyToast.success(context, '已保存工程表头');
            },
            child: Text(context.tr('保存表头')),
          ),
        ),
      ],
    );
  }
}
