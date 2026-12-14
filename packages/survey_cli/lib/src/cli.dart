import 'dart:convert';
import 'dart:io';

import 'package:survey_core/survey_core.dart';

const String kSurveyCliVersion = '1.5.0';

/// 运行 Survey GT CLI 主入口。
///
/// 遵循标准 CLI 约定：结构化数据与正常结果写入 [out]，诊断/错误/用法提示写入 [err]，
/// 返回 POSIX 退出码（0 成功、64 用法错误、1 执行失败）。
Future<int> runSurveyCli(
  List<String> args, {
  StringSink? out,
  StringSink? err,
  Future<String> Function()? readStdin,
  Map<String, String>? env,
}) async {
  final stdoutSink = out ?? stdout;
  final stderrSink = err ?? stderr;
  final environment = env ?? Platform.environment;

  if (args.isEmpty || args.first == '-h' || args.first == '--help' || args.first == 'help') {
    stdoutSink.writeln(_usage);
    return 0;
  }
  if (args.first == '-v' || args.first == '--version') {
    stdoutSink.writeln('Survey GT CLI (sgt) v$kSurveyCliVersion');
    return 0;
  }

  final cmd = args.first;
  final rest = args.sublist(1);

  try {
    switch (cmd) {
      case 'sample':
        return _cmdSample(rest, stdoutSink, stderrSink);
      case 'batch':
        return await _cmdBatch(rest, stdoutSink, stderrSink);
      case 'detect':
      case 'inspect':
      case 'filter':
      case 'analyze':
        return await _cmdAnalyze(cmd, rest, stdoutSink, stderrSink, readStdin);
      case 'calc':
        return await _cmdCalc(rest, stdoutSink, stderrSink);
      case 'ai':
        return await _cmdAi(rest, stdoutSink, stderrSink, environment);
      case 'mcp':
        return await _cmdMcp(rest, stdoutSink, stderrSink);
      case 'mcp-serve':
        await SurveyMcpServer.serveStdio();
        return 0;
      default:
        stderrSink.writeln('未知子命令: $cmd\n运行 `sgt --help` 查看可用命令。');
        return 64;
    }
  } catch (e) {
    stderrSink.writeln('执行失败: $e');
    return 1;
  }
}

class _ParsedArgs {
  const _ParsedArgs(this.flags, this.options, this.positionals);

  final Set<String> flags;
  final Map<String, String> options;
  final List<String> positionals;

  bool flag(String name) => flags.contains(name);
  String? opt(String name) => options[name];
}

_ParsedArgs _parseArgs(List<String> args, {Set<String> boolFlags = const {}}) {
  final flags = <String>{};
  final options = <String, String>{};
  final positionals = <String>[];

  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--') {
      positionals.addAll(args.sublist(i + 1));
      break;
    }
    if (a.startsWith('--')) {
      final eq = a.indexOf('=');
      if (eq > 0) {
        final key = a.substring(2, eq);
        options[key] = a.substring(eq + 1);
      } else {
        final key = a.substring(2);
        if (boolFlags.contains(key)) {
          flags.add(key);
        } else if (i + 1 < args.length && !args[i + 1].startsWith('--')) {
          options[key] = args[++i];
        } else {
          flags.add(key);
        }
      }
    } else if (a == '-h') {
      flags.add('help');
    } else {
      positionals.add(a);
    }
  }
  return _ParsedArgs(flags, options, positionals);
}

int _cmdSample(List<String> args, StringSink out, StringSink err) {
  if (args.isEmpty || args.first == '--list') {
    for (final entry in SurveyDataAnalyzer.sampleDatasets.entries) {
      out.writeln('${entry.key.padRight(12)} ${entry.value.title}');
    }
    return 0;
  }
  final key = args.first;
  final sample = SurveyDataAnalyzer.sampleDatasets[key];
  if (sample == null) {
    err.writeln('未找到样例 "$key"。可用样例：${SurveyDataAnalyzer.sampleDatasets.keys.join(', ')}');
    return 64;
  }
  out.writeln(sample.data);
  return 0;
}

Future<String> _loadInputText(
  String? pathOrDash,
  Future<String> Function()? readStdin,
) async {
  if (pathOrDash == null || pathOrDash == '-') {
    if (readStdin != null) return readStdin();
    return stdin.transform(utf8.decoder).join();
  }
  final sample = SurveyDataAnalyzer.sampleDatasets[pathOrDash];
  if (sample != null && !File(pathOrDash).existsSync()) {
    return sample.data;
  }
  final file = File(pathOrDash);
  if (!file.existsSync()) {
    throw FileSystemException('找不到输入文件', pathOrDash);
  }
  if (file.path.toLowerCase().endsWith('.sgt')) return StudioProject.decode(await file.readAsBytes()).text;
  if (file.path.toLowerCase().endsWith('.xlsx')) {
    final sheets = StudioWorkbook.read(await file.readAsBytes());
    if (sheets.length != 1) throw FormatException('Select a sheet with --sheet: ${sheets.keys.join(", ")}');
    return sheets.values.first;
  }
  return file.readAsString();
}

SurveyDatasetKind? _parseKind(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final k = raw.trim().toLowerCase();
  for (final v in SurveyDatasetKind.values) {
    if (v.name.toLowerCase() == k) return v;
  }
  return switch (k) {
    'leveling' || 'leveling4' || 'optical' => SurveyDatasetKind.levelingOptical,
    'electronic' || 'digital' => SurveyDatasetKind.levelingElectronic,
    'cass' || 'dat' => SurveyDatasetKind.cassDat,
    'settlement' => SurveyDatasetKind.settlementMonitor,
    'gnss' || 'nmea' || 'gga' => SurveyDatasetKind.gnssNmea,
    'traverse' => SurveyDatasetKind.traverseObs,
    'control' || 'points' => SurveyDatasetKind.controlPoints,
    _ => null,
  };
}

DataVerdict? _parseVerdict(String? raw) {
  if (raw == null || raw.trim().isEmpty || raw.toLowerCase() == 'all') return null;
  return switch (raw.trim().toLowerCase()) {
    'pass' || 'ok' || '合格' => DataVerdict.pass,
    'warn' || 'warning' || '预警' => DataVerdict.warn,
    'fail' || 'error' || '超限' => DataVerdict.fail,
    _ => throw ArgumentError.value(raw, 'status'),
  };
}

Future<StudioProject> _readProject(String target, String? sheet, Future<String> Function()? readStdin) async {
  if (sheet != null) {
    final text = StudioWorkbook.read(await File(target).readAsBytes(), sheet: sheet)[sheet];
    if (text == null) throw ArgumentError.value(sheet, 'sheet');
    return StudioProject(text, source: target);
  }
  if (target.toLowerCase().endsWith('.sgt')) return StudioProject.decode(await File(target).readAsBytes());
  return StudioProject(await _loadInputText(target, readStdin), source: target);
}

// A command-line override replaces only its corresponding saved project option.
(SurveyDataAnalysisReport, List<SurveyDataRecord>) _evaluate(StudioProject project, _ParsedArgs args) {
  String? opt(String k) => args.opt(k) ?? project.options[k];
  double? number(String k) {
    final raw = opt(k);
    if (raw == null || raw.isEmpty) return null;
    final value = double.parse(raw);
    if (!value.isFinite) throw ArgumentError.value(raw, k);
    return value;
  }

  final kind = _parseKind(opt('kind'));
  if ((opt('kind') ?? '').isNotEmpty && kind == null) throw const FormatException('Unknown kind');
  final report = SurveyDataAnalyzer.analyze(project.text,
      fileName: project.source,
      forceKind: kind,
      sightLimit: int.parse(args.opt('sight-limit') ?? project.options['limit'] ?? '5'),
      settlementLimit: number('settlement') ?? 30,
      rateLimit: number('rate') ?? 2);
  final spec = SurveyFilterSpec(
      verdict: _parseVerdict(opt('status')), group: opt('group'), query: opt('query') ?? '', minMetric: number('min'), maxMetric: number('max'));
  if (spec.minMetric != null && spec.maxMetric != null && spec.minMetric! > spec.maxMetric!) throw const FormatException('min > max');
  Set<int> ids(String name) => (project.options[name] ?? '').split(',').map(int.tryParse).whereType<int>().toSet();
  final scope = opt('scope') ?? 'all', sort = opt('order') ?? '';
  if (!const {'all', 'accepted', 'excluded', 'issues'}.contains(scope) || !const {'', 'id', 'group', 'asc', 'desc'}.contains(sort))
    throw const FormatException('Invalid scope or order');
  final selected = selectStudioRows(report.records, spec, sort: sort, scope: scope, accepted: ids('accepted'), excluded: ids('excluded'));
  return (report, selected);
}

Future<int> _cmdAnalyze(
  String cmd,
  List<String> args,
  StringSink out,
  StringSink err,
  Future<String> Function()? readStdin,
) async {
  final parsed = _parseArgs(args, boolFlags: const {'json', 'help', 'en', 'audit', 'formulas'});
  if (parsed.flag('help')) {
    out.writeln(
      '用法: sgt $cmd <文件路径|样例名|-> [--kind <类型>] [--status pass|warn|fail] '
      '[--group <分组>] [--query <关键词>] [--min <下限>] [--max <上限>] '
      '[--scope all|accepted|excluded|issues] [--order asc|desc|id|group] [--sheet NAME] [--export <out.xlsx>] [--json] [--sight-limit 3|5] [--audit] [--formulas] [--en]',
    );
    return 0;
  }

  final target = parsed.positionals.isNotEmpty ? parsed.positionals.first : '-';
  final project = await _readProject(target, parsed.opt('sheet'), readStdin);
  final (report, active) = _evaluate(project, parsed);

  final exportPath = parsed.opt('export');
  String? exportedFile;
  if (exportPath != null && exportPath.trim().isNotEmpty) {
    final bytes = SurveyXlsxWorkbook.buildAnalysisXlsx(
      report,
      selection: active,
      title: parsed.opt('title'),
      english: parsed.flag('en'),
      audit: parsed.flag('audit'),
      formulas: parsed.flag('formulas'),
    );
    if (!exportPath.toLowerCase().endsWith('.xlsx')) throw const FormatException('Expected .xlsx');
    final outFile = File(exportPath);
    outFile.parent.createSync(recursive: true);
    outFile.createSync(exclusive: true);
    outFile.writeAsBytesSync(bytes, flush: true);
    exportedFile = outFile.absolute.path;
  }

  if (parsed.flag('json')) {
    final payload = report.toJson(selection: active);
    if (exportedFile != null) {
      payload['exportedXlsx'] = exportedFile;
    }
    out.writeln(const JsonEncoder.withIndent('  ').convert(payload));
    return 0;
  }

  out.writeln('=== Survey GT 测量数据智能识别与国标判错 ===');
  out.writeln('识别类型: ${report.kind.zhLabel} (${report.kind.enLabel}) | 置信度 ${(report.confidence * 100).toStringAsFixed(0)}%');
  out.writeln('核验标准: ${report.standardRef}');
  out.writeln(
    '统计汇总: 总计 ${report.totalCount} | 合格 ${report.passCount} | '
    '预警 ${report.warnCount} | 超限 ${report.failCount} | 当前筛选 ${active.length} 条',
  );
  if (report.groupStats.isNotEmpty) {
    out.writeln(
      '自动分组: ${report.groupStats.map((g) => '${g.group}(${g.total}: 合格${g.passCount}/预警${g.warnCount}/超限${g.failCount})').join(' | ')}',
    );
  }
  if (report.summaryMetrics.isNotEmpty) {
    out.writeln('关键指标: ${report.summaryMetrics.entries.map((e) => '${e.key}=${e.value}').join('  ')}');
  }
  out.writeln('');
  for (final r in active) {
    final issueText = r.issues.isEmpty ? 'OK' : r.issues.join('；');
    out.writeln('[${r.verdict.zhLabel}] #${r.rowIndex} ${r.id} (组:${r.group}) -> $issueText');
  }
  if (report.insights.isNotEmpty) {
    out.writeln('');
    out.writeln('自动洞察:');
    for (final tip in report.insights) {
      out.writeln('  - $tip');
    }
  }
  if (exportedFile != null) {
    out.writeln('');
    out.writeln('已导出规范三表 Excel (.xlsx): $exportedFile');
  }
  return 0;
}

Future<int> _cmdCalc(List<String> args, StringSink out, StringSink err) async {
  if (args.isEmpty || args.first == '--help' || args.first == '-h') {
    out.writeln(
      '用法:\n'
      '  sgt calc inverse  --ax 1000 --ay 2000 --bx 1030 --by 2040 [--json]\n'
      '  sgt calc polar    --x 1000 --y 2000 --az 45.3000 --dist 100 [--json]\n'
      '  sgt calc stakeout --sx 0 --sy 0 --bx 100 --by 0 --tx 0 --ty 100 [--json]\n'
      '  sgt calc gauss    --lat 27.7256 --lon 106.9274 [--zone 3|6] [--json]\n'
      '  sgt calc leveling --start 50 --end 50 --diffs "0.1,0.2,-0.292" --kms "0.1,0.1,0.1" [--coeff 20] [--json]\n'
      '  sgt calc area     --points "0,0;0,10;10,10;10,0" [--json]',
    );
    return 0;
  }
  final op = args.first;
  final parsed = _parseArgs(args.sublist(1), boolFlags: const {'json'});

  double reqNum(String key) {
    final raw = parsed.opt(key);
    final v = raw == null ? null : double.tryParse(raw);
    if (v == null) throw ArgumentError('缺少或非法数值参数 --$key');
    return v;
  }

  Map<String, dynamic> result;
  switch (op) {
    case 'inverse':
      result = await SurveyLocalToolsRegistry.execute('calc_inverse', {
        'ax': reqNum('ax'),
        'ay': reqNum('ay'),
        'bx': reqNum('bx'),
        'by': reqNum('by'),
      });
    case 'polar':
      result = await SurveyLocalToolsRegistry.execute('calc_polar', {
        'x': reqNum('x'),
        'y': reqNum('y'),
        'azimuth_deg': parsed.opt('az') ?? parsed.opt('azimuth') ?? '0',
        'distance': reqNum('dist'),
      });
    case 'stakeout':
      result = await SurveyLocalToolsRegistry.execute('calc_stakeout', {
        'sx': reqNum('sx'),
        'sy': reqNum('sy'),
        'bx': reqNum('bx'),
        'by': reqNum('by'),
        'tx': reqNum('tx'),
        'ty': reqNum('ty'),
      });
    case 'gauss':
      result = await SurveyLocalToolsRegistry.execute('calc_gauss_project', {
        'lat_deg': reqNum('lat'),
        'lon_deg': reqNum('lon'),
        'zone_width': int.tryParse(parsed.opt('zone') ?? '3') ?? 3,
      });
    case 'leveling':
      final diffs = (parsed.opt('diffs') ?? '').split(',').map((e) => double.tryParse(e.trim())).whereType<double>().toList();
      final kms = (parsed.opt('kms') ?? '').split(',').map((e) => double.tryParse(e.trim())).whereType<double>().toList();
      result = await SurveyLocalToolsRegistry.execute('calc_leveling_route', {
        'start_elevation': reqNum('start'),
        'end_elevation': reqNum('end'),
        'differences_m': diffs,
        'distances_km': kms,
        'limit_coefficient': double.tryParse(parsed.opt('coeff') ?? '20') ?? 20.0,
      });
    case 'area':
      final pts = <Map<String, double>>[];
      for (final pair in (parsed.opt('points') ?? '').split(';')) {
        final xy = pair.trim().split(',');
        if (xy.length >= 2) {
          final x = double.tryParse(xy[0].trim());
          final y = double.tryParse(xy[1].trim());
          if (x != null && y != null) pts.add({'x': x, 'y': y});
        }
      }
      result = await SurveyLocalToolsRegistry.execute('calc_polygon_area', {'points': pts});
    default:
      err.writeln('不支持的计算类型: $op');
      return 64;
  }

  out.writeln(const JsonEncoder.withIndent('  ').convert(result));
  return result['ok'] == true ? 0 : 1;
}

Future<int> _cmdAi(
  List<String> args,
  StringSink out,
  StringSink err,
  Map<String, String> env,
) async {
  final parsed = _parseArgs(args, boolFlags: const {'ocr', 'json', 'help'});
  if (parsed.flag('help')) {
    out.writeln(
      '用法: sgt ai --prompt "<测绘计算或分析指令>" [--file <测量数据文件>] [--image <图片路径>] [--ocr]\n'
      '             [--provider gemini|openai] [--model gemini-2.5-flash] [--api-key <KEY>]\n'
      '             [--base-url <URL>] [--mcp-config <mcp.json>] [--json]\n'
      '环境变量: GEMINI_API_KEY / OPENAI_API_KEY',
    );
    return 0;
  }

  final providerStr = (parsed.opt('provider') ?? 'gemini').toLowerCase();
  final provider = providerStr == 'openai' ? AiProviderKind.openaiCompatible : AiProviderKind.gemini;
  final apiKey = parsed.opt('api-key') ??
      (provider == AiProviderKind.gemini ? (env['GEMINI_API_KEY'] ?? env['GOOGLE_API_KEY'] ?? '') : (env['OPENAI_API_KEY'] ?? ''));

  if (apiKey.trim().isEmpty && !const {'localhost', '127.0.0.1', '::1'}.contains(Uri.tryParse(parsed.opt('base-url') ?? '')?.host)) {
    err.writeln('未配置 API Key：请传 --api-key 或设置环境变量 GEMINI_API_KEY / OPENAI_API_KEY');
    return 64;
  }

  final config = AiProviderConfig(
    kind: provider,
    apiKey: apiKey.trim(),
    model: parsed.opt('model') ?? (provider == AiProviderKind.gemini ? 'gemini-2.5-flash' : 'gpt-4o-mini'),
    baseUrl: parsed.opt('base-url') ?? '',
  );

  List<McpServerConfig> mcpServers = const [];
  final mcpConfigPath = parsed.opt('mcp-config');
  if (mcpConfigPath != null && File(mcpConfigPath).existsSync()) {
    mcpServers = McpServerConfig.parseStandardJson(File(mcpConfigPath).readAsStringSync());
  }

  final extraMcpTools = <SurveyToolSpec>[];
  if (mcpServers.isNotEmpty) {
    final mgr = McpClientManager();
    for (final s in mcpServers.where((e) => e.enabled)) {
      final info = await mgr.inspectServer(s);
      if (info.ok) extraMcpTools.addAll(info.tools);
    }
  }

  final approved = (parsed.opt('allow-tools') ?? '').split(',').toSet();
  final client = SurveyAiClient(config: config, mcpServers: mcpServers, approveExternal: (name, _) async => approved.contains(name));

  final imagePath = parsed.opt('image');
  if (parsed.flag('ocr')) {
    if (imagePath == null || !File(imagePath).existsSync()) {
      err.writeln('--ocr 需要提供存在的 --image <图片路径>');
      return 64;
    }
    final bytes = File(imagePath).readAsBytesSync();
    final mime = _guessImageMime(imagePath);
    final ocrResp = await client.extractSurveyDataFromImage(
      imageBytes: bytes,
      mimeType: mime,
      hint: parsed.opt('prompt') ?? '',
    );
    if (!ocrResp.ok) {
      err.writeln('识图失败: ${ocrResp.error}');
      return 1;
    }
    out.writeln(ocrResp.extractedData ?? ocrResp.text);
    return 0;
  }

  final prompt = parsed.opt('prompt') ?? parsed.positionals.join(' ');
  String? datasetContext;
  final filePath = parsed.opt('file');
  if (filePath != null && File(filePath).existsSync()) {
    datasetContext = File(filePath).readAsStringSync();
  }
  if (prompt.trim().isEmpty) {
    err.writeln('请提供 --prompt "<问题或计算指令>"');
    return 64;
  }

  final resp = await client.chatWithTools(
    prompt: prompt,
    datasetContext: datasetContext,
    imageBytes: imagePath != null && File(imagePath).existsSync() ? File(imagePath).readAsBytesSync() : null,
    imageMimeType: imagePath != null ? _guessImageMime(imagePath) : 'image/png',
    extraMcpTools: extraMcpTools,
  );

  if (!resp.ok) {
    err.writeln('AI 调用失败: ${resp.error}');
    return 1;
  }

  if (parsed.flag('json')) {
    out.writeln(const JsonEncoder.withIndent('  ').convert({
      'text': resp.text,
      'traces': [
        for (final t in resp.traces)
          {
            'toolName': t.toolName,
            'source': t.source,
            'arguments': t.arguments,
            'result': t.resultJson,
            'ok': t.ok,
          },
      ],
    }));
    return 0;
  }

  if (resp.traces.isNotEmpty) {
    out.writeln('--- 工具调用留痕 (${resp.traces.length}) ---');
    for (final t in resp.traces) {
      out.writeln('[${t.source}] ${t.toolName}(${jsonEncode(t.arguments)}) -> ok=${t.ok}');
    }
    out.writeln('');
  }
  out.writeln(resp.text);
  return 0;
}

Future<int> _cmdMcp(List<String> args, StringSink out, StringSink err) async {
  if (args.isEmpty || args.first == '--help' || args.first == '-h') {
    out.writeln(
      '用法:\n'
      '  sgt mcp list --config <mcp.json>\n'
      '  sgt mcp call --config <mcp.json> --server <名称> --tool <工具名> [--args \'{}\']\n'
      '  sgt mcp-serve   (启动 Survey GT 内置 Stdio MCP Server)',
    );
    return 0;
  }
  final action = args.first;
  final parsed = _parseArgs(args.sublist(1));
  final cfgPath = parsed.opt('config');
  if (cfgPath == null || !File(cfgPath).existsSync()) {
    err.writeln('需要提供有效的 --config <mcp.json>');
    return 64;
  }
  final servers = McpServerConfig.parseStandardJson(File(cfgPath).readAsStringSync());
  final mgr = McpClientManager();

  if (action == 'list') {
    for (final s in servers) {
      final res = await mgr.inspectServer(s);
      out.writeln('[${s.name}] (${s.transport.name}) ok=${res.ok} - ${res.message}');
      for (final t in res.tools) {
        out.writeln('  - ${t.name}: ${t.description}');
      }
    }
    return 0;
  }

  if (action == 'call') {
    final serverName = parsed.opt('server');
    final toolName = parsed.opt('tool');
    if (serverName == null || toolName == null) {
      err.writeln('需要同时指定 --server 与 --tool');
      return 64;
    }
    McpServerConfig? server;
    for (final s in servers) {
      if (s.name == serverName) {
        server = s;
        break;
      }
    }
    if (server == null) {
      err.writeln('配置中未找到 MCP 服务: $serverName');
      return 64;
    }
    final rawArgs = parsed.opt('args') ?? '{}';
    final decoded = Map<String, dynamic>.from(jsonDecode(rawArgs) as Map);
    final res = await mgr.callTool(server, toolName, decoded);
    out.writeln(const JsonEncoder.withIndent('  ').convert(res));
    return res['ok'] == true ? 0 : 1;
  }

  err.writeln('未知 mcp 操作: $action（支持 list / call）');
  return 64;
}

String _guessImageMime(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.webp')) return 'image/webp';
  return 'image/png';
}

const String _usage = '''
Survey GT CLI (sgt) v$kSurveyCliVersion — 工程测量数据识别、筛选、判错、Excel导出、Gemini算绘与MCP工具

用法:
  sgt sample [leveling4|cass|settlement|gnss|traverse|--list]
      输出内置典型测量样例数据（含真实错漏，可直接管道接入 analyze）

  sgt batch <目录> --out <新目录> [--recursive] [--status pass|warn|fail] [--en]
  sgt inspect <文件|样例名|-> [--kind <类型>] [--json]
  sgt filter  <文件|样例名|-> [--status pass|warn|fail] [--group <分组>] [--query <关键词>] [--json]
  sgt analyze <文件|样例名|-> [--status ...] [--group ...] [--query ...] [--export <报表.xlsx>] [--json]
      自动识别测量格式、自动分组、按国标逐行判错，并支持一键导出规范三表 Excel (.xlsx)

  sgt calc <inverse|polar|stakeout|gauss|leveling|area> [参数...] [--json]
      调用 Survey GT 确定性测绘内核直接命令行算绘

  sgt ai --prompt "<指令>" [--file <数据>] [--image <手簿照片>] [--ocr]
         [--provider gemini|openai] [--model gemini-2.5-flash] [--mcp-config <mcp.json>]
      接入 Google Gemini 或 OpenAI 兼容大模型，支持识图 OCR + 自动调用本地/MCP 测绘工具

  sgt mcp list|call --config <mcp.json> [--server <名称>] [--tool <工具名>] [--args '{}']
      测试并调用用户自定义的外部 HTTP/Stdio MCP 服务

  sgt mcp-serve
      以标准 JSON-RPC 2.0 Stdio 模式启动 Survey GT 内置 MCP Server（暴露 8 项确定性测绘工具）
''';

Future<int> _cmdBatch(List<String> args, StringSink out, StringSink err) async {
  final p = _parseArgs(args, boolFlags: const {'recursive', 'en', 'audit', 'formulas'});
  final dest = p.opt('out');
  if (p.positionals.length != 1 || dest == null || dest.trim().isEmpty) return 64;
  final root = Directory(p.positionals.single).absolute;
  final folder = Directory(dest).absolute;
  if (await folder.exists()) throw FileSystemException('Use a new output directory', dest);
  final inputs = await root
      .list(recursive: p.flag('recursive'), followLinks: false)
      .where((f) => f is File && RegExp(r'\.(csv|dat|txt|log|nmea|tsv|xlsx|sgt)$', caseSensitive: false).hasMatch(f.path))
      .toList();
  inputs.sort((a, b) => a.path.compareTo(b.path));
  if (inputs.isEmpty) throw const FormatException('No supported files');
  await folder.create(recursive: true);
  var failed = 0;
  final manifest = <Map<String, Object?>>[];
  for (final entry in inputs.indexed) {
    final file = File(entry.$2.path);
    final source = file.uri.pathSegments.last;
    try {
      final bytesIn = source.toLowerCase().endsWith('.xlsx') ? await file.readAsBytes() : null;
      final sheets = bytesIn == null ? [''] : StudioWorkbook.sheetNames(bytesIn);
      if (sheets.isEmpty) throw const FormatException('Empty workbook');
      for (final part in sheets.indexed) {
        final sheet = part.$2;
        final name = '${entry.$1 + 1}_${part.$1 + 1}_$source.xlsx';
        final project = bytesIn == null
            ? await _readProject(file.path, null, null)
            : StudioProject(StudioWorkbook.read(bytesIn, sheet: sheet)[sheet] ?? '', source: source);
        if (project.text.trim().isEmpty) continue;
        final (report, selected) = _evaluate(project, p);
        final bytes = SurveyXlsxWorkbook.buildAnalysisXlsx(report,
            selection: selected, projectName: '$source $sheet', english: p.flag('en'), audit: p.flag('audit'), formulas: p.flag('formulas'));
        final output = File.fromUri(folder.uri.resolveUri(Uri(path: name)));
        await output.create(exclusive: true);
        await output.writeAsBytes(bytes, flush: true);
        manifest.add({
          'source': file.path,
          'sheet': sheet,
          'file': name,
          'kind': report.kind.name,
          'total': report.totalCount,
          'exported': selected.length,
          'findings': selected.where((r) => r.verdict != DataVerdict.pass).length
        });
      }
    } catch (e) {
      failed++;
      err.writeln('$source · $e');
      manifest.add({'source': file.path, 'error': '$e'});
    }
  }
  final result = const JsonEncoder.withIndent('  ').convert(manifest);
  await File.fromUri(folder.uri.resolve('manifest.json')).writeAsString(result, flush: true);
  out.writeln(result);
  return failed == 0 ? 0 : 1;
}
