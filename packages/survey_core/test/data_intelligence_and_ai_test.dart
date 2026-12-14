import 'dart:convert';
import 'dart:io';

import 'package:survey_core/survey_core.dart';
import 'package:test/test.dart';

void main() {
  group('SurveyDataAnalyzer 自动识别、分组、筛选与判错', () {
    test('四等光学双面尺水准：自动识别、站组划分并精准揪出超限站 TP3', () {
      final raw = SurveyDataAnalyzer.sampleDatasets['leveling4']!.data;
      final report = SurveyDataAnalyzer.analyze(raw);

      expect(report.kind, SurveyDatasetKind.levelingOptical);
      expect(report.confidence, greaterThanOrEqualTo(0.8));
      expect(report.totalCount, 4);
      expect(report.passCount, 2);
      expect(report.failCount, 2);

      final tp1 = report.records.firstWhere((r) => r.id == 'TP1');
      final tp2 = report.records.firstWhere((r) => r.id == 'TP2');
      expect(tp1.verdict, DataVerdict.pass);
      expect(tp2.verdict, DataVerdict.pass);

      final tp3 = report.records.firstWhere((r) => r.id == 'TP3');
      expect(tp3.verdict, DataVerdict.fail);
      expect(tp3.issues.join(' '), contains('超限'));

      final filtered = report.applyFilter(const SurveyFilterSpec(verdict: DataVerdict.fail));
      expect(filtered.length, report.failCount);
      expect(filtered.any((r) => r.id == 'TP3'), isTrue);
    });

    test('南方 CASS .dat 碎部点：自动按地物编码分组，并检出北东反序与重合点', () {
      final raw = SurveyDataAnalyzer.sampleDatasets['cass']!.data;
      final report = SurveyDataAnalyzer.analyze(raw);

      expect(report.kind, SurveyDatasetKind.cassDat);
      expect(report.totalCount, 6);
      expect(report.groupStats.length, greaterThanOrEqualTo(2));

      final g2 = report.records.firstWhere((r) => r.id == 'G2');
      expect(g2.verdict, isNot(DataVerdict.pass));

      final j3 = report.records.firstWhere((r) => r.id == 'J3');
      expect(j3.verdict, isNot(DataVerdict.pass));
      expect(j3.issues.join(' '), contains('重合'));

      final onlyGcd = report.applyFilter(const SurveyFilterSpec(group: 'GCD'));
      expect(onlyGcd, isNotEmpty);
      expect(onlyGcd.every((r) => r.group == 'GCD'), isTrue);
    });

    test('三期沉降观测：自动识别并触发 JGJ 8 累计沉降超限告警', () {
      final raw = SurveyDataAnalyzer.sampleDatasets['settlement']!.data;
      final report = SurveyDataAnalyzer.analyze(raw);

      expect(report.kind, SurveyDatasetKind.settlementMonitor);
      expect(report.totalCount, 4);
      final jc3 = report.records.firstWhere((r) => r.id == 'JC3');
      expect(jc3.verdict, DataVerdict.fail);
      expect(report.insights, isNotEmpty);
    });

    test('GNSS NMEA GGA：校验和、定位解质量与 HDOP 判错', () {
      final raw = SurveyDataAnalyzer.sampleDatasets['gnss']!.data;
      final report = SurveyDataAnalyzer.analyze(raw);

      expect(report.kind, SurveyDatasetKind.gnssNmea);
      expect(report.totalCount, 4);
      expect(report.failCount, greaterThanOrEqualTo(1));
      expect(report.warnCount, greaterThanOrEqualTo(1));
    });

    test('导线转折角与边长：检出非法转折角与负边长', () {
      final raw = SurveyDataAnalyzer.sampleDatasets['traverse']!.data;
      final report = SurveyDataAnalyzer.analyze(raw);

      expect(report.kind, SurveyDatasetKind.traverseObs);
      expect(report.totalCount, 5);
      final j4 = report.records.firstWhere((r) => r.id == 'J4');
      expect(j4.verdict, DataVerdict.fail);
      final j5 = report.records.firstWhere((r) => r.id == 'J5');
      expect(j5.verdict, DataVerdict.fail);
    });
  });

  group('SurveyXlsxWorkbook 多 Sheet Excel 导出', () {
    test('生成合法 OOXML .xlsx 字节流且包含 3 个工作表与中文标题', () {
      final report = SurveyDataAnalyzer.analyze(SurveyDataAnalyzer.sampleDatasets['leveling4']!.data);
      final bytes = SurveyXlsxWorkbook.buildAnalysisXlsx(report);

      expect(bytes.length, greaterThan(1500));
      expect(bytes[0], 0x50); // P
      expect(bytes[1], 0x4B); // K
      expect(bytes[2], 0x03);
      expect(bytes[3], 0x04);

      final text = utf8.decode(bytes, allowMalformed: true);
      expect(text, contains('xl/workbook.xml'));
      expect(text, contains('xl/worksheets/sheet1.xml'));
      expect(text, contains('xl/worksheets/sheet2.xml'));
      expect(text, contains('xl/worksheets/sheet3.xml'));
      expect(text, contains('汇总与分析'));
      expect(text, contains('分组数据明细'));
      expect(text, contains('异常与超限清单'));
    });
  });

  group('SurveyLocalToolsRegistry & MCP 协议', () {
    test('本地 8 大确定性测绘工具均可正确计算并输出 JSON', () async {
      final inv = await SurveyLocalToolsRegistry.execute('calc_inverse', {
        'ax': 1000.0,
        'ay': 2000.0,
        'bx': 1030.0,
        'by': 2040.0,
      });
      expect(inv['ok'], isTrue);
      expect(inv['distance_m'], closeTo(50.0, 1e-6));

      final pol = await SurveyLocalToolsRegistry.execute('calc_polar', {
        'x': 1000.0,
        'y': 2000.0,
        'azimuth_deg': '0',
        'distance': 100.0,
      });
      expect(pol['ok'], isTrue);
      expect(pol['x_m'], closeTo(1100.0, 1e-6));

      final stk = await SurveyLocalToolsRegistry.execute('calc_stakeout', {
        'sx': 0.0,
        'sy': 0.0,
        'bx': 100.0,
        'by': 0.0,
        'tx': 0.0,
        'ty': 100.0,
      });
      expect(stk['ok'], isTrue);
      expect(stk['horizontal_angle_deg'], closeTo(90.0, 1e-6));
      expect(stk['distance_m'], closeTo(100.0, 1e-6));

      final gauss = await SurveyLocalToolsRegistry.execute('calc_gauss_project', {
        'lat_deg': 27.7256,
        'lon_deg': 106.9274,
        'zone_width': 3,
      });
      expect(gauss['ok'], isTrue);
      expect(gauss['zone'], 36);

      final area = await SurveyLocalToolsRegistry.execute('calc_polygon_area', {
        'points': [
          {'x': 0, 'y': 0},
          {'x': 0, 'y': 10},
          {'x': 10, 'y': 10},
          {'x': 10, 'y': 0},
        ],
      });
      expect(area['ok'], isTrue);
      expect(area['area_m2'], closeTo(100.0, 1e-6));

      final tmpDir = Directory.systemTemp.createTempSync('survey_gt_xlsx_test_');
      try {
        final outPath = '${tmpDir.path}${Platform.pathSeparator}report.xlsx';
        final exp = await SurveyLocalToolsRegistry.execute('export_analysis_xlsx', {
          'raw_text': SurveyDataAnalyzer.sampleDatasets['cass']!.data,
          'output_path': outPath,
        });
        expect(exp['ok'], isTrue);
        expect(File(outPath).existsSync(), isTrue);
        expect(File(outPath).lengthSync(), greaterThan(1500));
      } finally {
        tmpDir.deleteSync(recursive: true);
      }
    });

    test('标准 mcpServers JSON 解析与回写往返一致', () {
      const sampleJson = '''
{
  "mcpServers": {
    "remote-gis": {
      "url": "https://example.com/mcp",
      "headers": {"Authorization": "Bearer test-token"}
    },
    "survey-local": {
      "command": "sgt",
      "args": ["mcp-serve"]
    }
  }
}
''';
      final servers = McpServerConfig.parseStandardJson(sampleJson);
      expect(servers.length, 2);
      expect(servers[0].transport, McpTransportKind.http);
      expect(servers[0].url, 'https://example.com/mcp');
      expect(servers[1].transport, McpTransportKind.stdio);
      expect(servers[1].command, 'sgt');

      final encoded = McpServerConfig.encodeStandardJson(servers);
      final reparsed = McpServerConfig.parseStandardJson(encoded);
      expect(reparsed.length, 2);
      expect(reparsed[1].args, ['mcp-serve']);
    });

    test('SurveyMcpServer JSON-RPC 2.0 initialize / tools/list / tools/call 闭环', () async {
      final initResp = await SurveyMcpServer.handleRequest({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {},
      });
      expect(initResp, isNotNull);
      expect((initResp!['result'] as Map)['serverInfo']['name'], 'survey-gt-mcp');

      final listResp = await SurveyMcpServer.handleRequest({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/list',
        'params': {},
      });
      final tools = (listResp!['result'] as Map)['tools'] as List;
      expect(tools.length, SurveyLocalToolsRegistry.builtInTools.length);

      final callResp = await SurveyMcpServer.handleRequest({
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': {
          'name': 'calc_inverse',
          'arguments': {'ax': 0, 'ay': 0, 'bx': 3, 'by': 4},
        },
      });
      final content = ((callResp!['result'] as Map)['content'] as List).first as Map;
      final parsed = jsonDecode(content['text'] as String) as Map<String, dynamic>;
      expect(parsed['distance_m'], closeTo(5.0, 1e-6));
    });
  });
}
