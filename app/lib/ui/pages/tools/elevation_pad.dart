import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../../l10n/survey_strings.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/value_reveal.dart';

typedef ElevationEntry = ({String expression, double value});

/// 科学计算器角度制模式：十进制度 / 度分秒 / 弧度。
enum CalcAngleMode {
  deg('DEG'),
  dms('DMS'),
  rad('RAD');

  const CalcAngleMode(this.label);
  final String label;

  CalcAngleMode get next => switch (this) {
        CalcAngleMode.deg => CalcAngleMode.dms,
        CalcAngleMode.dms => CalcAngleMode.rad,
        CalcAngleMode.rad => CalcAngleMode.deg,
      };
}

/// 工程测量科学计算器表达式求值器。
///
/// 支持：`+ - * / ^ ( )`、隐式乘法（如 `2π`、`250cos(30)`）、一元正负号、
/// 科学计数法、度分秒字面量（`5°30'00"` / `5°30′00″`）、
/// 三角及反三角函数（`sin/cos/tan/asin/acos/atan`，按当前角度制精确计算）、
/// `sqrt/abs/ln/log/pi/π/e/Ans`。
class _SciEvaluator {
  _SciEvaluator(this._src, this._mode, this._ans);

  final String _src;
  final CalcAngleMode _mode;
  final double? _ans;
  int _pos = 0;

  static double evaluate(
    String raw, {
    required CalcAngleMode mode,
    double? ans,
  }) {
    final normalized = _normalize(raw);
    if (normalized.isEmpty) return 0;
    final eval = _SciEvaluator(normalized, mode, ans);
    final value = eval._parseExpr();
    eval._skipWs();
    if (eval._pos < normalized.length) {
      throw FormulaException('无法解析：${normalized.substring(eval._pos)}');
    }
    if (!value.isFinite) {
      throw FormulaException('结果无效');
    }
    return value;
  }

  static String _normalize(String raw) {
    final s = raw
        .trim()
        .replaceAll('×', '*')
        .replaceAll('÷', '/')
        .replaceAll('−', '-')
        .replaceAll('（', '(')
        .replaceAll('）', ')')
        .replaceAll('√(', 'sqrt(');
    // 自动补全未闭合的右括号
    var open = 0;
    for (var i = 0; i < s.length; i++) {
      if (s[i] == '(') {
        open++;
      } else if (s[i] == ')') {
        open--;
      }
    }
    if (open > 0) {
      return '$s${')' * open}';
    }
    return s;
  }

  void _skipWs() {
    while (_pos < _src.length && _src[_pos] == ' ') {
      _pos++;
    }
  }

  String? _peek() {
    _skipWs();
    return _pos < _src.length ? _src[_pos] : null;
  }

  double _parseExpr() {
    var v = _parseTerm();
    while (true) {
      final c = _peek();
      if (c == '+') {
        _pos++;
        v += _parseTerm();
      } else if (c == '-') {
        _pos++;
        v -= _parseTerm();
      } else {
        return v;
      }
    }
  }

  double _parseTerm() {
    var v = _parseUnary();
    while (true) {
      final c = _peek();
      if (c == '*') {
        _pos++;
        v *= _parseUnary();
      } else if (c == '/') {
        _pos++;
        final d = _parseUnary();
        if (d == 0) throw FormulaException('除数为 0');
        v /= d;
      } else if (c != null && _startsImplicitFactor(c)) {
        v *= _parsePower();
      } else {
        return v;
      }
    }
  }

  bool _startsImplicitFactor(String c) =>
      c == '(' || c == 'π' || c == '√' || _isIdentStart(c);

  double _parseUnary() {
    final c = _peek();
    if (c == '-') {
      _pos++;
      return -_parseUnary();
    }
    if (c == '+') {
      _pos++;
      return _parseUnary();
    }
    return _parsePower();
  }

  double _parsePower() {
    final base = _parsePostfix();
    if (_peek() == '^') {
      _pos++;
      final exp = _parseUnary();
      final res = math.pow(base, exp).toDouble();
      if (!res.isFinite) throw FormulaException('幂运算结果无效');
      return res;
    }
    return base;
  }

  double _parsePostfix() {
    var v = _parsePrimary();
    while (true) {
      final c = _peek();
      if (c == '%') {
        _pos++;
        v /= 100.0;
      } else if (c == '!') {
        _pos++;
        v = _factorial(v);
      } else {
        return v;
      }
    }
  }

  static double _factorial(double v) {
    if (!v.isFinite || v < 0 || (v - v.roundToDouble()).abs() > 1e-12) {
      throw FormulaException('阶乘仅支持非负整数');
    }
    final n = v.round();
    if (n > 170) throw FormulaException('阶乘结果超出范围');
    var acc = 1.0;
    for (var i = 2; i <= n; i++) {
      acc *= i;
    }
    return acc;
  }

  double _parsePrimary() {
    final c = _peek();
    if (c == null) throw FormulaException('表达式不完整');
    if (c == '(') {
      _pos++;
      final v = _parseExpr();
      if (_peek() != ')') throw FormulaException('缺少右括号');
      _pos++;
      return v;
    }
    if (c == 'π') {
      _pos++;
      return math.pi;
    }
    if (c == '√') {
      _pos++;
      final v = _parsePrimary();
      if (v < 0) throw FormulaException('sqrt 参数不能为负');
      return math.sqrt(v);
    }
    if (_isDigit(c) || c == '.') return _parseNumberOrDms();
    if (_isIdentStart(c)) return _parseIdentifier();
    throw FormulaException('无法识别的字符：$c');
  }

  static bool _isDigit(String c) {
    final u = c.codeUnitAt(0);
    return u >= 48 && u <= 57;
  }

  static bool _isIdentStart(String c) {
    final u = c.codeUnitAt(0);
    return (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || c == '_';
  }

  static bool _isIdentPart(String c) => _isIdentStart(c) || _isDigit(c);

  double _readUnsignedNumber() {
    final start = _pos;
    var seenDot = false;
    while (_pos < _src.length) {
      final ch = _src[_pos];
      if (ch == '.') {
        if (seenDot) break;
        seenDot = true;
        _pos++;
      } else if (_isDigit(ch)) {
        _pos++;
      } else {
        break;
      }
    }
    // 科学计数法（如 1.5e-3）
    if (_pos < _src.length && (_src[_pos] == 'e' || _src[_pos] == 'E')) {
      final expMark = _pos;
      _pos++;
      if (_pos < _src.length && (_src[_pos] == '+' || _src[_pos] == '-')) {
        _pos++;
      }
      final expDigitsStart = _pos;
      while (_pos < _src.length && _isDigit(_src[_pos])) {
        _pos++;
      }
      if (_pos == expDigitsStart) {
        _pos = expMark; // 不是科学计数法，回退
      }
    }
    final text = _src.substring(start, _pos);
    final v = double.tryParse(text);
    if (v == null || !v.isFinite) {
      throw FormulaException('无效数字：$text');
    }
    return v;
  }

  double _parseNumberOrDms() {
    final d = _readUnsignedNumber();
    if (_pos < _src.length && _src[_pos] == '°') {
      _pos++; // consume °
      var deg = d;
      _skipWs();
      if (_pos < _src.length && (_isDigit(_src[_pos]) || _src[_pos] == '.')) {
        final nextNum = _readUnsignedNumber();
        if (_pos < _src.length && (_src[_pos] == '"' || _src[_pos] == '″')) {
          _pos++;
          deg += nextNum / 3600.0;
        } else {
          if (_pos < _src.length && (_src[_pos] == "'" || _src[_pos] == '′')) {
            _pos++;
          }
          deg += nextNum / 60.0;
          _skipWs();
          if (_pos < _src.length &&
              (_isDigit(_src[_pos]) || _src[_pos] == '.')) {
            final sec = _readUnsignedNumber();
            if (_pos < _src.length &&
                (_src[_pos] == '"' || _src[_pos] == '″')) {
              _pos++;
            }
            deg += sec / 3600.0;
          }
        }
      }
      return _mode == CalcAngleMode.rad ? deg * math.pi / 180.0 : deg;
    }
    return d;
  }

  double _parseIdentifier() {
    final start = _pos;
    while (_pos < _src.length && _isIdentPart(_src[_pos])) {
      _pos++;
    }
    final rawName = _src.substring(start, _pos);
    final name = rawName.toLowerCase();
    if (_peek() == '(') {
      _pos++;
      final args = <double>[];
      if (_peek() != ')') {
        args.add(_parseExpr());
        while (_peek() == ',') {
          _pos++;
          args.add(_parseExpr());
        }
      }
      if (_peek() != ')') throw FormulaException('函数 $rawName 缺少右括号');
      _pos++;
      return _applyFn(name, args);
    }
    switch (name) {
      case 'pi':
        return math.pi;
      case 'e':
        return math.e;
      case 'ans':
        if (_ans == null) throw FormulaException('暂无上次结果 Ans');
        return _ans;
    }
    throw FormulaException('未知标识符：$rawName');
  }

  double _applyFn(String name, List<double> args) {
    if (args.isEmpty) throw FormulaException('函数 $name 参数不足');
    final x = args[0];
    final isDeg = _mode != CalcAngleMode.rad;
    switch (name) {
      case 'sin':
        if (isDeg) {
          final mod = x % 180.0;
          if (mod.abs() < 1e-12 || (mod.abs() - 180.0).abs() < 1e-12) {
            return 0.0;
          }
          return math.sin(x * math.pi / 180.0);
        }
        return math.sin(x);
      case 'cos':
        if (isDeg) {
          final mod = (x - 90.0) % 180.0;
          if (mod.abs() < 1e-12 || (mod.abs() - 180.0).abs() < 1e-12) {
            return 0.0;
          }
          return math.cos(x * math.pi / 180.0);
        }
        return math.cos(x);
      case 'tan':
        if (isDeg) {
          final asym = (x - 90.0) % 180.0;
          if (asym.abs() < 1e-12 || (asym.abs() - 180.0).abs() < 1e-12) {
            throw FormulaException('tan(90°) 无定义');
          }
          final zero = x % 180.0;
          if (zero.abs() < 1e-12 || (zero.abs() - 180.0).abs() < 1e-12) {
            return 0.0;
          }
          return math.tan(x * math.pi / 180.0);
        }
        final c = math.cos(x);
        if (c.abs() < 1e-15) throw FormulaException('tan 无定义');
        return math.tan(x);
      case 'asin':
        if (x < -1.0 || x > 1.0) throw FormulaException('asin 参数超出 [-1, 1]');
        final r = math.asin(x);
        return isDeg ? r * 180.0 / math.pi : r;
      case 'acos':
        if (x < -1.0 || x > 1.0) throw FormulaException('acos 参数超出 [-1, 1]');
        final r = math.acos(x);
        return isDeg ? r * 180.0 / math.pi : r;
      case 'atan':
        final r = math.atan(x);
        return isDeg ? r * 180.0 / math.pi : r;
      case 'sqrt':
        if (x < 0) throw FormulaException('sqrt 参数不能为负');
        return math.sqrt(x);
      case 'cbrt':
        return x < 0 ? -math.pow(-x, 1.0 / 3.0).toDouble() : math.pow(x, 1.0 / 3.0).toDouble();
      case 'sinh':
        return (math.exp(x) - math.exp(-x)) / 2.0;
      case 'cosh':
        return (math.exp(x) + math.exp(-x)) / 2.0;
      case 'tanh':
        final ep = math.exp(x);
        final em = math.exp(-x);
        return (ep - em) / (ep + em);
      case 'asinh':
        return math.log(x + math.sqrt(x * x + 1.0));
      case 'acosh':
        if (x < 1.0) throw FormulaException('acosh 参数必须 >= 1');
        return math.log(x + math.sqrt(x * x - 1.0));
      case 'atanh':
        if (x <= -1.0 || x >= 1.0) throw FormulaException('atanh 参数超出 (-1, 1)');
        return 0.5 * math.log((1.0 + x) / (1.0 - x));
      case 'abs':
        return x.abs();
      case 'ln':
        if (x <= 0) throw FormulaException('ln 参数必须大于 0');
        return math.log(x);
      case 'log':
      case 'log10':
        if (x <= 0) throw FormulaException('log 参数必须大于 0');
        return math.log(x) / math.ln10;
      case 'deg':
        return x * 180.0 / math.pi;
      case 'rad':
        return x * math.pi / 180.0;
    }
    throw FormulaException('未知函数：$name');
  }
}

class ElevationPad {
  String expr = '';
  String resultText = '';
  String previous = '';
  bool finished = false;
  bool invalid = false;
  bool second = false;
  bool dmsFormatted = false;
  bool elevationDisplay = false;
  CalcAngleMode angleMode = CalcAngleMode.deg;
  int? maxDisplayDecimals;
  int? slot;
  int lastSlot = 0;
  double? memory;
  double? lastAnswer;
  final inputs = ['', '', ''];
  final history = <ElevationEntry>[];
  String? dismissedStation;

  static String number(double v) {
    if (!v.isFinite) return '';
    if (v.abs() < 1e-14) return '0';
    return double.parse(v.toStringAsPrecision(14))
        .toString()
        .replaceFirst(RegExp(r'\.0$'), '');
  }

  static String formatDms(double deg) {
    final neg = deg < 0;
    final totalSec = deg.abs() * 3600.0;
    var d = (totalSec / 3600.0).floor();
    var rem = totalSec - d * 3600.0;
    var m = (rem / 60.0).floor();
    var s = rem - m * 60.0;
    var sRounded = (s * 100.0).round() / 100.0;
    if (sRounded >= 60.0) {
      sRounded -= 60.0;
      m += 1;
    }
    if (m >= 60) {
      m -= 60;
      d += 1;
    }
    final sStr = (sRounded - sRounded.roundToDouble()).abs() < 1e-9
        ? sRounded.round().toString().padLeft(2, '0')
        : sRounded.toStringAsFixed(2).padLeft(5, '0');
    final mStr = m.toString().padLeft(2, '0');
    final isZero = d == 0 && m == 0 && sRounded == 0;
    return '${(neg && !isZero) ? '-' : ''}$d°$mStr′$sStr″';
  }

  static bool _shouldAutoFormatDms(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.isEmpty) return false;
    final hasDirectTrig = RegExp(r'(?<![a-z])(sin|cos|tan)\s*\(').hasMatch(s);
    if (hasDirectTrig) return false;
    final hasInverseTrig =
        RegExp(r'(?<![a-z])a(sin|cos|tan)\s*\(').hasMatch(s);
    if (hasInverseTrig) return true;
    return s.contains('°');
  }

  static bool isElevationEntry(ElevationEntry entry) =>
      entry.expression.startsWith('H_A ');

  double? get start => double.tryParse(inputs[0]);
  double? get back => double.tryParse(inputs[1]);
  double? get fore => double.tryParse(inputs[2]);
  double? get sight => start == null || back == null ? null : start! + back!;
  double? get diff => back == null || fore == null ? null : back! - fore!;
  double? get end => start == null || diff == null ? null : start! + diff!;

  String get station => 'H_A ${inputs[0]} + a ${inputs[1]} − b ${inputs[2]}';

  String get expression => slot != null
      ? station
      : previous.isNotEmpty && finished
          ? previous
          : expr;

  double? get currentNumericValue {
    if (finished) {
      final v = double.tryParse(resultText);
      if (v != null && v.isFinite) return v;
    }
    final direct = double.tryParse(expr.trim());
    if (direct != null && direct.isFinite) return direct;
    if (expr.trim().isNotEmpty) {
      try {
        return _SciEvaluator.evaluate(expr, mode: angleMode, ans: lastAnswer);
      } on FormulaException {
        return null;
      }
    }
    return null;
  }

  String formatResultValue(double v) {
    if (!v.isFinite) return '';
    if (v.abs() < 1e-14) return '0';
    final d = maxDisplayDecimals;
    if (d != null) {
      final rounded = fmt(v, d);
      if (rounded.contains('.')) {
        return rounded.replaceFirst(RegExp(r'\.?0+$'), '');
      }
      return rounded;
    }
    return number(v);
  }

  /// 实时表达式预览结果（输入算式过程中动态展示在主表达式下方）。
  String? get livePreview {
    if (finished || slot != null) return null;
    final raw = expr.trim();
    if (raw.isEmpty) return null;
    // 纯单个数字无需重复预览，含运算/函数/常量/度分秒符号时实时给出结果。
    if (RegExp(r'^-?[0-9]+(?:\.[0-9]*)?$').hasMatch(raw)) return null;
    try {
      final v = _SciEvaluator.evaluate(raw, mode: angleMode, ans: lastAnswer);
      if (!v.isFinite) return null;
      if (angleMode == CalcAngleMode.dms && _shouldAutoFormatDms(raw)) {
        return formatDms(v);
      }
      return formatResultValue(v);
    } on FormulaException {
      return null;
    }
  }

  String get display {
    if (finished) {
      if (dmsFormatted) {
        final v = double.tryParse(resultText);
        if (v != null && v.isFinite) return formatDms(v);
      }
      if (maxDisplayDecimals != null) {
        final v = double.tryParse(resultText);
        if (v != null && v.isFinite) return formatResultValue(v);
      }
      return resultText.isEmpty ? '0' : resultText;
    }
    return expr.isEmpty ? '0' : expr;
  }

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

  void setAngleMode(CalcAngleMode mode) {
    angleMode = mode;
    dmsFormatted = false;
    invalid = false;
  }

  void toggleDegDms() {
    setAngleMode(
      angleMode == CalcAngleMode.deg ? CalcAngleMode.dms : CalcAngleMode.deg,
    );
  }

  void select(int index) {
    if (slot != null) recordStation();
    slot = index;
    lastSlot = index;
    expr = inputs[index];
    resultText = inputs[index];
    previous = '';
    finished = true;
    dmsFormatted = false;
    elevationDisplay = true;
    invalid = false;
  }

  void recall(double v, {bool elevation = false}) {
    if (slot != null) recordStation();
    slot = null;
    final formatted = number(v);
    expr = formatted;
    resultText = formatted;
    lastAnswer = v;
    previous = '';
    finished = true;
    dmsFormatted = false;
    elevationDisplay = elevation;
    invalid = false;
  }

  /// 点击历史记录：回填表达式并显示对应结果。
  void recallHistory(ElevationEntry entry) {
    if (slot != null) recordStation();
    slot = null;
    final formatted = number(entry.value);
    final isElev = isElevationEntry(entry);
    expr = isElev ? formatted : entry.expression;
    resultText = formatted;
    previous = entry.expression;
    lastAnswer = entry.value;
    finished = true;
    dmsFormatted = false;
    elevationDisplay = isElev;
    invalid = false;
  }

  /// 将当前科学计算结果一键填入当前选中的高程槽位。
  void fillSlot([int? target]) {
    final v = currentNumericValue;
    if (v == null || !v.isFinite) return;
    final i = (target ?? lastSlot).clamp(0, 2);
    lastSlot = i;
    final formatted = number(v);
    if (inputs[i] != formatted) dismissedStation = null;
    inputs[i] = formatted;
    slot = i;
    expr = formatted;
    resultText = formatted;
    lastAnswer = v;
    previous = '';
    finished = true;
    dmsFormatted = false;
    elevationDisplay = true;
    invalid = false;
    recordStation();
  }

  void carry() {
    final v = end;
    if (v == null || !v.isFinite) return;
    recordStation();
    inputs.setAll(0, [number(v), '', '']);
    select(1);
  }

  void _exitSlotForSci() {
    if (slot != null) {
      recordStation();
      slot = null;
    }
    elevationDisplay = false;
  }

  void _syncSlot() {
    if (slot case final i?) {
      if (inputs[i] != expr) dismissedStation = null;
      inputs[i] = expr;
    }
  }

  /// 实体键盘字符录入支持（数字、字母、括号、运算符与度分秒符号）。
  void typeChar(String ch) {
    invalid = false;
    dmsFormatted = false;
    if (ch == '\n' || ch == '\r' || ch == '=') {
      press('=');
      return;
    }
    if (ch == '×') {
      press('*');
      return;
    }
    if (ch == '÷') {
      press('/');
      return;
    }
    if (ch == '−') {
      press('-');
      return;
    }
    if (ch == 'π') {
      press('π');
      return;
    }
    if (ch == '√') {
      press('√x');
      return;
    }
    if (RegExp(r'^[0-9.+*/^()%!\-]$').hasMatch(ch)) {
      press(ch);
      return;
    }
    if (ch == '°' || ch == "'" || ch == '′' || ch == '"' || ch == '″') {
      _exitSlotForSci();
      if (finished) {
        expr = resultText;
        previous = '';
        finished = false;
      }
      expr += ch == "'"
          ? '′'
          : ch == '"'
              ? '″'
              : ch;
      return;
    }
    if (RegExp(r'^[a-zA-Z ]$').hasMatch(ch)) {
      _exitSlotForSci();
      if (finished) {
        expr = '';
        previous = '';
        finished = false;
      }
      if (ch == ' ' && (expr.isEmpty || expr.endsWith(' '))) return;
      expr += ch;
    }
  }

  void _insertDmsSymbol() {
    if (finished && slot == null) {
      final v = double.tryParse(resultText);
      if (v != null && v.isFinite) {
        elevationDisplay = false;
        dmsFormatted = !dmsFormatted;
        return;
      }
    }
    _exitSlotForSci();
    if (finished) {
      expr = '';
      previous = '';
      finished = false;
    }
    // 仅在数字后追加度/分/秒符号，避免产生 tan(° 等非法片段
    final tail = RegExp(r'[0-9.°′″\x27"]*$').stringMatch(expr) ?? '';
    if (!RegExp(r'[0-9]$').hasMatch(tail)) return;
    if (!tail.contains('°')) {
      expr += '°';
    } else if (!tail.contains('′') && !tail.contains("'")) {
      expr += '′';
    } else if (!tail.contains('″') && !tail.contains('"')) {
      expr += '″';
    }
  }

  void press(String key) {
    invalid = false;
    final normalizedKey = const {'÷': '/', '×': '*', '−': '-'}[key] ?? key;

    switch (normalizedKey) {
      case 'angle-mode':
        setAngleMode(angleMode.next);
        return;
      case 'DEG':
        setAngleMode(CalcAngleMode.deg);
        return;
      case 'deg':
        toggleDegDms();
        return;
      case 'DMS':
        setAngleMode(CalcAngleMode.dms);
        return;
      case 'RAD' || 'rad':
        setAngleMode(CalcAngleMode.rad);
        return;
      case '2nd' || 'inv':
        second = !second;
        return;
      case 'dms' || '° ′ ″' || '°′″':
        _insertDmsSymbol();
        return;
      case 'MC' || 'mc':
        memory = null;
        return;
      case 'M+' || 'm+':
        final v = currentNumericValue;
        if (v != null && ((memory ?? 0) + v).isFinite) {
          memory = (memory ?? 0) + v;
        }
        return;
      case 'M-' || 'm-':
        final v = currentNumericValue;
        if (v != null && ((memory ?? 0) - v).isFinite) {
          memory = (memory ?? 0) - v;
        }
        return;
      case 'MR' || 'mr':
        if (memory == null) return;
        final memStr = number(memory!);
        if (slot != null) {
          expr = memStr;
          resultText = memStr;
          finished = true;
          _syncSlot();
        } else if (finished || expr.isEmpty) {
          expr = memStr;
          resultText = memStr;
          previous = '';
          finished = true;
          dmsFormatted = false;
          elevationDisplay = false;
        } else {
          expr += memStr;
        }
        return;
      case 'Ans':
        if (lastAnswer == null) return;
        dmsFormatted = false;
        if (slot != null) {
          expr = number(lastAnswer!);
          resultText = expr;
          finished = true;
          _syncSlot();
          return;
        }
        if (finished) {
          expr = 'Ans';
          previous = '';
          finished = false;
          elevationDisplay = false;
        } else {
          expr += 'Ans';
        }
        return;
      case 'C' || 'AC':
        if (slot != null) recordStation();
        expr = '';
        resultText = '';
        previous = '';
        slot = null;
        inputs.fillRange(0, 3, '');
        finished = false;
        dmsFormatted = false;
        elevationDisplay = false;
        return;
      case 'CE':
        expr = '';
        resultText = '';
        finished = false;
        dmsFormatted = false;
        if (slot != null) {
          _syncSlot();
        } else {
          previous = '';
          elevationDisplay = false;
        }
        return;
      case '⌫':
        dmsFormatted = false;
        if (finished && slot == null) {
          finished = false;
          previous = '';
          elevationDisplay = false;
        }
        if (finished && slot != null) {
          finished = false;
        }
        if (expr.isNotEmpty) {
          const tokens = [
            'asinh(',
            'acosh(',
            'atanh(',
            'asin(',
            'acos(',
            'atan(',
            'sinh(',
            'cosh(',
            'tanh(',
            'sqrt(',
            'cbrt(',
            'sin(',
            'cos(',
            'tan(',
            'log(',
            '10^(',
            'ln(',
            'e^(',
            'Ans',
          ];
          var matched = false;
          for (final t in tokens) {
            if (expr.endsWith(t)) {
              expr = expr.substring(0, expr.length - t.length);
              matched = true;
              break;
            }
          }
          if (!matched) {
            expr = expr.substring(0, expr.length - 1);
          }
        }
        _syncSlot();
        return;
      case '±':
        dmsFormatted = false;
        if (slot != null) {
          expr = expr.startsWith('-') ? expr.substring(1) : '-$expr';
          finished = false;
          _syncSlot();
          return;
        }
        if (finished) {
          final v = double.tryParse(resultText);
          if (v != null && v.isFinite) {
            final neg = -v;
            final formatted = number(neg);
            expr = formatted;
            resultText = formatted;
            lastAnswer = neg;
            return;
          }
        }
        if (expr.isEmpty) {
          expr = '-';
        } else if (expr == '-') {
          expr = '';
        } else if (RegExp(r'^-?[0-9.]+$').hasMatch(expr)) {
          expr = expr.startsWith('-') ? expr.substring(1) : '-$expr';
        } else {
          final tail = RegExp(r'[0-9.]+$').firstMatch(expr);
          if (tail != null) {
            final start = tail.start;
            final numStr = tail.group(0)!;
            final prev = expr[start - 1];
            final prev2 = start >= 2 ? expr[start - 2] : null;
            if (prev == '-') {
              if (prev2 == null || '(+*/^'.contains(prev2)) {
                expr = '${expr.substring(0, start - 1)}$numStr';
              } else if (prev2 == '-') {
                expr = '${expr.substring(0, start - 1)}$numStr';
              } else {
                expr = '${expr.substring(0, start - 1)}+$numStr';
              }
            } else if (prev == '+') {
              expr = '${expr.substring(0, start - 1)}-$numStr';
            } else {
              expr = '${expr.substring(0, start)}-$numStr';
            }
          } else if (expr.endsWith('-')) {
            expr = expr.substring(0, expr.length - 1);
          } else {
            expr += '-';
          }
        }
        return;
      case 'sin' ||
            'cos' ||
            'tan' ||
            'asin' ||
            'acos' ||
            'atan' ||
            'sinh' ||
            'cosh' ||
            'tanh' ||
            'asinh' ||
            'acosh' ||
            'atanh' ||
            'cbrt' ||
            'log' ||
            'ln':
        _exitSlotForSci();
        dmsFormatted = false;
        if (finished) {
          expr = '';
          previous = '';
          finished = false;
        }
        expr += '$normalizedKey(';
        return;
      case '10^' || 'e^':
        _exitSlotForSci();
        dmsFormatted = false;
        if (finished) {
          expr = '';
          previous = '';
          finished = false;
        }
        expr += '$normalizedKey(';
        return;
      case '√x' || '√':
        dmsFormatted = false;
        if (slot != null) {
          final v = double.tryParse(expr);
          if (v == null || v < 0) {
            invalid = true;
            return;
          }
          final r = math.sqrt(v);
          expr = number(r);
          resultText = expr;
          finished = true;
          _syncSlot();
          return;
        }
        if (finished) {
          expr = '';
          previous = '';
          finished = false;
          elevationDisplay = false;
        }
        expr += 'sqrt(';
        return;
      case 'x²':
        dmsFormatted = false;
        if (slot != null) {
          final v = double.tryParse(expr);
          if (v == null) return;
          final r = v * v;
          if (!r.isFinite) {
            invalid = true;
            return;
          }
          expr = number(r);
          resultText = expr;
          finished = true;
          _syncSlot();
          return;
        }
        if (finished) {
          final v = double.tryParse(resultText);
          if (v == null) return;
          final r = v * v;
          if (!r.isFinite) {
            invalid = true;
            return;
          }
          previous = '($resultText)²';
          final item = (expression: previous, value: r);
          if (history.firstOrNull != item) {
            history.insert(0, item);
          }
          resultText = number(r);
          expr = resultText;
          lastAnswer = r;
          elevationDisplay = false;
          return;
        }
        if (expr.isNotEmpty) {
          expr += '^2';
        } else if (lastAnswer != null) {
          expr = 'Ans^2';
        }
        return;
      case 'x³':
        dmsFormatted = false;
        if (finished) {
          final v = double.tryParse(resultText);
          if (v == null) return;
          final r = v * v * v;
          if (!r.isFinite) {
            invalid = true;
            return;
          }
          previous = '($resultText)³';
          final item = (expression: previous, value: r);
          if (history.firstOrNull != item) {
            history.insert(0, item);
          }
          resultText = number(r);
          expr = resultText;
          lastAnswer = r;
          elevationDisplay = false;
          return;
        }
        if (expr.isNotEmpty) {
          expr += '^3';
        } else if (lastAnswer != null) {
          expr = 'Ans^3';
        }
        return;
      case '1/x':
        dmsFormatted = false;
        final v = currentNumericValue;
        if (v == null) return;
        final r = 1 / v;
        if (!r.isFinite) {
          invalid = true;
          return;
        }
        final formatted = number(r);
        expr = formatted;
        resultText = formatted;
        lastAnswer = r;
        finished = true;
        if (slot != null) {
          _syncSlot();
        } else {
          elevationDisplay = false;
        }
        return;
      case 'x^y' || '^':
        _exitSlotForSci();
        dmsFormatted = false;
        if (finished) {
          expr = '${resultText.isEmpty ? '0' : resultText}^';
          previous = '';
          finished = false;
        } else if (expr.isNotEmpty) {
          expr += '^';
        }
        return;
      case 'π' || 'e':
        _exitSlotForSci();
        dmsFormatted = false;
        if (finished) {
          expr = normalizedKey;
          previous = '';
          finished = false;
        } else {
          expr += normalizedKey;
        }
        return;
      case '%' || '!':
        _exitSlotForSci();
        dmsFormatted = false;
        if (finished) {
          expr = '${resultText.isEmpty ? '0' : resultText}$normalizedKey';
          previous = '';
          finished = false;
        } else if (expr.isNotEmpty) {
          expr += normalizedKey;
        }
        return;
      case '00':
        dmsFormatted = false;
        if (finished) {
          expr = '0';
          previous = '';
          finished = false;
          if (slot == null) elevationDisplay = false;
        } else if (expr.isEmpty || expr == '0') {
          expr = '0';
        } else if (expr.length <= 118) {
          expr += '00';
        }
        _syncSlot();
        return;
      case '(':
        _exitSlotForSci();
        dmsFormatted = false;
        if (finished) {
          expr = '(';
          previous = '';
          finished = false;
        } else {
          expr += '(';
        }
        return;
      case ')':
        _exitSlotForSci();
        dmsFormatted = false;
        if (!finished && expr.isNotEmpty) {
          expr += ')';
        }
        return;
      case '+' || '-' || '*' || '/':
        dmsFormatted = false;
        if (slot != null) {
          if (expr.isEmpty && normalizedKey == '-') {
            expr = '-';
            finished = false;
            _syncSlot();
            return;
          }
          if (expr.isEmpty) return;
          _exitSlotForSci();
          finished = false;
          previous = '';
          expr += normalizedKey;
          return;
        }
        if (finished) {
          expr = '${resultText.isEmpty ? '0' : resultText}$normalizedKey';
          previous = '';
          finished = false;
          elevationDisplay = false;
          return;
        }
        if (expr.isEmpty) {
          if (normalizedKey == '-') {
            expr = '-';
          } else if (lastAnswer != null) {
            expr = 'Ans$normalizedKey';
          }
          return;
        }
        final lastChar = expr[expr.length - 1];
        if ('+-*/'.contains(lastChar)) {
          if (normalizedKey == '-' && (lastChar == '*' || lastChar == '/')) {
            expr += '-';
          } else if (expr.length > 1) {
            expr = expr.substring(0, expr.length - 1) + normalizedKey;
          }
        } else {
          expr += normalizedKey;
        }
        return;
      case '=':
        dmsFormatted = false;
        if (slot != null) {
          if (expr.trim().isNotEmpty) {
            try {
              final evaluated = _SciEvaluator.evaluate(
                expr,
                mode: angleMode,
                ans: lastAnswer,
              );
              expr = number(evaluated);
              _syncSlot();
            } on FormulaException {
              invalid = true;
              return;
            }
          }
          recordStation();
          if (end case final value?) {
            final stationExpr = station;
            recall(value, elevation: true);
            previous = stationExpr;
          } else {
            resultText = expr;
            finished = true;
          }
          return;
        }
        final rawFormula = expr.trim();
        if (rawFormula.isEmpty) return;
        try {
          final result = _SciEvaluator.evaluate(
            rawFormula,
            mode: angleMode,
            ans: lastAnswer,
          );
          final formatted = number(result);
          final item = (expression: rawFormula, value: result);
          if (history.firstOrNull != item) {
            history.insert(0, item);
          }
          previous = rawFormula;
          expr = rawFormula;
          resultText = formatted;
          lastAnswer = result;
          finished = true;
          elevationDisplay = false;
          dmsFormatted = angleMode == CalcAngleMode.dms &&
              _shouldAutoFormatDms(rawFormula);
        } on FormulaException {
          invalid = true;
        }
        return;
      default:
        if (!RegExp(r'^[0-9.]$').hasMatch(normalizedKey)) return;
        dmsFormatted = false;
        if (finished) {
          expr = '';
          previous = '';
          finished = false;
          if (slot == null) elevationDisplay = false;
        }
        if (normalizedKey == '.') {
          final tail = RegExp(r'[0-9.]*$').stringMatch(expr) ?? '';
          if (tail.contains('.')) return;
        }
        if (expr.length >= 120) return;
        expr += normalizedKey;
        _syncSlot();
    }
  }

  String save() => jsonEncode({
        'dismissed': dismissedStation,
        'expr': expr,
        'resultText': resultText,
        'previous': previous,
        'slot': slot,
        'lastSlot': lastSlot,
        'inputs': inputs,
        'finished': finished,
        'elevationDisplay': elevationDisplay,
        'angleMode': angleMode.name,
        'memory': memory,
        'lastAnswer': lastAnswer,
        'history': [
          for (final h in history) [h.expression, h.value],
        ],
      });

  static ElevationPad restore(String raw) {
    final p = ElevationPad();
    if (raw.isEmpty) return p;
    try {
      final m = jsonDecode(raw) as Map;
      if (m['inputs'] is List) {
        p.inputs.setAll(0, (m['inputs'] as List).cast<String>().take(3));
      }
      p.dismissedStation = m['dismissed'] as String?;
      // 兼容旧版草稿格式（entry/prefix）与新版格式（expr/resultText）
      if (m.containsKey('expr')) {
        p.expr = (m['expr'] as String?) ?? '';
        p.resultText = (m['resultText'] as String?) ?? '';
      } else {
        final legacyPrefix = (m['prefix'] as String?) ?? '';
        final legacyEntry = (m['entry'] as String?) ?? '';
        p.expr = legacyPrefix + legacyEntry;
        p.resultText = legacyEntry;
      }
      p.previous = (m['previous'] as String?) ?? '';
      p.finished = m['finished'] == true;
      final i = m['slot'];
      p.slot = i is int && i >= 0 && i < 3 ? i : null;
      p.elevationDisplay = m.containsKey('elevationDisplay')
          ? m['elevationDisplay'] == true
          : (p.slot != null || p.previous.startsWith('H_A '));
      final ls = m['lastSlot'];
      p.lastSlot = ls is int && ls >= 0 && ls < 3 ? ls : (p.slot ?? 0);
      final modeName = m['angleMode'] as String?;
      p.angleMode = CalcAngleMode.values
              .where((e) => e.name == modeName)
              .firstOrNull ??
          CalcAngleMode.deg;
      p.memory = (m['memory'] as num?)?.toDouble();
      p.lastAnswer = (m['lastAnswer'] as num?)?.toDouble();
      if (m['history'] is List) {
        for (final h in m['history'] as List) {
          p.history.add(
            (expression: h[0] as String, value: (h[1] as num).toDouble()),
          );
        }
      }
      return p;
    } on Object {
      return ElevationPad();
    }
  }
}

class ElevationKeypad extends StatefulWidget {
  const ElevationKeypad({
    super.key,
    required this.pad,
    required this.onChanged,
    required this.digits,
  });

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
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      update(() => pad.press('='));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.backspace) {
      update(() => pad.press('⌫'));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape) {
      update(() => pad.press('C'));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.delete) {
      update(() => pad.press('CE'));
      return KeyEventResult.handled;
    }

    final numpadMap = <LogicalKeyboardKey, String>{
      LogicalKeyboardKey.numpad0: '0',
      LogicalKeyboardKey.numpad1: '1',
      LogicalKeyboardKey.numpad2: '2',
      LogicalKeyboardKey.numpad3: '3',
      LogicalKeyboardKey.numpad4: '4',
      LogicalKeyboardKey.numpad5: '5',
      LogicalKeyboardKey.numpad6: '6',
      LogicalKeyboardKey.numpad7: '7',
      LogicalKeyboardKey.numpad8: '8',
      LogicalKeyboardKey.numpad9: '9',
      LogicalKeyboardKey.numpadAdd: '+',
      LogicalKeyboardKey.numpadSubtract: '-',
      LogicalKeyboardKey.numpadDivide: '/',
      LogicalKeyboardKey.numpadMultiply: '*',
      LogicalKeyboardKey.numpadDecimal: '.',
      LogicalKeyboardKey.numpadEqual: '=',
    };
    final rawChar = event.character;
    final key = (rawChar != null && rawChar.isNotEmpty)
        ? rawChar
        : numpadMap[k] ??
            (k.keyLabel.length == 1 ? k.keyLabel.toLowerCase() : '');

    if (key.isEmpty ||
        !RegExp(r'^[0-9a-zA-Z.+*/^()= °′″\x27"×÷−π√\-]$').hasMatch(key)) {
      return KeyEventResult.ignored;
    }
    update(() => pad.typeChar(key));
    return KeyEventResult.handled;
  }

  String format(double? value) => value?.toStringAsFixed(widget.digits) ?? '—';

  String _formatHistoryValue(ElevationEntry h) =>
      ElevationPad.isElevationEntry(h)
          ? '${format(h.value)} m'
          : ElevationPad.number(h.value);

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
            icon: const Icon(Icons.delete_outline),
          ),
        ]),
        if (pad.records.isEmpty) const Text('—'),
        for (final h in pad.records)
          ListTile(
            dense: true,
            title: Text(
              h.expression,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(_formatHistoryValue(h)),
            onTap: () {
              update(() => pad.recallHistory(h));
              if (sheet) Navigator.pop(context);
            },
          ),
      ]);

  Widget _padButton(
    BuildContext context, {
    required String keyId,
    required String label,
    required VoidCallback onPressed,
    Color? background,
    Color? foreground,
    double height = 44,
    double fontSize = 14,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: SpringPress(
          scaleDown: 0.96,
          duration: const Duration(milliseconds: 70),
          child: FilledButton.tonal(
            key: ValueKey('pad-$keyId'),
            style: FilledButton.styleFrom(
              minimumSize: Size(0, height),
              padding: const EdgeInsets.symmetric(horizontal: 2),
              backgroundColor: background ?? colors.surfaceContainerHigh,
              foregroundColor: foreground ?? colors.onSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: onPressed,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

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
            format(pad.end),
          ];
          final titles = [
            '已知高程 H_A',
            '后视 a',
            '前视 b',
            '视线高 H_i',
            '高差 h',
            '待定点高程 H_B',
          ];
          const shortSlots = ['H_A', 'a', 'b'];
          final displayStr = pad.invalid
              ? context.tr('请输入有效数值')
              : pad.elevationDisplay
                  ? '${pad.display} m'
                  : pad.display;
          final canFillSlot = pad.slot == null &&
              pad.currentNumericValue != null &&
              (pad.expr.trim().isNotEmpty || pad.finished);

          final panel = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部紧凑高程变量条
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (var i = 0; i < 6; i++)
                    ActionChip(
                      key: ValueKey('elev-slot-$i'),
                      visualDensity: VisualDensity.compact,
                      backgroundColor:
                          pad.slot == i || (i >= 3 && values[i] != '—')
                              ? colors.secondaryContainer
                              : null,
                      label: Text('${context.tr(titles[i])}  ${values[i]}'),
                      onPressed: i < 3
                          ? () => update(() => pad.select(i))
                          : values[i] == '—'
                              ? null
                              : () => update(
                                    () => pad.recall(
                                      [pad.sight, pad.diff, pad.end][i - 3]!,
                                      elevation: true,
                                    ),
                                  ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    key: const ValueKey('elev-fill-slot'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: canFillSlot
                        ? () => update(() => pad.fillSlot())
                        : null,
                    icon: const Icon(Icons.input_rounded, size: 15),
                    label: Text(
                      context.tr(
                        '填入 {slot}',
                        {'slot': shortSlots[pad.lastSlot]},
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('elev-carry-btn'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: pad.end == null ? null : () => update(pad.carry),
                    child: Text(context.tr('转点 H_B → H_A')),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              // 显示屏：上方完整表达式，主数字区结果（纯科学计算不拼 m）
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colors.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          key: const ValueKey('elev-angle-badge'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.secondaryContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            pad.angleMode.label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: colors.onSecondaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            pad.expression,
                            key: const ValueKey('elev-expression'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                              fontFamily: 'JetBrainsMono',
                            ),
                          ),
                        ),
                        if (!wide)
                          IconButton(
                            tooltip: context.tr('计算历史'),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.history, size: 20),
                            onPressed: () => showModalBottomSheet<void>(
                              context: context,
                              builder: (sheet) => SafeArea(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.all(16),
                                  child: history(sheet, sheet: true),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ValueReveal(
                          // 仅在求值/回填结果落定时轻显，逐位输入数字时保持即时清晰不闪烁。
                          value: pad.finished
                              ? (displayStr, pad.previous)
                              : 'editing',
                          fromOpacity: 0.68,
                          fromScale: 0.985,
                          child: Text(
                            displayStr,
                            key: const ValueKey('elev-display'),
                            style: const TextStyle(
                              fontFamily: 'JetBrainsMono',
                              fontSize: 38,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              // 科学函数第 1 行：DEG/DMS/RAD、2nd、sin/asin、cos/acos、tan/atan、° ′ ″
              Row(
                children: [
                  _padButton(
                    context,
                    keyId: 'angle-mode',
                    label: pad.angleMode.label,
                    background: colors.secondaryContainer,
                    foreground: colors.onSecondaryContainer,
                    height: 40,
                    fontSize: 12.5,
                    onPressed: () => update(() => pad.press('angle-mode')),
                  ),
                  _padButton(
                    context,
                    keyId: '2nd',
                    label: '2nd',
                    background: pad.second
                        ? colors.primaryContainer
                        : colors.surfaceContainerHighest,
                    foreground: pad.second
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                    height: 40,
                    fontSize: 12.5,
                    onPressed: () => update(() => pad.press('2nd')),
                  ),
                  _padButton(
                    context,
                    keyId: 'sin',
                    label: pad.second ? 'asin' : 'sin',
                    background: colors.surfaceContainerHighest,
                    height: 40,
                    fontSize: 12.5,
                    onPressed: () =>
                        update(() => pad.press(pad.second ? 'asin' : 'sin')),
                  ),
                  _padButton(
                    context,
                    keyId: 'cos',
                    label: pad.second ? 'acos' : 'cos',
                    background: colors.surfaceContainerHighest,
                    height: 40,
                    fontSize: 12.5,
                    onPressed: () =>
                        update(() => pad.press(pad.second ? 'acos' : 'cos')),
                  ),
                  _padButton(
                    context,
                    keyId: 'tan',
                    label: pad.second ? 'atan' : 'tan',
                    background: colors.surfaceContainerHighest,
                    height: 40,
                    fontSize: 12.5,
                    onPressed: () =>
                        update(() => pad.press(pad.second ? 'atan' : 'tan')),
                  ),
                  _padButton(
                    context,
                    keyId: 'dms',
                    label: '° ′ ″',
                    background: pad.dmsFormatted
                        ? colors.primaryContainer
                        : colors.surfaceContainerHighest,
                    foreground: pad.dmsFormatted
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                    height: 40,
                    fontSize: 12.5,
                    onPressed: () => update(() => pad.press('dms')),
                  ),
                ],
              ),
              // 科学函数第 2 行：(、)、x²、√x、x^y、π
              Row(
                children: [
                  for (final k in const ['(', ')', 'x²', '√x', 'x^y', 'π'])
                    _padButton(
                      context,
                      keyId: k,
                      label: k,
                      background: colors.surfaceContainerHighest,
                      height: 40,
                      fontSize: 13,
                      onPressed: () => update(() => pad.press(k)),
                    ),
                ],
              ),
              // 控制与内存行：MC、MR、M+、Ans、CE、C、⌫
              Row(
                children: [
                  for (final k in const ['MC', 'MR', 'M+', 'Ans', 'CE', 'C', '⌫'])
                    _padButton(
                      context,
                      keyId: k,
                      label: k,
                      background: colors.surfaceContainer,
                      height: 40,
                      fontSize: 12.5,
                      onPressed: () => update(() => pad.press(k)),
                    ),
                ],
              ),
              // 数字与四则区：7 8 9 ÷、4 5 6 ×、1 2 3 −、± 0 . = +
              for (final row in const [
                ['7', '8', '9', '/'],
                ['4', '5', '6', '*'],
                ['1', '2', '3', '-'],
                ['±', '0', '.', '=', '+'],
              ])
                Row(
                  children: [
                    for (final k in row)
                      _padButton(
                        context,
                        keyId: k,
                        label: const {'/': '÷', '*': '×', '-': '−'}[k] ?? k,
                        background: k == '='
                            ? colors.primary
                            : '/*-+'.contains(k)
                                ? colors.surfaceContainerHighest
                                : colors.surfaceContainerHigh,
                        foreground: k == '=' ? colors.onPrimary : colors.onSurface,
                        height: 46,
                        fontSize: 16,
                        onPressed: () => update(() => pad.press(k)),
                      ),
                  ],
                ),
            ],
          );

          return wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 2, child: panel),
                    const SizedBox(width: 24),
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 560),
                        child: SingleChildScrollView(child: history(context)),
                      ),
                    ),
                  ],
                )
              : panel;
        }),
      );
}
