import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_core/survey_core.dart';

class LocalVault {
  static const channel = MethodChannel('survey/files');
  static Future<String> seal(String data) async {
    final bytes = await channel.invokeMethod<Uint8List>('protectConfig', utf8.encode(data));
    if (bytes == null) throw StateError('Local vault unavailable');
    return 'vault1.${base64Encode(bytes)}';
  }

  static Future<String?> read(SharedPreferences prefs, String key) async {
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return null;
    if (!raw.startsWith('vault1.')) {
      if (!await prefs.setString(key, await seal(raw))) throw StateError('Migration failed');
      return raw;
    }
    return utf8.decode((await channel.invokeMethod<Uint8List>('unprotectConfig', base64Decode(raw.substring(7))))!);
  }
}

class AiMcpStore extends ChangeNotifier {
  AiMcpStore._();

  static final AiMcpStore instance = AiMcpStore._();

  static const String _kAiConfigKey = 'survey_gt.ai_provider_config.v1';
  static const String _kMcpJsonKey = 'survey_gt.mcp_servers_json.v1';

  static const String defaultMcpJsonTemplate = '''{
  "mcpServers": {
    "survey-gt-local": {
      "command": "survey_gt_cli.exe",
      "args": ["mcp-serve"],
      "enabled": false
    }
  }
}''';

  bool _loaded = false;
  AiProviderConfig _aiConfig = const AiProviderConfig();
  String _mcpJson = defaultMcpJsonTemplate;
  List<McpServerConfig> _mcpServers = const <McpServerConfig>[];
  List<SurveyToolSpec> _discoveredMcpTools = const <SurveyToolSpec>[];
  String _mcpStatusMessage = '';

  bool get loaded => _loaded;
  AiProviderConfig get aiConfig => _aiConfig;
  String get mcpJson => _mcpJson;
  List<McpServerConfig> get mcpServers => _mcpServers;
  List<SurveyToolSpec> get discoveredMcpTools => _discoveredMcpTools;
  String get mcpStatusMessage => _mcpStatusMessage;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawAi = await LocalVault.read(prefs, _kAiConfigKey);
      if (rawAi != null && rawAi.trim().isNotEmpty) {
        final decoded = jsonDecode(rawAi);
        if (decoded is Map) {
          _aiConfig = AiProviderConfig.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
      final rawMcp = await LocalVault.read(prefs, _kMcpJsonKey);
      if (rawMcp != null && rawMcp.trim().isNotEmpty) {
        _mcpJson = rawMcp;
      }
      _mcpServers = _safeParseMcp(_mcpJson);
    } catch (_) {
      _mcpStatusMessage = 'Local vault unavailable';
    }
    notifyListeners();
  }

  Future<void> saveAiConfig(AiProviderConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_kAiConfigKey, await LocalVault.seal(jsonEncode(config.toJson())))) throw StateError('Save failed');
    _aiConfig = config;
    notifyListeners();
  }

  Future<({bool ok, String message})> saveMcpJson(String rawJson) async {
    try {
      final parsed = McpServerConfig.parseStandardJson(rawJson);
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_kMcpJsonKey, await LocalVault.seal(rawJson))) throw StateError('Save failed');
      _mcpJson = rawJson;
      _mcpServers = parsed;
      _mcpStatusMessage = '';
      notifyListeners();
      return (ok: true, message: '已保存 ${parsed.length} 个 MCP 服务配置');
    } catch (e) {
      return (ok: false, message: 'MCP JSON 格式错误：$e');
    }
  }

  Future<({bool ok, String message, List<SurveyToolSpec> tools})> probeEnabledMcpServers() async {
    final enabled = _mcpServers.where((s) => s.enabled).toList();
    if (enabled.isEmpty) {
      _discoveredMcpTools = const <SurveyToolSpec>[];
      _mcpStatusMessage = '当前无已启用的外部 MCP 服务（内置 8 项本地测绘工具随时可用）';
      notifyListeners();
      return (ok: true, message: _mcpStatusMessage, tools: _discoveredMcpTools);
    }

    final mgr = McpClientManager();
    final found = <SurveyToolSpec>[];
    final logs = <String>[];
    var anyOk = false;
    for (final server in enabled) {
      final res = await mgr.inspectServer(server);
      if (res.ok) {
        anyOk = true;
        found.addAll(res.tools);
      }
      logs.add('${server.name}: ${res.message}');
    }
    _discoveredMcpTools = found;
    _mcpStatusMessage = logs.join(' | ');
    notifyListeners();
    return (ok: anyOk, message: _mcpStatusMessage, tools: found);
  }

  static List<McpServerConfig> _safeParseMcp(String raw) {
    try {
      return McpServerConfig.parseStandardJson(raw);
    } catch (_) {
      return const <McpServerConfig>[];
    }
  }
}
