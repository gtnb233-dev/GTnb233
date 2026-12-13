import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'foundation.dart';
import 'measurement_units_button.dart';
import 'table_input.dart';

/// 字段外壳：标签 + 可选计数/徽标/微操作 + 输入 + 说明。
class FieldShell extends StatelessWidget {
  const FieldShell({
    super.key,
    required this.label,
    required this.child,
    this.helper,
    this.trailing,
  });

  final String label;
  final Widget child;
  final String? helper;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text(
                context.tr(label),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 0.1,
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
        ),
        const SizedBox(height: 6),
        child,
        if (helper != null && helper!.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            context.tr(helper!),
            style: TextStyle(
              fontSize: 11.5,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
              fontFamily: kSurveyMono,
              fontFamilyFallback: const ['Noto Sans SC'],
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

/// 实数输入格式化：自动将中文全角小数点「。」与负号「－/−」规整为 ASCII，
/// 同时拦截重复小数点与非法位置负号。
class _SignedDecimalFormatter extends TextInputFormatter {
  const _SignedDecimalFormatter({required this.allowNegative});

  final bool allowNegative;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final normalized = newValue.text
        .replaceAll('。', '.')
        .replaceAll('．', '.')
        .replaceAll('－', '-')
        .replaceAll('−', '-')
        .replaceAll('—', '-');

    final buf = StringBuffer();
    var hasDot = false;
    var hasSign = false;
    for (var i = 0; i < normalized.length; i++) {
      final ch = normalized[i];
      if (ch == '-') {
        if (allowNegative && buf.isEmpty && !hasSign) {
          buf.write('-');
          hasSign = true;
        }
      } else if (ch == '.') {
        if (!hasDot) {
          buf.write('.');
          hasDot = true;
        }
      } else if (ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57) {
        buf.write(ch);
      }
    }
    final text = buf.toString();
    final offset = newValue.selection.baseOffset.clamp(0, text.length);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}

/// 规整角度输入中的中文标点、全角符号与空白。
String _normalizeAngleSymbols(String s) => s
    .replaceAll('。', '.')
    .replaceAll('．', '.')
    .replaceAll('－', '-')
    .replaceAll('−', '-')
    .replaceAll('—', '-')
    .replaceAll('\u3000', ' ')
    .replaceAll('：', ':')
    .replaceAll('，', ',')
    .replaceAll("'", '′')
    .replaceAll('’', '′')
    .replaceAll('"', '″')
    .replaceAll('”', '″');

sealed class _AnglePart {}

enum _DmsPart implements _AnglePart { degree, minute, second }

enum _DecPart implements _AnglePart { integer, fraction }

// 分格编辑和整串粘贴共用光标逻辑，秒格的单个小数点不能触发跨格粘贴。
class _AnglePartFormatter extends TextInputFormatter {
  const _AnglePartFormatter({
    required this.part,
    required this.onAdvance,
    required this.onFullPaste,
  });

  final _AnglePart part;
  final VoidCallback onAdvance;
  final String? Function(String raw) onFullPaste;

  bool _isPaste(String norm, TextEditingValue oldValue, int delta) {
    final parts = norm
        .split(RegExp(r'[.\s:°′″度分秒,]+'))
        .where((s) => s.isNotEmpty && s != '-');
    if (parts.length < 2) return false;
    if (part is _DecPart) return true;
    if (delta <= 1 && oldValue.text.isNotEmpty) return false;
    return part != _DmsPart.second ||
        norm.contains(RegExp(r'[\s:°′度分,]')) ||
        '.'.allMatches(norm).length >= 2;
  }

  static String _degree(String norm) {
    final clean = norm.replaceAll(RegExp(r'[^0-9-]'), '');
    return (clean.startsWith('-') ? '-' : '') + _digits(clean, 4);
  }

  static String _digits(String norm, int limit) {
    final digits = norm.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.length > limit ? digits.substring(0, limit) : digits;
  }

  static String _seconds(String norm) {
    final buf = StringBuffer();
    var hasDot = false;
    var intLen = 0;
    var fracLen = 0;
    for (var i = 0; i < norm.length; i++) {
      final ch = norm[i];
      if (ch == '.') {
        if (!hasDot && buf.isNotEmpty) {
          buf.write('.');
          hasDot = true;
        }
      } else if (ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57) {
        if (!hasDot) {
          if (intLen < 3) {
            buf.write(ch);
            intLen++;
          }
        } else if (fracLen < 3) {
          buf.write(ch);
          fracLen++;
        }
      }
    }
    return buf.toString();
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final norm = _normalizeAngleSymbols(newValue.text);
    if (_isPaste(norm, oldValue, newValue.text.length - oldValue.text.length)) {
      final replaced = onFullPaste(norm);
      if (replaced != null) {
        return TextEditingValue(
          text: replaced,
          selection: TextSelection.collapsed(offset: replaced.length),
        );
      }
    }

    final (out, separator) = switch (part) {
      _DmsPart.degree || _DecPart.integer => (_degree(norm), r'[.\s:°]'),
      _DmsPart.minute => (_digits(norm, 3), r"[.\s:′']"),
      _DmsPart.second => (_seconds(norm), r'[\s″"]'),
      _DecPart.fraction => (_digits(norm, 10), r'[\s°]'),
    };
    final jumped = RegExp(separator).hasMatch(norm);
    if (jumped) onAdvance();
    return TextEditingValue(
      text: out,
      selection: TextSelection.collapsed(
        offset: jumped
            ? out.length
            : newValue.selection.baseOffset.clamp(0, out.length),
      ),
    );
  }
}

/// 数值输入框：带实数格式化、等宽数字、轴/量标签、单位胶囊、一键清除与量级自动换算提示。
class NumberField extends StatefulWidget {
  const NumberField({
    super.key,
    required this.controller,
    this.focusNode,
    this.label,
    this.unit,
    this.lengthUnit,
    this.prefixTag,
    this.hint,
    this.helper,
    this.enabled = true,
    this.onChanged,
    this.allowNegative = true,
    this.autofocus = false,
    this.showClearButton = true,
    this.extraFormatters,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? label;
  final String? unit;

  /// 若传入厘米/毫米量级且未显式覆盖 [unit]，自动使用其单位徽标并在下方附「= x.xxxx m」提示。
  final LengthUnit? lengthUnit;
  final String? prefixTag;
  final String? hint;
  final String? helper;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final bool allowNegative;
  final bool autofocus;
  final bool showClearButton;
  final List<TextInputFormatter>? extraFormatters;
  final ValueChanged<String>? onSubmitted;

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField> {
  FocusNode? _ownedFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownedFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focus.addListener(_scheduleRefresh);
    widget.controller.addListener(_scheduleRefresh);
  }

  @override
  void didUpdateWidget(covariant NumberField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocus)?.removeListener(_scheduleRefresh);
      if (widget.focusNode != null) {
        _ownedFocus?.dispose();
        _ownedFocus = null;
      }
      _focus.addListener(_scheduleRefresh);
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scheduleRefresh);
      widget.controller.addListener(_scheduleRefresh);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_scheduleRefresh);
    _ownedFocus?.dispose();
    widget.controller.removeListener(_scheduleRefresh);
    super.dispose();
  }

  void _scheduleRefresh() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final raw = widget.controller.text.trim();
    final isIncomplete = raw.isEmpty || raw == '-' || raw == '.' || raw == '-.';
    final parsed = isIncomplete ? null : double.tryParse(raw);
    final invalid = !isIncomplete && (parsed == null || !parsed.isFinite);
    final effectiveUnit = widget.unit ?? widget.lengthUnit?.symbol;

    String? mergedHelper() {
      final parts = <String>[
        if (widget.helper != null && widget.helper!.isNotEmpty) widget.helper!,
        if (widget.lengthUnit != null &&
            widget.lengthUnit != LengthUnit.meter &&
            parsed != null &&
            parsed.isFinite)
          '= ${fmt(widget.lengthUnit!.toMeters(parsed), 4)} m',
      ];
      return parts.isEmpty ? null : parts.join(' · ');
    }

    final showClear = widget.showClearButton &&
        widget.enabled &&
        _focus.hasFocus &&
        raw.isNotEmpty;

    Widget? suffix;
    if (showClear || (effectiveUnit != null && effectiveUnit.isNotEmpty)) {
      suffix = Align(
        alignment: Alignment.center,
        widthFactor: 1.0,
        child: Padding(
          padding: const EdgeInsets.only(right: 8, left: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (showClear)
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    widget.controller.clear();
                    widget.onChanged?.call('');
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              if (effectiveUnit != null && effectiveUnit.isNotEmpty) ...[
                if (showClear) const SizedBox(width: 2),
                if (widget.lengthUnit != null &&
                    SettingsScope.maybeOf(context) != null)
                  Tooltip(
                    message: context.tr(
                      '切换长度输入量级（当前：{unit}）',
                      {'unit': context.tr(widget.lengthUnit!.label)},
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(Radii.pill),
                      onTap: () {
                        final s = SettingsScope.maybeRead(context);
                        if (s == null) return;
                        final units = LengthUnit.values;
                        final next =
                            units[(s.lengthUnit.index + 1) % units.length];
                        s.setLengthUnit(next);
                        widget.onChanged?.call(widget.controller.text);
                      },
                      child: _InlineBadge(
                        label: effectiveUnit,
                        accent: widget.lengthUnit != LengthUnit.meter,
                      ),
                    ),
                  )
                else
                  _InlineBadge(
                    label: effectiveUnit,
                    accent: widget.lengthUnit != null &&
                        widget.lengthUnit != LengthUnit.meter,
                  ),
              ],
            ],
          ),
        ),
      );
    }

    Widget? prefix;
    if (widget.prefixTag != null && widget.prefixTag!.isNotEmpty) {
      prefix = Align(
        alignment: Alignment.center,
        widthFactor: 1.0,
        child: Padding(
          padding: const EdgeInsets.only(left: 10, right: 6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(Radii.pill),
            ),
            child: Text(
              widget.prefixTag!,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                leadingDistribution: TextLeadingDistribution.even,
                color: scheme.primary,
                fontFamily: kSurveyMono,
                fontFamilyFallback: const ['Noto Sans SC'],
              ),
            ),
          ),
        ),
      );
    }

    final field = TextField(
      controller: widget.controller,
      focusNode: _focus,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      textAlignVertical: TextAlignVertical.center,
      keyboardType: TextInputType.numberWithOptions(
        decimal: true,
        signed: widget.allowNegative,
      ),
      textInputAction: TextInputAction.next,
      style: const TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
        fontFamily: kSurveyMono,
        fontFamilyFallback: ['Noto Sans SC'],
        fontFeatures: [FontFeature.tabularFigures()],
      ),
      inputFormatters: [
        if (widget.extraFormatters != null) ...widget.extraFormatters!,
        _SignedDecimalFormatter(allowNegative: widget.allowNegative),
      ],
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        hintText: widget.hint,
        errorText: invalid ? context.tr('请输入有效数值') : null,
        prefixIcon: prefix,
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 28),
        suffixIcon: suffix,
        suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 28),
      ),
    );
    if (widget.label == null) return field;
    return FieldShell(
      label: widget.label!,
      helper: mergedHelper(),
      child: field,
    );
  }
}

/// 文本输入框。
class TextValueField extends StatelessWidget {
  const TextValueField({
    super.key,
    required this.controller,
    this.label,
    this.hint,
    this.helper,
    this.enabled = true,
    this.maxLines = 1,
    this.onChanged,
  });

  final TextEditingController controller;
  final String? label;
  final String? hint;
  final String? helper;
  final bool enabled;
  final int maxLines;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final field = TextField(
      controller: controller,
      enabled: enabled,
      maxLines: maxLines,
      textAlignVertical: TextAlignVertical.center,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: hint == null ? null : context.tr(hint!),
      ),
    );
    if (label == null) return field;
    return FieldShell(label: label!, helper: helper, child: field);
  }
}

/// 批量多行坐标/观测列表输入框：内置有效行数徽标、格式示例与快捷粘贴/清空操作。
///
/// 内部只保留单一 [TextField]，与页面级既有表单下标完全兼容。
/// 多行数据框自动格式化类型（失焦或粘贴时触发）。
enum DataFieldFormatKind { none, angleLines, numberLines, coordRows }

/// 按当前角度制规范化多行角度文本（如 `97 3 0` / `97.0300` → `97°03′00.0″`）。
String formatAngleLines(
  String raw, {
  AngleInputMode mode = AngleInputMode.dmsCompact,
  int secDigits = 1,
}) {
  if (raw.trim().isEmpty) return raw;
  final out = <String>[];
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    out.add(smartNormalizeAngleText(trimmed, mode: mode, secDigits: secDigits));
  }
  return out.join('\n');
}

/// 规范化多行数值文本（全角符号清洗与统一小数位对齐）。
String formatNumberLines(String raw, {int digits = 3}) {
  if (raw.trim().isEmpty) return raw;
  final out = <String>[];
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final cleaned = line
        .trim()
        .replaceAll('。', '.')
        .replaceAll('．', '.')
        .replaceAll('－', '-')
        .replaceAll('−', '-');
    if (cleaned.isEmpty) continue;
    final v = double.tryParse(cleaned);
    out.add(v != null && v.isFinite ? fmt(v, digits) : cleaned);
  }
  return out.join('\n');
}

/// 规范化多行坐标文本（`点名, X, Y[, H]` 统一分隔符与小数位对齐）。
String formatCoordRows(String raw, {int digits = 3}) {
  if (raw.trim().isEmpty) return raw;
  final out = <String>[];
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final cleaned = line
        .trim()
        .replaceAll('，', ',')
        .replaceAll('；', ',')
        .replaceAll('。', '.')
        .replaceAll('－', '-')
        .replaceAll('−', '-');
    if (cleaned.isEmpty) continue;
    final parts = cleaned.contains(',')
        ? cleaned.split(',').map((e) => e.trim()).toList()
        : cleaned.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    final formatted = [
      for (final p in parts)
        (() {
          if (p.isEmpty) return '';
          final v = double.tryParse(p);
          return v != null && v.isFinite ? fmt(v, digits) : p;
        })(),
    ];
    out.add(formatted.join(', '));
  }
  return out.join('\n');
}

class DataTextField extends StatefulWidget {
  const DataTextField({
    super.key,
    required this.controller,
    required this.label,
    this.fieldLabel,
    this.hint,
    this.helper,
    this.formatHint,
    this.unit,
    this.minLines = 3,
    this.maxLines = 6,
    this.countLabel,
    this.showPasteClear = true,
    this.showLineNumbers = true,
    this.formatKind = DataFieldFormatKind.none,
    this.formatDigits,
    this.showInlineUnitToggle = false,
    this.showInlineAngleToggle = false,
    this.onUnitOrAngleChanged,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? fieldLabel;
  final String? hint;
  final String? helper;
  final String? formatHint;
  final String? unit;
  final int minLines;
  final int maxLines;
  final String Function(String text)? countLabel;
  final bool showPasteClear;
  final bool showLineNumbers;
  final DataFieldFormatKind formatKind;
  final int? formatDigits;
  final bool showInlineUnitToggle;
  final bool showInlineAngleToggle;
  final VoidCallback? onUnitOrAngleChanged;
  final ValueChanged<String>? onChanged;

  @override
  State<DataTextField> createState() => _DataTextFieldState();
}

class _DataTextFieldState extends State<DataTextField> {
  final ScrollController _textScroll = ScrollController();
  final ScrollController _gutterScroll = ScrollController();
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    _textScroll.addListener(_syncGutterScroll);
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (!_focusNode.hasFocus && widget.formatKind != DataFieldFormatKind.none) {
      _applyAutoFormat();
    }
  }

  void _applyAutoFormat() {
    if (!mounted) return;
    final raw = widget.controller.text;
    if (raw.trim().isEmpty) return;
    final settings = SettingsScope.maybeRead(context);
    final digits = widget.formatDigits ??
        (settings?.lengthUnit.displayDigits(settings.coordDigits) ?? 3);
    final formatted = switch (widget.formatKind) {
      DataFieldFormatKind.none => raw,
      DataFieldFormatKind.angleLines => formatAngleLines(
          raw,
          mode: settings?.angleMode ?? AngleInputMode.dmsCompact,
          secDigits: settings?.angleSecDigits ?? 1,
        ),
      DataFieldFormatKind.numberLines => formatNumberLines(raw, digits: digits),
      DataFieldFormatKind.coordRows => formatCoordRows(raw, digits: digits),
    };
    if (formatted != raw) {
      widget.controller.text = formatted;
      widget.onChanged?.call(formatted);
    }
  }

  void _syncGutterScroll() {
    if (!_textScroll.hasClients || !_gutterScroll.hasClients) return;
    final target =
        _textScroll.offset.clamp(0.0, _gutterScroll.position.maxScrollExtent);
    if ((_gutterScroll.offset - target).abs() > 0.5) {
      _gutterScroll.jumpTo(target);
    }
  }

  @override
  void didUpdateWidget(covariant DataTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _textScroll.removeListener(_syncGutterScroll);
    _textScroll.dispose();
    _gutterScroll.dispose();
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData('text/plain');
    final txt = data?.text;
    if (txt == null || txt.isEmpty) return;
    widget.controller.text = txt.trimRight();
    if (widget.formatKind != DataFieldFormatKind.none) {
      _applyAutoFormat();
    } else {
      widget.onChanged?.call(widget.controller.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = widget.controller.text;
    final lines = text.split('\n').where((l) => l.trim().isNotEmpty).length;
    final linesLabel = context.tr('{count} 行', {'count': lines});
    final badge = widget.countLabel?.call(text) ??
        (widget.unit == null ? linesLabel : '$linesLabel · ${widget.unit}');

    final helperParts = <String>[
      if (widget.formatHint != null && widget.formatHint!.isNotEmpty)
        context.tr('格式：{hint}', {'hint': context.tr(widget.formatHint!)}),
      if (widget.helper != null && widget.helper!.isNotEmpty)
        context.tr(widget.helper!),
    ];

    const monoFontSize = 15.0;
    const monoLineHeight = 1.5;

    return FieldShell(
      label: widget.label,
      helper: helperParts.isEmpty ? null : helperParts.join(' · '),
      trailing: Wrap(
        spacing: 5,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (widget.showInlineUnitToggle)
            InlineLengthUnitChip(onChanged: widget.onUnitOrAngleChanged),
          if (widget.showInlineAngleToggle)
            InlineAngleModeChip(onChanged: widget.onUnitOrAngleChanged),
          _InlineBadge(label: badge, accent: lines > 0),
          if (widget.showPasteClear) ...[
            Tooltip(
              message: context.tr('从剪贴板粘贴'),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: _paste,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Icon(
                    Icons.content_paste_outlined,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            if (text.trim().isNotEmpty)
              Tooltip(
                message: context.tr('清空此框'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    widget.controller.clear();
                    widget.onChanged?.call('');
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      Icons.clear_rounded,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
      child: widget.showLineNumbers && widget.fieldLabel == null
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) {
                    final totalLines = math.max(
                      widget.minLines,
                      '\n'.allMatches(text).length + 1,
                    );
                    final textScale =
                        MediaQuery.textScalerOf(context).scale(monoFontSize) /
                            monoFontSize;
                    final lineH = monoFontSize * monoLineHeight * textScale;
                    final boxMaxH = widget.maxLines * lineH + 26;
                    final nums = List<String>.generate(
                      totalLines,
                      (i) => '${i + 1}',
                    ).join('\n');
                    return ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: boxMaxH),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12, right: 8),
                        child: SingleChildScrollView(
                          controller: _gutterScroll,
                          physics: const NeverScrollableScrollPhysics(),
                          child: SizedBox(
                            width: totalLines >= 100 ? 28 : 22,
                            child: Text(
                              nums,
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: monoFontSize,
                                height: monoLineHeight,
                                fontFamily: kSurveyMono,
                                fontFamilyFallback: const ['Noto Sans SC'],
                                color: scheme.onSurfaceVariant
                                    .withValues(alpha: 0.45),
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    focusNode: _focusNode,
                    scrollController: _textScroll,
                    maxLines: widget.maxLines,
                    minLines: widget.minLines,
                    textAlignVertical: TextAlignVertical.center,
                    style: const TextStyle(
                      fontSize: monoFontSize,
                      height: monoLineHeight,
                      fontWeight: FontWeight.w500,
                      fontFamily: kSurveyMono,
                      fontFamilyFallback: ['Noto Sans SC'],
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      labelText: widget.fieldLabel,
                      hintText: widget.hint,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                    ),
                    onChanged: widget.onChanged,
                  ),
                ),
              ],
            )
          : TextField(
              controller: widget.controller,
              focusNode: _focusNode,
              maxLines: widget.maxLines,
              minLines: widget.minLines,
              textAlignVertical: TextAlignVertical.center,
              style: const TextStyle(
                fontSize: monoFontSize,
                height: monoLineHeight,
                fontWeight: FontWeight.w500,
                fontFamily: kSurveyMono,
                fontFamilyFallback: ['Noto Sans SC'],
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                labelText: widget.fieldLabel,
                hintText: widget.hint,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
              ),
              onChanged: widget.onChanged,
            ),
    );
  }
}

/// 角度输入。
///
/// - [AngleInputMode.dmsCompact]（默认）：展示「度° / 分′ / 秒″」三格联动输入框，
///   支持空格或小数点自动跳格，也支持整串 `GG.MMSS`、`90 30 15`、`90.30.15` 粘贴自动拆格，
///   内部与外部 [controller] 双向同步为标准 `GG.MMSS`。
/// - [AngleInputMode.decimalDegrees]：单格十进制度输入，同时兼容空格与多小数点度分秒直填解析。
class AngleField extends StatefulWidget {
  const AngleField({
    super.key,
    this.label = '角度',
    this.mode = AngleInputMode.dmsCompact,
    this.initialDegrees,
    this.onChanged,
    this.enabled = true,
    this.helper,
    this.secDigits = 1,
    this.controller,
    this.headerAction,
  });

  final String label;
  final AngleInputMode mode;
  final double? initialDegrees;
  final ValueChanged<double?>? onChanged;
  final bool enabled;
  final String? helper;

  /// 回显度分秒时秒的小数位。
  final int secDigits;

  /// 外部文本控制器（可选）。
  final TextEditingController? controller;

  /// 标题栏附加微操作（如方位角预设或两点反算按钮）。
  final Widget? headerAction;

  @override
  State<AngleField> createState() => AngleFieldState();
}

final _controllerAngleModes = Expando<AngleInputMode>();

String draftInputText(TextEditingController controller) {
  final mode = _controllerAngleModes[controller];
  if (mode != null && controller.text.trim().isNotEmpty) {
    try {
      final degrees = parseAngle(controller.text, mode: mode);
      return AngleInputMode.dmsCompact.encodeDegrees(degrees);
    } on FormatException {
      return controller.text;
    }
  }
  return controller.text;
}

class AngleFieldState extends State<AngleField> {
  TextEditingController? _owned;
  final _degCtrl = TextEditingController();
  final _minCtrl = TextEditingController();
  final _secCtrl = TextEditingController();
  final _decIntCtrl = TextEditingController();
  final _decFracCtrl = TextEditingController();
  final _radCtrl = TextEditingController();
  final _radFocus = FocusNode();

  late final FocusNode _degFocus;
  late final FocusNode _minFocus;
  late final FocusNode _secFocus;
  late final FocusNode _decIntFocus;
  late final FocusNode _decFracFocus;

  double? _radiansValue;
  String? _formatError;
  bool _syncingExternal = false;
  bool _syncingCells = false;

  /// Canonical angle value in f64 radians; null if empty or invalid.
  double? get radians => _radiansValue;

  /// 当前角度值（度）；输入为空或无法解析时为 null。
  double? get value =>
      _radiansValue == null ? null : radToDeg(_radiansValue!);

  bool get _decimal => widget.mode == AngleInputMode.decimalDegrees;
  bool get _radians => widget.mode == AngleInputMode.radians;

  bool get _anyFocused => _radians
      ? _radFocus.hasFocus
      : _decimal
          ? (_decIntFocus.hasFocus || _decFracFocus.hasFocus)
          : (_degFocus.hasFocus || _minFocus.hasFocus || _secFocus.hasFocus);

  TextEditingController get _text =>
      widget.controller ?? (_owned ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _degFocus = FocusNode()..addListener(_onFocusChanged);
    _minFocus = FocusNode(onKeyEvent: _handleMinKeyEvent)
      ..addListener(_onFocusChanged);
    _secFocus = FocusNode(onKeyEvent: _handleSecKeyEvent)
      ..addListener(_onFocusChanged);
    _decIntFocus = FocusNode()..addListener(_onFocusChanged);
    _decFracFocus = FocusNode(onKeyEvent: _handleDecFracKeyEvent)
      ..addListener(_onFocusChanged);
    _radFocus.addListener(_onFocusChanged);

    _text.addListener(_onExternalTextChanged);
    _controllerAngleModes[_text] = widget.mode;
    _degCtrl.addListener(_onCellChanged);
    _minCtrl.addListener(_onCellChanged);
    _secCtrl.addListener(_onCellChanged);
    _decIntCtrl.addListener(_onCellChanged);
    _decFracCtrl.addListener(_onCellChanged);
    _radCtrl.addListener(_onCellChanged);

    final init = widget.initialDegrees;
    if (init != null && _text.text.trim().isEmpty) {
      setDegrees(init);
    } else {
      _pullFromExternal(notify: false);
    }
  }

  @override
  void didUpdateWidget(covariant AngleField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      final oldCtrl = oldWidget.controller ?? _owned;
      oldCtrl?.removeListener(_onExternalTextChanged);
      _text.addListener(_onExternalTextChanged);
      _pullFromExternal(notify: false);
    }
    _controllerAngleModes[_text] = widget.mode;
    if (oldWidget.mode != widget.mode) {
      final rad = _radiansValue;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (rad != null) {
          _renderRadiansToUi(rad);
        } else {
          _pullFromExternal(notify: false);
        }
      });
    }
  }

  @override
  void dispose() {
    _text.removeListener(_onExternalTextChanged);
    _degCtrl.removeListener(_onCellChanged);
    _minCtrl.removeListener(_onCellChanged);
    _secCtrl.removeListener(_onCellChanged);
    _decIntCtrl.removeListener(_onCellChanged);
    _decFracCtrl.removeListener(_onCellChanged);
    _radCtrl.removeListener(_onCellChanged);
    _degCtrl.dispose();
    _minCtrl.dispose();
    _secCtrl.dispose();
    _decIntCtrl.dispose();
    _decFracCtrl.dispose();
    _radCtrl.dispose();
    _radFocus.dispose();
    _degFocus.dispose();
    _minFocus.dispose();
    _secFocus.dispose();
    _decIntFocus.dispose();
    _decFracFocus.dispose();
    _owned?.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    setState(() {});
  }

  KeyEventResult _handleMinKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.backspace &&
        _minCtrl.text.isEmpty) {
      _focusWithCursorEnd(_degFocus, _degCtrl);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleSecKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.backspace &&
        _secCtrl.text.isEmpty) {
      _focusWithCursorEnd(_minFocus, _minCtrl);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleDecFracKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.backspace &&
        _decFracCtrl.text.isEmpty) {
      _focusWithCursorEnd(_decIntFocus, _decIntCtrl);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _focusWithCursorEnd(FocusNode focus, TextEditingController ctrl) {
    Future.microtask(() {
      if (!mounted) return;
      focus.requestFocus();
      ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
    });
  }

  void _advanceTo(FocusNode nextFocus, TextEditingController nextCtrl) {
    Future.microtask(() {
      if (!mounted) return;
      nextFocus.requestFocus();
      nextCtrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: nextCtrl.text.length,
      );
    });
  }

  void _advanceToNextField() {
    Future.microtask(() {
      if (!mounted) return;
      FocusScope.of(context).nextFocus();
    });
  }

  (String deg, String min, String sec) _dmsPartsFor(double deg) {
    final dms = degToDms(deg, secDigits: widget.secDigits);
    final degStr = '${dms.isNegative ? '-' : ''}${dms.degree.abs()}';
    final minStr = dms.minute.toString().padLeft(2, '0');
    final intSec = dms.second.floor();
    final secIntStr = intSec.toString().padLeft(2, '0');
    if (widget.secDigits <= 0) {
      return (degStr, minStr, dms.second.round().toString().padLeft(2, '0'));
    }
    final formatted = dms.second.toStringAsFixed(widget.secDigits);
    final dot = formatted.indexOf('.');
    if (dot < 0) {
      return (degStr, minStr, formatted.padLeft(2, '0'));
    }
    var frac = formatted.substring(dot + 1);
    while (frac.endsWith('0')) {
      frac = frac.substring(0, frac.length - 1);
    }
    final secStr = frac.isEmpty ? secIntStr : '$secIntStr.$frac';
    return (degStr, minStr, secStr);
  }

  (String intPart, String fracPart) _decPartsFor(double deg) {
    final neg = deg < 0 || (deg == 0 && deg.isNegative);
    final formatted = deg.abs().toStringAsFixed(8);
    final dot = formatted.indexOf('.');
    final intDigits = formatted.substring(0, dot);
    var frac = formatted.substring(dot + 1);
    while (frac.length > 1 && frac.endsWith('0')) {
      frac = frac.substring(0, frac.length - 1);
    }
    return ('${neg ? '-' : ''}$intDigits', frac);
  }

  void _writeDmsCells(String deg, String min, String sec) {
    _syncingCells = true;
    try {
      if (_degCtrl.text != deg) _degCtrl.text = deg;
      if (_minCtrl.text != min) _minCtrl.text = min;
      if (_secCtrl.text != sec) _secCtrl.text = sec;
    } finally {
      _syncingCells = false;
    }
  }

  void _writeDecCells(String intPart, String fracPart) {
    _syncingCells = true;
    try {
      if (_decIntCtrl.text != intPart) _decIntCtrl.text = intPart;
      if (_decFracCtrl.text != fracPart) _decFracCtrl.text = fracPart;
    } finally {
      _syncingCells = false;
    }
  }

  String? _applyFullAnglePaste(_DmsPart targetPart, String raw) {
    try {
      final parsed = parseAngle(raw, mode: widget.mode);
      final parts = _dmsPartsFor(parsed);
      _syncingCells = true;
      try {
        if (targetPart != _DmsPart.degree) _degCtrl.text = parts.$1;
        if (targetPart != _DmsPart.minute) _minCtrl.text = parts.$2;
        if (targetPart != _DmsPart.second) _secCtrl.text = parts.$3;
      } finally {
        _syncingCells = false;
      }
      Future.microtask(() {
        if (mounted) _onCellChanged();
      });
      return switch (targetPart) {
        _DmsPart.degree => parts.$1,
        _DmsPart.minute => parts.$2,
        _DmsPart.second => parts.$3,
      };
    } on FormatException {
      return null;
    }
  }

  String? _applyFullDecimalPaste(_DecPart targetPart, String raw) {
    try {
      final parsed = parseAngle(raw, mode: widget.mode);
      final parts = _decPartsFor(parsed);
      _syncingCells = true;
      try {
        if (targetPart != _DecPart.integer) _decIntCtrl.text = parts.$1;
        if (targetPart != _DecPart.fraction) _decFracCtrl.text = parts.$2;
      } finally {
        _syncingCells = false;
      }
      Future.microtask(() {
        if (mounted) _onCellChanged();
      });
      return targetPart == _DecPart.integer ? parts.$1 : parts.$2;
    } on FormatException {
      return null;
    }
  }

  /// 清空输入并按需通知外层。
  void clear({bool notifyChanged = true}) {
    _syncingExternal = true;
    try {
      _text.clear();
    } finally {
      _syncingExternal = false;
    }
    _writeDmsCells('', '', '');
    _writeDecCells('', '');
    _writeRadCell('');
    _radiansValue = null;
    _formatError = null;
    _scheduleRefresh(notifyChanged: notifyChanged);
  }

  /// 以弧度为单位写入输入框（单一真值来源）。
  void setRadians(double rad, {bool notifyChanged = false}) {
    _radiansValue = rad;
    _formatError = null;
    _renderRadiansToUi(rad);
    _scheduleRefresh(notifyChanged: notifyChanged);
  }

  /// 以度为单位写入输入框。
  void setDegrees(double deg) => setRadians(degToRad(deg));

  void _renderRadiansToUi(double rad) {
    final deg = radToDeg(rad);
    final extText = widget.mode.encodeDegrees(deg);
    _syncingExternal = true;
    try {
      if (_text.text != extText) _text.text = extText;
    } finally {
      _syncingExternal = false;
    }
    if (_radians) {
      _writeRadians(deg);
    } else if (_decimal) {
      final parts = _decPartsFor(deg);
      _writeDecCells(parts.$1, parts.$2);
    } else {
      final parts = _dmsPartsFor(deg);
      _writeDmsCells(parts.$1, parts.$2, parts.$3);
    }
  }

  void _writeRadCell(String value) {
    _syncingCells = true;
    try {
      if (_radCtrl.text != value) _radCtrl.text = value;
    } finally {
      _syncingCells = false;
    }
  }

  void _writeRadians(double degrees) {
    final value = AngleInputMode.radians.encodeDegrees(degrees);
    _writeRadCell(value);
  }

  void _onExternalTextChanged() {
    if (_syncingExternal) return;
    _pullFromExternal(notify: true);
  }

  void _pullFromExternal({required bool notify}) {
    final prevRad = _radiansValue;
    final prevErr = _formatError;
    final raw = _text.text.trim();
    if (raw.isEmpty || raw == '-' || raw == '.' || raw == '-.') {
      _radiansValue = null;
      _formatError = null;
      if (_radians) {
        _writeRadCell(raw);
      } else if (_decimal) {
        _writeDecCells('', '');
      } else {
        _writeDmsCells('', '', '');
      }
    } else {
      try {
        final parsed = parseAngle(raw, mode: widget.mode);
        _radiansValue = degToRad(parsed);
        _formatError = null;
        if (_radians) {
          _writeRadians(parsed);
        } else if (_decimal) {
          final parts = _decPartsFor(parsed);
          _writeDecCells(parts.$1, parts.$2);
        } else {
          final parts = _dmsPartsFor(parsed);
          _writeDmsCells(parts.$1, parts.$2, parts.$3);
        }
      } on FormatException catch (e) {
        _radiansValue = null;
        _formatError = e.message.isNotEmpty
            ? e.message
            : (_radians
                ? '请输入有效弧度'
                : _decimal
                    ? '请输入有效十进制度'
                    : '分/秒须小于 60，示例 90 30 30');
      }
    }
    if (prevRad != _radiansValue || prevErr != _formatError) {
      _scheduleRefresh(notifyChanged: notify && prevRad != _radiansValue);
    }
  }

  void _onCellChanged() {
    if (_syncingCells) return;
    final prevRad = _radiansValue;
    final prevErr = _formatError;

    if (_radians) {
      final raw = _radCtrl.text.trim();
      if (raw.isEmpty || raw == '-' || raw == '.' || raw == '-.') {
        _radiansValue = null;
        _formatError = null;
        _syncingExternal = true;
        try {
          if (_text.text != raw) _text.text = raw;
        } finally {
          _syncingExternal = false;
        }
      } else {
        try {
          final deg = parseAngle(raw, mode: AngleInputMode.radians);
          _radiansValue = degToRad(deg);
          _formatError = null;
          _syncingExternal = true;
          try {
            if (_text.text != raw) _text.text = raw;
          } finally {
            _syncingExternal = false;
          }
        } on FormatException {
          _radiansValue = null;
          _formatError = '请输入有效弧度';
        }
      }
      if (prevRad != _radiansValue || prevErr != _formatError) {
        _scheduleRefresh(notifyChanged: prevRad != _radiansValue);
      }
      return;
    }

    if (_decimal) {
      final iRaw = _decIntCtrl.text.trim();
      final fRaw = _decFracCtrl.text.trim();
      if ((iRaw.isEmpty || iRaw == '-') && fRaw.isEmpty) {
        _radiansValue = null;
        _formatError = null;
        _syncingExternal = true;
        try {
          if (_text.text.isNotEmpty) _text.text = '';
        } finally {
          _syncingExternal = false;
        }
      } else {
        final neg = iRaw.startsWith('-');
        final iDigits = (neg ? iRaw.substring(1) : iRaw).trim();
        final intPart = iDigits.isEmpty ? '0' : iDigits;
        final combined =
            '${neg ? '-' : ''}$intPart${fRaw.isEmpty ? '' : '.$fRaw'}';
        final parsed = double.tryParse(combined);
        if (parsed == null || !parsed.isFinite) {
          _radiansValue = null;
          _formatError = '请输入有效十进制度';
          _syncingExternal = true;
          try {
            if (_text.text.isNotEmpty) _text.text = '';
          } finally {
            _syncingExternal = false;
          }
        } else {
          _radiansValue = degToRad(parsed);
          _formatError = null;
          _syncingExternal = true;
          try {
            if (_text.text != combined) _text.text = combined;
          } finally {
            _syncingExternal = false;
          }
        }
      }
      if (prevRad != _radiansValue || prevErr != _formatError) {
        _scheduleRefresh(notifyChanged: prevRad != _radiansValue);
      }
      return;
    }

    final dRaw = _degCtrl.text.trim();
    final mRaw = _minCtrl.text.trim();
    final sRaw = _secCtrl.text.trim();

    if ((dRaw.isEmpty || dRaw == '-') && mRaw.isEmpty && sRaw.isEmpty) {
      _radiansValue = null;
      _formatError = null;
      _syncingExternal = true;
      try {
        if (_text.text.isNotEmpty) _text.text = '';
      } finally {
        _syncingExternal = false;
      }
    } else {
      final neg = dRaw.startsWith('-');
      final dDigits = neg ? dRaw.substring(1).trim() : dRaw;
      final d = dDigits.isEmpty ? 0 : int.tryParse(dDigits);
      final m = mRaw.isEmpty ? 0 : int.tryParse(mRaw);
      final s = (sRaw.isEmpty || sRaw == '.') ? 0.0 : double.tryParse(sRaw);

      if (d == null || m == null || s == null || !s.isFinite) {
        _radiansValue = null;
        _formatError = '请输入有效度分秒数字';
      } else if (m >= 60 || s >= 60) {
        _radiansValue = null;
        _formatError = '分和秒须小于 60';
        _syncingExternal = true;
        try {
          if (_text.text.isNotEmpty) _text.text = '';
        } finally {
          _syncingExternal = false;
        }
      } else {
        final val = (neg ? -1.0 : 1.0) * (d + m / 60.0 + s / 3600.0);
        _radiansValue = degToRad(val);
        _formatError = null;
        final compact = fmtDmsCompact(val, secDigits: widget.secDigits);
        _syncingExternal = true;
        try {
          if (_text.text != compact) _text.text = compact;
        } finally {
          _syncingExternal = false;
        }
      }
    }

    if (prevRad != _radiansValue || prevErr != _formatError) {
      _scheduleRefresh(notifyChanged: prevRad != _radiansValue);
    }
  }

  void _scheduleRefresh({required bool notifyChanged}) {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {});
        if (notifyChanged) widget.onChanged?.call(value);
      });
    } else {
      if (mounted) setState(() {});
      if (notifyChanged) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onChanged?.call(value);
        });
      }
    }
  }

  /// 输入框下方的实时解读：在度分秒与十进制间给出双向提示。
  String? _describe() {
    final v = value;
    final parts = <String>[
      if (widget.helper != null && widget.helper!.isNotEmpty)
        context.tr(widget.helper!),
      if (v != null)
        (_decimal || _radians)
            ? '= ${fmtAngle(v, secDigits: widget.secDigits)} (${fmtDmsCompact(v, secDigits: widget.secDigits)})'
            : '= ${fmtAngle(v, secDigits: widget.secDigits)}'
      else if (_radians)
        context.tr('按弧度数值填写，支持正负小数')
      else if (_decimal)
        context.tr('按 整数.小数 填写，空格或小数点自动跳格')
      else
        context.tr('按 度/分/秒 填写，空格或小数点自动跳格'),
      if (v != null && _anyFocused && !_radians) context.tr('空格或小数点跳格'),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Widget _buildSegmentCell({
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hint,
    required String unit,
    required int flex,
    required List<TextInputFormatter> inputFormatters,
    TextInputAction textInputAction = TextInputAction.next,
    TextAlign textAlign = TextAlign.right,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final cellFocused = focusNode.hasFocus;
    return Expanded(
      flex: flex,
      child: AnimatedContainer(
        duration: Motion.quick,
        curve: Motion.spring,
        margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 1),
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: cellFocused
            ? BoxDecoration(
                color: isDark ? IosColors.darkQuaternary : Colors.white,
                borderRadius: BorderRadius.circular(Radii.chip),
                border: Border.all(
                  color: IosColors.separator(scheme.brightness),
                  width: 1.0,
                ),
              )
            : const BoxDecoration(),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                enabled: widget.enabled,
                keyboardType: TextInputType.text,
                autocorrect: false,
                enableSuggestions: false,
                textAlign: textAlign,
                textAlignVertical: TextAlignVertical.center,
                textInputAction: textInputAction,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: widget.enabled
                      ? scheme.onSurface
                      : scheme.onSurfaceVariant,
                  fontFamily: kSurveyMono,
                  fontFamilyFallback: const ['Noto Sans SC'],
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                inputFormatters: inputFormatters,
                decoration: InputDecoration(
                  hintText: context.tr(hint),
                  hintStyle: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                  ),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 9,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 2),
            Text(
              unit,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                leadingDistribution: TextLeadingDistribution.even,
                color: cellFocused ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupedContainer(BuildContext context, List<Widget> cells) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final fillColor = Theme.of(context).inputDecorationTheme.fillColor ??
        (isDark ? IosColors.darkTertiary : IosColors.lightFill);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedContainer(
          duration: Motion.quick,
          curve: Motion.ease,
          constraints: const BoxConstraints(minHeight: 44),
          decoration: BoxDecoration(
            color:
                widget.enabled ? fillColor : fillColor.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(Radii.field),
            border: Border.all(
              color: _formatError != null
                  ? scheme.error
                  : _anyFocused
                      ? scheme.primary
                      : IosColors.separator(scheme.brightness),
              width: (_formatError != null || _anyFocused) ? 1.5 : 1.0,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: cells,
          ),
        ),
        if (_formatError != null) ...[
          const SizedBox(height: 5),
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Text(
              context.tr(_formatError!),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: scheme.error,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFadeDivider(Color hairlineColor) => Container(
        width: 1,
        height: 20,
        color: hairlineColor.withValues(alpha: 0.45),
      );

  Widget _buildDmsGroupedInput(BuildContext context) {
    final hairlineColor = Theme.of(context).colorScheme.outlineVariant;
    return _buildGroupedContainer(context, [
      _buildSegmentCell(
        controller: _degCtrl,
        focusNode: _degFocus,
        hint: '度',
        unit: '°',
        flex: 11,
        inputFormatters: [
          _AnglePartFormatter(
            part: _DmsPart.degree,
            onAdvance: () => _advanceTo(_minFocus, _minCtrl),
            onFullPaste: (raw) => _applyFullAnglePaste(_DmsPart.degree, raw),
          ),
        ],
      ),
      _buildFadeDivider(hairlineColor),
      _buildSegmentCell(
        controller: _minCtrl,
        focusNode: _minFocus,
        hint: '分',
        unit: '′',
        flex: 9,
        inputFormatters: [
          _AnglePartFormatter(
            part: _DmsPart.minute,
            onAdvance: () => _advanceTo(_secFocus, _secCtrl),
            onFullPaste: (raw) => _applyFullAnglePaste(_DmsPart.minute, raw),
          ),
        ],
      ),
      _buildFadeDivider(hairlineColor),
      _buildSegmentCell(
        controller: _secCtrl,
        focusNode: _secFocus,
        hint: '秒',
        unit: '″',
        flex: 12,
        textInputAction: TextInputAction.done,
        inputFormatters: [
          _AnglePartFormatter(
            part: _DmsPart.second,
            onAdvance: _advanceToNextField,
            onFullPaste: (raw) => _applyFullAnglePaste(_DmsPart.second, raw),
          ),
        ],
      ),
    ]);
  }

  Widget _buildDecimalGroupedInput(BuildContext context) {
    final hairlineColor = Theme.of(context).colorScheme.outlineVariant;
    return _buildGroupedContainer(context, [
      _buildSegmentCell(
        controller: _decIntCtrl,
        focusNode: _decIntFocus,
        hint: '整数',
        unit: '.',
        flex: 10,
        inputFormatters: [
          _AnglePartFormatter(
            part: _DecPart.integer,
            onAdvance: () => _advanceTo(_decFracFocus, _decFracCtrl),
            onFullPaste: (raw) => _applyFullDecimalPaste(_DecPart.integer, raw),
          ),
        ],
      ),
      _buildFadeDivider(hairlineColor),
      _buildSegmentCell(
        controller: _decFracCtrl,
        focusNode: _decFracFocus,
        hint: '小数',
        unit: '°',
        flex: 13,
        textAlign: TextAlign.left,
        textInputAction: TextInputAction.done,
        inputFormatters: [
          _AnglePartFormatter(
            part: _DecPart.fraction,
            onAdvance: _advanceToNextField,
            onFullPaste: (raw) =>
                _applyFullDecimalPaste(_DecPart.fraction, raw),
          ),
        ],
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final hasSettings = SettingsScope.maybeOf(context) != null;
    final modeBadge = hasSettings
        ? const InlineAngleModeChip()
        : _InlineBadge(
            label: _radians
                ? 'RAD'
                : _decimal
                    ? '十进制'
                    : '度分秒',
            accent: _anyFocused,
          );
    return FieldShell(
      label: widget.label,
      helper: _formatError != null ? null : _describe(),
      trailing: widget.headerAction != null
          ? Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [widget.headerAction!, modeBadge],
            )
          : modeBadge,
      child: _radians
          ? TextField(
              controller: _radCtrl,
              focusNode: _radFocus,
              enabled: widget.enabled,
              textAlignVertical: TextAlignVertical.center,
              keyboardType: const TextInputType.numberWithOptions(
                  decimal: true, signed: true),
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                fontFamily: kSurveyMono,
                fontFamilyFallback: ['Noto Sans SC'],
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                suffixText: 'rad',
                errorText:
                    _formatError == null ? null : context.tr(_formatError!),
              ),
            )
          : _decimal
              ? _buildDecimalGroupedInput(context)
              : _buildDmsGroupedInput(context),
    );
  }
}

class _InlineBadge extends StatelessWidget {
  const _InlineBadge({required this.label, this.accent = false});

  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accent
            ? scheme.primary.withValues(alpha: isDark ? 0.24 : 0.12)
            : (isDark ? IosColors.darkQuaternary : IosColors.lightTertiary)
                .withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        context.tr(label),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          leadingDistribution: TextLeadingDistribution.even,
          color: accent ? scheme.primary : scheme.onSurfaceVariant,
          fontFamily: kSurveyMono,
          fontFamilyFallback: const ['Noto Sans SC'],
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 输入卡片：可选步骤编号/图标 + 标题 + 字段组 + 底部动作。
class InputCard extends StatelessWidget {
  const InputCard({
    super.key,
    this.title,
    this.caption,
    required this.fields,
    this.action,
    this.trailing,
    this.step,
    this.icon,
    this.wideBreakpoint = 840,
    this.showLengthUnitToggle = false,
    this.showAngleModeToggle = false,
    this.onUnitChanged,
    this.onAngleModeChanged,
  });

  final String? title;
  final String? caption;

  /// 卡片内的字段（按顺序纵向排列，自动插入间距）。
  final List<Widget> fields;
  final Widget? action;
  final Widget? trailing;

  /// 步骤序号（如 1、2、3），显示在标题前以增强计算流程感。
  final int? step;
  final IconData? icon;
  final double wideBreakpoint;
  final bool showLengthUnitToggle;
  final bool showAngleModeToggle;
  final VoidCallback? onUnitChanged;
  final VoidCallback? onAngleModeChanged;

  Widget? _buildCardTrailing() {
    if (!showLengthUnitToggle && !showAngleModeToggle && trailing == null) {
      return null;
    }
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (showLengthUnitToggle)
          InlineLengthUnitChip(onChanged: onUnitChanged),
        if (showAngleModeToggle)
          InlineAngleModeChip(onChanged: onAngleModeChanged),
        if (trailing != null) trailing!,
      ],
    );
  }

  Widget _heading(BuildContext context, bool wide) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final size = wide ? 19.0 : 21.0;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (step != null) ...[
              Container(
                constraints: BoxConstraints(minWidth: size, minHeight: size),
                padding:
                    EdgeInsets.symmetric(horizontal: 5, vertical: wide ? 1 : 2),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: scheme.primary, shape: BoxShape.circle),
                child: Text(
                  '$step',
                  style: TextStyle(
                    fontSize: wide ? 11 : 11.5,
                    fontWeight: FontWeight.w700,
                    leadingDistribution: TextLeadingDistribution.even,
                    color: scheme.onPrimary,
                    fontFamily: kSurveyMono,
                    fontFamilyFallback: const ['Noto Sans SC'],
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              SizedBox(width: wide ? 7 : 8),
            ] else if (icon != null) ...[
              Icon(icon, size: wide ? 15 : 17, color: scheme.primary),
              SizedBox(width: wide ? 6 : 7),
            ],
            Flexible(
              child: Text(
                context.tr(title!),
                style: wide
                    ? TextStyle(
                        fontSize: ToolTextScale.meta,
                        fontWeight: FontWeight.w600,
                        color: IosColors.labelSecondary(scheme.brightness),
                      )
                    : theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
        if (_buildCardTrailing() case final controls?) controls,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= wideBreakpoint;
    final hasMarker = step != null || icon != null;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[
          Padding(
            padding: EdgeInsets.only(
                bottom: wide || hasMarker ? Insets.s : Insets.m),
            child: _heading(context, wide),
          ),
          if (!wide && hasMarker)
            Padding(
              padding: const EdgeInsets.only(bottom: Insets.m),
              child: Divider(
                height: 0.5,
                thickness: 0.5,
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
        ],
        if (caption != null)
          Padding(
            padding: const EdgeInsets.only(bottom: Insets.m),
            child: Text(
              context.tr(caption!),
              style: TextStyle(
                fontSize: wide ? ToolTextScale.meta : 12.5,
                color: wide
                    ? IosColors.labelMuted(scheme.brightness)
                    : scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ),
        for (var i = 0; i < fields.length; i++) ...[
          if (i > 0)
            if (wide)
              Padding(
                padding:
                    const EdgeInsets.fromLTRB(Insets.l, Insets.s, 0, Insets.s),
                child: Container(
                    height: 1, color: IosColors.separator(scheme.brightness)),
              )
            else
              const SizedBox(height: Insets.m),
          fields[i],
        ],
        if (action != null) ...[const SizedBox(height: Insets.l), action!],
      ],
    );
    return wide
        ? content
        : SurfaceCard(padding: const EdgeInsets.all(Insets.l), child: content);
  }
}
