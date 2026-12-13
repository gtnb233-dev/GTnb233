import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/survey_strings.dart';
import '../../nav/tools.dart';
import '../../platform/native_bridge_contract.dart';
import '../../state/control_points.dart';
import '../../state/drafts.dart';
import '../../state/live_plot_controller.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../../theme/workspace_layout.dart';
import '../tool_router.dart';
import '../windows/windows_desktop_scope.dart';
import '../workspace_page_route.dart';
import 'compact_controls.dart';
import 'overlays.dart';
import 'workspace_commands.dart';

/// 导入写入模式：覆盖现有数据或追加到末尾。
enum SmartImportMode { overwrite, append }

/// 智能导入解析出的单个测量坐标点（X 北向、Y 东向、可选高程 Z/H）。
class SmartImportPoint {
  const SmartImportPoint({
    required this.name,
    required this.x,
    required this.y,
    this.z,
    this.layer,
  });

  final String name;
  final double x;
  final double y;
  final double? z;
  final String? layer;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'x': x,
        'y': y,
        if (z != null) 'z': z,
        if (layer != null && layer!.isNotEmpty) 'layer': layer,
      };
}

/// 从 ASCII DXF 解析出的图形实体（POINT / LINE / LWPOLYLINE）。
class SmartImportDxfEntity {
  const SmartImportDxfEntity({
    required this.type,
    required this.layer,
    required this.vertices,
  });

  final String type;
  final String layer;
  final List<SmartImportPoint> vertices;
}

/// 智能导入解析出的水准观测手簿单站读数。
class SmartImportLevelingStation {
  const SmartImportLevelingStation({
    required this.stationIndex,
    required this.pointName,
    this.backUpper = '',
    this.backLower = '',
    this.frontUpper = '',
    this.frontLower = '',
    this.backDirect = '',
    this.frontDirect = '',
    this.backBlack = '',
    this.backRed = '',
    this.frontBlack = '',
    this.frontRed = '',
    this.backDistM,
    this.frontDistM,
    this.distanceDiffM,
    this.cumDistanceDiffM,
    this.meanDiffMm,
    this.status,
  });

  final int stationIndex;
  final String pointName;
  final String backUpper;
  final String backLower;
  final String frontUpper;
  final String frontLower;
  final String backDirect;
  final String frontDirect;
  final String backBlack;
  final String backRed;
  final String frontBlack;
  final String frontRed;
  final String? backDistM;
  final String? frontDistM;
  final String? distanceDiffM;
  final String? cumDistanceDiffM;
  final String? meanDiffMm;
  final String? status;

  bool get isElectronic =>
      backDirect.isNotEmpty &&
      frontDirect.isNotEmpty &&
      backUpper.isEmpty &&
      frontUpper.isEmpty;
}

/// 智能导入解析出的水准路线成果表点高程记录。
class SmartImportLevelingResultPoint {
  const SmartImportLevelingResultPoint({
    required this.name,
    required this.elevationM,
    this.correctionMm,
    this.correctedDiffMm,
    this.isStart = false,
  });

  final String name;
  final double elevationM;
  final double? correctionMm;
  final double? correctedDiffMm;
  final bool isStart;
}

/// 智能导入解析出的完整水准手簿与路线成果数据。
class SmartImportLevelingData {
  const SmartImportLevelingData({
    this.stations = const <SmartImportLevelingStation>[],
    this.resultPoints = const <SmartImportLevelingResultPoint>[],
    this.startName,
    this.startHeightM,
    this.endHeightM,
    this.grade,
    this.closed,
    this.byDistance,
    this.electronic,
    this.kBack,
    this.kFront,
  });

  final List<SmartImportLevelingStation> stations;
  final List<SmartImportLevelingResultPoint> resultPoints;
  final String? startName;
  final double? startHeightM;
  final double? endHeightM;

  /// `'third'` 或 `'fourth'`。
  final String? grade;
  final bool? closed;
  final bool? byDistance;
  final bool? electronic;
  final double? kBack;
  final double? kFront;

  bool get isEmpty => stations.isEmpty && resultPoints.isEmpty;

  bool get hasStartPoint =>
      (startName != null && startName!.isNotEmpty) || startHeightM != null;

  bool get hasRouteParams =>
      grade != null ||
      closed != null ||
      byDistance != null ||
      electronic != null ||
      kBack != null ||
      kFront != null;

  bool get hasExtras =>
      stations.any((s) =>
          (s.backDistM?.isNotEmpty ?? false) ||
          (s.meanDiffMm?.isNotEmpty ?? false)) ||
      resultPoints.any(
          (p) => p.correctionMm != null || p.correctedDiffMm != null);
}

/// [SmartImportParser.parse] 的结构化解析结果。
class SmartImportResult {
  const SmartImportResult({
    required this.points,
    this.dxfEntities = const [],
    this.isDxf = false,
    this.skippedLines = 0,
    this.levelingData,
    this.detectedToolId,
  });

  final List<SmartImportPoint> points;
  final List<SmartImportDxfEntity> dxfEntities;
  final bool isDxf;
  final int skippedLines;
  final SmartImportLevelingData? levelingData;

  /// 根据导出指纹或文本特征自动识别的目标工具 ID（如 `leveling4`、`cass_dat`、`area`、`batch_stakeout`、`traverse`）。
  final String? detectedToolId;

  bool get hasLeveling => levelingData != null && !levelingData!.isEmpty;

  bool get isEmpty => points.isEmpty && dxfEntities.isEmpty && !hasLeveling;

  SmartImportResult withDetectedToolId(String? toolId) => SmartImportResult(
        points: points,
        dxfEntities: dxfEntities,
        isDxf: isDxf,
        skippedLines: skippedLines,
        levelingData: levelingData,
        detectedToolId: toolId,
      );
}

/// 智能坐标、水准手簿与 DXF 文本解析器。
///
/// 优先识别水准观测手簿 TXT/CSV/JSON（禁止将高程成果表误判为 X/Y/Z 平面坐标），
/// 其次支持 ASCII DXF、逗号/空格/Tab/分号、微信/QQ 聊天片段、Excel 与南方 CASS 格式。
abstract final class SmartImportParser {
  static final RegExp _chatPrefixPattern = RegExp(
    r'^(?:\[[^\]]+\]\s*)?(?:[\d]{4}[-/][\d]{1,2}[-/][\d]{1,2}\s+)?(?:\d{1,2}:\d{2}(?::\d{2})?\s+)?[^:：\d\-\+\s][^:：\n]{0,24}[:：]\s*',
  );
  static final RegExp _timestampOnlyPattern = RegExp(
    r'^(?:\d{4}[-/]\d{1,2}[-/]\d{1,2}\s*)?\d{1,2}:\d{2}(?::\d{2})?(?:\s+\S+)?$',
  );
  static final RegExp _labeledCoordPattern = RegExp(
    r'([XYNEHZxynehz])\s*[:=：]\s*([-+]?\d+(?:\.\d+)?)',
  );
  static final RegExp _structuredDelimiterPattern = RegExp(r'[,，;\t；]');
  static final RegExp _whitespaceDelimiterPattern = RegExp(r'[\s|]+');
  static final RegExp _slashPairPattern =
      RegExp(r'^(\d+(?:\.\d+)?)\s*/\s*(\d+(?:\.\d+)?)$');
  static final RegExp _separatorLinePattern = RegExp(r'^[=\-─—\s]+$');
  static final RegExp _kConstPattern = RegExp(r'K\s*=\s*(\d+(?:\.\d+)?)',
      caseSensitive: false);
  static final RegExp _toolTagPattern = RegExp(
    r'^\s*#\s*SurveyGT-Tool\s*[:,]\s*([a-z0-9_]+)\s*$',
    caseSensitive: false,
    multiLine: true,
  );

  static String? _inferToolIdFromContent(String text, {String? explicitTag}) {
    if (explicitTag != null && explicitTag.isNotEmpty) {
      return explicitTag.toLowerCase();
    }
    if (text.contains('导线平差') || text.contains('导线成果')) {
      return 'traverse';
    }
    if (text.contains('面积计算') || text.contains('多边形面积')) {
      return 'area';
    }
    if (text.contains('批量放样')) {
      return 'batch_stakeout';
    }
    if (text.contains('曲线桩号反算')) {
      return 'curve_inverse';
    }
    if (text.contains('沉降变形监测')) {
      return 'settlement_monitor';
    }
    if (text.contains('南方 CASS') || _looksLikeCassDat(text)) {
      return 'cass_dat';
    }
    return null;
  }

  static bool _looksLikeCassDat(String text) {
    var hits = 0;
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final parts = line.split(',');
      if (parts.length == 5) {
        final col1 = parts[1].trim();
        final y = double.tryParse(parts[2].trim());
        final x = double.tryParse(parts[3].trim());
        final h = double.tryParse(parts[4].trim());
        if ((col1.isEmpty || double.tryParse(col1) == null) &&
            y != null &&
            x != null &&
            h != null) {
          hits++;
          if (hits >= 2) return true;
        }
      }
    }
    return false;
  }

  static SmartImportResult parse(String raw, {bool isDxfHint = false}) {
    final rawClean = raw.replaceFirst('\uFEFF', '').trim();
    if (rawClean.isEmpty) {
      return const SmartImportResult(points: []);
    }
    final tagMatch = _toolTagPattern.firstMatch(rawClean);
    final explicitTag = tagMatch?.group(1)?.trim().toLowerCase();
    final cleaned = rawClean.replaceAll(_toolTagPattern, '').trim();
    if (cleaned.isEmpty) {
      return const SmartImportResult(points: []);
    }
    if (cleaned.startsWith('{') || cleaned.startsWith('[')) {
      final jsonResult = _tryParseJson(cleaned);
      if (jsonResult != null && !jsonResult.isEmpty) {
        return jsonResult.withDetectedToolId(
          jsonResult.hasLeveling ? (explicitTag ?? 'leveling4') : explicitTag,
        );
      }
    }
    if (isDxfHint || _looksLikeDxf(cleaned)) {
      final dxf = _parseDxf(cleaned);
      if (!dxf.isEmpty) {
        return dxf.withDetectedToolId(explicitTag ?? 'control_points');
      }
    }
    // 优先识别水准观测手簿与路线成果表，避免 P1 50.001 -2.0 1.0 被误判为平面坐标点。
    final leveling = _tryParseLevelingHandbook(cleaned);
    if (leveling != null && !leveling.isEmpty) {
      return SmartImportResult(
        points: const <SmartImportPoint>[],
        levelingData: leveling,
        detectedToolId: explicitTag ?? 'leveling4',
      );
    }
    final tabular = _parseTabularOrChat(cleaned);
    return tabular.withDetectedToolId(
      _inferToolIdFromContent(cleaned, explicitTag: explicitTag),
    );
  }

  static SmartImportResult? _tryParseJson(String text) {
    try {
      final decoded = json.decode(text);
      if (decoded is Map<String, dynamic>) {
        final rawStations = decoded['stations'];
        final rawResults =
            decoded['resultPoints'] ?? decoded['elevations'] ?? decoded['route'];
        if (rawStations is List || rawResults is List) {
          final stations = <SmartImportLevelingStation>[];
          if (rawStations is List) {
            for (var i = 0; i < rawStations.length; i++) {
              final item = rawStations[i];
              if (item is! Map) continue;
              String s(String key) => item[key]?.toString().trim() ?? '';
              stations.add(SmartImportLevelingStation(
                stationIndex:
                    int.tryParse(s('stationIndex')) ?? (i + 1),
                pointName: s('pointName').isNotEmpty
                    ? s('pointName')
                    : (s('name').isNotEmpty ? s('name') : 'P${i + 1}'),
                backUpper: s('backUpper'),
                backLower: s('backLower'),
                frontUpper: s('frontUpper'),
                frontLower: s('frontLower'),
                backDirect: s('backDirect'),
                frontDirect: s('frontDirect'),
                backBlack: s('backBlack'),
                backRed: s('backRed'),
                frontBlack: s('frontBlack'),
                frontRed: s('frontRed'),
                backDistM: s('backDistM').isEmpty ? null : s('backDistM'),
                frontDistM: s('frontDistM').isEmpty ? null : s('frontDistM'),
                meanDiffMm: s('meanDiffMm').isEmpty ? null : s('meanDiffMm'),
                status: s('status').isEmpty ? null : s('status'),
              ));
            }
          }
          final rawStartName =
              (decoded['startName'] ?? decoded['startPointName'])
                  ?.toString()
                  .trim();
          final resultPoints = <SmartImportLevelingResultPoint>[];
          if (rawResults is List) {
            for (var i = 0; i < rawResults.length; i++) {
              final item = rawResults[i];
              if (item is! Map) continue;
              final name =
                  (item['name'] ?? item['pointName'] ?? '').toString().trim();
              final elev = double.tryParse(
                  (item['elevationM'] ?? item['elevation'] ?? item['h'] ?? '')
                      .toString());
              if (name.isEmpty || elev == null || !elev.isFinite) continue;
              final isStart = item['isStart'] == true ||
                  (rawStartName != null &&
                      rawStartName.isNotEmpty &&
                      name == rawStartName) ||
                  (rawStartName == null &&
                      i == 0 &&
                      item['correctionMm'] == null);
              resultPoints.add(SmartImportLevelingResultPoint(
                name: name,
                elevationM: elev,
                correctionMm: double.tryParse(
                    (item['correctionMm'] ?? '').toString()),
                correctedDiffMm: double.tryParse(
                    (item['correctedDiffMm'] ?? '').toString()),
                isStart: isStart,
              ));
            }
          }
          if (stations.isNotEmpty || resultPoints.isNotEmpty) {
            final startPoint = (resultPoints.isNotEmpty &&
                    resultPoints.first.isStart)
                ? resultPoints.first
                : null;
            final startName =
                (rawStartName != null && rawStartName.isNotEmpty)
                    ? rawStartName
                    : startPoint?.name;
            final startHeightM = double.tryParse(
                    (decoded['startHeightM'] ?? decoded['startHeight'] ?? '')
                        .toString()) ??
                startPoint?.elevationM;
            final endHeightM = double.tryParse(
                (decoded['endHeightM'] ?? decoded['endHeight'] ?? '')
                    .toString());
            final rawGrade = decoded['grade']?.toString().toLowerCase();
            final grade = rawGrade == null
                ? null
                : (rawGrade.contains('second') ||
                        rawGrade.contains('2nd') ||
                        rawGrade.contains('二')
                    ? 'second'
                    : (rawGrade.contains('third') ||
                            rawGrade.contains('3rd') ||
                            rawGrade.contains('三')
                        ? 'third'
                        : 'fourth'));
            final parsedKBack =
                double.tryParse((decoded['kBack'] ?? '').toString());
            final parsedKFront =
                double.tryParse((decoded['kFront'] ?? '').toString());
            final parsedElectronic = decoded['electronic'] is bool
                ? decoded['electronic'] as bool
                : ((parsedKBack == 0 && parsedKFront == 0) ||
                        stations.any((s) => s.isElectronic)
                    ? true
                    : null);
            return SmartImportResult(
              points: const <SmartImportPoint>[],
              levelingData: SmartImportLevelingData(
                stations: stations,
                resultPoints: resultPoints,
                startName: startName,
                startHeightM: startHeightM,
                endHeightM: endHeightM,
                grade: grade,
                closed: decoded['closed'] is bool
                    ? decoded['closed'] as bool
                    : null,
                byDistance: decoded['byDistance'] is bool
                    ? decoded['byDistance'] as bool
                    : null,
                electronic: parsedElectronic,
                kBack: parsedKBack,
                kFront: parsedKFront,
              ),
            );
          }
        }
      }
      if (decoded is List) {
        final points = <SmartImportPoint>[];
        for (var i = 0; i < decoded.length; i++) {
          final item = decoded[i];
          if (item is! Map) continue;
          final x = double.tryParse((item['x'] ?? item['X'] ?? '').toString());
          final y = double.tryParse((item['y'] ?? item['Y'] ?? '').toString());
          if (x == null || y == null || !x.isFinite || !y.isFinite) continue;
          final z = double.tryParse(
              (item['z'] ?? item['Z'] ?? item['h'] ?? item['H'] ?? '')
                  .toString());
          points.add(SmartImportPoint(
            name: (item['name'] ?? 'P${i + 1}').toString(),
            x: x,
            y: y,
            z: z != null && z.isFinite ? z : null,
            layer: item['layer']?.toString(),
          ));
        }
        if (points.isNotEmpty) {
          return SmartImportResult(points: points);
        }
      }
    } catch (_) {
      // 非 JSON 文本交由后续解析器处理
    }
    return null;
  }

  static bool _hasHorizontalCoordHeader(String text) {
    final firstLine = const LineSplitter()
        .convert(text)
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    final upper = firstLine.toUpperCase();
    final hasX = RegExp(r'(^|[,\s;\t])X(\(|$|[,\s;\t])').hasMatch(upper) ||
        firstLine.contains('北坐标') ||
        upper.contains('NORTHING');
    final hasY = RegExp(r'(^|[,\s;\t])Y(\(|$|[,\s;\t])').hasMatch(upper) ||
        firstLine.contains('东坐标') ||
        upper.contains('EASTING');
    return hasX && hasY;
  }

  static bool _looksLikeLevelingHandbook(String text) {
    final lower = text.toLowerCase();
    final hasExplicitMarker = text.contains('观测手簿') ||
        text.contains('后尺上/下丝') ||
        text.contains('前尺上/下丝') ||
        text.contains('后上/下丝') ||
        text.contains('前上/下丝') ||
        text.contains('K+黑') ||
        text.contains('高差中数') ||
        text.contains('路线成果') ||
        text.contains('本站改正数') ||
        text.contains('改正后高差') ||
        text.contains('四等水准') ||
        text.contains('三等水准') ||
        text.contains('二等水准') ||
        text.contains('后尺第1次') ||
        text.contains('单面尺 K=0') ||
        lower.contains('field book') ||
        lower.contains('leveling handbook') ||
        lower.contains('levelling field book') ||
        lower.contains('second-order') ||
        lower.contains('2nd-order') ||
        lower.contains('fourth-order levelling') ||
        lower.contains('third-order levelling') ||
        lower.contains('bs upper/lower') ||
        lower.contains('bs stadia') ||
        lower.contains('k+black') ||
        lower.contains('mean δh') ||
        lower.contains('route results') ||
        lower.contains('route summary') ||
        lower.contains('station corr') ||
        lower.contains('adj. δh') ||
        lower.contains('corrected diff') ||
        (text.contains('后黑') && text.contains('前黑')) ||
        (lower.contains('bs black') && lower.contains('fs black'));
    if (hasExplicitMarker) return true;
    // 仅在不含 X/Y 平面坐标表头时，才把「点名 + 高程(m)」视作纯水准成果表。
    if (!_hasHorizontalCoordHeader(text) &&
        text.contains('点名') &&
        text.contains('高程(m)')) {
      return true;
    }
    return false;
  }

  static List<String> _splitCsvOrTextLine(String line) {
    if (line.contains(',')) {
      final out = <String>[];
      final buf = StringBuffer();
      var inQuotes = false;
      for (var i = 0; i < line.length; i++) {
        final ch = line[i];
        if (ch == '"') {
          if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
            buf.write('"');
            i++;
          } else {
            inQuotes = !inQuotes;
          }
        } else if (ch == ',' && !inQuotes) {
          out.add(buf.toString().trim());
          buf.clear();
        } else {
          buf.write(ch);
        }
      }
      out.add(buf.toString().trim());
      return out;
    }
    if (line.contains('\t')) {
      return line.split('\t').map((e) => e.trim()).toList();
    }
    final trimmed = line.trim();
    // ExportService.toText 以 ≥2 个空格分隔各列；优先按多空格切分，保留英文多词列值（如 Route type / Closed loop）。
    if (RegExp(r' {2,}').hasMatch(trimmed)) {
      return trimmed
          .split(RegExp(r' {2,}'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return trimmed
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static SmartImportLevelingData? _tryParseLevelingHandbook(String content) {
    if (!_looksLikeLevelingHandbook(content)) return null;

    final lines = const LineSplitter().convert(content);
    final stations = <SmartImportLevelingStation>[];
    final resultPoints = <SmartImportLevelingResultPoint>[];

    double? kBack;
    double? kFront;
    String? grade;
    bool? closed;
    bool? byDistance;
    bool? electronic;

    var section = 'none'; // none | handbook | summary | elevations

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || _separatorLinePattern.hasMatch(line)) continue;

      // 提取尺常数 K（如「观测手簿（读数 mm，后尺 K=4687，前尺 K=4787）」）
      if (line.contains('K=') || line.contains('k=')) {
        final kMatches = _kConstPattern.allMatches(line).toList();
        if (kMatches.isNotEmpty) {
          kBack ??= double.tryParse(kMatches[0].group(1)!);
          if (kMatches.length >= 2) {
            kFront ??= double.tryParse(kMatches[1].group(1)!);
          } else {
            kFront ??= kBack;
          }
          if (kBack == 0 && kFront == 0) {
            electronic ??= true;
          }
        }
      }

      // 识别区段标题与表头
      final lower = line.toLowerCase();
      if ((line.contains('测站') &&
              (line.contains('点号') ||
                  line.contains('后黑') ||
                  line.contains('后尺') ||
                  line.contains('后上'))) ||
          (lower.contains('station') &&
              (lower.contains('bs black') ||
                  lower.contains('bs 1st') ||
                  lower.contains('bs upper') ||
                  lower.contains('bs stadia') ||
                  lower.contains('point id') ||
                  lower.contains('k+black')))) {
        section = 'handbook';
        if (line.contains('直读') ||
            line.contains('后尺第1次') ||
            lower.contains('direct') ||
            lower.contains('bs 1st') ||
            lower.contains('backsight distance') ||
            lower.contains('foresight distance')) {
          electronic = true;
        }
        continue;
      }
      if (line.startsWith('路线成果') ||
          lower.startsWith('route results') ||
          lower.startsWith('route summary') ||
          (line.contains('项目') && line.contains('值') && line.contains('单位')) ||
          (lower.contains('item') &&
              lower.contains('value') &&
              lower.contains('unit'))) {
        if (line.contains('三等') ||
            lower.contains('order iii') ||
            lower.contains('3rd') ||
            lower.contains('third')) {
          grade ??= 'third';
        } else if (line.contains('二等') ||
            RegExp(r'\border\s+ii\b').hasMatch(lower) ||
            lower.contains('2nd') ||
            lower.contains('second')) {
          grade ??= 'second';
        } else if (line.contains('四等') ||
            lower.contains('order iv') ||
            lower.contains('4th') ||
            lower.contains('fourth')) {
          grade ??= 'fourth';
        }
        if (line.contains('闭合') || lower.contains('closed')) {
          closed ??= true;
        } else if (line.contains('附合') || lower.contains('connect')) {
          closed ??= false;
        }
        if (line.contains('按距离') || lower.contains('by distance')) {
          byDistance ??= true;
        } else if (line.contains('按站数') || lower.contains('by station')) {
          byDistance ??= false;
        }
        section = 'summary';
        continue;
      }
      if ((line.contains('点名') && line.contains('高程')) ||
          (lower.contains('point') &&
              (lower.contains('elev') || lower.contains('height')))) {
        section = 'elevations';
        continue;
      }
      if (line.startsWith('测站限差') ||
          line.startsWith('路线限差') ||
          line.startsWith('闭合差按') ||
          line.startsWith('观测手簿') ||
          line.startsWith('四等水准') ||
          line.startsWith('三等水准') ||
          line.startsWith('二等水准') ||
          lower.startsWith('field book') ||
          lower.startsWith('station tolerances') ||
          lower.startsWith('route tolerance') ||
          lower.startsWith('distribute misclosure') ||
          lower.startsWith('fourth-order') ||
          lower.startsWith('third-order') ||
          lower.startsWith('second-order')) {
        if (line.startsWith('二等水准') || lower.startsWith('second-order')) {
          grade ??= 'second';
        } else if (line.startsWith('三等水准') ||
            lower.startsWith('third-order')) {
          grade ??= 'third';
        } else if (line.startsWith('四等水准') ||
            lower.startsWith('fourth-order')) {
          grade ??= 'fourth';
        }
        continue;
      }

      final parts = _splitCsvOrTextLine(line);
      if (parts.isEmpty) continue;

      if (section == 'handbook') {
        var parsed = _tryParseHandbookRow(
          parts,
          electronicHint: electronic ?? false,
        );
        if (parsed == null && !line.contains(',') && !line.contains('\t')) {
          final fallbackParts = line
              .split(RegExp(r'\s+'))
              .where((e) => e.isNotEmpty)
              .toList();
          parsed = _tryParseHandbookRow(
            fallbackParts,
            electronicHint: electronic ?? false,
          );
        }
        if (parsed != null) {
          if (parsed.isElectronic) electronic = true;
          stations.add(parsed);
          continue;
        }
      } else if (section == 'summary') {
        final key = parts[0].trim();
        final val = parts.length >= 2 ? parts[1].trim() : '';
        final keyLower = key.toLowerCase();
        final valLower = val.toLowerCase();
        if (key.contains('等级') ||
            keyLower == 'grade' ||
            keyLower == 'order') {
          if (val.contains('三') ||
              valLower.contains('iii') ||
              valLower.contains('3rd') ||
              valLower.contains('third')) {
            grade = 'third';
          } else if (val.contains('二') ||
              RegExp(r'\border\s+ii\b').hasMatch(valLower) ||
              valLower == 'ii' ||
              valLower.contains('2nd') ||
              valLower.contains('second')) {
            grade = 'second';
          } else if (val.contains('四') ||
              valLower.contains('iv') ||
              valLower.contains('4th') ||
              valLower.contains('fourth')) {
            grade = 'fourth';
          }
        } else if (key.contains('路线类型') || keyLower.contains('route type')) {
          if (val.contains('闭合') || valLower.contains('closed')) {
            closed = true;
          } else if (val.contains('附合') || valLower.contains('connect')) {
            closed = false;
          }
        } else if (key.contains('分配方式') ||
            keyLower.contains('distribution') ||
            keyLower == 'weighting') {
          if (val.contains('距离') || valLower.contains('distance')) {
            byDistance = true;
          } else if (val.contains('站数') || valLower.contains('station')) {
            byDistance = false;
          }
        }
        continue;
      } else if (section == 'elevations') {
        if (parts.length >= 2) {
          final name = parts[0].trim();
          final elev = double.tryParse(parts[1].trim());
          if (name.isNotEmpty && elev != null && elev.isFinite) {
            final corr =
                parts.length >= 3 ? double.tryParse(parts[2].trim()) : null;
            final corrDiff =
                parts.length >= 4 ? double.tryParse(parts[3].trim()) : null;
            resultPoints.add(SmartImportLevelingResultPoint(
              name: name,
              elevationM: elev,
              correctionMm: corr != null && corr.isFinite ? corr : null,
              correctedDiffMm:
                  corrDiff != null && corrDiff.isFinite ? corrDiff : null,
              isStart: resultPoints.isEmpty && corr == null,
            ));
            continue;
          }
        }
      } else {
        // 未遇到显式表头时仍尝试识别手簿观测行（如直接粘贴 1 P1 1571/1071 1385/885 ...）
        final parsed = _tryParseHandbookRow(
          parts,
          electronicHint: electronic ?? false,
        );
        if (parsed != null) {
          section = 'handbook';
          if (parsed.isElectronic) electronic = true;
          stations.add(parsed);
        }
      }
    }

    if (stations.isEmpty && resultPoints.isEmpty) return null;

    String? startName;
    double? startHeightM;
    double? endHeightM;
    if (resultPoints.isNotEmpty) {
      final first = resultPoints.first;
      if (first.isStart) {
        startName = first.name;
        startHeightM = first.elevationM;
      }
      if (closed == false && resultPoints.length >= 2) {
        endHeightM = resultPoints.last.elevationM;
      }
    }

    return SmartImportLevelingData(
      stations: stations,
      resultPoints: resultPoints,
      startName: startName,
      startHeightM: startHeightM,
      endHeightM: endHeightM,
      grade: grade,
      closed: closed,
      byDistance: byDistance,
      electronic: electronic,
      kBack: kBack,
      kFront: kFront,
    );
  }

  static SmartImportLevelingStation? _tryParseHandbookRow(
    List<String> parts, {
    required bool electronicHint,
  }) {
    if (parts.length < 6) return null;
    final stnNo = int.tryParse(parts[0].trim());
    if (stnNo == null || stnNo <= 0) return null;
    final ptName = parts[1].trim();
    if (ptName.isEmpty) return null;

    // 形态 A：光学三丝，上/下丝以 `/` 拼接（标准 18 列导出或精简 8 列）
    final backPair = _slashPairPattern.firstMatch(parts[2].trim());
    final frontPair = _slashPairPattern.firstMatch(parts[3].trim());
    if (backPair != null && frontPair != null) {
      final backUpper = backPair.group(1)!;
      final backLower = backPair.group(2)!;
      final frontUpper = frontPair.group(1)!;
      final frontLower = frontPair.group(2)!;
      if (parts.length >= 12) {
        // 标准 18 列：0测站 1点号 2后上/下 3前上/下 4后距 5前距 6d 7Σd 8后黑 9后红 10前黑 11前红 ...
        final bb = parts[8].trim();
        final br = parts[9].trim();
        final fb = parts[10].trim();
        final fr = parts[11].trim();
        if (double.tryParse(bb) != null &&
            double.tryParse(br) != null &&
            double.tryParse(fb) != null &&
            double.tryParse(fr) != null) {
          return SmartImportLevelingStation(
            stationIndex: stnNo,
            pointName: ptName,
            backUpper: backUpper,
            backLower: backLower,
            frontUpper: frontUpper,
            frontLower: frontLower,
            backBlack: bb,
            backRed: br,
            frontBlack: fb,
            frontRed: fr,
            backDistM: parts[4].trim().isEmpty ? null : parts[4].trim(),
            frontDistM: parts[5].trim().isEmpty ? null : parts[5].trim(),
            distanceDiffM: parts[6].trim().isEmpty ? null : parts[6].trim(),
            cumDistanceDiffM: parts[7].trim().isEmpty ? null : parts[7].trim(),
            meanDiffMm: parts.length > 16 && parts[16].trim().isNotEmpty
                ? parts[16].trim()
                : null,
            status: parts.length > 17 && parts[17].trim().isNotEmpty
                ? parts[17].trim()
                : null,
          );
        }
      }
      if (parts.length >= 8) {
        // 精简 8 列：测站 点号 后上/下 前上/下 后黑 后红 前黑 前红
        final bb = parts[4].trim();
        final br = parts[5].trim();
        final fb = parts[6].trim();
        final fr = parts[7].trim();
        if (double.tryParse(bb) != null &&
            double.tryParse(br) != null &&
            double.tryParse(fb) != null &&
            double.tryParse(fr) != null) {
          return SmartImportLevelingStation(
            stationIndex: stnNo,
            pointName: ptName,
            backUpper: backUpper,
            backLower: backLower,
            frontUpper: frontUpper,
            frontLower: frontLower,
            backBlack: bb,
            backRed: br,
            frontBlack: fb,
            frontRed: fr,
          );
        }
      }
    }

    // 形态 B：电子直读模式（标准 18 列或精简 8 列）
    if (electronicHint &&
        double.tryParse(parts[2].trim()) != null &&
        double.tryParse(parts[3].trim()) != null) {
      if (parts.length >= 12 &&
          double.tryParse(parts[8].trim()) != null &&
          double.tryParse(parts[9].trim()) != null &&
          double.tryParse(parts[10].trim()) != null &&
          double.tryParse(parts[11].trim()) != null) {
        return SmartImportLevelingStation(
          stationIndex: stnNo,
          pointName: ptName,
          backDirect: parts[2].trim(),
          frontDirect: parts[3].trim(),
          backBlack: parts[8].trim(),
          backRed: parts[9].trim(),
          frontBlack: parts[10].trim(),
          frontRed: parts[11].trim(),
          backDistM: parts[4].trim().isEmpty ? null : parts[4].trim(),
          frontDistM: parts[5].trim().isEmpty ? null : parts[5].trim(),
          distanceDiffM: parts[6].trim().isEmpty ? null : parts[6].trim(),
          cumDistanceDiffM: parts[7].trim().isEmpty ? null : parts[7].trim(),
          meanDiffMm: parts.length > 16 && parts[16].trim().isNotEmpty
              ? parts[16].trim()
              : null,
          status: parts.length > 17 && parts[17].trim().isNotEmpty
              ? parts[17].trim()
              : null,
        );
      }
      if (parts.length >= 8 &&
          double.tryParse(parts[4].trim()) != null &&
          double.tryParse(parts[5].trim()) != null &&
          double.tryParse(parts[6].trim()) != null &&
          double.tryParse(parts[7].trim()) != null) {
        return SmartImportLevelingStation(
          stationIndex: stnNo,
          pointName: ptName,
          backDirect: parts[2].trim(),
          frontDirect: parts[3].trim(),
          backBlack: parts[4].trim(),
          backRed: parts[5].trim(),
          frontBlack: parts[6].trim(),
          frontRed: parts[7].trim(),
        );
      }
    }

    // 形态 C：拆列光学 10 列（测站 点号 后上 后下 前上 前下 后黑 后红 前黑 前红）
    if (parts.length == 10 &&
        parts.skip(2).every((v) => double.tryParse(v.trim()) != null)) {
      return SmartImportLevelingStation(
        stationIndex: stnNo,
        pointName: ptName,
        backUpper: parts[2].trim(),
        backLower: parts[3].trim(),
        frontUpper: parts[4].trim(),
        frontLower: parts[5].trim(),
        backBlack: parts[6].trim(),
        backRed: parts[7].trim(),
        frontBlack: parts[8].trim(),
        frontRed: parts[9].trim(),
      );
    }

    return null;
  }

  static bool _looksLikeDxf(String text) {
    final upper = text.toUpperCase();
    return upper.contains('\nSECTION') ||
        upper.contains('\r\nSECTION') ||
        upper.startsWith('0\nSECTION') ||
        upper.startsWith('0\r\nSECTION') ||
        upper.contains('\nENTITIES') ||
        upper.contains('\r\nENTITIES');
  }

  static SmartImportResult _parseDxf(String content) {
    final lines = const LineSplitter().convert(content);
    final points = <SmartImportPoint>[];
    final entities = <SmartImportDxfEntity>[];

    String? currentType;
    var layer = '0';
    double? x1, y1, z1;
    double? x2, y2, z2;
    final polyVertices = <SmartImportPoint>[];
    double? polyX;
    double? polyElev;

    void flushEntity() {
      switch (currentType) {
        case 'POINT':
          if (x1 != null && y1 != null && x1!.isFinite && y1!.isFinite) {
            final pt = SmartImportPoint(
              name: 'DXF${points.length + 1}',
              x: y1!, // CAD Y(N) -> Survey X(N)
              y: x1!, // CAD X(E) -> Survey Y(E)
              z: z1 != null && z1!.isFinite ? z1 : null,
              layer: layer,
            );
            points.add(pt);
            entities.add(SmartImportDxfEntity(
              type: 'POINT',
              layer: layer,
              vertices: [pt],
            ));
          }
        case 'LINE':
          if (x1 != null &&
              y1 != null &&
              x2 != null &&
              y2 != null &&
              x1!.isFinite &&
              y1!.isFinite &&
              x2!.isFinite &&
              y2!.isFinite) {
            final p1 = SmartImportPoint(
              name: 'L${points.length + 1}',
              x: y1!,
              y: x1!,
              z: z1 != null && z1!.isFinite ? z1 : null,
              layer: layer,
            );
            final p2 = SmartImportPoint(
              name: 'L${points.length + 2}',
              x: y2!,
              y: x2!,
              z: z2 != null && z2!.isFinite ? z2 : null,
              layer: layer,
            );
            points
              ..add(p1)
              ..add(p2);
            entities.add(SmartImportDxfEntity(
              type: 'LINE',
              layer: layer,
              vertices: [p1, p2],
            ));
          }
        case 'LWPOLYLINE':
          if (polyVertices.isNotEmpty) {
            points.addAll(polyVertices);
            entities.add(SmartImportDxfEntity(
              type: 'LWPOLYLINE',
              layer: layer,
              vertices: List<SmartImportPoint>.of(polyVertices),
            ));
          }
      }
      currentType = null;
      layer = '0';
      x1 = y1 = z1 = null;
      x2 = y2 = z2 = null;
      polyX = null;
      polyElev = null;
      polyVertices.clear();
    }

    for (var i = 0; i + 1 < lines.length; i += 2) {
      final code = lines[i].trim();
      final value = lines[i + 1].trim();
      if (code == '0') {
        flushEntity();
        final upper = value.toUpperCase();
        if (upper == 'POINT' || upper == 'LINE' || upper == 'LWPOLYLINE') {
          currentType = upper;
        }
        continue;
      }
      if (currentType == null) continue;
      if (code == '8' && value.isNotEmpty) {
        layer = value;
        continue;
      }
      if (currentType == 'LWPOLYLINE') {
        switch (code) {
          case '38':
            polyElev = double.tryParse(value);
          case '10':
            polyX = double.tryParse(value);
          case '20':
            final py = double.tryParse(value);
            if (polyX != null && py != null && polyX!.isFinite && py.isFinite) {
              final idx = points.length + polyVertices.length + 1;
              polyVertices.add(SmartImportPoint(
                name: 'V$idx',
                x: py,
                y: polyX!,
                z: polyElev != null && polyElev!.isFinite ? polyElev : null,
                layer: layer,
              ));
            }
            polyX = null;
        }
      } else {
        switch (code) {
          case '10':
            x1 = double.tryParse(value);
          case '20':
            y1 = double.tryParse(value);
          case '30':
            z1 = double.tryParse(value);
          case '11':
            x2 = double.tryParse(value);
          case '21':
            y2 = double.tryParse(value);
          case '31':
            z2 = double.tryParse(value);
        }
      }
    }
    flushEntity();

    return SmartImportResult(
      points: points,
      dxfEntities: entities,
      isDxf: true,
    );
  }

  static SmartImportResult _parseTabularOrChat(String content) {
    final lines = const LineSplitter().convert(content);
    final points = <SmartImportPoint>[];
    var skipped = 0;

    for (final rawLine in lines) {
      var line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) {
        continue;
      }
      if (_timestampOnlyPattern.hasMatch(line)) {
        skipped++;
        continue;
      }

      // 优先尝试解析带标签的坐标（如微信/QQ 聊天中的 "P1: X=3456789.1, Y=512345.2, H=12.3"）。
      final labeled = _tryParseLabeledLine(line, points.length + 1);
      if (labeled != null) {
        points.add(labeled);
        continue;
      }

      // 剥离聊天前缀（如 "[14:20] 张三: ..."）。
      final stripped = line.replaceFirst(_chatPrefixPattern, '').trim();
      if (stripped.isNotEmpty) {
        line = stripped;
      }

      final parsed = _tryParseDelimitedLine(line, points.length + 1);
      if (parsed != null) {
        points.add(parsed);
      } else {
        skipped++;
      }
    }

    return SmartImportResult(
      points: points,
      skippedLines: skipped,
    );
  }

  static SmartImportPoint? _tryParseLabeledLine(String line, int index) {
    final matches = _labeledCoordPattern.allMatches(line).toList();
    if (matches.length < 2) return null;

    double? x;
    double? y;
    double? z;
    for (final m in matches) {
      final key = m.group(1)!.toUpperCase();
      final val = double.tryParse(m.group(2)!);
      if (val == null || !val.isFinite) continue;
      switch (key) {
        case 'X':
        case 'N':
          x ??= val;
        case 'Y':
        case 'E':
          y ??= val;
        case 'H':
        case 'Z':
          z ??= val;
      }
    }
    if (x == null || y == null) return null;

    // 从第一个坐标标签之前的文本提取点名（剥离聊天时间戳前缀）。
    var prefix = line.substring(0, matches.first.start).trim();
    prefix = prefix.replaceFirst(_chatPrefixPattern, '').trim();
    prefix = prefix.replaceAll(RegExp(r'[,，:：;；\s]+$'), '').trim();
    final name = prefix.isEmpty || prefix.length > 24 ? 'P$index' : prefix;
    return SmartImportPoint(name: name, x: x, y: y, z: z);
  }

  static SmartImportPoint? _tryParseDelimitedLine(String line, int index) {
    final hasStructuredDelimiter = _structuredDelimiterPattern.hasMatch(line);
    final parts = hasStructuredDelimiter
        ? line.split(_structuredDelimiterPattern).map((e) => e.trim()).toList()
        : line
            .split(_whitespaceDelimiterPattern)
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
    if (parts.length < 2) return null;

    // 1) 纯数字行：X, Y[, Z]
    final d0 = double.tryParse(parts[0]);
    final d1 = double.tryParse(parts[1]);
    if (d0 != null && d1 != null && d0.isFinite && d1.isFinite) {
      final d2 = parts.length >= 3 ? double.tryParse(parts[2]) : null;
      final d3 = parts.length >= 4 ? double.tryParse(parts[3]) : null;
      if (parts.length >= 4 &&
          int.tryParse(parts[0]) != null &&
          d2 != null &&
          d3 != null &&
          d2.isFinite &&
          d3.isFinite) {
        final d4 = parts.length >= 5 ? double.tryParse(parts[4]) : null;
        return SmartImportPoint(
          name: parts[1],
          x: d2,
          y: d3,
          z: d4 != null && d4.isFinite ? d4 : null,
        );
      }
      return SmartImportPoint(
        name: 'P$index',
        x: d0,
        y: d1,
        z: d2 != null && d2.isFinite ? d2 : null,
      );
    }

    // 2) 标准行：Name, X, Y[, Z]
    if (parts.length >= 3) {
      final x = double.tryParse(parts[1]);
      final y = double.tryParse(parts[2]);
      if (x != null && y != null && x.isFinite && y.isFinite) {
        final z = parts.length >= 4 ? double.tryParse(parts[3]) : null;
        return SmartImportPoint(
          name: parts[0].isEmpty ? 'P$index' : parts[0],
          x: x,
          y: y,
          z: z != null && z.isFinite ? z : null,
        );
      }

      // 3) Excel 带序号行：No, Name, X, Y[, Z] 或 CASS：Name, Code, Y, X[, H]
      if (parts.length >= 4) {
        final v2 = double.tryParse(parts[2]);
        final v3 = double.tryParse(parts[3]);
        if (v2 != null && v3 != null && v2.isFinite && v3.isFinite) {
          final v4 = parts.length >= 5 ? double.tryParse(parts[4]) : null;
          final isRowIndex = int.tryParse(parts[0]) != null;
          if (isRowIndex) {
            return SmartImportPoint(
              name: parts[1].isEmpty ? 'P$index' : parts[1],
              x: v2,
              y: v3,
              z: v4 != null && v4.isFinite ? v4 : null,
            );
          }
          // 南方 CASS：Name, Code, Y(东), X(北)[, H]
          return SmartImportPoint(
            name: parts[0].isEmpty ? 'P$index' : parts[0],
            x: v3,
            y: v2,
            z: v4 != null && v4.isFinite ? v4 : null,
          );
        }
      }
    }

    return null;
  }
}

enum _ImportSourceChoice { file, clipboard }

const List<String> _kCoordImportTargets = <String>[
  'control_points',
  'batch_stakeout',
  'area',
  'cass_dat',
  'curve_inverse',
  'traverse',
];

String _importTargetTitle(BuildContext context, String toolId) {
  final found = toolById(toolId);
  if (found != null) return context.tr(found.title);
  return context.tr('控制点库');
}

/// 用户在导入预览弹窗中勾选的导入选项与具体行下标。
class _SmartImportSelection {
  const _SmartImportSelection({
    required this.mode,
    required this.selectedPointIndices,
    required this.selectedStationIndices,
    required this.selectedResultPointIndices,
    required this.includeZ,
    required this.includeLayer,
    required this.includeObservations,
    required this.includeStartPoint,
    required this.includeRouteParams,
    required this.writeElevationsToControlPoints,
    required this.includeExtras,
    required this.targetToolId,
    required this.autoNavigate,
  });

  final SmartImportMode mode;
  final Set<int> selectedPointIndices;
  final Set<int> selectedStationIndices;
  final Set<int> selectedResultPointIndices;
  final bool includeZ;
  final bool includeLayer;
  final bool includeObservations;
  final bool includeStartPoint;
  final bool includeRouteParams;
  final bool writeElevationsToControlPoints;
  final bool includeExtras;
  final String targetToolId;
  final bool autoNavigate;
}

/// 打开全局「数据导入」流程：选择文件或剪贴板 -> 智能解析 -> 勾选预览确认 -> 写入存储与页面。
Future<bool> showSmartImportFlow(
  BuildContext context, {
  String? targetPageId,
  VoidCallback? onImported,
}) async {
  final android = WorkspaceHost.isAndroid(context);
  final choice = await workspacePanel<_ImportSourceChoice>(
    context,
    '数据导入',
    Builder(
      builder: (sheetCtx) {
        void pick(_ImportSourceChoice c) {
          if (ModalRoute.of(sheetCtx)?.isCurrent ?? false) {
            Navigator.of(sheetCtx).pop(c);
          }
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 支持 DXF、CSV、DAT、TXT、JSON 坐标与水准手簿文件。
            ListTile(
              key: const ValueKey('smart-import-file'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_open_outlined),
              title: Text(sheetCtx.tr('从文件导入')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => pick(_ImportSourceChoice.file),
            ),
            const Divider(height: 1),
            // 兼容聊天文本、Excel 多行、分隔坐标与水准手簿文本。
            ListTile(
              key: const ValueKey('smart-import-clipboard'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.content_paste_go_rounded),
              title: Text(sheetCtx.tr('从剪贴板导入')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => pick(_ImportSourceChoice.clipboard),
            ),
          ],
        );
      },
    ),
    useBottomSheet: android,
  );

  if (choice == null || !context.mounted) return false;

  SmartImportResult parsed;
  var sourceName = context.tr('剪贴板');

  if (choice == _ImportSourceChoice.file) {
    try {
      final doc = await NativeFilesBridge.pickDocument();
      if (!context.mounted) return false;
      if (doc == null) return false;
      sourceName = doc.name;
      parsed = SmartImportParser.parse(
        doc.text,
        isDxfHint: doc.name.toLowerCase().endsWith('.dxf'),
      );
    } on FormatException catch (e) {
      if (context.mounted) {
        SurveyToast.error(
          context,
          context.tr('文件读取失败：{error}', {'error': e.message}),
        );
      }
      return false;
    } catch (e) {
      if (context.mounted) {
        SurveyToast.error(
          context,
          context.tr('文件读取失败：{error}', {'error': e.toString()}),
        );
      }
      return false;
    }
  } else {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!context.mounted) return false;
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      SurveyToast.info(context, '剪贴板为空，请先复制坐标或 DXF 文本');
      return false;
    }
    parsed = SmartImportParser.parse(text);
  }

  if (!context.mounted) return false;
  if (parsed.isEmpty) {
    SurveyToast.warning(context, '未识别到有效坐标或 DXF 实体');
    return false;
  }

  final selection = await _showImportPreviewDialog(
    context,
    result: parsed,
    sourceName: sourceName,
    targetPageId: targetPageId,
  );
  if (selection == null || !context.mounted) return false;

  final importedCount = await _applySmartImport(
    context,
    result: parsed,
    selection: selection,
    sourceName: sourceName,
    targetPageId: targetPageId,
  );
  onImported?.call();

  if (context.mounted) {
    final hasAppShell = WindowsNavigationScope.read(context) != null ||
        (Navigator.maybeOf(context)
                ?.widget
                .observers
                .whereType<WorkspaceNavigatorObserver>()
                .isNotEmpty ??
            false);
    final currentBase = targetPageId?.split('/').first;
    final destId = selection.targetToolId;
    if (selection.autoNavigate &&
        hasAppShell &&
        destId.isNotEmpty &&
        destId != currentBase) {
      final destTool = toolById(destId);
      if (destTool != null && SettingsScope.maybeRead(context) != null) {
        unawaited(openTool(context, destTool));
      }
    }
    if (parsed.hasLeveling) {
      SurveyToast.success(
        context,
        context.tr('已导入水准手簿数据（{count} 项）', {'count': '$importedCount'}),
      );
    } else {
      LivePlotScope.maybeRead(context)?.revealRoutes();
      SurveyToast.success(
        context,
        context.tr(
          '已导入 {count} 个坐标点',
          {'count': '$importedCount'},
        ),
      );
    }
  }
  return true;
}

Future<_SmartImportSelection?> _showImportPreviewDialog(
  BuildContext context, {
  required SmartImportResult result,
  required String sourceName,
  String? targetPageId,
}) async {
  final defaultOverwrite = context
          .getInheritedWidgetOfExactType<SettingsScope>()
          ?.notifier
          ?.defaultImportOverwrite ??
      false;
  var mode =
      defaultOverwrite ? SmartImportMode.overwrite : SmartImportMode.append;

  final lev = result.levelingData;
  final isLeveling = result.hasLeveling && lev != null;

  final selectedPoints = <int>{
    for (var i = 0; i < result.points.length; i++) i,
  };
  final selectedStations = <int>{
    if (lev != null)
      for (var i = 0; i < lev.stations.length; i++) i,
  };
  final selectedResultPoints = <int>{
    if (lev != null)
      for (var i = 0; i < lev.resultPoints.length; i++) i,
  };

  var includeZ = result.points.any((p) => p.z != null);
  var includeLayer =
      result.points.any((p) => p.layer != null && p.layer!.isNotEmpty);
  var includeObservations = isLeveling && lev.stations.isNotEmpty;
  var includeStartPoint = isLeveling && lev.hasStartPoint;
  var includeRouteParams = isLeveling && lev.hasRouteParams;
  var writeElevationsToControlPoints = false;
  var includeExtras = false;

  final normalizedCurrent = targetPageId?.split('/').first;
  var selectedTargetToolId = isLeveling
      ? 'leveling4'
      : (_kCoordImportTargets.contains(result.detectedToolId)
          ? result.detectedToolId!
          : (_kCoordImportTargets.contains(normalizedCurrent)
              ? normalizedCurrent!
              : 'control_points'));
  var autoNavigate = true;

  int computeSelectedCount() {
    if (!isLeveling) return selectedPoints.length;
    var count = 0;
    if (includeObservations) count += selectedStations.length;
    if (includeStartPoint && lev.hasStartPoint) count += 1;
    if (includeRouteParams && lev.hasRouteParams) count += 1;
    if (writeElevationsToControlPoints) count += selectedResultPoints.length;
    return count;
  }

  final selectedCountNotifier = ValueNotifier<int>(computeSelectedCount());

  _SmartImportSelection currentSelection() => _SmartImportSelection(
        mode: mode,
        selectedPointIndices: Set<int>.of(selectedPoints),
        selectedStationIndices: Set<int>.of(selectedStations),
        selectedResultPointIndices: Set<int>.of(selectedResultPoints),
        includeZ: includeZ,
        includeLayer: includeLayer,
        includeObservations: includeObservations,
        includeStartPoint: includeStartPoint,
        includeRouteParams: includeRouteParams,
        writeElevationsToControlPoints: writeElevationsToControlPoints,
        includeExtras: includeExtras,
        targetToolId: selectedTargetToolId,
        autoNavigate: autoNavigate,
      );

  final subtitle = isLeveling
      ? context.tr(
          '来源：{source} · 识别 {stations} 站手簿 / {points} 个高程点',
          {
            'source': sourceName,
            'stations': '${lev.stations.length}',
            'points': '${lev.resultPoints.length}',
          },
        )
      : context.tr(
          '来源：{source} · 共识别 {count} 个点',
          {'source': sourceName, 'count': '${result.points.length}'},
        );

  Widget optionCheck({
    required Key key,
    required bool value,
    required String label,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                key: key,
                value: value,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: (v) => onChanged(v ?? false),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  try {
    return await SurveyModal.show<_SmartImportSelection>(
      context,
      title: '导入预览确认',
      subtitle: subtitle,
      icon: Icons.table_view_rounded,
      maxWidth: 640,
      child: StatefulBuilder(
        builder: (ctx, setState) {
          void refresh(VoidCallback fn) {
            setState(fn);
            selectedCountNotifier.value = computeSelectedCount();
          }

          final scheme = Theme.of(ctx).colorScheme;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SurveySegmentedControl<SmartImportMode>(
                alwaysSlide: true,
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: SmartImportMode.append,
                    icon: const Icon(Icons.playlist_add_rounded, size: 16),
                    label: Text(ctx.tr('追加')),
                  ),
                  ButtonSegment(
                    value: SmartImportMode.overwrite,
                    icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                    label: Text(ctx.tr('覆盖')),
                  ),
                ],
                selected: {mode},
                onSelectionChanged: (v) => refresh(() => mode = v.single),
              ),
              const SizedBox(height: Insets.s),
              // 自动识别的目标功能页与导入后自动跳转开关
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${ctx.tr('导入目标')}：',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (isLeveling)
                        Container(
                          key: const ValueKey('smart-import-target-tool'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _importTargetTitle(ctx, 'leveling4'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: scheme.primary,
                            ),
                          ),
                        )
                      else
                        DropdownButton<String>(
                          key: const ValueKey('smart-import-target-tool'),
                          value: selectedTargetToolId,
                          isDense: true,
                          underline: const SizedBox.shrink(),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                          items: [
                            for (final tid in _kCoordImportTargets)
                              DropdownMenuItem<String>(
                                value: tid,
                                child: Text(_importTargetTitle(ctx, tid)),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              refresh(() => selectedTargetToolId = v);
                            }
                          },
                        ),
                    ],
                  ),
                  optionCheck(
                    key: const ValueKey('smart-import-opt-auto-nav'),
                    value: autoNavigate,
                    label: ctx.tr('导入后自动打开目标页面'),
                    onChanged: (v) => refresh(() => autoNavigate = v),
                  ),
                ],
              ),
              const SizedBox(height: Insets.s),
              // 数据区块 / 字段级勾选
              if (isLeveling) ...[
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    if (lev.stations.isNotEmpty)
                      optionCheck(
                        key: const ValueKey('smart-import-opt-obs'),
                        value: includeObservations,
                        label: ctx.tr(
                          (lev.electronic == true ||
                                  lev.stations.any((s) => s.isElectronic))
                              ? '观测手簿原始读数（直读距、两次读数）'
                              : '观测手簿原始读数（上/下丝、黑/红面）',
                        ),
                        onChanged: (v) =>
                            refresh(() => includeObservations = v),
                      ),
                    if (lev.hasStartPoint)
                      optionCheck(
                        key: const ValueKey('smart-import-opt-start'),
                        value: includeStartPoint,
                        label: ctx.tr(
                          '起算点与高程（{point}）',
                          {
                            'point':
                                '${lev.startName ?? 'BM1'}${lev.startHeightM != null ? ' ${lev.startHeightM!.toStringAsFixed(3)}' : ''}',
                          },
                        ),
                        onChanged: (v) => refresh(() => includeStartPoint = v),
                      ),
                    if (lev.hasRouteParams)
                      optionCheck(
                        key: const ValueKey('smart-import-opt-params'),
                        value: includeRouteParams,
                        label: ctx.tr('路线参数（等级/路线类型/分配方式/尺常数 K）'),
                        onChanged: (v) => refresh(() => includeRouteParams = v),
                      ),
                    if (lev.resultPoints.isNotEmpty)
                      optionCheck(
                        key: const ValueKey('smart-import-opt-cp-elev'),
                        value: writeElevationsToControlPoints,
                        label: ctx.tr('各点成果高程写入控制点库'),
                        onChanged: (v) => refresh(
                            () => writeElevationsToControlPoints = v),
                      ),
                    if (lev.hasExtras)
                      optionCheck(
                        key: const ValueKey('smart-import-opt-extras'),
                        value: includeExtras,
                        label: ctx.tr('附加字段（视距/改正数/备注）'),
                        onChanged: (v) => refresh(() => includeExtras = v),
                      ),
                  ],
                ),
              ] else ...[
                if (result.isDxf && result.dxfEntities.isNotEmpty) ...[
                  Text(
                    ctx.tr(
                      '已解析 DXF 实体：{count} 个',
                      {'count': '${result.dxfEntities.length}'},
                    ),
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: scheme.primary,
                        ),
                  ),
                  const SizedBox(height: Insets.xs),
                ],
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    if (result.points.any((p) => p.z != null))
                      optionCheck(
                        key: const ValueKey('smart-import-opt-z'),
                        value: includeZ,
                        label: ctx.tr('导入高程 Z / H'),
                        onChanged: (v) => refresh(() => includeZ = v),
                      ),
                    if (result.points
                        .any((p) => p.layer != null && p.layer!.isNotEmpty))
                      optionCheck(
                        key: const ValueKey('smart-import-opt-layer'),
                        value: includeLayer,
                        label: ctx.tr('导入分组/图层'),
                        onChanged: (v) => refresh(() => includeLayer = v),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: Insets.s),
              // 逐行勾选工具栏（全选 / 取消全选 / 反选）
              if (isLeveling && lev.stations.isNotEmpty) ...[
                IgnorePointer(
                  ignoring: !includeObservations,
                  child: Opacity(
                    opacity: includeObservations ? 1.0 : 0.45,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _selectionToolbar(
                          ctx,
                          title: ctx.tr('观测手簿测站'),
                          selected: includeObservations
                              ? selectedStations.length
                              : 0,
                          total: lev.stations.length,
                          onToggleAll: () => refresh(() {
                            if (selectedStations.length ==
                                lev.stations.length) {
                              selectedStations.clear();
                            } else {
                              selectedStations.addAll(
                                List<int>.generate(
                                    lev.stations.length, (i) => i),
                              );
                            }
                          }),
                          onInvert: () => refresh(() {
                            for (var i = 0; i < lev.stations.length; i++) {
                              if (!selectedStations.remove(i)) {
                                selectedStations.add(i);
                              }
                            }
                          }),
                        ),
                        const SizedBox(height: 6),
                        _tableShell(
                          scheme: scheme,
                          maxHeight: 200,
                          child: DataTable(
                            columnSpacing: 14,
                            horizontalMargin: 10,
                            headingRowHeight: 34,
                            dataRowMinHeight: 32,
                            dataRowMaxHeight: 38,
                            columns: [
                              DataColumn(
                                label: Checkbox(
                                  value: !includeObservations ||
                                          selectedStations.isEmpty
                                      ? false
                                      : (selectedStations.length ==
                                              lev.stations.length
                                          ? true
                                          : null),
                                  tristate: true,
                                  onChanged: includeObservations
                                      ? (_) => refresh(() {
                                            if (selectedStations.length ==
                                                lev.stations.length) {
                                              selectedStations.clear();
                                            } else {
                                              selectedStations.addAll(
                                                  List<int>.generate(
                                                      lev.stations.length,
                                                      (i) => i));
                                            }
                                          })
                                      : null,
                                ),
                              ),
                              DataColumn(label: Text(ctx.tr('测站'))),
                              DataColumn(label: Text(ctx.tr('点号'))),
                              DataColumn(
                                label: Text(ctx.tr(
                                  (lev.electronic == true ||
                                          lev.stations
                                              .any((s) => s.isElectronic))
                                      ? '后视直读距 (m)'
                                      : '后尺上/下丝',
                                )),
                              ),
                              DataColumn(
                                label: Text(ctx.tr(
                                  (lev.electronic == true ||
                                          lev.stations
                                              .any((s) => s.isElectronic))
                                      ? '前视直读距 (m)'
                                      : '前尺上/下丝',
                                )),
                              ),
                              DataColumn(
                                label: Text(ctx.tr(
                                  (lev.electronic == true ||
                                          lev.stations
                                              .any((s) => s.isElectronic))
                                      ? '后1/后2'
                                      : '后黑/红',
                                )),
                              ),
                              DataColumn(
                                label: Text(ctx.tr(
                                  (lev.electronic == true ||
                                          lev.stations
                                              .any((s) => s.isElectronic))
                                      ? '前1/前2'
                                      : '前黑/红',
                                )),
                              ),
                            ],
                            rows: [
                              for (var i = 0; i < lev.stations.length; i++)
                                DataRow(
                                  selected: includeObservations &&
                                      selectedStations.contains(i),
                                  cells: [
                                    DataCell(Checkbox(
                                      key: ValueKey('smart-import-row-$i'),
                                      value: includeObservations &&
                                          selectedStations.contains(i),
                                      onChanged: includeObservations
                                          ? (v) => refresh(() {
                                                if (v == true) {
                                                  selectedStations.add(i);
                                                } else {
                                                  selectedStations.remove(i);
                                                }
                                              })
                                          : null,
                                    )),
                                    DataCell(
                                        Text('${lev.stations[i].stationIndex}')),
                                    DataCell(Text(lev.stations[i].pointName)),
                                    DataCell(Text(lev.stations[i].isElectronic
                                        ? lev.stations[i].backDirect
                                        : '${lev.stations[i].backUpper}/${lev.stations[i].backLower}')),
                                    DataCell(Text(lev.stations[i].isElectronic
                                        ? lev.stations[i].frontDirect
                                        : '${lev.stations[i].frontUpper}/${lev.stations[i].frontLower}')),
                                    DataCell(Text(
                                        '${lev.stations[i].backBlack}/${lev.stations[i].backRed}')),
                                    DataCell(Text(
                                        '${lev.stations[i].frontBlack}/${lev.stations[i].frontRed}')),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (isLeveling && lev.resultPoints.isNotEmpty) ...[
                const SizedBox(height: Insets.s),
                IgnorePointer(
                  ignoring: !writeElevationsToControlPoints,
                  child: Opacity(
                    opacity: writeElevationsToControlPoints ? 1.0 : 0.45,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _selectionToolbar(
                          ctx,
                          title: ctx.tr('成果高程点'),
                          selected: writeElevationsToControlPoints
                              ? selectedResultPoints.length
                              : 0,
                          total: lev.resultPoints.length,
                          onToggleAll: () => refresh(() {
                            if (selectedResultPoints.length ==
                                lev.resultPoints.length) {
                              selectedResultPoints.clear();
                            } else {
                              selectedResultPoints.addAll(
                                List<int>.generate(
                                    lev.resultPoints.length, (i) => i),
                              );
                            }
                          }),
                          onInvert: () => refresh(() {
                            for (var i = 0; i < lev.resultPoints.length; i++) {
                              if (!selectedResultPoints.remove(i)) {
                                selectedResultPoints.add(i);
                              }
                            }
                          }),
                          keyPrefix: 'elev-',
                        ),
                        const SizedBox(height: 6),
                        _tableShell(
                          scheme: scheme,
                          maxHeight: 160,
                          child: DataTable(
                            columnSpacing: 14,
                            horizontalMargin: 10,
                            headingRowHeight: 34,
                            dataRowMinHeight: 32,
                            dataRowMaxHeight: 38,
                            columns: [
                              DataColumn(
                                label: Checkbox(
                                  value: !writeElevationsToControlPoints ||
                                          selectedResultPoints.isEmpty
                                      ? false
                                      : (selectedResultPoints.length ==
                                              lev.resultPoints.length
                                          ? true
                                          : null),
                                  tristate: true,
                                  onChanged: writeElevationsToControlPoints
                                      ? (_) => refresh(() {
                                            if (selectedResultPoints.length ==
                                                lev.resultPoints.length) {
                                              selectedResultPoints.clear();
                                            } else {
                                              selectedResultPoints.addAll(
                                                  List<int>.generate(
                                                      lev.resultPoints.length,
                                                      (i) => i));
                                            }
                                          })
                                      : null,
                                ),
                              ),
                              DataColumn(label: Text(ctx.tr('点名'))),
                              DataColumn(
                                  label: Text(ctx.tr('高程(m)')), numeric: true),
                              DataColumn(
                                  label: Text(ctx.tr('本站改正数(mm)')),
                                  numeric: true),
                              DataColumn(
                                  label: Text(ctx.tr('改正后高差(mm)')),
                                  numeric: true),
                            ],
                            rows: [
                              for (var i = 0; i < lev.resultPoints.length; i++)
                                DataRow(
                                  selected: writeElevationsToControlPoints &&
                                      selectedResultPoints.contains(i),
                                  cells: [
                                    DataCell(Checkbox(
                                      key:
                                          ValueKey('smart-import-elev-row-$i'),
                                      value: writeElevationsToControlPoints &&
                                          selectedResultPoints.contains(i),
                                      onChanged: writeElevationsToControlPoints
                                          ? (v) => refresh(() {
                                                if (v == true) {
                                                  selectedResultPoints.add(i);
                                                } else {
                                                  selectedResultPoints
                                                      .remove(i);
                                                }
                                              })
                                          : null,
                                    )),
                                    DataCell(Text(lev.resultPoints[i].name)),
                                    DataCell(Text(lev.resultPoints[i].elevationM
                                        .toStringAsFixed(3))),
                                    DataCell(Text(
                                        lev.resultPoints[i].correctionMm == null
                                            ? '—'
                                            : lev.resultPoints[i].correctionMm!
                                                .toStringAsFixed(1))),
                                    DataCell(Text(
                                        lev.resultPoints[i].correctedDiffMm ==
                                                null
                                            ? '—'
                                            : lev.resultPoints[i]
                                                .correctedDiffMm!
                                                .toStringAsFixed(1))),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (!isLeveling) ...[
                _selectionToolbar(
                  ctx,
                  title: ctx.tr('坐标点'),
                  selected: selectedPoints.length,
                  total: result.points.length,
                  onToggleAll: () => refresh(() {
                    if (selectedPoints.length == result.points.length) {
                      selectedPoints.clear();
                    } else {
                      selectedPoints.addAll(
                        List<int>.generate(result.points.length, (i) => i),
                      );
                    }
                  }),
                  onInvert: () => refresh(() {
                    for (var i = 0; i < result.points.length; i++) {
                      if (!selectedPoints.remove(i)) selectedPoints.add(i);
                    }
                  }),
                ),
                const SizedBox(height: 6),
                _tableShell(
                  scheme: scheme,
                  maxHeight: 240,
                  child: DataTable(
                    columnSpacing: 14,
                    horizontalMargin: 10,
                    headingRowHeight: 34,
                    dataRowMinHeight: 32,
                    dataRowMaxHeight: 38,
                    columns: [
                      DataColumn(
                        label: Checkbox(
                          value: selectedPoints.isEmpty
                              ? false
                              : (selectedPoints.length == result.points.length
                                  ? true
                                  : null),
                          tristate: true,
                          onChanged: (_) => refresh(() {
                            if (selectedPoints.length == result.points.length) {
                              selectedPoints.clear();
                            } else {
                              selectedPoints.addAll(List<int>.generate(
                                  result.points.length, (i) => i));
                            }
                          }),
                        ),
                      ),
                      DataColumn(label: Text(ctx.tr('点名'))),
                      const DataColumn(label: Text('X (N)'), numeric: true),
                      const DataColumn(label: Text('Y (E)'), numeric: true),
                      const DataColumn(label: Text('Z / H'), numeric: true),
                    ],
                    // 预览前 100 行，全选/反选覆盖全部识别行。
                    rows: [
                      for (var i = 0;
                          i < result.points.length && i < 100;
                          i++)
                        DataRow(
                          selected: selectedPoints.contains(i),
                          cells: [
                            DataCell(Checkbox(
                              key: ValueKey('smart-import-row-$i'),
                              value: selectedPoints.contains(i),
                              onChanged: (v) => refresh(() {
                                if (v == true) {
                                  selectedPoints.add(i);
                                } else {
                                  selectedPoints.remove(i);
                                }
                              }),
                            )),
                            DataCell(Text(result.points[i].name)),
                            DataCell(
                                Text(result.points[i].x.toStringAsFixed(3))),
                            DataCell(
                                Text(result.points[i].y.toStringAsFixed(3))),
                            DataCell(Text(
                              includeZ && result.points[i].z != null
                                  ? result.points[i].z!.toStringAsFixed(3)
                                  : '—',
                            )),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
      actionsBuilder: (dialogCtx) => [
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(),
          child: Text(dialogCtx.tr('取消')),
        ),
        ValueListenableBuilder<int>(
          valueListenable: selectedCountNotifier,
          builder: (_, count, __) => FilledButton(
            key: const ValueKey('smart-import-confirm-btn'),
            onPressed: count > 0
                ? () => Navigator.of(dialogCtx).pop(currentSelection())
                : null,
            child: Text(
              dialogCtx.tr('确认导入（已选 {count} 项）', {'count': '$count'}),
            ),
          ),
        ),
      ],
    );
  } finally {
    selectedCountNotifier.dispose();
  }
}

Widget _selectionToolbar(
  BuildContext context, {
  required String title,
  required int selected,
  required int total,
  required VoidCallback onToggleAll,
  required VoidCallback onInvert,
  String keyPrefix = '',
}) {
  final allSelected = selected == total && total > 0;
  return Row(
    children: [
      Expanded(
        child: Text(
          '$title ($selected/$total)',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
        ),
      ),
      TextButton(
        key: ValueKey('smart-import-${keyPrefix}select-all'),
        onPressed: onToggleAll,
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        child: Text(context.tr(allSelected ? '取消全选' : '全选')),
      ),
      TextButton(
        key: ValueKey('smart-import-${keyPrefix}invert'),
        onPressed: onInvert,
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        child: Text(context.tr('反选')),
      ),
    ],
  );
}

Widget _tableShell({
  required ColorScheme scheme,
  required double maxHeight,
  required Widget child,
}) {
  return Container(
    constraints: BoxConstraints(maxHeight: maxHeight),
    decoration: BoxDecoration(
      border: Border.all(
        color: scheme.outlineVariant.withValues(alpha: 0.6),
      ),
      borderRadius: Radii.concentricBorder(Radii.sheet, Insets.s),
    ),
    child: ClipRRect(
      borderRadius: Radii.concentricBorder(Radii.sheet, Insets.s),
      child: SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: child,
        ),
      ),
    ),
  );
}

Future<int> _applySmartImport(
  BuildContext context, {
  required SmartImportResult result,
  required _SmartImportSelection selection,
  required String sourceName,
  String? targetPageId,
}) async {
  if (result.hasLeveling && result.levelingData != null) {
    return _applyLevelingImport(
      context,
      data: result.levelingData!,
      selection: selection,
      sourceName: sourceName,
      targetPageId: targetPageId,
    );
  }

  final filteredPoints = <SmartImportPoint>[
    for (var i = 0; i < result.points.length; i++)
      if (selection.selectedPointIndices.contains(i))
        SmartImportPoint(
          name: result.points[i].name,
          x: result.points[i].x,
          y: result.points[i].y,
          z: selection.includeZ ? result.points[i].z : null,
          layer: selection.includeLayer ? result.points[i].layer : null,
        ),
  ];

  final cpStore = ControlPointScope.maybeRead(context);
  if (cpStore != null && filteredPoints.isNotEmpty) {
    if (selection.mode == SmartImportMode.overwrite) {
      await cpStore.clear();
    }
    var stamp = DateTime.now().microsecondsSinceEpoch;
    final items = <ControlPoint>[
      for (final pt in filteredPoints)
        ControlPoint(
          id: 'cp_${stamp++}',
          name: pt.name,
          x: pt.x,
          y: pt.y,
          h: pt.z,
          group: pt.layer ?? (result.isDxf ? 'DXF' : '导入'),
        ),
    ];
    await cpStore.addAll(items);
  }

  if (!context.mounted) return filteredPoints.length;
  final drafts = DraftScope.maybeRead(context);
  final destToolId = selection.targetToolId;
  if (drafts != null && filteredPoints.isNotEmpty) {
    final targetDraftId = destToolId != 'control_points'
        ? destToolId
        : (targetPageId ?? '');
    if (targetDraftId.isNotEmpty) {
      final fields = <String, String>{
        'imported_source': sourceName,
        'imported_count': '${filteredPoints.length}',
        'imported_points': json.encode([
          for (final pt in filteredPoints) pt.toJson(),
        ]),
      };
      final settings = SettingsScope.maybeRead(context);
      final u = settings?.lengthUnit ?? LengthUnit.meter;
      final d = u.displayDigits(settings?.coordDigits ?? 3);
      String fLen(double m) => u.fromMeters(m).toStringAsFixed(d);
      final pointLines = [
        for (final pt in filteredPoints)
          '${pt.name}, ${fLen(pt.x)}, ${fLen(pt.y)}',
      ].join('\n');
      final existing = drafts.read(targetDraftId);
      String mergeLines(String key, String incoming) {
        if (selection.mode == SmartImportMode.overwrite) return incoming;
        final prev = existing[key]?.trim() ?? '';
        return prev.isEmpty ? incoming : '$prev\n$incoming';
      }

      switch (targetDraftId) {
        case 'batch_stakeout':
          fields['targets'] = mergeLines('targets', pointLines);
        case 'area':
        case 'curve_inverse':
          fields['points'] = mergeLines('points', pointLines);
        case 'cass_dat':
          final cassLines = [
            for (final pt in filteredPoints)
              '${pt.name},${pt.layer ?? ''},${pt.y.toStringAsFixed(3)},${pt.x.toStringAsFixed(3)},${(pt.z ?? 0).toStringAsFixed(3)}',
          ].join('\n');
          fields['input'] = mergeLines('input', cassLines);
        case 'traverse':
          fields['sx'] = fLen(filteredPoints.first.x);
          fields['sy'] = fLen(filteredPoints.first.y);
          if (filteredPoints.length >= 2) {
            fields['ex'] = fLen(filteredPoints.last.x);
            fields['ey'] = fLen(filteredPoints.last.y);
          }
      }
      await drafts.applyExternalFields(
        targetDraftId,
        fields,
        replace: false,
      );
    }
  }

  if (!context.mounted) return filteredPoints.length;
  final livePlot = LivePlotScope.maybeRead(context);
  if (livePlot != null && filteredPoints.isNotEmpty) {
    final plotPoints = [
      for (final pt in filteredPoints)
        LivePlotPointData(x: pt.x, y: pt.y, label: pt.name),
    ];
    final plotPaths = <LivePlotPathData>[
      for (final ent in result.dxfEntities)
        if (ent.vertices.length >= 2)
          LivePlotPathData(
            points: [
              for (final v in ent.vertices)
                LivePlotPointData(x: v.x, y: v.y, label: v.name),
            ],
            label: ent.layer,
          ),
    ];
    livePlot.updateSnapshot(
      LivePlotSnapshot(
        title: sourceName,
        sourceToolId: targetPageId ?? 'smart_import',
        sourceLabel: sourceName,
        sourceKind: LivePlotSourceKind.importedFile,
        points: plotPoints,
        paths: plotPaths,
      ),
      sourceKind: LivePlotSourceKind.importedFile,
    );
  }
  return filteredPoints.length;
}

Future<int> _applyLevelingImport(
  BuildContext context, {
  required SmartImportLevelingData data,
  required _SmartImportSelection selection,
  required String sourceName,
  String? targetPageId,
}) async {
  var importedCount = 0;
  final levelingPageId =
      (targetPageId != null && targetPageId.startsWith('leveling4'))
          ? targetPageId
          : 'leveling4';
  final drafts = DraftScope.maybeRead(context);

  if (drafts != null) {
    final existing = Map<String, String>.from(drafts.read(levelingPageId));
    final nextFields = Map<String, String>.from(existing);

    if (selection.includeRouteParams) {
      if (data.grade != null) nextFields['grade'] = data.grade!;
      if (data.closed != null) nextFields['closed'] = data.closed!.toString();
      if (data.byDistance != null) {
        nextFields['byDistance'] = data.byDistance!.toString();
      }
      if (data.electronic != null) {
        nextFields['electronic'] = data.electronic!.toString();
      }
      if (data.kBack != null && data.kFront != null) {
        final kb = data.kBack!.round();
        final kf = data.kFront!.round();
        if (kb == 0 && kf == 0) {
          nextFields['electronic'] = 'true';
        } else if (kb == 4787 && kf == 4687) {
          nextFields['rodMode'] = 'back4787Front4687';
        } else if (kb == 4687 && kf == 4687) {
          nextFields['rodMode'] = 'same4687';
        } else {
          nextFields['rodMode'] = 'back4687Front4787';
        }
      }
      importedCount++;
    }

    if (selection.includeStartPoint) {
      if (data.startName != null && data.startName!.isNotEmpty) {
        nextFields['startName'] = data.startName!;
      }
      if (data.startHeightM != null) {
        nextFields['startHeight'] = data.startHeightM!.toStringAsFixed(3);
      }
      if (data.endHeightM != null) {
        nextFields['endHeight'] = data.endHeightM!.toStringAsFixed(3);
      }
      importedCount++;
    }

    if (selection.includeObservations) {
      final chosenStations = <SmartImportLevelingStation>[
        for (var i = 0; i < data.stations.length; i++)
          if (selection.selectedStationIndices.contains(i)) data.stations[i],
      ];
      if (chosenStations.isNotEmpty) {
        var baseOffset = 0;
        if (selection.mode == SmartImportMode.overwrite) {
          nextFields.removeWhere((k, _) => RegExp(r'^r\d+_').hasMatch(k));
        } else {
          final parsedCount = int.tryParse(existing['rowCount'] ?? '') ?? 0;
          // 兼顾用户手动录入首行但尚未写入 rowCount 的场景，避免追加模式静默覆盖第 0 行。
          var inferredCount = 0;
          final rowKeyPattern = RegExp(r'^r(\d+)_(.+)$');
          for (final entry in existing.entries) {
            if (entry.value.trim().isEmpty) continue;
            final m = rowKeyPattern.firstMatch(entry.key);
            if (m != null) {
              final idx = int.tryParse(m.group(1)!) ?? -1;
              if (idx + 1 > inferredCount) inferredCount = idx + 1;
            }
          }
          final existingCount =
              parsedCount > inferredCount ? parsedCount : inferredCount;
          // 若原有仅 1 行空行，追加时直接从第 0 行起填，避免留下多余空白首行。
          final firstRowBlank = existingCount <= 1 &&
              (existing['r0_backBlack']?.trim().isEmpty ?? true) &&
              (existing['r0_backRed']?.trim().isEmpty ?? true) &&
              (existing['r0_frontBlack']?.trim().isEmpty ?? true) &&
              (existing['r0_frontRed']?.trim().isEmpty ?? true) &&
              (existing['r0_backUpper']?.trim().isEmpty ?? true) &&
              (existing['r0_backLower']?.trim().isEmpty ?? true) &&
              (existing['r0_frontUpper']?.trim().isEmpty ?? true) &&
              (existing['r0_frontLower']?.trim().isEmpty ?? true) &&
              (existing['r0_backDirect']?.trim().isEmpty ?? true) &&
              (existing['r0_frontDirect']?.trim().isEmpty ?? true);
          baseOffset = firstRowBlank ? 0 : existingCount;
        }
        for (var i = 0; i < chosenStations.length; i++) {
          final st = chosenStations[i];
          final idx = baseOffset + i;
          nextFields['r${idx}_name'] = st.pointName;
          nextFields['r${idx}_backUpper'] = st.backUpper;
          nextFields['r${idx}_backLower'] = st.backLower;
          nextFields['r${idx}_frontUpper'] = st.frontUpper;
          nextFields['r${idx}_frontLower'] = st.frontLower;
          nextFields['r${idx}_backDirect'] = st.backDirect;
          nextFields['r${idx}_frontDirect'] = st.frontDirect;
          nextFields['r${idx}_backBlack'] = st.backBlack;
          nextFields['r${idx}_backRed'] = st.backRed;
          nextFields['r${idx}_frontBlack'] = st.frontBlack;
          nextFields['r${idx}_frontRed'] = st.frontRed;
        }
        nextFields['rowCount'] = '${baseOffset + chosenStations.length}';
        importedCount += chosenStations.length;
      }
    }

    if (selection.includeExtras) {
      nextFields['imported_source'] = sourceName;
    }

    if (importedCount > 0) {
      await drafts.applyExternalFields(
        levelingPageId,
        nextFields,
        replace: true,
      );
    }
  }

  if (!context.mounted) return importedCount;
  if (selection.writeElevationsToControlPoints) {
    final cpStore = ControlPointScope.maybeRead(context);
    final chosenResults = <SmartImportLevelingResultPoint>[
      for (var i = 0; i < data.resultPoints.length; i++)
        if (selection.selectedResultPointIndices.contains(i))
          data.resultPoints[i],
    ];
    if (cpStore != null && chosenResults.isNotEmpty) {
      var stamp = DateTime.now().microsecondsSinceEpoch;
      final toAdd = <ControlPoint>[];
      for (final pt in chosenResults) {
        final note = selection.includeExtras && pt.correctionMm != null
            ? 'v=${pt.correctionMm!.toStringAsFixed(1)}mm'
            : '';
        toAdd.add(ControlPoint(
          id: 'cp_${stamp++}',
          name: pt.name,
          x: 0,
          y: 0,
          h: pt.elevationM,
          group: context.tr('水准成果'),
          note: note,
        ));
      }
      await cpStore.addAll(toAdd);
      importedCount += chosenResults.length;
    }
  }

  return importedCount;
}
