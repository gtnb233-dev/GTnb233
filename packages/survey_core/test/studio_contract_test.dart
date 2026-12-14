import 'dart:convert';
import 'dart:io';
import 'package:survey_core/survey_core.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

void main() {
  test('Open archives by signature even without a usable Android file name', () {
    final bytes = const StudioProject('控制点,100,200,50', source: '观测.dat', options: {'scope': 'issues'}).encode();
    expect(studioFileKind(bytes, 'download.bin'), StudioFileKind.project);
    expect(StudioProject.decode(bytes).text, '控制点,100,200,50');
    expect(() => decodeObservationText(bytes), throwsFormatException);
    final excel = SurveyXlsxWorkbook.buildAnalysisXlsx(SurveyDataAnalyzer.analyze('A,10,20,4'));
    expect(studioFileKind(excel, '无扩展名'), StudioFileKind.workbook);
    expect(() => decodeObservationText(excel), throwsFormatException);
    expect(() => studioFileKind([65, 66], 'file.sgt'), throwsFormatException);
    expect(() => studioFileKind(bytes.sublist(0, 20), 'broken.sgt'), throwsFormatException);
    expect(decodeObservationText(utf8.encode('\uFEFF测站,100,200,50')), '测站,100,200,50');
  });
  test('Explicit mapping preserves row numbers, numeric IDs and invalid values', () {
    const m = StudioPointMapping(id: 2, north: 1, east: 0, height: 3, hasHeader: true, unitsPerMetre: 1000);
    final text = m.convert('# reference\nE;N;Number;Height\n13000;22222;001;38000\n0;bad;Point2;');
    final data = SurveyDataAnalyzer.analyze(text);
    expect(data.records.map((r) => r.rowIndex), [3, 4]);
    expect(data.records.first.id, '001');
    expect(data.records.first.coordinate, (x: 22.222, y: 13.0, h: 38.0));
    expect(data.records.last.verdict, DataVerdict.fail);
    expect(() => const StudioPointMapping(id: 0, north: 1, east: 1).convert(text), throwsFormatException);
  });
  final samples = SurveyDataAnalyzer.sampleDatasets;
  SurveyDataAnalysisReport points(String rows) => SurveyDataAnalyzer.analyze(rows, forceKind: SurveyDatasetKind.controlPoints);
  test('Missing settlement time retains delta but never estimates a rate', () {
    final r =
        SurveyDataAnalyzer.analyze('A,50,49.99,49.98\nB,50,49.99,49.98,foo\nC,50,49,48,0\nD,50', forceKind: SurveyDatasetKind.settlementMonitor);
    expect(r.totalCount, 4);
    for (final row in r.records.take(2)) {
      expect(row.values['速率(mm/d)'], '—');
      expect(row.verdict, DataVerdict.warn);
      expect(row.primaryMetric, closeTo(-20, 1e-7));
    }
    expect(r.summaryMetrics['最大日速率'], '—');
    expect(r.failCount, 2);
  });
  test('Optical 4.2 m - project limit shared with detection', () {
    const data = 'TP1 1613 1071 1385 885 1384 6071 1381 6168';
    expect(SurveyDataAnalyzer.analyze(data).passCount, 1);
    expect(SurveyDataAnalyzer.analyze(data, sightLimit: 3).failCount, 1);
    expect(() => SurveyDataAnalyzer.analyze(data, sightLimit: 4), throwsArgumentError);
  });
  test('numeric IDs, invalid input and repeat observations', () {
    final r = points('001,12,43,5\n1,12,43,5\n001,12,43,5\nA,NaN,2,3\nB,1,2,Infinity');
    expect(r.records.map((r) => r.id), ['001', '1', '001', 'A', 'B']);
    expect(r.records[2].verdict, DataVerdict.warn);
    expect(r.failCount, 2);
  });
  test('Spatial buckets include diagonal and negative boundaries', () {
    final r = SurveyDataAnalyzer.analyze('K1,A,-0.001,-0.001,0\nK2,A,0.001,0.001,0\nK3,A,0.010,0.001,0');
    expect(r.warnCount, 1);
    expect(r.records[1].issues.single, contains('K1'));
  });
  test('portable project roundtrip with no credentials', () {
    const p = StudioProject('改', original: '原', source: 'A.dat', options: {'limit': '3', 'apiKey': 'never', 'status': 'warn'});
    final copy = StudioProject.decode(p.encode());
    expect(copy.text, '改');
    expect(copy.source, p.source);
    expect(copy.original, '原');
    expect(copy.options, {'limit': '3', 'status': 'warn'});
  });
  test('XYZ comparison preserves precision and rejects ambiguous joins', () {
    final d = StudioDiff.compare(points('001,10.00001,10,12\nK,12,34,5\nK,12,34,6\nL,11,22,3'), points('001,13.00002,14,13\nK,12,34,0\nJ,12,34,2'));
    expect(d.map((e) => e.state), ['matched', 'ambiguous', 'missing', 'added']);
    expect(d.first.dx, closeTo(3.00001, 1e-9));
    expect(d.first.horizontal, closeTo(5.000006, 1e-8));
    expect(d.first.dh, 1);
  });
  test('No false pass after filter; numeric zero, formula and leading zeros', () {
    final report = points('001,0,2,3\nB,bad,2,3');
    const filter = SurveyFilterSpec(verdict: DataVerdict.pass);
    final bytes = SurveyXlsxWorkbook.buildAnalysisXlsx(report, filter: filter, formulas: true);
    final a = StudioWorkbook.unpack(bytes);
    String sheet(int i) => utf8.decode(a.findFile('xl/worksheets/sheet$i.xml')!.content as List<int>);
    expect(sheet(1), contains('COUNTIF'));
    expect(sheet(2), contains('>001</t>'));
    expect(sheet(2), contains('<v>0.000</v>'));
    expect(sheet(3), isNot(contains('全部记录均通过')));
    final empty = SurveyXlsxWorkbook.buildAnalysisXlsx(report, filter: const SurveyFilterSpec(query: 'unknown'));
    expect(StudioWorkbook.read(empty).values.last, contains('未选中任何记录'));
  });
  test('Template preserves workbook and fills existing cell, rejects formulas', () {
    final report = points('001,0,2,3');
    final bytes = SurveyXlsxWorkbook.buildAnalysisXlsx(report);
    final filled = StudioWorkbook.fill(bytes, '分组数据明细', {'D2': '0009', 'E2': 15.25});
    final result = StudioWorkbook.read(filled);
    expect(result.length, 3);
    expect(result['分组数据明细'], contains('0009\t15.25'));
    final formula = SurveyXlsxWorkbook.buildAnalysisXlsx(report, formulas: true);
    expect(() => StudioWorkbook.fill(formula, '汇总与分析', {'C7': 1}), throwsFormatException);
  });
  test('English XML and audit sheets have no generated CJK', () {
    for (final sample in samples.values) {
      final input = sample.data.split('\n').where((l) => !l.startsWith('#')).join('\n');
      final r = SurveyDataAnalyzer.analyze(input);
      final bytes = SurveyXlsxWorkbook.buildAnalysisXlsx(r, english: true, formulas: true, audit: true);
      for (final f in StudioWorkbook.unpack(bytes).files.where((e) => e.name.endsWith('.xml'))) {
        final xml = utf8.decode(f.content as List<int>);
        XmlDocument.parse(xml);
        expect(RegExp(r'[\u3400-\u9fff]').firstMatch(xml)?.group(0), isNull, reason: '${r.kind} ${f.name}');
      }
    }
  });
  test('MCP scoped export matches filter and cannot overwrite an existing file', () async {
    final tmp = Directory.systemTemp.createTempSync('sgt-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final f = File('${tmp.path}/selected.xlsx');
    final args = {'raw_text': samples['leveling4']!.data, 'status_filter': 'pass', 'output_path': f.path};
    final result = await SurveyLocalToolsRegistry.execute('export_analysis_xlsx', args);
    expect(result['filteredTotal'], 2);
    expect(StudioWorkbook.read(f.readAsBytesSync())['分组数据明细'], isNot(contains('TP3')));
    expect(SurveyLocalToolsRegistry.execute('export_analysis_xlsx', args), throwsA(isA<FileSystemException>()));
  });
}
