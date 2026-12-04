import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';
import '../../../l10n/survey_strings.dart';

typedef ElevationEntry = ({String expression, double value});

class ElevationPad {
  String prefix = '', entry = '', previous = '';
  bool finished = false, invalid = false;
  int? slot;
  double? memory;
  final inputs = ['', '', ''];
  final history = <ElevationEntry>[];
  static String number(double v) => double.parse(v.toStringAsPrecision(15))
      .toString()
      .replaceFirst(RegExp(r'\.0$'), '');
  double? get start => double.tryParse(inputs[0]);
  double? get back => double.tryParse(inputs[1]);
  double? get fore => double.tryParse(inputs[2]);
  double? get sight => start == null || back == null ? null : start! + back!;
  double? get diff => back == null || fore == null ? null : back! - fore!;
  double? get end => start == null || diff == null ? null : start! + diff!;
  String get station => 'H_A ${inputs[0]} + a ${inputs[1]} − b ${inputs[2]}';
  String get expression => prefix + entry;
  String get display => entry.isEmpty ? '0' : entry;

  String? dismissedStation;
  Iterable<ElevationEntry> get records sync* {
    final value = end;
    if (slot != null &&
        value != null &&
        value.isFinite &&
        dismissedStation != station &&
        history.firstOrNull?.expression != station) {
      yield (expression: station, value: value);
    }
    yield* history;
  }

  void clearHistory() {
    history.clear();
    dismissedStation = station;
  }

  void recordStation() {
    final v = end;
    if (v == null || !v.isFinite || station == dismissedStation) return;
    final item = (expression: station, value: v);
    if (history.firstOrNull != item) history.insert(0, item);
  }

  void select(int index) {
    if (slot != null) recordStation();
    slot = index;
    entry = inputs[index];
    prefix = previous = '';
    finished = true;
    invalid = false;
  }

  void recall(double v) {
    if (slot != null) recordStation();
    slot = null;
    entry = number(v);
    prefix = previous = '';
    finished = true;
    invalid = false;
  }

  void carry() {
    final v = end;
    if (v == null || !v.isFinite) return;
    recordStation();
    inputs.setAll(0, [number(v), '', '']);
    select(1);
  }

  void press(String key) {
    invalid = false;
    final v = double.tryParse(entry);
    switch (key) {
      case 'MC':
        memory = null;
        return;
      case 'M+':
        if (v != null && ((memory ?? 0) + v).isFinite) {
          memory = (memory ?? 0) + v;
        }
        return;
      case 'MR':
        if (memory == null) return;
        entry = number(memory!);
        finished = true;
      case 'C':
        if (slot != null) recordStation();
        entry = prefix = previous = '';
        slot = null;
        inputs.fillRange(0, 3, '');
        finished = false;
      case 'CE':
        entry = '';
        finished = false;
      case '⌫':
        if (entry.isNotEmpty) {
          entry = entry.substring(0, entry.length - 1);
        } else if (prefix.isNotEmpty) {
          final tail =
              RegExp(r'(\d+(?:\.\d*)?|\.\d+)[+*/-]$').firstMatch(prefix);
          if (tail != null) {
            entry = tail.group(1)!;
            prefix = prefix.substring(0, tail.start);
          }
        }
        finished = false;
      case '±':
        entry = entry.startsWith('-') ? entry.substring(1) : '-$entry';
        finished = false;
      case 'x²' || '√x' || '1/x':
        if (v == null) return;
        final result =
            switch (key) { 'x²' => v * v, '√x' => math.sqrt(v), _ => 1 / v };
        if (!result.isFinite) {
          invalid = true;
          return;
        }
        entry = number(result);
        finished = true;
      case '+' || '-' || '*' || '/':
        if (entry.isEmpty && key == '-') {
          entry = '-';
          break;
        }
        if (v == null) return;
        if (slot != null) recordStation();
        slot = null;
        prefix += entry + key;
        entry = previous = '';
        finished = false;
      case '=':
        if (slot != null) {
          recordStation();
          if (end case final value?) {
            recall(value);
            previous = station;
          }
          finished = true;
          return;
        }
        if (entry.isEmpty ||
            (finished && prefix.isEmpty && previous.isNotEmpty)) {
          return;
        }
        try {
          // Unary operations and recalled values can use scientific notation.
          final normalized = expression.replaceAllMapped(
            RegExp(r'(\d+(?:\.\d*)?)[eE]([+-]?\d+)'),
            (m) => '(${m[1]}*10^${m[2]})',
          );
          final result = ExpressionEvaluator.evaluate(normalized);
          final formula = expression;
          recall(result);
          previous = formula;
          history.insert(0, (expression: formula, value: result));
        } on FormulaException {
          invalid = true;
        }
      default:
        if (!RegExp(r'^[0-9.]$').hasMatch(key)) return;
        if (finished) {
          entry = '';
          previous = '';
          finished = false;
        }
        if (entry.length >= 24 || (key == '.' && entry.contains('.'))) return;
        entry += key;
    }
    if (slot case final i?) {
      if (inputs[i] != entry) dismissedStation = null;
      inputs[i] = entry;
    }
  }

  String save() => jsonEncode({
        'dismissed': dismissedStation,
        'entry': entry,
        'prefix': prefix,
        'previous': previous,
        'slot': slot,
        'inputs': inputs,
        'finished': finished,
        'memory': memory,
        'history': [
          for (final h in history) [h.expression, h.value]
        ]
      });
  static ElevationPad restore(String raw) {
    final p = ElevationPad();
    if (raw.isEmpty) return p;
    try {
      final m = jsonDecode(raw) as Map;
      p.inputs.setAll(0, (m['inputs'] as List).cast<String>().take(3));
      p.dismissedStation = m['dismissed'] as String?;
      p.entry = m['entry'] as String;
      p.prefix = m['prefix'] as String;
      p.previous = m['previous'] as String;
      p.finished = m['finished'] == true;
      final i = m['slot'];
      p.slot = i is int && i >= 0 && i < 3 ? i : null;
      p.memory = (m['memory'] as num?)?.toDouble();
      for (final h in m['history'] as List) {
        p.history
            .add((expression: h[0] as String, value: (h[1] as num).toDouble()));
      }
      return p;
    } on Object {
      return ElevationPad();
    }
  }
}

class ElevationKeypad extends StatefulWidget {
  const ElevationKeypad(
      {super.key,
      required this.pad,
      required this.onChanged,
      required this.digits});
  final ElevationPad pad;
  final VoidCallback onChanged;
  final int digits;
  @override
  State<ElevationKeypad> createState() => _ElevationKeypadState();
}

class _ElevationKeypadState extends State<ElevationKeypad> {
  final focus = FocusNode();
  ElevationPad get pad => widget.pad;
  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  void update(VoidCallback action) {
    focus.requestFocus();
    action();
    widget.onChanged();
  }

  KeyEventResult keyboard(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    final key =
        k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter
            ? '='
            : k == LogicalKeyboardKey.backspace
                ? '⌫'
                : k == LogicalKeyboardKey.escape
                    ? 'C'
                    : event.character ??
                        {
                          LogicalKeyboardKey.numpadAdd: '+',
                          LogicalKeyboardKey.numpadSubtract: '-',
                          LogicalKeyboardKey.numpadDivide: '/',
                          LogicalKeyboardKey.numpadMultiply: '*',
                          LogicalKeyboardKey.numpadDecimal: '.'
                        }[k] ??
                        k.keyLabel;
    if (!RegExp(r'^[0-9.+*/=⌫C-]$').hasMatch(key)) {
      return KeyEventResult.ignored;
    }
    update(() => pad.press(key));
    return KeyEventResult.handled;
  }

  String format(double? value) => value?.toStringAsFixed(widget.digits) ?? '—';
  Widget history(BuildContext context, {bool sheet = false}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(context.tr('计算历史'))),
          IconButton(
              tooltip: context.tr('清空历史'),
              onPressed: pad.records.isEmpty
                  ? null
                  : () {
                      update(pad.clearHistory);
                      if (sheet) Navigator.pop(context);
                    },
              icon: const Icon(Icons.delete_outline))
        ]),
        if (pad.records.isEmpty) const Text('—'),
        for (final h in pad.records)
          ListTile(
              title: Text(h.expression),
              subtitle: Text('${format(h.value)} m'),
              onTap: () {
                update(() => pad.recall(h.value));
                if (sheet) Navigator.pop(context);
              }),
      ]);
  @override
  Widget build(BuildContext context) => Focus(
      focusNode: focus,
      autofocus: true,
      onKeyEvent: keyboard,
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 680;
        final colors = Theme.of(context).colorScheme;
        final values = [
          ...pad.inputs,
          format(pad.sight),
          format(pad.diff),
          format(pad.end)
        ];
        final titles = [
          '已知高程 H_A',
          '后视 a',
          '前视 b',
          '视线高 H_i',
          '高差 h',
          '待定点高程 H_B'
        ];
        final panel =
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(pad.slot != null
                    ? pad.station
                    : pad.previous.isEmpty
                        ? pad.expression
                        : pad.previous)),
            if (!wide)
              IconButton(
                  tooltip: context.tr('计算历史'),
                  icon: const Icon(Icons.history),
                  onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      builder: (sheet) => SafeArea(
                          child: SingleChildScrollView(
                              padding: const EdgeInsets.all(16),
                              child: history(sheet, sheet: true)))))
          ]),
          Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                      '${pad.invalid ? context.tr('请输入有效数值') : pad.display} m',
                      key: const ValueKey('elev-display'),
                      style: const TextStyle(
                          fontFamily: 'JetBrainsMono',
                          fontSize: 40,
                          fontFeatures: [FontFeature.tabularFigures()])))),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (var i = 0; i < 6; i++)
              ActionChip(
                  key: ValueKey('elev-slot-$i'),
                  backgroundColor: pad.slot == i || (i >= 3 && values[i] != '—')
                      ? colors.secondaryContainer
                      : null,
                  label: Text('${context.tr(titles[i])}  ${values[i]}'),
                  onPressed: i < 3
                      ? () => update(() => pad.select(i))
                      : values[i] == '—'
                          ? null
                          : () => update(() => pad
                              .recall([pad.sight, pad.diff, pad.end][i - 3]!)))
          ]),
          Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                  onPressed: pad.end == null ? null : () => update(pad.carry),
                  child: Text(context.tr('转点 H_B → H_A')))),
          for (final row in const [
            ['MC', 'MR', 'M+', 'CE', 'C', '⌫'],
            ['1/x', 'x²', '√x', '/'],
            ['7', '8', '9', '*'],
            ['4', '5', '6', '-'],
            ['1', '2', '3', '+'],
            ['±', '0', '.', '=']
          ])
            Row(children: [
              for (final k in row)
                Expanded(
                    child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: FilledButton.tonal(
                            key: ValueKey('pad-$k'),
                            style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 48),
                                padding: EdgeInsets.zero,
                                backgroundColor: k == '='
                                    ? colors.primary
                                    : colors.surfaceContainerHigh,
                                foregroundColor: k == '='
                                    ? colors.onPrimary
                                    : colors.onSurface,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10))),
                            onPressed: () => update(() => pad.press(k)),
                            child: Text(
                                const {'/': '÷', '*': '×', '-': '−'}[k] ?? k))))
            ]),
        ]);
        return wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 2, child: panel),
                const SizedBox(width: 24),
                Expanded(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 520),
                        child: SingleChildScrollView(child: history(context))))
              ])
            : panel;
      }));
}
