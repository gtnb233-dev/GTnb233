import 'package:flutter/material.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';
import 'overlays.dart';

/// 自定义点名预设方案。
class PointNamePreset {
  const PointNamePreset({
    required this.label,
    required this.buildNames,
  });

  final String label;
  final List<String> Function(int count, String startName) buildNames;
}

/// 批量/逐点自定义点名（号）与尺号配置弹窗。
///
/// 通过模态框编辑点名，不改变主页面表单字段数量与顺序。
Future<
    ({
      String startName,
      String backRod,
      String frontRod,
      List<String> names,
      String prefix,
      int step,
    })?> showPointNamesDialog(
  BuildContext context, {
  String title = '自定义点名（号）',
  String? startName,
  String startLabel = '起点名',
  required List<String> pointNames,
  String Function(int index, String prevPoint)? stationLabelBuilder,
  List<PointNamePreset>? presets,
  bool isClosed = false,
  bool showRodFields = false,
  String backRodLabel = '',
  String frontRodLabel = '',
  String? sequencePrefix,
  int sequenceStep = 1,
}) {
  return SurveyModal.show<
      ({
        String startName,
        String backRod,
        String frontRod,
        List<String> names,
        String prefix,
        int step,
      })>(
    context,
    title: title,
    subtitle: '自定义点号与尺号将同步用于成果表与导出手簿',
    icon: Icons.edit_note_rounded,
    tone: ModalTone.info,
    maxWidth: 460,
    child: _PointNamesDialog(
      startName: startName,
      startLabel: startLabel,
      pointNames: pointNames,
      stationLabelBuilder: stationLabelBuilder,
      presets: presets,
      isClosed: isClosed,
      showRodFields: showRodFields,
      backRodLabel: backRodLabel,
      frontRodLabel: frontRodLabel,
      sequencePrefix: sequencePrefix,
      sequenceStep: sequenceStep,
    ),
  );
}

class _PointNamesDialog extends StatefulWidget {
  const _PointNamesDialog({
    required this.startName,
    required this.startLabel,
    required this.pointNames,
    required this.stationLabelBuilder,
    required this.presets,
    required this.isClosed,
    required this.showRodFields,
    required this.backRodLabel,
    required this.frontRodLabel,
    required this.sequencePrefix,
    required this.sequenceStep,
  });

  final String? startName;
  final String startLabel;
  final List<String> pointNames;
  final String Function(int index, String prevPoint)? stationLabelBuilder;
  final List<PointNamePreset>? presets;
  final bool isClosed;
  final bool showRodFields;
  final String backRodLabel;
  final String frontRodLabel;
  final String? sequencePrefix;
  final int sequenceStep;

  @override
  State<_PointNamesDialog> createState() => _PointNamesDialogState();
}

class _PointNamesDialogState extends State<_PointNamesDialog> {
  late final TextEditingController _startCtrl;
  late final TextEditingController _backRodCtrl;
  late final TextEditingController _frontRodCtrl;
  late final List<TextEditingController> _nameCtrls;
  late final TextEditingController _prefix;
  late final TextEditingController _step;

  @override
  void initState() {
    super.initState();
    _startCtrl = TextEditingController(text: widget.startName ?? '');
    _backRodCtrl = TextEditingController(text: widget.backRodLabel);
    _frontRodCtrl = TextEditingController(text: widget.frontRodLabel);
    _prefix = TextEditingController(text: widget.sequencePrefix ?? 'TP');
    _step = TextEditingController(text: widget.sequenceStep.toString());
    _nameCtrls = [
      for (final n in widget.pointNames) TextEditingController(text: n),
    ];
  }

  String get _fallbackPrefix {
    final trimmed = _prefix.text.trim();
    return trimmed.isNotEmpty ? trimmed : 'TP';
  }

  @override
  void dispose() {
    _startCtrl.dispose();
    _backRodCtrl.dispose();
    _frontRodCtrl.dispose();
    _prefix.dispose();
    _step.dispose();
    for (final c in _nameCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _applyPrefix(
    String prefix, {
    bool closeToStart = false,
    int step = 1,
    bool syncInputs = false,
  }) {
    final start = _startCtrl.text.trim();
    if (syncInputs) {
      _prefix.text = prefix;
      _step.text = step.toString();
    }
    for (var i = 0; i < _nameCtrls.length; i++) {
      if (closeToStart && i == _nameCtrls.length - 1 && start.isNotEmpty) {
        _nameCtrls[i].text = start;
      } else {
        _nameCtrls[i].text = '$prefix${1 + i * step}';
      }
    }
    setState(() {});
  }

  Widget _labeledField({
    required String label,
    required TextEditingController controller,
    String? hint,
    TextInputType? keyboardType,
    ValueChanged<String>? onChanged,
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
          controller: controller,
          onChanged: onChanged,
          keyboardType: keyboardType,
          decoration: InputDecoration(
            hintText: hint == null ? null : context.tr(hint),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 9,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final presets = widget.presets;
    final startVal = _startCtrl.text.trim().isEmpty
        ? (widget.startName ?? context.tr('起点'))
        : _startCtrl.text.trim();
    final step = int.tryParse(_step.text) ?? 0;
    final validSequence = widget.sequencePrefix == null ||
        (step > 0 && step <= 100000 && _prefix.text.trim().isNotEmpty);
    final seen = <String>{startVal};
    final repeated = <String>{};
    for (var i = 0; i < _nameCtrls.length; i++) {
      final name = _nameCtrls[i].text.trim();
      if (name.isEmpty ||
          (widget.isClosed && i == _nameCtrls.length - 1 && name == startVal)) {
        continue;
      }
      if (!seen.add(name)) repeated.add(name);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.sequencePrefix != null) ...[
          Row(
            children: [
              Expanded(
                child: _labeledField(
                  label: '点号前缀',
                  controller: _prefix,
                  hint: 'TP',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: Insets.s),
              Expanded(
                child: _labeledField(
                  label: '递增步长',
                  controller: _step,
                  hint: '1',
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: validSequence
                  ? () => _applyPrefix(_prefix.text.trim(),
                      closeToStart: widget.isClosed, step: step)
                  : null,
              child: const LocalText('按规则生成点号'),
            ),
          ),
        ],
        Wrap(
          spacing: Insets.xs,
          runSpacing: Insets.xs,
          children: [
            if (presets != null)
              for (final p in presets)
                ActionChip(
                  label: Text(context.tr(p.label),
                      style: const TextStyle(fontSize: 11.5)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    final built = p.buildNames(_nameCtrls.length, startVal);
                    for (var i = 0;
                        i < _nameCtrls.length && i < built.length;
                        i++) {
                      _nameCtrls[i].text = built[i];
                    }
                    setState(() {});
                  },
                )
            else ...[
              ActionChip(
                label: Text(context.tr('转点 TP1, TP2…'),
                    style: const TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                onPressed: () => _applyPrefix(
                  'TP',
                  closeToStart: widget.isClosed,
                  syncInputs: true,
                ),
              ),
              ActionChip(
                label: Text(context.tr('水准点 BM1, BM2…'),
                    style: const TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                onPressed: () => _applyPrefix(
                  'BM',
                  closeToStart: widget.isClosed,
                  syncInputs: true,
                ),
              ),
              ActionChip(
                label: Text(context.tr('测点 P1, P2…'),
                    style: const TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                onPressed: () => _applyPrefix(
                  'P',
                  closeToStart: widget.isClosed,
                  syncInputs: true,
                ),
              ),
              if (_nameCtrls.isNotEmpty && widget.startName != null)
                ActionChip(
                  label: Text(context.tr('末点闭合起点'),
                      style: const TextStyle(fontSize: 11.5)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    _nameCtrls.last.text = startVal;
                    setState(() {});
                  },
                ),
            ],
          ],
        ),
        const SizedBox(height: Insets.m),
        if (widget.startName != null) ...[
          _labeledField(
            label: widget.startLabel,
            controller: _startCtrl,
            hint: '如 BM1',
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: Insets.s),
        ],
        if (widget.showRodFields) ...[
          Row(
            children: [
              Expanded(
                child: _labeledField(
                  label: '后尺号（可选）',
                  controller: _backRodCtrl,
                  hint: '如 5',
                ),
              ),
              const SizedBox(width: Insets.s),
              Expanded(
                child: _labeledField(
                  label: '前尺号（可选）',
                  controller: _frontRodCtrl,
                  hint: '如 6',
                ),
              ),
            ],
          ),
          const SizedBox(height: Insets.m),
        ],
        Text(
          context.tr('各站 / 各点编号'),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: Insets.xs),
        for (var i = 0; i < _nameCtrls.length; i++) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: Insets.s),
            child: Row(
              children: [
                SizedBox(
                  width: 112,
                  child: Text(
                    widget.stationLabelBuilder != null
                        ? widget.stationLabelBuilder!(
                            i,
                            i == 0
                                ? startVal
                                : (_nameCtrls[i - 1].text.trim().isEmpty
                                    ? '$_fallbackPrefix$i'
                                    : _nameCtrls[i - 1].text.trim()),
                          )
                        : context.tr('第 {n} 站前点', {'n': i + 1}),
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: Insets.s),
                Expanded(
                  child: TextField(
                    controller: _nameCtrls[i],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'TP${i + 1}',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (repeated.isNotEmpty)
          LocalText('同名点将作为已有点引用', style: TextStyle(color: scheme.error)),
        const SizedBox(height: Insets.s),
        Divider(
          height: 1,
          color: scheme.outlineVariant.withValues(alpha: 0.35),
        ),
        const SizedBox(height: Insets.m),
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: Insets.s,
            runSpacing: Insets.s,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(context.tr('取消')),
              ),
              FilledButton(
                onPressed: !validSequence
                    ? null
                    : () {
                        Navigator.of(context).pop((
                          startName: _startCtrl.text.trim().isEmpty
                              ? (widget.startName ?? 'BM1')
                              : _startCtrl.text.trim(),
                          backRod: _backRodCtrl.text.trim(),
                          frontRod: _frontRodCtrl.text.trim(),
                          prefix: _fallbackPrefix,
                          step: step > 0 ? step : 1,
                          names: [
                            for (var i = 0; i < _nameCtrls.length; i++)
                              _nameCtrls[i].text.trim().isEmpty
                                  ? '$_fallbackPrefix${i + 1}'
                                  : _nameCtrls[i].text.trim(),
                          ],
                        ));
                      },
                child: Text(context.tr('应用')),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
