import 'dart:convert';
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'data_intelligence.dart';

enum StudioFileKind { project, workbook, text }

/// Android providers can replace a real filename with a generic display name.
StudioFileKind studioFileKind(List<int> bytes, String name) {
  final lower = name.trim().toLowerCase();
  if (hasZipHeader(bytes)) {
    final archive = StudioWorkbook.unpack(bytes);
    if (archive.findFile('manifest.json') != null && archive.findFile('observations.txt') != null) return StudioFileKind.project;
    if (archive.findFile('xl/workbook.xml') != null) return StudioFileKind.workbook;
    throw const FormatException('Unsupported ZIP contents');
  }
  if (lower.endsWith('.sgt') || lower.endsWith('.xlsx')) throw const FormatException('Missing project or workbook header');
  return StudioFileKind.text;
}

bool hasZipHeader(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 80 &&
    bytes[1] == 75 &&
    ((bytes[2] == 3 && bytes[3] == 4) || (bytes[2] == 5 && bytes[3] == 6) || (bytes[2] == 7 && bytes[3] == 8));

String decodeObservationText(List<int> bytes) {
  if (hasZipHeader(bytes)) throw const FormatException('Open .sgt / .xlsx in Data Intelligence');
  final text = utf8.decode(bytes);
  if (text.contains('\x00') || text.contains('\uFFFD')) throw const FormatException('Invalid text. Use the original .sgt / .xlsx or UTF-8 text.');
  return text;
}

/// Only explicit project fields cross the device boundary. Never serialize app settings.
class StudioProject {
  final String text, source, original;
  final Map<String, String> options;
  const StudioProject(this.text, {this.original = '', this.source = '', this.options = const {}});
  static const keys = {
    'scope',
    'status',
    'query',
    'group',
    'limit',
    'kind',
    'accepted',
    'excluded',
    'min',
    'max',
    'order',
    'rate',
    'settlement',
    'source'
  };
  Uint8List encode() {
    final data = Archive();
    void add(String name, String value) {
      final bytes = utf8.encode(value);
      data.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add(
        'manifest.json',
        jsonEncode({
          'version': 1,
          'source': source,
          'options': {
            for (final e in options.entries)
              if (keys.contains(e.key)) e.key: e.value
          }
        }));
    add('observations.txt', text);
    add('original.txt', original.isEmpty ? text : original);
    return Uint8List.fromList(ZipEncoder().encode(data)!);
  }

  static StudioProject decode(List<int> bytes) {
    final data = StudioWorkbook.unpack(bytes);
    String read(String key) {
      final part = data.findFile(key);
      if (part == null) throw FormatException('Missing project entry $key');
      final content = part.content as List<int>;
      if (part.crc32 != null && getCrc32(content) != part.crc32) throw FormatException('Checksum mismatch: $key');
      return utf8.decode(content);
    }

    final info = jsonDecode(read('manifest.json')) as Map;
    if (info['version'] != 1) throw const FormatException('Unsupported project version');
    return StudioProject(read('observations.txt'),
        original: read('original.txt'),
        source: info['source'] as String,
        options: Map<String, String>.from(info['options'] as Map)..removeWhere((key, _) => !keys.contains(key)));
  }
}

class StudioWorkbook {
  static Archive unpack(List<int> bytes) {
    final Archive a;
    try {
      a = ZipDecoder().decodeBytes(bytes);
    } on ArchiveException {
      throw const FormatException('Invalid ZIP or checksum');
    }
    if (a.length > 2048 || a.files.fold<int>(0, (n, f) => n + f.size) > 128 * 1024 * 1024) throw const FormatException('Workbook too large');
    return a;
  }

  static XmlDocument _xml(Archive a, String path) {
    final part = a.findFile(path);
    if (part == null) throw FormatException('Missing $path');
    return XmlDocument.parse(utf8.decode(part.content as List<int>));
  }

  static Iterable<XmlElement> _tags(XmlNode node, String name) => node.descendants.whereType<XmlElement>().where((n) => n.name.local == name);
  static String _text(XmlNode node) => _tags(node, 't').map((t) => t.innerText).join();
  static Map<String, String> _sheets(Archive a) {
    final rels = _xml(a, 'xl/_rels/workbook.xml.rels');
    final targets = {for (final r in _tags(rels, 'Relationship')) r.getAttribute('Id'): r.getAttribute('Target')!};
    return {
      for (final r in _tags(_xml(a, 'xl/workbook.xml'), 'sheet'))
        r.getAttribute('name')!: Uri.parse('/xl/').resolve(targets[r.getAttribute('r:id')]!).path.substring(1)
    };
  }

  static List<String> sheetNames(List<int> bytes) => _sheets(unpack(bytes)).keys.toList();
  static Map<String, String> read(List<int> bytes, {String? sheet}) {
    final a = unpack(bytes);
    final strings = a.findFile('xl/sharedStrings.xml') == null ? <String>[] : _tags(_xml(a, 'xl/sharedStrings.xml'), 'si').map(_text).toList();
    final result = <String, String>{};
    for (final entry in _sheets(a).entries) {
      if (sheet != null && entry.key != sheet) continue;
      final lines = <String>[];
      for (final row in _tags(_xml(a, entry.value), 'row')) {
        final n = int.parse(row.getAttribute('r')!);
        if (n > 1048576 || n <= lines.length) throw const FormatException('Invalid row index');
        while (lines.length < n - 1) {
          lines.add('');
        }
        final fields = <String>[];
        for (final cell in _tags(row, 'c')) {
          final address = cell.getAttribute('r')!;
          final col = RegExp('^[A-Z]+').firstMatch(address)![0]!.codeUnits.fold<int>(0, (n, c) => n * 26 + c - 64);
          if (col > 16384 || col < 1) throw FormatException(address);
          while (fields.length < col) {
            fields.add('');
          }
          final raw = _tags(cell, 'v').firstOrNull?.innerText ?? '';
          if (raw.isEmpty && _tags(cell, 'f').isNotEmpty) throw FormatException('Recalculate $address before import');
          fields[col - 1] = switch (cell.getAttribute('t')) {
            'inlineStr' => _text(cell),
            's' => strings[int.parse(raw)],
            'e' => throw FormatException('Excel error $address'),
            _ => raw,
          };
        }
        lines.add(fields.map((s) => s.replaceAll(RegExp(r'[\r\n\t]'), ' ')).join('\t'));
      }
      if (lines.any((l) => l.trim().isNotEmpty)) result[entry.key] = lines.join('\n');
    }
    return result;
  }

  // Explicit address mapping avoids overwriting formulas or neighbouring signature fields.
  static Uint8List fill(List<int> bytes, String sheet, Map<String, Object> values) {
    final a = unpack(bytes);
    final path = _sheets(a)[sheet];
    if (path == null) throw ArgumentError.value(sheet);
    final xml = _xml(a, path);
    final cells = {for (final c in _tags(xml, 'c')) c.getAttribute('r'): c};
    for (final e in values.entries) {
      final c = cells[e.key];
      if (c == null || _tags(c, 'f').isNotEmpty) throw FormatException('Missing or protected cell ${e.key}');
      final numValue = e.value is num;
      if (numValue && !(e.value as num).isFinite) throw FormatException(e.key);
      c.setAttribute('t', numValue ? 'n' : 'inlineStr');
      final text = XmlText(e.value.toString());
      c.children.clear();
      c.children.add(numValue
          ? XmlElement(XmlName('v'), [], [text])
          : XmlElement(XmlName('is'), [], [
              XmlElement(XmlName('t'), [], [text])
            ]));
    }
    final out = Archive();
    for (final f in a.files) {
      if (f.name == path) {
        final data = utf8.encode(xml.toXmlString());
        out.addFile(ArchiveFile(path, data.length, data));
      } else {
        out.addFile(f);
      }
    }
    return Uint8List.fromList(ZipEncoder().encode(out)!);
  }
}

class StudioDiff {
  const StudioDiff(this.id, this.dx, this.dy, this.dh, this.state);
  final String id, state;
  final double? dx, dy, dh;
  double? get horizontal => dx == null || dy == null ? null : math.sqrt(dx! * dx! + dy! * dy!);
  double? get spatial => horizontal == null || dh == null ? null : math.sqrt(horizontal! * horizontal! + dh! * dh!);
  double? get azimuth => horizontal == null || horizontal == 0 ? null : (math.atan2(dy!, dx!) * 180 / math.pi + 360) % 360;

  static List<StudioDiff> compare(SurveyDataAnalysisReport before, SurveyDataAnalysisReport after) {
    Map<String, List<SurveyDataRecord>> index(SurveyDataAnalysisReport report) {
      final m = <String, List<SurveyDataRecord>>{};
      for (final row in report.records) {
        (m[row.id] ??= []).add(row);
      }
      return m;
    }

    final a = index(before), b = index(after);
    return [
      ...{...a.keys, ...b.keys}.map((id) {
        final old = a[id], now = b[id];
        if (old == null || now == null) return StudioDiff(id, null, null, null, old == null ? 'added' : 'missing');
        if (old.length != 1 || now.length != 1) return StudioDiff(id, null, null, null, 'ambiguous');
        final p = old.single.coordinate, q = now.single.coordinate;
        if (p == null || q == null) return StudioDiff(id, null, null, null, 'invalid');
        return StudioDiff(id, q.x - p.x, q.y - p.y, p.h == null || q.h == null ? null : q.h! - p.h!, 'matched');
      })
    ];
  }
}

List<SurveyDataRecord> selectStudioRows(List<SurveyDataRecord> source, SurveyFilterSpec filter,
    {String sort = "", String scope = "all", Set<int> accepted = const {}, Set<int> excluded = const {}}) {
  final rows = source
      .where((r) =>
          filter.matches(r) &&
          switch (scope) {
            'accepted' => accepted.contains(r.rowIndex),
            'excluded' => excluded.contains(r.rowIndex),
            'issues' => r.verdict != DataVerdict.pass,
            _ => true
          })
      .toList(growable: false);
  if (sort != '') {
    rows.sort((a, b) {
      final cmp = switch (sort) {
        'id' => a.id.compareTo(b.id),
        'group' => a.group.compareTo(b.group),
        'desc' => (b.primaryMetric ?? double.negativeInfinity).compareTo(a.primaryMetric ?? double.negativeInfinity),
        _ => (a.primaryMetric ?? double.infinity).compareTo(b.primaryMetric ?? double.infinity)
      };
      return cmp != 0 ? cmp : a.rowIndex.compareTo(b.rowIndex);
    });
  }
  return rows;
}

/// The mapping is explicit because meter and millimeter columns can overlap in value.
class StudioPointMapping {
  const StudioPointMapping(
      {required this.id, required this.north, required this.east, this.height = -1, this.hasHeader = false, this.unitsPerMetre = 1});
  final int id, north, east, height, unitsPerMetre;
  final bool hasHeader;
  static List<String> fields(String line) {
    final sep = line.contains('\t')
        ? '\t'
        : line.contains(',')
            ? ','
            : line.contains(';')
                ? ';'
                : null;
    return sep == null ? line.trim().split(RegExp(r'\s+')) : line.split(sep).map((e) => e.trim()).toList();
  }

  static bool isData(String s) => s.trim().isNotEmpty && !s.trimLeft().startsWith('#') && !s.trimLeft().startsWith('//');
  String convert(String text) {
    final indexes = [id, north, east, if (height != -1) height];
    if (indexes.any((v) => v < 0) || indexes.toSet().length != indexes.length || !const {1, 100, 1000}.contains(unitsPerMetre)) {
      throw const FormatException('Invalid mapping');
    }
    var first = true;
    final lines = text.split(RegExp(r'\r\n?|\n'));
    for (int i = 0; i < lines.length; i++) {
      final raw = lines[i];
      if (!isData(raw)) continue;
      if (first && hasHeader) {
        lines[i] = 'ID,X,Y,H';
        first = false;
        continue;
      }
      first = false;
      final cells = fields(raw);
      String value(int j) => cells.elementAtOrNull(j) ?? '';
      String length(int j) {
        if (j < 0) return '';
        final v = value(j);
        final n = double.tryParse(v);
        return n == null || !n.isFinite || unitsPerMetre == 1 ? v : (n / unitsPerMetre).toString();
      }

      final normalized = [value(id), length(north), length(east), length(height)];
      if (normalized.any((e) => e.contains(','))) throw FormatException('Embedded comma at row ${i + 1}');
      lines[i] = normalized.join(',');
    }
    return lines.join('\n');
  }
}
