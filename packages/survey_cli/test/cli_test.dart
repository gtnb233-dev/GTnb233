import 'dart:convert';
import 'dart:io';

import 'package:survey_cli/src/cli.dart';
import 'package:test/test.dart';
import 'package:survey_core/survey_core.dart';

void main() {
  test('sgt sample --list 列出 5 套样例', () async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runSurveyCli(['sample', '--list'], out: out, err: err);
    expect(code, 0);
    expect(err.toString(), isEmpty);
    expect(out.toString(), contains('leveling4'));
    expect(out.toString(), contains('cass'));
  });

  test('sgt analyze leveling4 --status fail --export 生成真实 .xlsx 文件并输出 JSON', () async {
    final tmpDir = Directory.systemTemp.createTempSync('sgt_cli_test_');
    try {
      final xlsxPath = '${tmpDir.path}${Platform.pathSeparator}leveling_report.xlsx';
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runSurveyCli(
        ['analyze', 'leveling4', '--status', 'fail', '--export', xlsxPath, '--json'],
        out: out,
        err: err,
      );
      expect(code, 0, reason: err.toString());
      final parsed = jsonDecode(out.toString()) as Map<String, dynamic>;
      expect(parsed['kind'], 'levelingOptical');
      expect((parsed['records'] as List).isNotEmpty, isTrue);
      expect(File(xlsxPath).existsSync(), isTrue);
      expect(File(xlsxPath).lengthSync(), greaterThan(1500));
    } finally {
      tmpDir.deleteSync(recursive: true);
    }
  });

  test('sgt calc inverse 返回精确平距 50m', () async {
    final out = StringBuffer();
    final code = await runSurveyCli(
      ['calc', 'inverse', '--ax', '1000', '--ay', '2000', '--bx', '1030', '--by', '2040'],
      out: out,
    );
    expect(code, 0);
    final parsed = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect(parsed['distance_m'], closeTo(50.0, 1e-6));
  });

  test('sgt ai 无 API key 返回 64 并将提示写到 stderr', () async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runSurveyCli(
      ['ai', '--prompt', '算个反算'],
      out: out,
      err: err,
      env: const {},
    );
    expect(code, 64);
    expect(err.toString(), contains('GEMINI_API_KEY'));
  });

  test('SGT restores limits and selection with explicit CLI overrides', () async {
    final dir = Directory.systemTemp.createTempSync('sgt_roundtrip_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/site.sgt');
    const project =
        StudioProject('TP1 1613 1071 1385 885 1384 6071 1381 6168', options: {'limit': '3', 'scope': 'accepted', 'accepted': '1', 'status': 'fail'});
    await file.writeAsBytes(project.encode());
    Future<int> count(List<String> flags) async {
      final out = StringBuffer();
      expect(await runSurveyCli(['analyze', file.path, '--json', ...flags], out: out), 0);
      return jsonDecode(out.toString())['filteredTotal'] as int;
    }

    expect(await count([]), 1);
    expect(await count(['--sight-limit', '5']), 0);
    expect(await count(['--scope', 'excluded']), 0);
  });
  test('batch descends into directories, preserves IDs and rejects reusing output', () async {
    final dir = Directory.systemTemp.createTempSync('sgt_batch_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/nested/site.csv')..createSync(recursive: true);
    await file.writeAsString('id,x,y,h\n001,10.00001,20,15\n002,30,40,5');
    final target = '${dir.path}/reports';
    final args = ['batch', dir.path, '--recursive', '--out', target, '--min', '10', '--en', '--formulas'];
    expect(await runSurveyCli(args, out: StringBuffer()), 0);
    final manifest = jsonDecode(File('$target/manifest.json').readAsStringSync()) as List;
    expect(manifest.single['exported'], 1);
    final sheets = StudioWorkbook.read(File('$target/${manifest.single['file']}').readAsBytesSync());
    expect(sheets['Records'], contains('001\t10.00001'));
    expect(sheets['Records'], isNot(contains('002')));
    expect(await runSurveyCli(args, out: StringBuffer(), err: StringBuffer()), 1);
  });
}
