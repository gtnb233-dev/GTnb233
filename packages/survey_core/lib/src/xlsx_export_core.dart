import 'dart:convert';
import 'dart:typed_data';

import 'data_intelligence.dart';

typedef _Cell = ({String v, int style, int? cached});

/// 零外部依赖的纯 Dart 多 Sheet Excel（.xlsx / OOXML）生成核心。
///
/// 供 Flutter 双端与独立 Dart CLI 共用：输出「汇总与分析」「分组数据明细」「异常与超限清单」三个工作表，
/// 并对合格/预警/超限状态应用语义底色样式（STORED ZIP 无损兼容 Excel / WPS / LibreOffice）。
class SurveyXlsxWorkbook {
  const SurveyXlsxWorkbook._();

  /// 将分析报告（支持按当前筛选条件导出）编码为标准 `.xlsx` 字节流。
  static Uint8List buildAnalysisXlsx(
    SurveyDataAnalysisReport report, {
    SurveyFilterSpec? filter,
    String? title,
    String? surveyorName,
    String? projectName,
    List<SurveyDataRecord>? selection,
    bool english = false,
    bool audit = false,
    bool formulas = false,
  }) {
    String t(String a, String b) => english ? b : a;
    final active = selection ?? (filter == null ? report.records : report.applyFilter(filter));
    if (active.length > 1048575) throw const FormatException('Excel row limit');
    final scope = report.subset(active);
    final issues = active.where((r) => r.verdict != DataVerdict.pass);
    final cols = report.columns;
    final header = [
      t('行号', 'Source row'),
      t('分组', 'Group'),
      t('判定', 'Status'),
      for (final k in cols) english ? StudioText.english(k) : k,
      t('诊断', 'Findings')
    ];
    _Cell cell(Object value, [int style = 0, int? cached]) => (v: value.toString(), style: style, cached: cached);
    List<_Cell> head(List<String> titles) => [for (final h in titles) cell(h, 3)];
    String verdict(SurveyDataRecord r) => english ? r.verdict.enLabel : r.verdict.zhLabel;
    String diagnosis(SurveyDataRecord r) => r.issues.map((v) => english ? StudioText.english(v) : v).join(' / ');
    String group(SurveyDataRecord r) => english ? StudioText.english(r.group, raw: true) : r.group;
    final sheet2 = t('分组数据明细', 'Records');
    final sheet1Rows = <List<_Cell>>[
      [cell(title ?? t('Survey GT 测量数据检核', 'Survey GT | Observation report'), 1)],
      [cell(english ? report.kind.enLabel : report.kind.zhLabel, 2), cell(english ? StudioText.english(report.standardRef) : report.standardRef, 2)],
      if (projectName != null) [cell(t('工程', 'Project')), cell(projectName, -1)],
      if (surveyorName != null) [cell(t('测量员', 'Surveyor')), cell(surveyorName, -1)],
      head([t('范围', 'Scope'), t('记录数', 'Rows'), t('合格', 'Pass'), t('预警', 'Review'), t('超限或错误', 'Fail')]),
      [cell(t('全量', 'All')), cell(report.totalCount), cell(report.passCount), cell(report.warnCount), cell(report.failCount)],
      [cell(t('本次导出', 'Exported')), cell(active.length), cell(scope.passCount), cell(scope.warnCount), cell(scope.failCount)],
      [cell(t('未导出', 'Excluded')), cell(report.totalCount - active.length)],
      if (formulas && active.isNotEmpty)
        [
          cell(t('状态复核', 'Check counts')),
          cell(active.length),
          for (final v in DataVerdict.values)
            cell('COUNTIF(\'$sheet2\'!C2:C${active.length + 1},"${english ? v.enLabel : v.zhLabel}")', -2,
                switch (v) { DataVerdict.pass => scope.passCount, DataVerdict.warn => scope.warnCount, DataVerdict.fail => scope.failCount })
        ],
      head([t('导出分组', 'Export groups'), t('数量', 'Rows'), t('合格', 'Pass'), t('预警', 'Review'), t('错误', 'Fail')]),
      for (final g in scope.groupStats)
        [
          cell(english ? StudioText.english(g.group, raw: true) : g.group, -1),
          cell(g.total),
          cell(g.passCount),
          cell(g.warnCount),
          cell(g.failCount)
        ],
      if (active.length == report.totalCount && !english)
        for (final e in report.summaryMetrics.entries) [cell(e.key), cell(e.value)],
    ];
    final sheets = <({String name, List<List<_Cell>> rows})>[
      (name: t('汇总与分析', 'Summary'), rows: sheet1Rows),
      (
        name: sheet2,
        rows: [
          head(header),
          for (final r in active)
            [
              cell(r.rowIndex),
              cell(group(r), -1),
              cell(verdict(r), _styleForVerdict(r.verdict)),
              for (final c in cols)
                cell(english && const {'解状态', '状态'}.contains(c) ? StudioText.english(r.values[c] ?? '') : r.exportValue(c),
                    const {'点号', '监测点', '序号', '地物编码', '原始内容'}.contains(c) ? -1 : 0),
              cell(diagnosis(r), _styleForVerdict(r.verdict))
            ],
        ]
      ),
      (
        name: t('异常与超限清单', 'Findings'),
        rows: [
          head([t('行号', 'Source row'), t('点号', 'ID'), t('分组', 'Group'), t('状态', 'Status'), t('原因', 'Reason'), t('原始文本', 'Source')]),
          if (active.isEmpty)
            [cell(t('未选中任何记录', 'No rows selected'), 2)]
          else if (issues.isEmpty)
            [cell(t('本次导出范围内未检出异常', 'No findings in exported rows'), 2)],
          for (final r in issues)
            [
              cell(r.rowIndex),
              cell(r.id, -1),
              cell(group(r), -1),
              cell(verdict(r), _styleForVerdict(r.verdict)),
              cell(diagnosis(r)),
              cell(r.rawLine, -1)
            ],
        ]
      ),
      if (audit)
        (
          name: t('原始观测', 'Observations'),
          rows: [
            head([t('行号', 'Source row'), t('点号', 'ID'), t('原始记录', 'Input')]),
            for (final r in active) [cell(r.rowIndex), cell(r.id, -1), cell(r.rawLine, -1)]
          ]
        )
    ];
    return _encodeWorkbookZip(sheets);
  }

  static int _styleForVerdict(DataVerdict v) => switch (v) {
        DataVerdict.pass => 4,
        DataVerdict.warn => 5,
        DataVerdict.fail => 6,
      };

  static Uint8List _encodeWorkbookZip(
    List<({String name, List<List<_Cell>> rows})> sheets,
  ) {
    final entries = <String, Uint8List>{};
    entries['[Content_Types].xml'] = _utf8(_contentTypesXml(sheets.length));
    entries['_rels/.rels'] = _utf8(_rootRelsXml());
    entries['xl/workbook.xml'] = _utf8(_workbookXml(sheets));
    entries['xl/_rels/workbook.xml.rels'] = _utf8(_workbookRelsXml(sheets.length));
    entries['xl/styles.xml'] = _utf8(_stylesXml());
    for (var i = 0; i < sheets.length; i++) {
      entries['xl/worksheets/sheet${i + 1}.xml'] = _utf8(_sheetXml(sheets[i].rows));
    }
    return _packStoredZip(entries);
  }

  static Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));

  static String _esc(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static String _colRef(int colIdx) {
    var n = colIdx + 1;
    final sb = StringBuffer();
    while (n > 0) {
      final rem = (n - 1) % 26;
      sb.writeCharCode(65 + rem);
      n = (n - 1) ~/ 26;
    }
    return sb.toString().split('').reversed.join();
  }

  static String _sheetXml(List<List<_Cell>> rows) {
    final sb = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">');

    sb.write('<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" state="frozen"/></sheetView></sheetViews>');
    // Compute approximate column widths
    final colWidths = <int, double>{};
    for (final row in rows) {
      for (var c = 0; c < row.length; c++) {
        final s = row[c].v;
        var w = 4.0;
        for (final rune in s.runes) {
          w += rune > 127 ? 2.1 : 1.1;
        }
        final capped = w.clamp(10.0, 56.0);
        if ((colWidths[c] ?? 0) < capped) colWidths[c] = capped;
      }
    }
    if (colWidths.isNotEmpty) {
      sb.write('<cols>');
      final keys = colWidths.keys.toList()..sort();
      for (final c in keys) {
        sb.write('<col min="${c + 1}" max="${c + 1}" width="${colWidths[c]!.toStringAsFixed(1)}" customWidth="1"/>');
      }
      sb.write('</cols>');
    }

    sb.write('<sheetData>');
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final rowNo = r + 1;
      sb.write('<row r="$rowNo">');
      for (var c = 0; c < row.length; c++) {
        final cell = row[c];
        final ref = '${_colRef(c)}$rowNo';
        final numVal = double.tryParse(cell.v);
        final isPureNum = numVal != null &&
            numVal.isFinite &&
            !RegExp(r'^0[0-9]').hasMatch(cell.v) &&
            !cell.v.contains('+') &&
            cell.v.trim() == cell.v &&
            cell.style == 0;
        if (cell.style == -2) {
          sb.write('<c r="$ref"><f>${_esc(cell.v)}</f><v>${cell.cached}</v></c>');
        } else if (isPureNum) {
          sb.write('<c r="$ref" s="${cell.style}"><v>${cell.v}</v></c>');
        } else {
          sb.write('<c r="$ref" s="${cell.style < 0 ? 0 : cell.style}" t="inlineStr"><is><t>${_esc(cell.v)}</t></is></c>');
        }
      }
      sb.write('</row>');
    }
    sb.write('</sheetData>');
    if (rows.isNotEmpty && rows.first.length > 1) sb.write('<autoFilter ref="A1:${_colRef(rows.first.length - 1)}${rows.length}"/>');
    sb.write('<pageSetup paperSize="9" orientation="landscape" fitToWidth="1" fitToHeight="0"/></worksheet>');
    return sb.toString();
  }

  static String _contentTypesXml(int sheetCount) {
    final sb = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">')
      ..write('<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>')
      ..write('<Default Extension="xml" ContentType="application/xml"/>')
      ..write('<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>')
      ..write('<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>');
    for (var i = 1; i <= sheetCount; i++) {
      sb.write(
          '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
    }
    sb.write('</Types>');
    return sb.toString();
  }

  static String _rootRelsXml() => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';

  static String _workbookXml(List<({String name, List<List<_Cell>> rows})> sheets) {
    final sb = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write(
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">')
      ..write('<sheets>');
    for (var i = 0; i < sheets.length; i++) {
      sb.write('<sheet name="${_esc(sheets[i].name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>');
    }
    sb.write('</sheets></workbook>');
    return sb.toString();
  }

  static String _workbookRelsXml(int sheetCount) {
    final sb = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
    for (var i = 1; i <= sheetCount; i++) {
      sb.write(
          '<Relationship Id="rId$i" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$i.xml"/>');
    }
    sb.write(
        '<Relationship Id="rId${sheetCount + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>');
    sb.write('</Relationships>');
    return sb.toString();
  }

  /// Styles index: 0=normal, 1=title, 2=meta, 3=header, 4=pass(green), 5=warn(amber), 6=fail(red).
  static String _stylesXml() => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="6">'
      '<font><sz val="11"/><name val="Microsoft YaHei"/></font>'
      '<font><b/><sz val="14"/><color rgb="FF0F172A"/><name val="Microsoft YaHei"/></font>'
      '<font><sz val="10"/><color rgb="FF475569"/><name val="Microsoft YaHei"/></font>'
      '<font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Microsoft YaHei"/></font>'
      '<font><b/><sz val="11"/><color rgb="FF166534"/><name val="Microsoft YaHei"/></font>'
      '<font><b/><sz val="11"/><color rgb="FF9A3412"/><name val="Microsoft YaHei"/></font>'
      '</fonts>'
      '<fills count="6">'
      '<fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FF1E3A8A"/></patternFill></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFDCFCE7"/></patternFill></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFFEF3C7"/></patternFill></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFFEE2E2"/></patternFill></fill>'
      '</fills>'
      '<borders count="2">'
      '<border><left/><right/><top/><bottom/><diagonal/></border>'
      '<border><left style="thin"><color rgb="FFCBD5E1"/></left><right style="thin"><color rgb="FFCBD5E1"/></right><top style="thin"><color rgb="FFCBD5E1"/></top><bottom style="thin"><color rgb="FFCBD5E1"/></bottom><diagonal/></border>'
      '</borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="7">'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0"/>'
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="3" fillId="2" borderId="1" xfId="0"><alignment horizontal="center" vertical="center"/></xf>'
      '<xf numFmtId="0" fontId="4" fillId="3" borderId="1" xfId="0"/>'
      '<xf numFmtId="0" fontId="5" fillId="4" borderId="1" xfId="0"/>'
      '<xf numFmtId="0" fontId="5" fillId="5" borderId="1" xfId="0"/>'
      '</cellXfs>'
      '</styleSheet>';

  /// Pure Dart STORED ZIP packer with IEEE 802.3 CRC-32.
  static Uint8List _packStoredZip(Map<String, Uint8List> files) {
    final out = BytesBuilder();
    final central = BytesBuilder();
    var offset = 0;

    for (final entry in files.entries) {
      final nameBytes = Uint8List.fromList(utf8.encode(entry.key));
      final data = entry.value;
      final crc = _crc32(data);

      final lh = ByteData(30);
      lh.setUint32(0, 0x04034b50, Endian.little);
      lh.setUint16(4, 20, Endian.little);
      lh.setUint16(6, 0x0800, Endian.little); // UTF-8 filename flag
      lh.setUint16(8, 0, Endian.little); // STORED
      lh.setUint16(10, 0, Endian.little);
      lh.setUint16(12, 0, Endian.little);
      lh.setUint32(14, crc, Endian.little);
      lh.setUint32(18, data.length, Endian.little);
      lh.setUint32(22, data.length, Endian.little);
      lh.setUint16(26, nameBytes.length, Endian.little);
      lh.setUint16(28, 0, Endian.little);

      out.add(lh.buffer.asUint8List());
      out.add(nameBytes);
      out.add(data);

      final ch = ByteData(46);
      ch.setUint32(0, 0x02014b50, Endian.little);
      ch.setUint16(4, 20, Endian.little);
      ch.setUint16(6, 20, Endian.little);
      ch.setUint16(8, 0x0800, Endian.little);
      ch.setUint16(10, 0, Endian.little);
      ch.setUint16(12, 0, Endian.little);
      ch.setUint16(14, 0, Endian.little);
      ch.setUint32(16, crc, Endian.little);
      ch.setUint32(20, data.length, Endian.little);
      ch.setUint32(24, data.length, Endian.little);
      ch.setUint16(28, nameBytes.length, Endian.little);
      ch.setUint16(30, 0, Endian.little);
      ch.setUint16(32, 0, Endian.little);
      ch.setUint16(34, 0, Endian.little);
      ch.setUint16(36, 0, Endian.little);
      ch.setUint32(38, 0, Endian.little);
      ch.setUint32(42, offset, Endian.little);

      central.add(ch.buffer.asUint8List());
      central.add(nameBytes);
      offset += 30 + nameBytes.length + data.length;
    }

    final cdBytes = central.toBytes();
    final eocd = ByteData(22);
    eocd.setUint32(0, 0x06054b50, Endian.little);
    eocd.setUint16(4, 0, Endian.little);
    eocd.setUint16(6, 0, Endian.little);
    eocd.setUint16(8, files.length, Endian.little);
    eocd.setUint16(10, files.length, Endian.little);
    eocd.setUint32(12, cdBytes.length, Endian.little);
    eocd.setUint32(16, offset, Endian.little);
    eocd.setUint16(20, 0, Endian.little);

    out.add(cdBytes);
    out.add(eocd.buffer.asUint8List());
    return out.toBytes();
  }

  static final List<int> _crcTable = List<int>.generate(256, (i) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    return c;
  });

  static int _crc32(Uint8List bytes) {
    var c = 0xFFFFFFFF;
    for (final b in bytes) {
      c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}

abstract final class StudioText {
  static const labels = {
    'RTK 固定解': 'RTK fixed',
    'RTK 浮点解': 'RTK float',
    '伪距差分': 'Differential',
    '报文错误': 'Invalid sentence',
    '错漏测站': 'Invalid station',
    '原始行': 'Source',
    '点号': 'ID',
    '监测点': 'Station',
    '后距(m)': 'Back (m)',
    '前距(m)': 'Fore (m)',
    '视距差d(m)': 'Delta D (m)',
    '累计Σd(m)': 'Sum d (m)',
    'K+黑-红(后/前)': 'K+B-R (back/fore)',
    '高差中数(mm)': 'Mean dh (mm)',
    '两次读数差(后/前)': 'Reading diff (B/F)',
    '地物编码': 'Code',
    '北坐标X(m)': 'N (m)',
    '东坐标Y(m)': 'E (m)',
    '高程H(m)': 'H (m)',
    '本期高程(m)': 'H (m)',
    '本期变化(mm)': 'Change (mm)',
    '累计沉降(mm)': 'Total (mm)',
    '速率(mm/d)': 'Rate (mm/d)',
    '序号': 'Number',
    '解状态': 'Fix',
    '纬度B(°)': 'Latitude (deg)',
    '经度L(°)': 'Longitude (deg)',
    '高程(m)': 'H (m)',
    '观测转折角': 'Angle',
    '边长(m)': 'Distance (m)',
    'X(北)': 'N (Northing)',
    'Y(东)': 'E (Easting)',
    '行号': 'Row',
    '原始内容': 'Source',
    '格式异常': 'Invalid format',
    '无编码': 'No code',
    '未分组': 'Ungrouped',
    '超限待复测': 'Remeasure',
    '固定解': 'Fixed',
    '浮点解': 'Float',
    '单点定位': 'Standalone',
    '无效解': 'Invalid',
    '校验失败': 'Checksum error'
  };
  static const reasons = {
    '前后视距差': 'Sight difference',
    '累计视距差': 'Cumulative sight difference',
    '视线长': 'Sight length',
    '下丝': 'Lower hair',
    '上丝': 'Upper hair',
    '后尺': 'Back staff',
    '前尺': 'Fore staff',
    '黑红面': 'Staff reading difference',
    '两次条码': 'Reading difference',
    '行重复': 'Repeated ID, verify re-observation',
    '平面重合': 'Coincident points',
    '颠倒': 'Check axis order',
    '离群': 'Spatial outlier',
    '飞点': 'Spatial outlier',
    '间隔天数缺失': 'No interval, rate unavailable',
    '累计沉降': 'Settlement threshold',
    '日沉降速率': 'Rate threshold',
    '累计变化': 'Approaching threshold',
    '校验和': 'Checksum or format error',
    '定位无效': 'Invalid fix',
    '单点定位': 'Standalone fix',
    'HDOP': 'High HDOP',
    '浮点解': 'Float',
    '转折角': 'Invalid angle',
    '边长': 'Invalid distance',
    '短边': 'Short leg',
    '未匹配': 'Unknown format',
    '四等光学水准': 'Optical leveling',
    '项目沉降阈值': 'Project thresholds',
    '坐标一致性': 'Coordinate checks',
    '电子水准': 'Digital leveling',
    '行需': 'Missing readings',
    '超限': 'Out of tolerance',
    '无效': 'Invalid',
    '固定解': 'Fixed',
    '差分': 'Differential'
  };
  static String english(String s, {bool raw = false}) {
    if (labels.containsKey(s)) return labels[s]!;
    if (raw || !RegExp(r'[\u3400-\u9fff]').hasMatch(s)) return s;
    final name = reasons.entries.where((e) => s.contains(e.key)).firstOrNull?.value ?? 'Check input';
    final numbers = RegExp(r'[-+]?\d+(?:\.\d+)?(?: mm/d| mm| km| m|°|%)?').allMatches(s).map((m) => m[0]).join(' / ');
    return numbers.isEmpty ? name : '$name ($numbers)';
  }
}
