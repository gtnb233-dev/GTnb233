import 'dart:math' as math;

import 'angle.dart';
import 'format.dart';
import 'nmea.dart';
import 'vec.dart';

/// 自动识别的工程测量数据类别。
enum SurveyDatasetKind {
  levelingOptical('四等水准双面尺手簿', 'Optical Double-Staff Leveling'),
  levelingElectronic('电子数字水准手簿', 'Electronic Digital Leveling'),
  cassDat('南方 CASS .dat 坐标数据', 'South CASS .dat Coordinates'),
  settlementMonitor('沉降变形监测三期数据', 'Settlement Monitoring (3-Epoch)'),
  gnssNmea('GNSS NMEA 卫星定位报文', 'GNSS NMEA-0183 GGA'),
  traverseObs('导线转折角与边长观测', 'Traverse Angles & Distances'),
  controlPoints('工程控制点 / 坐标表', 'Control / Survey Point Table'),
  unknown('未识别 / 自由文本表格', 'Unrecognized / Free Table');

  const SurveyDatasetKind(this.zhLabel, this.enLabel);

  final String zhLabel;
  final String enLabel;
}

/// 逐条记录的国标判定状态。
enum DataVerdict {
  pass('合格', 'Pass'),
  warn('预警', 'Warn'),
  fail('超限/错误', 'Fail');

  const DataVerdict(this.zhLabel, this.enLabel);

  final String zhLabel;
  final String enLabel;
}

/// 单条已解析、已分组并完成国标校验的测量记录。
class SurveyDataRecord {
  const SurveyDataRecord({
    required this.rowIndex,
    required this.id,
    required this.group,
    required this.verdict,
    required this.values,
    required this.issues,
    this.primaryMetric,
    this.coordinate,
    this.rawLine = '',
  });

  /// 1 起算原始行号。
  final int rowIndex;

  /// 点名 / 测站号 / 报文序号。
  final String id;

  /// 自动分组标签（如编码、点号前缀、解状态、预警等级）。
  final String group;

  /// 判定状态（合格 / 预警 / 超限）。
  final DataVerdict verdict;

  /// 与报告列一一对应的展示键值。
  final Map<String, String> values;

  /// 诊断出的错误或预警原因列表（为空表示完全合格）。
  final List<String> issues;

  /// 用于区间筛选与统计分析的主数值（如高差、高程、累计沉降、HDOP 或边长）。
  final double? primaryMetric;

  /// 原始输入文本行。
  final String rawLine;
  final ({double x, double y, double? h})? coordinate;

  // Display rounding must not change exported coordinates or template values.
  String exportValue(String key) {
    final displayed = values[key] ?? '';
    final precise = switch (key) { 'X(北)' || '北坐标X(m)' => coordinate?.x, 'Y(东)' || '东坐标Y(m)' => coordinate?.y, '高程H(m)' => coordinate?.h, _ => null };
    return precise == null || double.tryParse(displayed) == precise ? displayed : precise.toString();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'row': rowIndex,
        'id': id,
        'group': group,
        'verdict': verdict.name,
        'verdictLabel': verdict.zhLabel,
        'values': values,
        if (coordinate case final c?) 'coordinate': {'x': c.x, 'y': c.y, 'h': c.h},
        'issues': issues,
        if (primaryMetric != null) 'primaryMetric': primaryMetric,
      };
}

/// 多条件数据筛选条件。
class SurveyFilterSpec {
  const SurveyFilterSpec({
    this.verdict,
    this.group,
    this.query = '',
    this.minMetric,
    this.maxMetric,
  });

  /// 仅保留指定状态；null 表示全部。
  final DataVerdict? verdict;

  /// 仅保留指定分组；null 或空串表示全部。
  final String? group;

  /// 关键词模糊搜索（匹配点名、分组、列值与问题说明）。
  final String query;

  /// 主数值下限（闭区间）。
  final double? minMetric;

  /// 主数值上限（闭区间）。
  final double? maxMetric;

  bool matches(SurveyDataRecord r) {
    if (verdict != null && r.verdict != verdict) return false;
    if (group != null && group!.isNotEmpty && r.group != group) return false;
    if (minMetric != null && (r.primaryMetric == null || r.primaryMetric! < minMetric!)) {
      return false;
    }
    if (maxMetric != null && (r.primaryMetric == null || r.primaryMetric! > maxMetric!)) {
      return false;
    }
    final q = query.trim().toLowerCase();
    if (q.isNotEmpty) {
      final hay = <String>[
        r.id,
        r.group,
        r.verdict.zhLabel,
        r.verdict.enLabel,
        ...r.values.values,
        ...r.issues,
      ].join(' ').toLowerCase();
      if (!hay.contains(q)) return false;
    }
    return true;
  }
}

/// 分组汇总统计。
class SurveyGroupStat {
  const SurveyGroupStat({
    required this.group,
    required this.total,
    required this.passCount,
    required this.warnCount,
    required this.failCount,
  });

  final String group;
  final int total;
  final int passCount;
  final int warnCount;
  final int failCount;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'group': group,
        'total': total,
        'pass': passCount,
        'warn': warnCount,
        'fail': failCount,
      };
}

/// 完整测量数据识别、分组、校验与分析报告。
class SurveyDataAnalysisReport {
  const SurveyDataAnalysisReport({
    required this.kind,
    required this.confidence,
    required this.standardRef,
    required this.columns,
    required this.records,
    required this.groupStats,
    required this.summaryMetrics,
    required this.insights,
    required this.passCount,
    required this.warnCount,
    required this.failCount,
  });

  final SurveyDatasetKind kind;
  final double confidence;
  final String standardRef;
  final List<String> columns;
  final List<SurveyDataRecord> records;
  final List<SurveyGroupStat> groupStats;
  final Map<String, String> summaryMetrics;
  final List<String> insights;
  final int passCount;
  final int warnCount;
  final int failCount;

  int get totalCount => records.length;

  double get passRate => totalCount == 0 ? 0.0 : (passCount / totalCount) * 100.0;

  List<String> get groups => [for (final g in groupStats) g.group];

  List<SurveyDataRecord> applyFilter(SurveyFilterSpec spec) => records.where(spec.matches).toList(growable: false);

  SurveyDataAnalysisReport subset(List<SurveyDataRecord> rows) => SurveyDataAnalyzer._finalize(
      kind: kind, confidence: confidence, standardRef: standardRef, columns: columns, records: rows, summaryMetrics: const {}, insights: const []);

  Map<String, dynamic> toJson({SurveyFilterSpec? filter, List<SurveyDataRecord>? selection}) {
    final active = selection ?? (filter == null ? records : applyFilter(filter));
    final scope = subset(active);
    return <String, dynamic>{
      'filtered': {
        'pass': scope.passCount,
        'warn': scope.warnCount,
        'fail': scope.failCount,
        'groups': scope.groupStats.map((g) => g.toJson()).toList()
      },
      'kind': kind.name,
      'kindLabel': kind.zhLabel,
      'kindLabelEn': kind.enLabel,
      'confidence': double.parse(confidence.toStringAsFixed(2)),
      'standardRef': standardRef,
      'total': totalCount,
      'filteredTotal': active.length,
      'passCount': passCount,
      'warnCount': warnCount,
      'failCount': failCount,
      'passRatePct': double.parse(passRate.toStringAsFixed(1)),
      'summaryMetrics': summaryMetrics,
      'groups': [for (final g in groupStats) g.toJson()],
      'insights': insights,
      'columns': columns,
      'records': [for (final r in active) r.toJson()],
    };
  }
}

/// 一体化工程测量数据自动识别、分组、判错与分析引擎（纯 Dart）。
class SurveyDataAnalyzer {
  const SurveyDataAnalyzer._();

  /// 内置 5 套典型工程测量测试样例（均含故意埋入的真实外业错漏，便于一键体验判错与筛选）。
  static const Map<String, ({String title, String data})> sampleDatasets = {
    'leveling4': (
      title: '四等水准手簿（含超限与粗差站）',
      data: '''# 点号 后上丝 后下丝 前上丝 前下丝 后黑 后红 前黑 前红
TP1 1571 1071 1385 885 1384 6071 1381 6168
TP2 1600 1100 1420 920 1500 6187 1498 6285
TP3 1720 1100 1420 920 1600 6293 1596 6383
TP4 1700 1200 1520 1020 1701 6388 1700 6487''',
    ),
    'cass': (
      title: '南方 CASS .dat（含重合点与飞点）',
      data: '''J1,JZD,512345.120,3345678.450,52.310
J2,JZD,512410.250,3345702.180,52.680
J3,JZD,512410.251,3345702.181,52.682
G1,GCD,512380.000,3345690.000,51.920
G2,GCD,3345720.000,512450.000,52.100
F1,FZD,512465.800,3345740.300,53.050''',
    ),
    'settlement': (
      title: '沉降变形监测（含预警与报警点）',
      data: '''# 点名, 初始高程H0(m), 上期高程(m), 本期高程(m), 间隔天数
JC1,50.0000,49.9945,49.9920,7
JC2,50.0000,49.9780,49.9742,7
JC3,50.0000,49.9750,49.9620,7
WY1,51.2000,51.1990,51.1986,7''',
    ),
    'gnss': (
      title: 'GNSS NMEA 采点报文（含无效解与高 HDOP）',
      data: r'''$GNGGA,083010.00,2743.1234,N,10655.4321,E,4,18,0.7,856.23,M,-28.4,M,,*6F
$GNGGA,083015.00,2743.1240,N,10655.4330,E,5,11,2.6,856.31,M,-28.4,M,,*61
$GNGGA,083020.00,2743.1245,N,10655.4335,E,1,05,4.2,857.10,M,-28.4,M,,*66
$GNGGA,083025.00,2743.1250,N,10655.4340,E,0,00,99.9,0.00,M,0.0,M,,*46''',
    ),
    'traverse': (
      title: '闭合导线观测（含角度超界错录）',
      data: '''# 点号, 转折角, 边长(m)
J1, 90°00'10", 115.100
J2, 89°59'45", 100.100
J3, 90°00'15", 108.300
J4, 375°10'00", 94.400
J5, 89°59'50", -12.500''',
    ),
  };

  /// 对任意粘贴文本或文件内容执行：自动识别 → 解析 → 自动分组 → 国标判错 → 统计分析。
  static SurveyDataAnalysisReport analyze(
    String rawText, {
    SurveyDatasetKind? forceKind,
    String? fileName,
    int sightLimit = 5,
    double settlementLimit = 30,
    double rateLimit = 2,
  }) {
    if (sightLimit != 3 && sightLimit != 5) throw ArgumentError.value(sightLimit, 'sightLimit');
    if (!settlementLimit.isFinite || settlementLimit <= 0 || !rateLimit.isFinite || rateLimit <= 0) throw ArgumentError('Invalid settlement limits');
    final rawLines = rawText.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final lines = <({int lineNo, String text})>[];
    for (var i = 0; i < rawLines.length; i++) {
      final t = rawLines[i].replaceAll(RegExp(r'^ +| +$'), '');
      if (t.trim().isEmpty || t.startsWith('#') || t.startsWith('//')) continue;
      lines.add((lineNo: i + 1, text: t));
    }

    if (lines.isEmpty) {
      return const SurveyDataAnalysisReport(
        kind: SurveyDatasetKind.unknown,
        confidence: 0,
        standardRef: '无有效数据',
        columns: <String>['行号', '内容', '状态'],
        records: <SurveyDataRecord>[],
        groupStats: <SurveyGroupStat>[],
        summaryMetrics: <String, String>{'总记录': '0'},
        insights: <String>['未检测到有效测量数据，请粘贴文本、导入文件或拍照识图。'],
        passCount: 0,
        warnCount: 0,
        failCount: 0,
      );
    }

    final mapped = coordinateHeader(lines.first.text);
    final detected = forceKind != null
        ? (kind: forceKind, confidence: 1.0)
        : mapped != null
            ? (kind: SurveyDatasetKind.controlPoints, confidence: 1.0)
            : detectKind(lines.map((e) => e.text).toList(growable: false), fileName: fileName);

    return switch (detected.kind) {
      SurveyDatasetKind.gnssNmea => _analyzeGnss(lines, detected.confidence),
      SurveyDatasetKind.levelingOptical => _analyzeLevelingOptical(lines, detected.confidence, sightLimit),
      SurveyDatasetKind.levelingElectronic => _analyzeLevelingElectronic(lines, detected.confidence),
      SurveyDatasetKind.cassDat => _analyzeCassDat(lines, detected.confidence),
      SurveyDatasetKind.settlementMonitor => _analyzeSettlement(lines, detected.confidence, settlementLimit, rateLimit),
      SurveyDatasetKind.traverseObs => _analyzeTraverse(lines, detected.confidence),
      SurveyDatasetKind.controlPoints => _analyzeControlPoints(lines, detected.confidence),
      SurveyDatasetKind.unknown => _analyzeGeneric(lines, detected.confidence),
    };
  }

  /// 基于结构特征与工程测量模式自动判定数据类型与置信度。
  static ({SurveyDatasetKind kind, double confidence}) detectKind(
    List<String> nonEmptyLines, {
    String? fileName,
  }) {
    if (nonEmptyLines.isEmpty) return (kind: SurveyDatasetKind.unknown, confidence: 0);
    final ext = (fileName ?? '').toLowerCase();
    final sample = nonEmptyLines.take(25).toList(growable: false);

    // 1. GNSS NMEA GGA
    final nmeaHits = sample.where((l) => RegExp(r'^\$[A-Z]{2}GGA,').hasMatch(l)).length;
    if (nmeaHits > 0 && nmeaHits * 2 >= sample.length) {
      return (kind: SurveyDatasetKind.gnssNmea, confidence: 0.99);
    }

    // Filter out probable header row for tabular checks
    final dataLines = sample.where((l) => !_looksLikeHeader(l)).toList(growable: false);
    if (dataLines.isEmpty) return (kind: SurveyDatasetKind.unknown, confidence: 0.2);

    final firstHeader = sample.first.toLowerCase();
    if (firstHeader.contains('间隔天数') || firstHeader.contains('初始高程')) return (kind: SurveyDatasetKind.settlementMonitor, confidence: 0.98);

    // 2. Optical Double-Staff Leveling (8 mm readings, optional leading point name)
    var optHits = 0;
    var elecHits = 0;
    var cassHits = 0;
    var settleHits = 0;
    var travHits = 0;
    var cpHits = 0;

    for (final line in dataLines) {
      final toks = _splitTokens(line);
      if (toks.isEmpty) continue;

      final nums = <double>[];
      for (final t in toks) {
        final v = _finite(t);
        if (v != null && v.isFinite) nums.add(v);
      }

      // Optical 8-reading double staff: 8 integers/numbers in 100..9999 mm range
      if (nums.length >= 8 && nums.take(8).every((v) => v >= 50 && v <= 9999)) {
        optHits++;
        continue;
      }

      // Electronic direct-read leveling: 6 numbers (backDist, frontDist in 0.5..200m + 4 readings in 50..9999mm)
      if (nums.length == 6 && nums[0] > 0 && nums[0] <= 200 && nums[1] > 0 && nums[1] <= 200 && nums.sublist(2).every((v) => v >= 50 && v <= 9999)) {
        elecHits++;
        continue;
      }

      // South CASS .dat: Name, Code, EastY, NorthX, H (comma-separated, 5 fields, last 3 numeric)
      if (line.contains(',')) {
        final parts = line.split(',').map((e) => e.trim()).toList();
        if (parts.length == 5 &&
            _finite(parts[2]) != null &&
            _finite(parts[3]) != null &&
            _finite(parts[4]) != null &&
            (parts[1].isEmpty || _finite(parts[1]) == null)) {
          cassHits++;
          continue;
        }
      }

      // Traverse: contains angle symbols (° ' " ′ ″) + a positive distance
      if (toks.any((t) => RegExp(r"[°'″′]").hasMatch(t)) && nums.isNotEmpty) {
        travHits++;
        continue;
      }

      // Settlement 3-epoch: Name + 3 close elevations (within 1.5m of each other) [+ optional days]
      if (toks.length >= 4 && _finite(toks[0]) == null && nums.length >= 3 && nums.length <= 4) {
        final h0 = nums[0];
        final h1 = nums[1];
        final h2 = nums[2];
        if ((h0 - h1).abs() < 1.5 && (h1 - h2).abs() < 1.5 && h0.abs() < 10000) {
          settleHits++;
          continue;
        }
      }

      // Control points: Name + X + Y (+ optional H)
      if (toks.length >= 3 && _finite(toks[0]) == null && nums.length >= 2) {
        cpHits++;
      } else if (toks.length >= 2 && nums.length >= 2) {
        cpHits++;
      }
    }

    final n = dataLines.length;
    if (optHits * 2 >= n) return (kind: SurveyDatasetKind.levelingOptical, confidence: 0.96);
    if (elecHits * 2 >= n) return (kind: SurveyDatasetKind.levelingElectronic, confidence: 0.94);
    if (cassHits * 2 >= n || (ext.endsWith('.dat') && cassHits > 0)) {
      return (kind: SurveyDatasetKind.cassDat, confidence: 0.95);
    }
    if (travHits * 2 >= n || (firstHeader.contains('转折角') && travHits > 0)) {
      return (kind: SurveyDatasetKind.traverseObs, confidence: 0.93);
    }
    if (settleHits * 2 >= n || firstHeader.contains('初始高程') || firstHeader.contains('沉降')) {
      return (kind: SurveyDatasetKind.settlementMonitor, confidence: 0.92);
    }
    if (cpHits * 2 >= n) {
      return (kind: SurveyDatasetKind.controlPoints, confidence: 0.88);
    }
    return (kind: SurveyDatasetKind.unknown, confidence: 0.4);
  }

  static ({int id, int x, int y, int h})? coordinateHeader(String row) {
    final header = _splitTokens(row).map((c) => c.trim().toLowerCase().replaceAll(RegExp(r'[\(\[（]m[\)\]）]'), '')).toList();
    int col(Set<String> aliases) => header.indexWhere(aliases.contains);
    final id = col({'点号', '点名', '编号', '测点', 'point', 'pointid', 'ptid', 'id', 'name'});
    final x = col({'x', 'n', 'northing', '北坐标', 'x(北)', '北坐标x', 'x坐标'});
    final y = col({'y', 'e', 'easting', '东坐标', 'y(东)', '东坐标y', 'y坐标'});
    final h = col({'h', 'z', 'elevation', '高程', '标高', '高程h', 'height'});
    if (id < 0 || x < 0 || y < 0) return null;
    return (id: id, x: x, y: y, h: h);
  }

  static double? _finite(String t) {
    final n = double.tryParse(t);
    return n != null && n.isFinite ? n : null;
  }

  static bool _looksLikeHeader(String line) {
    final lower = line.toLowerCase();
    if (RegExp(r'^(?:id|name|ptid|point|编号|点号|点名)[,;\t ]+(?:x|n|北坐标|northing)\b').hasMatch(lower)) return true;
    final hasHeaderWords = RegExp(
      r'点名|点号|测站|高程|后上丝|后黑|转折角|边长|编码|初始高程|北坐标|东坐标|station|point|northing|easting|elevation',
    ).hasMatch(lower);
    if (!hasHeaderWords) return false;
    if (RegExp(r'^(point|station|测站|点号|点名)[_\-\d]').hasMatch(lower)) return false;
    final toks = _splitTokens(line);
    final numCount = toks.where((t) => _finite(t) != null).length;
    return numCount <= 1;
  }

  static List<String> _splitTokens(String line) {
    if (line.contains('\t')) {
      return line.split('\t').map((e) => e.trim()).toList();
    }
    if (line.contains(',')) {
      return line.split(',').map((e) => e.trim()).toList();
    }
    return line.split(RegExp(r'[\s;；]+')).where((e) => e.isNotEmpty).toList();
  }

  static String _prefixGroup(String id) {
    final m = RegExp(r'^([A-Za-z\u4e00-\u9fa5]+)').firstMatch(id.trim());
    if (m != null) {
      final p = m.group(1)!.toUpperCase();
      if (p.length <= 6) return p;
    }
    return '未分组';
  }

  static List<SurveyGroupStat> _buildGroupStats(List<SurveyDataRecord> records) {
    final map = <String, ({int p, int w, int f})>{};
    for (final r in records) {
      final cur = map[r.group] ?? (p: 0, w: 0, f: 0);
      map[r.group] = switch (r.verdict) {
        DataVerdict.pass => (p: cur.p + 1, w: cur.w, f: cur.f),
        DataVerdict.warn => (p: cur.p, w: cur.w + 1, f: cur.f),
        DataVerdict.fail => (p: cur.p, w: cur.w, f: cur.f + 1),
      };
    }
    return [
      for (final e in map.entries)
        SurveyGroupStat(
          group: e.key,
          total: e.value.p + e.value.w + e.value.f,
          passCount: e.value.p,
          warnCount: e.value.w,
          failCount: e.value.f,
        ),
    ];
  }

  static SurveyDataAnalysisReport _finalize({
    required SurveyDatasetKind kind,
    required double confidence,
    required String standardRef,
    required List<String> columns,
    required List<SurveyDataRecord> records,
    required Map<String, String> summaryMetrics,
    required List<String> insights,
  }) {
    var pass = 0, warn = 0, fail = 0;
    for (final r in records) {
      switch (r.verdict) {
        case DataVerdict.pass:
          pass++;
        case DataVerdict.warn:
          warn++;
        case DataVerdict.fail:
          fail++;
      }
    }
    return SurveyDataAnalysisReport(
      kind: kind,
      confidence: confidence,
      standardRef: standardRef,
      columns: columns,
      records: records,
      groupStats: _buildGroupStats(records),
      summaryMetrics: summaryMetrics,
      insights: insights,
      passCount: pass,
      warnCount: warn,
      failCount: fail,
    );
  }

  // ── 1. Optical Double-Staff Leveling (GB/T 12898—2009) ────────────────────
  static SurveyDataAnalysisReport _analyzeLevelingOptical(
    List<({int lineNo, String text})> lines,
    double confidence,
    int sightLimit,
  ) {
    final records = <SurveyDataRecord>[];
    var cumD = 0.0;
    var totalDist = 0.0;
    var sumDiffMm = 0.0;
    var stIdx = 0;

    for (final item in lines) {
      if (_looksLikeHeader(item.text)) continue;
      final toks = _splitTokens(item.text);
      if (toks.isEmpty) continue;
      stIdx++;
      final hasName = toks.length == 9 || _finite(toks[0]) == null;
      final id = hasName ? toks[0] : 'TP$stIdx';
      final numStrs = hasName ? toks.sublist(1) : toks;
      final vals = [for (final s in numStrs) _finite(s)];

      if (vals.length < 8 || vals.take(8).any((v) => v == null)) {
        records.add(SurveyDataRecord(
          rowIndex: item.lineNo,
          id: id,
          group: '格式异常',
          verdict: DataVerdict.fail,
          values: {'点号': id, '后距(m)': '-', '前距(m)': '-', '视距差d(m)': '-', '累计Σd(m)': '-', 'K+黑-红(后/前)': '-', '高差中数(mm)': '-'},
          issues: const ['读数不足 8 项或含非数字字符（需后上/下、前上/下、后黑/红、前黑/红）'],
          rawLine: item.text,
        ));
        continue;
      }

      final bu = vals[0]!, bl = vals[1]!, fu = vals[2]!, fl = vals[3]!;
      final bb = vals[4]!, br = vals[5]!, fb = vals[6]!, fr = vals[7]!;

      final backDist = (bu - bl) / 10.0; // mm stadia -> m (×0.1)
      final frontDist = (fu - fl) / 10.0;
      final d = backDist - frontDist;
      cumD += d;
      totalDist += backDist.abs() + frontDist.abs();

      // Auto-detect K (4687 / 4787) closest to red - black
      final kBack = (br - bb - 4687).abs() <= (br - bb - 4787).abs() ? 4687.0 : 4787.0;
      final kFront = (fr - fb - 4687).abs() <= (fr - fb - 4787).abs() ? 4687.0 : 4787.0;
      final backKDiff = (kBack + bb) - br;
      final frontKDiff = (kFront + fb) - fr;
      final diffBlack = bb - fb;
      final diffRed = (br - fr) - (kBack - kFront);
      final diffBlackRed = diffBlack - diffRed;
      final meanDiff = (diffBlack + diffRed) / 2.0;
      sumDiffMm += meanDiff;

      final issues = <String>[];
      var verdict = DataVerdict.pass;

      if (backDist <= 0 || frontDist <= 0) {
        issues.add('上丝小于下丝导致视距 ≤ 0 m，疑似上下丝写反');
        verdict = DataVerdict.fail;
      }
      if (backDist > 100.0 || frontDist > 100.0) {
        issues.add('视线长度超限（${fmt(math.max(backDist, frontDist), 1)} m > 100 m）');
        verdict = DataVerdict.fail;
      }
      if (d.abs() > sightLimit + 1e-9) {
        issues.add('前后视距差超限（|d|=${fmt(d.abs(), 1)} m > $sightLimit m）');
        verdict = DataVerdict.fail;
      }
      if (cumD.abs() > 10.0 + 1e-9) {
        issues.add('累计视距差超限（|Σd|=${fmt(cumD.abs(), 1)} m > 10.0 m）');
        verdict = DataVerdict.fail;
      } else if (cumD.abs() > 7.0) {
        issues.add('累计视距差达预警线（|Σd|=${fmt(cumD.abs(), 1)} m > 7.0 m）');
        if (verdict == DataVerdict.pass) verdict = DataVerdict.warn;
      }
      if (backKDiff.abs() > 3.0) {
        issues.add('后尺黑红面读数差超限（${fmt(backKDiff, 1)} mm，限值 ±3.0 mm）');
        verdict = DataVerdict.fail;
      }
      if (frontKDiff.abs() > 3.0) {
        issues.add('前尺黑红面读数差超限（${fmt(frontKDiff, 1)} mm，限值 ±3.0 mm）');
        verdict = DataVerdict.fail;
      }
      if (diffBlackRed.abs() > 5.0) {
        issues.add('黑红面高差之差超限（${fmt(diffBlackRed, 1)} mm，限值 ±5.0 mm）');
        verdict = DataVerdict.fail;
      }
      if (math.min(bl, fl) <= 200.0) {
        issues.add('下丝视线高 ≤ 0.2 m，易受地面折光影响');
        verdict = DataVerdict.fail;
      }

      records.add(SurveyDataRecord(
        rowIndex: item.lineNo,
        id: id,
        group: _prefixGroup(id),
        verdict: verdict,
        values: {
          '点号': id,
          '后距(m)': fmt(backDist, 1),
          '前距(m)': fmt(frontDist, 1),
          '视距差d(m)': fmt(d, 1),
          '累计Σd(m)': fmt(cumD, 1),
          'K+黑-红(后/前)': '${fmt(backKDiff, 1)} / ${fmt(frontKDiff, 1)}',
          '高差中数(mm)': fmt(meanDiff, 1),
        },
        issues: issues,
        primaryMetric: meanDiff,
        rawLine: item.text,
      ));
    }

    final limitMm = totalDist > 0 ? 20.0 * math.sqrt(totalDist / 1000.0) : 0.0;
    final failRows = records.where((r) => r.verdict == DataVerdict.fail).toList();
    final insights = <String>[
      '共识别 ${records.length} 站光学双面尺水准观测，路线总长 ${fmt(totalDist, 1)} m，实测高差合计 ${fmt(sumDiffMm, 1)} mm。',
      '按四等水准闭合路线参考限差 ±20√L = ±${fmt(limitMm, 1)} mm；累计视距差终值 Σd = ${fmt(cumD, 1)} m。',
      if (failRows.isNotEmpty) '检出 ${failRows.length} 个超限/异常测站：${failRows.map((e) => e.id).join('、')}，建议优先复测对应测站。' else '单站未发现超限，路线闭合另行检核。',
    ];

    return _finalize(
      kind: SurveyDatasetKind.levelingOptical,
      confidence: confidence,
      standardRef: '四等光学水准 · ΔD ≤ $sightLimit m',
      columns: const ['点号', '后距(m)', '前距(m)', '视距差d(m)', '累计Σd(m)', 'K+黑-红(后/前)', '高差中数(mm)'],
      records: records,
      summaryMetrics: {
        '总站数': '${records.length} 站',
        '路线总长': '${fmt(totalDist, 1)} m',
        'Σh 实测': '${fmt(sumDiffMm, 1)} mm',
        '四等限差 ±20√L': '±${fmt(limitMm, 1)} mm',
      },
      insights: insights,
    );
  }

  // ── 2. Electronic Digital Leveling ────────────────────────────────────────
  static SurveyDataAnalysisReport _analyzeLevelingElectronic(
    List<({int lineNo, String text})> lines,
    double confidence,
  ) {
    final records = <SurveyDataRecord>[];
    var cumD = 0.0;
    var totalDist = 0.0;
    var sumDiffMm = 0.0;
    var stIdx = 0;

    for (final item in lines) {
      if (_looksLikeHeader(item.text)) continue;
      final toks = _splitTokens(item.text);
      if (toks.isEmpty) continue;
      stIdx++;
      final hasName = toks.length == 7 || _finite(toks[0]) == null;
      final id = hasName ? toks[0] : 'TP$stIdx';
      final numStrs = hasName ? toks.sublist(1) : toks;
      final vals = [for (final s in numStrs) _finite(s)];
      if (vals.length < 6 || vals.take(6).any((v) => v == null)) {
        records.add(SurveyDataRecord(
          rowIndex: item.lineNo,
          id: id,
          group: '格式异常',
          verdict: DataVerdict.fail,
          values: {'点号': id, '后距(m)': '-', '前距(m)': '-', '视距差d(m)': '-', '两次读数差(后/前)': '-', '高差中数(mm)': '-'},
          issues: const ['电子水准行需包含后距、前距与 4 个条码尺读数'],
          rawLine: item.text,
        ));
        continue;
      }

      final bd = vals[0]!, fd = vals[1]!, b1 = vals[2]!, b2 = vals[3]!, f1 = vals[4]!, f2 = vals[5]!;
      final d = bd - fd;
      cumD += d;
      totalDist += bd + fd;
      final bdDiff = (b1 - b2).abs();
      final fdDiff = (f1 - f2).abs();
      final meanDiff = ((b1 - f1) + (b2 - f2)) / 2.0;
      sumDiffMm += meanDiff;

      final issues = <String>[];
      var verdict = DataVerdict.pass;
      if (math.max(bd, fd) > 50.0) {
        issues.add('电子二等视线长 > 50 m（${fmt(math.max(bd, fd), 1)} m）');
        verdict = DataVerdict.warn;
      }
      if (d.abs() > 1.5) {
        issues.add('前后视距差超二等限差 1.5 m（|d|=${fmt(d.abs(), 2)} m）');
        verdict = DataVerdict.fail;
      }
      if (bdDiff > 0.4 || fdDiff > 0.4) {
        issues.add('两次条码读数差超二等限差 0.4 mm（后 ${fmt(bdDiff, 2)} / 前 ${fmt(fdDiff, 2)}）');
        verdict = DataVerdict.fail;
      }

      records.add(SurveyDataRecord(
        rowIndex: item.lineNo,
        id: id,
        group: _prefixGroup(id),
        verdict: verdict,
        values: {
          '点号': id,
          '后距(m)': fmt(bd, 2),
          '前距(m)': fmt(fd, 2),
          '视距差d(m)': fmt(d, 2),
          '两次读数差(后/前)': '${fmt(bdDiff, 2)} / ${fmt(fdDiff, 2)}',
          '高差中数(mm)': fmt(meanDiff, 2),
        },
        issues: issues,
        primaryMetric: meanDiff,
        rawLine: item.text,
      ));
    }

    final limitMm = totalDist > 0 ? 4.0 * math.sqrt(totalDist / 1000.0) : 0.0;
    return _finalize(
      kind: SurveyDatasetKind.levelingElectronic,
      confidence: confidence,
      standardRef: 'GB/T 12897—2006 二等电子水准',
      columns: const ['点号', '后距(m)', '前距(m)', '视距差d(m)', '两次读数差(后/前)', '高差中数(mm)'],
      records: records,
      summaryMetrics: {
        '总站数': '${records.length} 站',
        '路线总长': '${fmt(totalDist, 1)} m',
        'Σh 实测': '${fmt(sumDiffMm, 2)} mm',
        '二等限差 ±4√L': '±${fmt(limitMm, 2)} mm',
      },
      insights: [
        '识别为电子数字水准仪单面条码尺直读（自动 K=0），共 ${records.length} 站、总长 ${fmt(totalDist, 1)} m。',
        '按二等水准 ±4√L 限差参考为 ±${fmt(limitMm, 2)} mm，终值 Σd = ${fmt(cumD, 2)} m。',
      ],
    );
  }

  // ── 3. South CASS .dat (with X/Y swap, duplicate, outlier checks) ─────────
  static SurveyDataAnalysisReport _analyzeCassDat(
    List<({int lineNo, String text})> lines,
    double confidence,
  ) {
    final parsed = <({int lineNo, String id, String code, double eastY, double northX, double h, String raw})>[];
    final badRows = <SurveyDataRecord>[];

    for (final item in lines) {
      if (_looksLikeHeader(item.text)) continue;
      final parts = item.text.split(',').map((e) => e.trim()).toList();
      if (parts.length < 5) {
        badRows.add(SurveyDataRecord(
          rowIndex: item.lineNo,
          id: parts.isNotEmpty ? parts[0] : '行${item.lineNo}',
          group: '格式异常',
          verdict: DataVerdict.fail,
          values: {'点号': parts.isNotEmpty ? parts[0] : '-', '地物编码': '-', '北坐标X(m)': '-', '东坐标Y(m)': '-', '高程H(m)': '-'},
          issues: const ['CASS .dat 格式不足 5 列（应为 点号,编码,东Y,北X,高程H）'],
          rawLine: item.text,
        ));
        continue;
      }
      final y = _finite(parts[2]);
      final x = _finite(parts[3]);
      final h = _finite(parts[4]);
      if (parts.first.isEmpty || y == null || x == null || h == null || !(x * 200).isFinite || !(y * 200).isFinite) {
        badRows.add(SurveyDataRecord(
          rowIndex: item.lineNo,
          id: parts[0],
          group: '格式异常',
          verdict: DataVerdict.fail,
          values: {'点号': parts[0], '地物编码': parts[1], '北坐标X(m)': parts[3], '东坐标Y(m)': parts[2], '高程H(m)': parts[4]},
          issues: const ['东Y / 北X / 高程H 含非法非数值字符'],
          rawLine: item.text,
        ));
        continue;
      }
      parsed.add((lineNo: item.lineNo, id: parts[0], code: parts[1].isEmpty ? '无编码' : parts[1], eastY: y, northX: x, h: h, raw: item.text));
    }

    // Median coordinates for outlier & X/Y swap diagnosis
    final medX = _median([for (final p in parsed) p.northX]);
    final medY = _median([for (final p in parsed) p.eastY]);
    final seenNames = <String, int>{};
    final records = <SurveyDataRecord>[...badRows];
    final cells = <(int, int), List<int>>{};
    var swapCount = 0;
    var dupCount = 0;

    for (var i = 0; i < parsed.length; i++) {
      final p = parsed[i];
      final issues = <String>[];
      var verdict = DataVerdict.pass;

      // 1) Duplicate point name
      if (seenNames.containsKey(p.id)) {
        issues.add('点号与第 ${seenNames[p.id]} 行重复，待确认是否复测');
        verdict = DataVerdict.warn;
        dupCount++;
      } else {
        seenNames[p.id] = p.lineNo;
      }

      // 查找相邻 5 mm 网格后仍按原始距离判断，保留最早匹配行。
      final gx = (p.northX * 200).floor(), gy = (p.eastY * 200).floor();
      var earliest = i;
      for (var dx = -1; dx <= 1; dx++) {
        for (var dy = -1; dy <= 1; dy++) {
          final bucket = cells[(gx + dx, gy + dy)];
          if (bucket == null) continue;
          for (final index in bucket) {
            if (index >= earliest) break;
            final other = parsed[index];
            if (distance(Point2(p.northX, p.eastY), Point2(other.northX, other.eastY)) < 0.005) {
              earliest = index;
              break;
            }
          }
        }
      }
      (cells[(gx, gy)] ??= <int>[]).add(i);
      if (earliest < i) {
        final other = parsed[earliest];
        final dist = distance(Point2(p.northX, p.eastY), Point2(other.northX, other.eastY));
        issues.add('与点 ${other.id} 平面重合（间距 ${fmt(dist * 1000, 1)} mm < 5 mm）');
        if (verdict == DataVerdict.pass) verdict = DataVerdict.warn;
      }
      // 3) North-East swap detection (very common CASS blunder!)
      if (parsed.length >= 3 && medX != null && medY != null) {
        final normalDist = distance(Point2(p.northX, p.eastY), Point2(medX, medY));
        final swappedDist = distance(Point2(p.eastY, p.northX), Point2(medX, medY));
        if (normalDist > 50000 && swappedDist < normalDist * 0.05) {
          issues.add('疑似北X/东Y颠倒！交换后距点群中心仅 ${fmt(swappedDist, 1)} m');
          verdict = DataVerdict.warn;
          swapCount++;
        } else if (normalDist > 50000) {
          issues.add('平面坐标严重离群（距点群中心 ${fmt(normalDist / 1000, 1)} km）');
          verdict = DataVerdict.warn;
        }
      }

      records.add(SurveyDataRecord(
        rowIndex: p.lineNo,
        id: p.id,
        group: p.code,
        coordinate: (x: p.northX, y: p.eastY, h: p.h),
        verdict: verdict,
        values: {
          '点号': p.id,
          '地物编码': p.code,
          '北坐标X(m)': fmt(p.northX, 3),
          '东坐标Y(m)': fmt(p.eastY, 3),
          '高程H(m)': fmt(p.h, 3),
        },
        issues: issues,
        primaryMetric: p.h,
        rawLine: p.raw,
      ));
    }

    records.sort((a, b) => a.rowIndex.compareTo(b.rowIndex));
    final minH = parsed.isEmpty ? 0.0 : parsed.map((e) => e.h).reduce(math.min);
    final maxH = parsed.isEmpty ? 0.0 : parsed.map((e) => e.h).reduce(math.max);
    final insights = <String>[
      '自动识别为南方 CASS .dat（点号,编码,东Y,北X,高程H），共 ${records.length} 点，按地物编码分为 ${_buildGroupStats(records).length} 组。',
      if (swapCount > 0) '严重告警：发现 $swapCount 个点疑似北X/东Y坐标颠倒，导出展点前必须修正。',
      if (dupCount > 0) '发现 $dupCount 个重复点号，请复核点名唯一性。',
      if (records.isNotEmpty && records.every((r) => r.verdict == DataVerdict.pass)) '本组未发现异常，整批轴序需与已知控制点核对。',
    ];

    return _finalize(
      kind: SurveyDatasetKind.cassDat,
      confidence: confidence,
      standardRef: '南方 CASS .dat 展点规范（东Y北X防颠倒）',
      columns: const ['点号', '地物编码', '北坐标X(m)', '东坐标Y(m)', '高程H(m)'],
      records: records,
      summaryMetrics: {
        '总点数': '${records.length} 点',
        '高程范围': parsed.isEmpty ? '-' : '${fmt(minH, 3)} ~ ${fmt(maxH, 3)} m',
        '疑似颠倒': '$swapCount 点',
        '异常总数': '${records.where((r) => r.verdict != DataVerdict.pass).length} 点',
      },
      insights: insights,
    );
  }

  // ── 4. Settlement Monitoring (3-Epoch, GB 50026 / JGJ 8) ──────────────────
  static SurveyDataAnalysisReport _analyzeSettlement(
    List<({int lineNo, String text})> lines,
    double confidence,
    double cumLimitMm,
    double rateLimitMmDay,
  ) {
    var rated = 0;
    final records = <SurveyDataRecord>[];
    var maxCum = 0.0;
    var maxRate = 0.0;

    for (final item in lines) {
      if (_looksLikeHeader(item.text)) continue;
      final toks = _splitTokens(item.text);
      while (toks.length < 4) {
        toks.add('');
      }
      final id = toks[0];
      final h0 = _finite(toks[1]);
      final hPrev = _finite(toks[2]);
      final hCurr = _finite(toks[3]);
      final days = toks.length >= 5 ? _finite(toks[4]) : null;
      if (h0 == null || hPrev == null || hCurr == null || (days != null && days <= 0)) {
        records.add(SurveyDataRecord(
          rowIndex: item.lineNo,
          id: id,
          group: '格式异常',
          verdict: DataVerdict.fail,
          values: {'监测点': id, '本期高程(m)': '-', '本期变化(mm)': '-', '累计沉降(mm)': '-', '速率(mm/d)': '-'},
          issues: const ['三期高程或间隔天数含非法数值'],
          rawLine: item.text,
        ));
        continue;
      }

      final deltaMm = (hCurr - hPrev) * 1000.0;
      final cumMm = (hCurr - h0) * 1000.0;
      final rate = days == null ? null : deltaMm / days;
      if (rate != null) rated++;
      if (cumMm.abs() > maxCum.abs()) maxCum = cumMm;
      if (rate != null && rate.abs() > maxRate.abs()) maxRate = rate;

      final issues = <String>[];
      var verdict = DataVerdict.pass;
      if (rate == null) {
        verdict = DataVerdict.warn;
        issues.add('间隔天数缺失或无法解析，未计算日速率');
      }
      if (cumMm.abs() >= cumLimitMm || (rate?.abs() ?? 0) >= rateLimitMmDay) {
        verdict = DataVerdict.fail;
        if (cumMm.abs() >= cumLimitMm) issues.add('累计沉降达红色报警（${fmt(cumMm, 2)} mm，限值 ±$cumLimitMm mm）');
        if ((rate?.abs() ?? 0) >= rateLimitMmDay) issues.add('日沉降速率超限（${fmt(rate!, 2)} mm/d，限值 ±$rateLimitMmDay mm/d）');
      } else if (cumMm.abs() >= cumLimitMm * 0.7 || (rate?.abs() ?? 0) >= rateLimitMmDay * 0.7) {
        verdict = DataVerdict.warn;
        issues.add('累计变化或日速率已超 70% 黄色预警线，建议加密观测周期');
      }

      records.add(SurveyDataRecord(
        rowIndex: item.lineNo,
        id: id,
        group: _prefixGroup(id),
        verdict: verdict,
        values: {
          '监测点': id,
          '本期高程(m)': fmt(hCurr, 4),
          '本期变化(mm)': fmt(deltaMm, 2),
          '累计沉降(mm)': fmt(cumMm, 2),
          '速率(mm/d)': rate == null ? '—' : fmt(rate, 3),
        },
        issues: issues,
        primaryMetric: cumMm,
        rawLine: item.text,
      ));
    }

    return _finalize(
      kind: SurveyDatasetKind.settlementMonitor,
      confidence: confidence,
      standardRef: '项目沉降阈值 · ±$cumLimitMm mm / ±$rateLimitMmDay mm/d',
      columns: const ['监测点', '本期高程(m)', '本期变化(mm)', '累计沉降(mm)', '速率(mm/d)'],
      records: records,
      summaryMetrics: {
        '监测点数': '${records.length} 点',
        '极值累计': '${fmt(maxCum, 2)} mm',
        '最大日速率': rated == 0 ? '—' : '${fmt(maxRate, 3)} mm/d',
        '报警阈值': '±$cumLimitMm mm / ±$rateLimitMmDay mm/d',
      },
      insights: [
        if (rated > 0) '共分析 ${records.length} 个沉降监测点，最大累计变化 ${fmt(maxCum, 2)} mm，最大日速率 ${fmt(maxRate, 3)} mm/d。',
        if (records.any((r) => r.verdict == DataVerdict.fail))
          '存在红色报警点：${records.where((r) => r.verdict == DataVerdict.fail).map((e) => e.id).join('、')}，需立即启动复测与预警通报。'
        else
          '未发现确定超限；日速率有效记录 $rated 条。',
      ],
    );
  }

  // ── 5. GNSS NMEA-0183 GGA ─────────────────────────────────────────────────
  static SurveyDataAnalysisReport _analyzeGnss(
    List<({int lineNo, String text})> lines,
    double confidence,
  ) {
    final records = <SurveyDataRecord>[];
    var fixedCount = 0;

    for (var i = 0; i < lines.length; i++) {
      final item = lines[i];
      final id = 'G${i + 1}';
      final gga = parseGpgga(item.text);
      if (gga == null) {
        records.add(SurveyDataRecord(
          rowIndex: item.lineNo,
          id: id,
          group: '报文错误',
          verdict: DataVerdict.fail,
          values: {'序号': id, '解状态': '解析失败', '纬度B(°)': '-', '经度L(°)': '-', '高程(m)': '-', 'HDOP': '-'},
          issues: const ['NMEA 语句校验和失败或字段格式损坏'],
          rawLine: item.text,
        ));
        continue;
      }

      if (gga.isRtkFixed) fixedCount++;
      final issues = <String>[];
      var verdict = DataVerdict.pass;
      if (gga.fixQuality == 0) {
        verdict = DataVerdict.fail;
        issues.add('定位无效（fixQuality=0），严禁用于测量放样');
      } else if (gga.fixQuality == 1 || gga.hdop > 3.0) {
        verdict = DataVerdict.warn;
        if (gga.fixQuality == 1) issues.add('仅单点定位（米级精度），未达 RTK 固定解');
        if (gga.hdop > 3.0) issues.add('HDOP 偏高（${fmt(gga.hdop, 1)} > 3.0），卫星几何强度较弱');
      } else if (gga.fixQuality == 5) {
        verdict = DataVerdict.warn;
        issues.add('当前为 RTK 浮点解，建议等待收敛至固定解');
      }

      records.add(SurveyDataRecord(
        rowIndex: item.lineNo,
        id: id,
        group: gga.fixQualityLabel,
        verdict: verdict,
        values: {
          '序号': id,
          '解状态': gga.fixQualityLabel,
          '纬度B(°)': fmt(gga.latDeg, 6),
          '经度L(°)': fmt(gga.lonDeg, 6),
          '高程(m)': fmt(gga.altitudeM, 2),
          'HDOP': fmt(gga.hdop, 1),
        },
        issues: issues,
        primaryMetric: gga.hdop,
        rawLine: item.text,
      ));
    }

    return _finalize(
      kind: SurveyDatasetKind.gnssNmea,
      confidence: confidence,
      standardRef: 'GB/T 18314—2024 / NMEA-0183 GGA',
      columns: const ['序号', '解状态', '纬度B(°)', '经度L(°)', '高程(m)', 'HDOP'],
      records: records,
      summaryMetrics: {
        '报文总数': '${records.length} 条',
        'RTK 固定解': '$fixedCount 条',
        '固定率': records.isEmpty ? '0%' : '${fmt(fixedCount * 100 / records.length, 1)}%',
      },
      insights: [
        '共校验 ${records.length} 条 NMEA GGA 定位报文，其中 RTK 固定解 $fixedCount 条。',
        if (records.any((r) => r.verdict == DataVerdict.fail)) '存在无效定位或校验和错误报文，建议开启“仅看合格”筛选后再导入控制点库。' else '全部报文校验和与坐标格式有效。',
      ],
    );
  }

  // ── 6. Traverse Observations ──────────────────────────────────────────────
  static SurveyDataAnalysisReport _analyzeTraverse(
    List<({int lineNo, String text})> lines,
    double confidence,
  ) {
    final records = <SurveyDataRecord>[];
    var sumAngle = 0.0;
    var sumDist = 0.0;
    var idx = 0;

    for (final item in lines) {
      if (_looksLikeHeader(item.text)) continue;
      final toks = _splitTokens(item.text);
      if (toks.isEmpty) continue;
      idx++;
      final hasName = toks.length >= 3 || _finite(toks[0]) == null && !RegExp(r"[°'″′]").hasMatch(toks[0]);
      final id = hasName ? toks[0] : 'J$idx';
      final angleTok = hasName ? (toks.length > 1 ? toks[1] : '') : toks[0];
      final distTok = hasName ? (toks.length > 2 ? toks[2] : '') : (toks.length > 1 ? toks[1] : '');

      double? deg;
      try {
        deg = parseAngle(angleTok, mode: AngleInputMode.dmsCompact);
      } catch (_) {
        deg = _finite(angleTok);
      }
      final dist = _finite(distTok);

      final issues = <String>[];
      var verdict = DataVerdict.pass;
      if (deg == null || !deg.isFinite) {
        issues.add('转折角格式无法解析（$angleTok）');
        verdict = DataVerdict.fail;
      } else if (deg < 0 || deg >= 360) {
        issues.add('转折角超出 [0°, 360°) 合法范围（${fmt(deg, 4)}°）');
        verdict = DataVerdict.fail;
      } else {
        sumAngle += deg;
      }

      if (dist == null || !dist.isFinite || dist <= 0) {
        issues.add('边长必须为正数（当前：$distTok）');
        verdict = DataVerdict.fail;
      } else {
        sumDist += dist;
        if (dist < 10.0) {
          issues.add('短边提示（${fmt(dist, 2)} m < 10 m），易放大对中误差');
          if (verdict == DataVerdict.pass) verdict = DataVerdict.warn;
        }
      }

      records.add(SurveyDataRecord(
        rowIndex: item.lineNo,
        id: id,
        group: _prefixGroup(id),
        verdict: verdict,
        values: {
          '点号': id,
          '观测转折角': deg == null ? angleTok : fmtAngle(deg, secDigits: 1),
          '边长(m)': dist == null ? distTok : fmt(dist, 3),
        },
        issues: issues,
        primaryMetric: dist,
        rawLine: item.text,
      ));
    }

    return _finalize(
      kind: SurveyDatasetKind.traverseObs,
      confidence: confidence,
      standardRef: 'GB 50026—2020 工程测量标准（导线观测）',
      columns: const ['点号', '观测转折角', '边长(m)'],
      records: records,
      summaryMetrics: {
        '测站数': '${records.length} 站',
        '有效角和 Σβ': fmtAngle(sumAngle, secDigits: 1),
        '导线总长 ΣD': '${fmt(sumDist, 3)} m',
      },
      insights: [
        '识别为导线观测记录（${records.length} 站），有效边长总计 ${fmt(sumDist, 3)} m。',
        if (records.any((r) => r.verdict == DataVerdict.fail)) '检出角度超界或负边长录入错误，请修正后再送入导线平差。' else '全部转折角与边长范围合法，可直接导入导线平差工具计算闭合差。',
      ],
    );
  }

  // ── 7. Generic Control / Survey Points ────────────────────────────────────
  static SurveyDataAnalysisReport _analyzeControlPoints(
    List<({int lineNo, String text})> lines,
    double confidence,
  ) {
    final pts = <({int lineNo, String id, double x, double y, double? h, String raw})>[];
    final bad = <SurveyDataRecord>[];
    var seq = 0;

    final map = coordinateHeader(lines.first.text);
    for (final item in lines) {
      if (map != null && item.lineNo == lines.first.lineNo || _looksLikeHeader(item.text)) continue;
      final toks = _splitTokens(item.text);
      if (toks.isEmpty) continue;
      seq++;
      String field(int i) => i >= 0 && i < toks.length ? toks[i] : '';
      final hasName = toks.length >= 4 || _finite(toks[0]) == null || RegExp(r'^0\d+$').hasMatch(toks[0]);
      final id = map != null
          ? field(map.id)
          : hasName
              ? toks[0]
              : 'P$seq';
      final numToks = map != null
          ? [field(map.x), field(map.y), field(map.h)]
          : hasName
              ? toks.sublist(1)
              : toks;
      final x = numToks.isNotEmpty ? _finite(numToks[0]) : null;
      final y = numToks.length > 1 ? _finite(numToks[1]) : null;
      final h = numToks.length > 2 ? _finite(numToks[2]) : null;
      if (id.isEmpty || x == null || y == null || (numToks.length > 2 && numToks[2].isNotEmpty && h == null)) {
        bad.add(SurveyDataRecord(
          rowIndex: item.lineNo,
          id: id,
          group: '格式异常',
          verdict: DataVerdict.fail,
          values: {'点号': id, 'X(北)': '-', 'Y(东)': '-', '高程H(m)': '-'},
          issues: const ['缺少有效的 X / Y 平面坐标'],
          rawLine: item.text,
        ));
        continue;
      }
      pts.add((lineNo: item.lineNo, id: id, x: x, y: y, h: h, raw: item.text));
    }

    final medX = _median([for (final p in pts) p.x]);
    final medY = _median([for (final p in pts) p.y]);
    final seen = <String, int>{};
    final records = <SurveyDataRecord>[...bad];

    for (var i = 0; i < pts.length; i++) {
      final p = pts[i];
      final issues = <String>[];
      var verdict = DataVerdict.pass;
      if (seen.containsKey(p.id)) {
        issues.add('点名与第 ${seen[p.id]} 行重复，待确认是否复测');
        verdict = DataVerdict.warn;
      } else {
        seen[p.id] = p.lineNo;
      }
      if (pts.length >= 3 && medX != null && medY != null) {
        final d = distance(Point2(p.x, p.y), Point2(medX, medY));
        if (d > 50000) {
          issues.add('疑似飞点或带号错乱（距点群中位中心 ${fmt(d / 1000, 1)} km）');
          verdict = DataVerdict.warn;
        }
      }
      records.add(SurveyDataRecord(
        rowIndex: p.lineNo,
        id: p.id,
        group: _prefixGroup(p.id),
        coordinate: (x: p.x, y: p.y, h: p.h),
        verdict: verdict,
        values: {'点号': p.id, 'X(北)': fmt(p.x, 3), 'Y(东)': fmt(p.y, 3), '高程H(m)': p.h == null ? '-' : fmt(p.h!, 3)},
        issues: issues,
        primaryMetric: p.h ?? p.x,
        rawLine: p.raw,
      ));
    }

    records.sort((a, b) => a.rowIndex.compareTo(b.rowIndex));
    return _finalize(
      kind: SurveyDatasetKind.controlPoints,
      confidence: confidence,
      standardRef: '工程控制点坐标一致性检核',
      columns: const ['点号', 'X(北)', 'Y(东)', '高程H(m)'],
      records: records,
      summaryMetrics: {
        '总点数': '${records.length} 点',
        '分组数': '${_buildGroupStats(records).length} 组',
      },
      insights: [
        '自动识别为工程控制点坐标表，共 ${records.length} 个点，按点号前缀自动分为 ${_buildGroupStats(records).length} 组。',
      ],
    );
  }

  static SurveyDataAnalysisReport _analyzeGeneric(
    List<({int lineNo, String text})> lines,
    double confidence,
  ) {
    final records = <SurveyDataRecord>[
      for (final item in lines)
        SurveyDataRecord(
          rowIndex: item.lineNo,
          id: 'L${item.lineNo}',
          group: '原始行',
          verdict: DataVerdict.warn,
          values: {'行号': '${item.lineNo}', '原始内容': item.text},
          issues: const ['未匹配内置测量模板，可使用 Gemini AI 智能解析转换'],
          rawLine: item.text,
        ),
    ];
    return _finalize(
      kind: SurveyDatasetKind.unknown,
      confidence: confidence,
      standardRef: '自由格式数据',
      columns: const ['行号', '原始内容'],
      records: records,
      summaryMetrics: {'行数': '${records.length}'},
      insights: const ['当前文本未自动匹配已知国标测量格式，可点击「Gemini 智能解析」自动提取结构化表格。'],
    );
  }

  static double? _median(List<double> values) {
    if (values.isEmpty) return null;
    final sorted = List<double>.from(values)..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0;
  }
}
