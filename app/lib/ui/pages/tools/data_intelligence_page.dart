import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import '../../../export/export_service.dart';
import '../../../engine/rust_bridge.dart' show SurveyHybridEngine, DxfPointRecord;
import '../../../l10n/survey_strings.dart';
import '../../../platform/native_bridge_contract.dart';
import '../../../state/ai_mcp_store.dart';
import '../../../theme/tokens.dart';
import '../../page_scaffold.dart';
import '../../widgets/compact_controls.dart';
import '../../widgets/draft_mixin.dart';
import '../../widgets/page_actions.dart';
import '../../widgets/widgets.dart';

part 'studio_workspace.dart';
part 'studio_operations.dart';

class _ChatEntry {
  const _ChatEntry({
    required this.isUser,
    required this.text,
    this.traces = const <AiToolExecutionTrace>[],
    this.imageLabel,
    this.isError = false,
  });

  final bool isUser;
  final String text;
  final List<AiToolExecutionTrace> traces;
  final String? imageLabel;
  final bool isError;
}

/// 数据智能中心：集成测量数据自动识别、分组、多条件筛选、国标判错、规范三表 Excel 导出、
/// 多模态拍照识图（OCR）、Google Gemini / OpenAI 兼容模型算绘与 MCP 配置。
class DataIntelligencePage extends StatefulWidget {
  const DataIntelligencePage({super.key});

  @override
  State<DataIntelligencePage> createState() => _DataIntelligencePageState();
}

class _DataIntelligencePageState extends DraftFormState<DataIntelligencePage> {
  final _inputCtrl = TextEditingController();
  final _queryCtrl = TextEditingController();
  final _promptCtrl = TextEditingController();

  final _apiKeyCtrl = TextEditingController();
  final _baseUrlCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _mcpJsonCtrl = TextEditingController();

  int _tabIndex = 0; // 0=识别筛选判错, 1=Gemini算绘, 2=模型与MCP配置
  DataVerdict? _verdictFilter;
  String? _groupFilter;
  SurveyDatasetKind? _forceKind;

  bool _ocrBusy = false;
  bool _chatBusy = false;
  bool _testAiBusy = false;
  bool _probeMcpBusy = false;
  bool _obscureApiKey = true;

  AiProviderKind _editingProvider = AiProviderKind.gemini;
  Uint8List? _attachedImageBytes;
  String? _attachedImageName;
  String _attachedImageMime = 'image/png';

  final List<_ChatEntry> _messages = <_ChatEntry>[];
  final AiMcpStore _store = AiMcpStore.instance;

  @override
  String get draftPageId => 'data_hub';

  @override
  late final Map<String, TextEditingController> draftFields = {
    'input': _inputCtrl,
    'query': _queryCtrl,
  };

  @override
  void initState() {
    super.initState();
    _inputCtrl.addListener(_schedule);
    _queryCtrl.addListener(_applyFilters);
    _store.addListener(_onStoreUpdated);
    _store.ensureLoaded().then((_) {
      if (!mounted) return;
      _syncEditorsFromStore();
    });
    _syncEditorsFromStore();
  }

  @override
  void dispose() {
    _cancelAi();
    _store.removeListener(_onStoreUpdated);
    _debounce?.cancel();
    _snapTimer?.cancel();
    _inputCtrl.removeListener(_schedule);
    _queryCtrl.removeListener(_applyFilters);
    _minCtrl.dispose();
    _maxCtrl.dispose();
    _promptCtrl.dispose();
    _apiKeyCtrl.dispose();
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _mcpJsonCtrl.dispose();
    super.dispose();
  }

  void _onStoreUpdated() {
    if (!mounted) return;
    setState(() {});
  }

  void _syncEditorsFromStore() {
    final cfg = _store.aiConfig;
    _editingProvider = cfg.kind;
    if (_apiKeyCtrl.text != cfg.apiKey) _apiKeyCtrl.text = cfg.apiKey;
    if (_baseUrlCtrl.text != cfg.baseUrl) _baseUrlCtrl.text = cfg.baseUrl;
    if (_modelCtrl.text != cfg.model) _modelCtrl.text = cfg.model;
    if (_mcpJsonCtrl.text != _store.mcpJson) _mcpJsonCtrl.text = _store.mcpJson;
  }

  bool _isZh(BuildContext context) => SurveyStrings.of(context).languageCode == 'zh';

  String _l(BuildContext context, String zh, String en) => _isZh(context) ? zh : en;

  void _rebuild(VoidCallback body) => setState(body);
  Timer? _snapTimer;
  String _scopeId = 'data_hub';
  @override
  void onFormReady() {
    _scopeId = draftPageId;
  }

  void _snapshotLater() {
    _snapTimer?.cancel();
    if (!Platform.isAndroid && !Platform.isWindows || _inputCtrl.text.trim().isEmpty || _inputCtrl.text.length > 1500000) return;
    _snapTimer = Timer(const Duration(seconds: 3), () async {
      if (mounted) await _guard(() => _saveSnapshot());
    });
  }

  Timer? _debounce;
  int _revision = 0, _filterJob = 0, _limit = 5;
  bool _pending = false, _filtering = false, _allowNetwork = false;
  String _source = '', _original = '', _sort = '';
  final _findFocus = FocusNode();
  @override
  Iterable<FocusNode> get fieldFocusNodes => [_findFocus];
  final _minCtrl = TextEditingController(), _maxCtrl = TextEditingController();
  SurveyDataAnalysisReport _report = SurveyDataAnalyzer.analyze('');
  List<SurveyDataRecord> _visible = const [];
  int? _selected;
  final _accepted = <int>{}, _excluded = <int>{};
  String _scope = 'all';
  String? _lastInput;
  String? _analysisError;
  int _offset = 0;
  bool _showGrid = true;
  double _settlement = 30, _rate = 2;
  bool _showPlot = true;
  bool _codex = false;
  bool _shareData = false;
  bool _shareMasked = true;
  bool _enableExternal = false;
  double _panelWidth = 310;

  @override
  Map<String, String> get draftOptions => {
        'limit': '$_limit',
        'settlement': '$_settlement',
        'rate': '$_rate',
        'status': _verdictFilter?.name ?? '',
        'group': _groupFilter ?? '',
        'kind': _forceKind?.name ?? '',
        'min': _minCtrl.text,
        'max': _maxCtrl.text,
        'scope': _scope,
        'order': _sort,
        'source': _source,
        'accepted': _accepted.join(','),
        'excluded': _excluded.join(','),
        'original': _original
      };
  @override
  void restoreDraftOptions(Map<String, String> values) {
    _limit = values['limit'] == '3' ? 3 : 5;
    double positive(String key, double fallback) {
      final x = double.tryParse(values[key] ?? '');
      return x != null && x.isFinite && x > 0 ? x : fallback;
    }

    _settlement = positive('settlement', 30);
    _rate = positive('rate', 2);
    _source = values['source'] ?? '';
    _original = values['original'] ?? '';
    _groupFilter = (values['group'] ?? '').isEmpty ? null : values['group'];
    _verdictFilter = DataVerdict.values.where((e) => e.name == values['status']).firstOrNull;
    _forceKind = SurveyDatasetKind.values.where((e) => e.name == values['kind']).firstOrNull;
    _minCtrl.text = values['min'] ?? '';
    _maxCtrl.text = values['max'] ?? '';
    _sort = const {'id', 'group', 'asc', 'desc'}.contains(values['order']) ? values['order']! : '';
    _scope = const {'accepted', 'excluded', 'issues'}.contains(values['scope']) ? values['scope']! : 'all';
    for (final e in {'accepted': _accepted, 'excluded': _excluded}.entries) {
      e.value
        ..clear()
        ..addAll((values[e.key] ?? '').split(',').map(int.tryParse).whereType<int>());
    }
    _lastInput = null;
    scheduleMicrotask(() {
      if (mounted) _schedule();
    });
  }

  void _loadSample([String key = 'leveling4']) {
    final sample = SurveyDataAnalyzer.sampleDatasets[key]!;
    _replace(StudioProject(sample.data, source: key));
  }

  void _clear() {
    _snapTimer?.cancel();
    _scope = 'all';
    unawaited(clearDraft());
  }

  void _replace(StudioProject project) {
    restoreDraftOptions({...project.options, 'source': project.source, 'original': project.original});
    _inputCtrl.text = project.text;
    _queryCtrl.text = project.options['query'] ?? '';
    _schedule();
    saveDraftOptions();
  }

  // Legacy text-only imports can leave a lossy ZIP in a draft. Recover from the original file.
  bool get _legacyArchive=>_inputCtrl.text.startsWith('PK\x03\x04');

  void _schedule({bool force = false}) {
    final text = _inputCtrl.text;
    if (!force && _lastInput == text) return;
    if (_lastInput != null || force) _snapshotLater();
    _lastInput = text;
    _debounce?.cancel();
    final rev = ++_revision;
    _filterJob++;
    _selected = null;
    _filtering = false;
    _analysisError = null;
    if(_legacyArchive){
      _pending=false;
      _report=SurveyDataAnalyzer.analyze('');
      _visible=const [];
      if(mounted)setState((){});
      return;
    }
    final options = (text, _forceKind, _limit, _settlement, _rate);
    _pending = text.length > 4096;
    if (!_pending) {
      _report = _parseStudio(options);
      _applyFilters();
      return;
    }
    _visible = const [];
    _report = SurveyDataAnalyzer.analyze('');
    _debounce = Timer(const Duration(milliseconds: 220), () async {
      try {
        final report = await _parseStudioBackground(options);
        if (!mounted || _revision != rev) return;
        _pending = false;
        _report = report;
        _applyFilters();
      } catch (e) {
        if (mounted && _revision == rev) {
          setState(() {
            _pending = false;
            _analysisError = e.toString();
          });
        }
      }
    });
    if (mounted) setState(() {});
  }

  SurveyFilterSpec _currentFilter() => SurveyFilterSpec(
      verdict: _verdictFilter,
      group: _groupFilter,
      query: _queryCtrl.text,
      minMetric: double.tryParse(_minCtrl.text),
      maxMetric: double.tryParse(_maxCtrl.text));
  void _applyFilters() {
    final rev = ++_filterJob;
    _offset = 0;
    _selected = null;
    final input = (_report.records, _currentFilter(), _sort, _scope, Set<int>.of(_accepted), Set<int>.of(_excluded));
    if (_queryCtrl.text.trim().isEmpty &&
        _minCtrl.text.isEmpty &&
        _maxCtrl.text.isEmpty &&
        _verdictFilter == null &&
        _groupFilter == null &&
        _sort.isEmpty &&
        _scope == 'all') {
      _visible = _report.records;
      _filtering = false;
      if (mounted) setState(() {});
      return;
    }
    _filtering = input.$1.length > 4000;
    if (!_filtering) {
      _visible = _filterStudio(input);
    } else {
      _visible = const [];
      _backgroundFilter(input).then((rows) {
        if (!mounted || rev != _filterJob) return;
        setState(() {
          _filtering = false;
          _visible = rows;
        });
      }, onError: (Object error) {
        if (mounted && rev == _filterJob) {
          setState(() {
            _filtering = false;
            _analysisError = error.toString();
          });
        }
      });
    }
    if (mounted) setState(() {});
  }

  void _filterChange(VoidCallback change) {
    change();
    _snapshotLater();
    _applyFilters();
    saveDraftOptions();
  }

  SheetTable _buildExportTable() {
    final report = _report;
    final active = _visible;
    if (active.isEmpty) return const SheetTable(title: 'Survey GT', rows: []);
    final isZh = _isZh(context);
    final title = isZh ? '测量数据智能分析_${report.kind.zhLabel}' : 'Survey_Data_Analysis_${report.kind.name}';
    return SheetTable(
      title: title,
      toolId: 'data_hub',
      rows: <List<String>>[
        <String>[
          isZh ? '行号' : 'Row',
          isZh ? '点号/测站' : 'ID',
          isZh ? '自动分组' : 'Group',
          isZh ? '判定' : 'Verdict',
          for (final c in report.columns)
            if (!_ids.contains(c)) isZh ? c : StudioText.english(c),
          isZh ? '问题诊断' : 'Issues',
        ],
        for (final r in active)
          <String>[
            '${r.rowIndex}',
            r.id,
            isZh ? r.group : StudioText.english(r.group, raw: true),
            isZh ? r.verdict.zhLabel : r.verdict.enLabel,
            for (final c in report.columns)
              if (!_ids.contains(c)) c == '解状态' && !isZh ? StudioText.english(r.values[c] ?? '-') : r.values[c] ?? '-',
            r.issues.isEmpty ? 'OK' : _reason(r, isZh),
          ],
      ],
      notes: <String>[
        '${isZh ? '识别类型' : 'Detected'}: ${isZh ? report.kind.zhLabel : report.kind.enLabel}',
        '${isZh ? '核验规范' : 'Standard'}: ${isZh ? report.standardRef : StudioText.english(report.standardRef)}',
        if (isZh) ...report.insights,
      ],
      xlsxBuilder: () => SurveyXlsxWorkbook.buildAnalysisXlsx(
        report,
        selection: active,
        english: !isZh,
        title: title,
      ),
    );
  }

  Future<void> _attachChatImage() async {
    final doc = await NativeFilesBridge.pickDocument(
      filterLabel: 'PNG / JPG / WebP',
      extensions: const ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (!mounted || doc == null) return;
    setState(() {
      _attachedImageBytes = doc.bytes;
      _attachedImageName = doc.name;
      _attachedImageMime = _mimeFromName(doc.name);
    });
  }

  SurveyAiClient? _activeClient;
  Process? _activeCodex;
  int _requestId = 0;
  void _cancelAi() {
    _requestId++;
    _activeClient?.cancel();
    _activeClient = null;
    _activeCodex?.kill();
    _activeCodex = null;
  }

  void _stopChat() {
    _cancelAi();
    if (_chatBusy) setState(() => _chatBusy = false);
  }

  Future<void> _sendPrompt([String? preset]) async {
    final text = (preset ?? _promptCtrl.text).trim();
    if (text.isEmpty || _chatBusy) return;
    if (!_codex && !_store.aiConfig.isConfigured) {
      SurveyToast.info(
        context,
        _l(context, '请先在「模型与 MCP 配置」中填入 API Key', 'Please configure your API key in Models & MCP first'),
      );
      setState(() => _tabIndex = 2);
      return;
    }

    if (_codex && _attachedImageBytes != null) {
      SurveyToast.info(context, _l(context, '请先使用识图提取', 'Run OCR first'));
      return;
    }
    final selection = _shareData ? _visible : const <SurveyDataRecord>[];
    final dataset = _contextText(selection, _shareMasked);
    final sharing = _shareData
        ? '${_l(context, '筛选范围', 'Filtered')} ${math.min(selection.length, 200)} / ${selection.length} · ${_shareMasked ? _l(context, '仅状态和主数值', 'Status & metric') : _l(context, '原始行', 'Raw rows')}'
        : _l(context, '不附加记录', 'No records');
    if (!await _authorize('$sharing\n${_attachedImageName ?? ""}\n$text', preview: dataset, target: _codex ? 'Codex CLI' : null) || !mounted) return;
    final id = ++_requestId;
    final imgBytes = _attachedImageBytes;
    final imgName = _attachedImageName;
    final imgMime = _attachedImageMime;

    setState(() {
      _chatBusy = true;
      _promptCtrl.clear();
      _attachedImageBytes = null;
      _attachedImageName = null;
      _messages.add(_ChatEntry(isUser: true, text: text, imageLabel: imgName));
    });

    try {
      final client = _activeClient = SurveyAiClient(config: _store.aiConfig, mcpServers: _store.mcpServers, approveExternal: _approveTool);
      final resp = _codex
          ? await _codexRun(text, dataset, (p) {
              if (id != _requestId) {
                p.kill();
              } else {
                _activeCodex = p;
              }
            })
          : await client.chatWithTools(
              prompt: text,
              datasetContext: dataset,
              imageBytes: imgBytes,
              imageMimeType: imgMime,
              extraMcpTools: _enableExternal ? _store.discoveredMcpTools : const [],
            );
      if (!mounted || id != _requestId) return;
      setState(() {
        _messages.add(_ChatEntry(
          isUser: false,
          text: resp.ok ? resp.text : (resp.error ?? 'Error'),
          traces: resp.traces,
          isError: !resp.ok,
        ));
      });
    } catch (e) {
      if (mounted && id == _requestId) SurveyToast.error(context, _l(context, '请求失败', 'Request failed'));
    } finally {
      if (mounted && id == _requestId) {
        _activeClient = null;
        _activeCodex = null;
        setState(() => _chatBusy = false);
      }
    }
  }

  Future<bool> _saveAiConfig() async {
    final next = AiProviderConfig(
      kind: _editingProvider,
      apiKey: _apiKeyCtrl.text.trim(),
      baseUrl: _baseUrlCtrl.text.trim(),
      model: _modelCtrl.text.trim(),
    );
    try {
      await _store.saveAiConfig(next);
    } catch (_) {
      if (mounted) SurveyToast.error(context, _l(context, '系统加密存储不可用', 'Secure storage unavailable'));
      return false;
    }
    if (!mounted) return false;
    SurveyToast.success(context, _l(context, '模型配置已保存至本机', 'Model configuration saved locally'));
    return true;
  }

  Future<void> _testAiConnection() async {
    if (!await _saveAiConfig() || !mounted || !await _authorize(_l(context, '测试连接', 'Test connection')) || !mounted) return;
    setState(() => _testAiBusy = true);
    try {
      final res = await SurveyAiClient(config: _store.aiConfig).testConnection();
      if (!mounted) return;
      if (res.ok) {
        SurveyToast.success(context, res.message);
      } else {
        SurveyToast.error(context, res.message);
      }
    } finally {
      if (mounted) setState(() => _testAiBusy = false);
    }
  }

  Future<void> _saveAndProbeMcp() async {
    final saved = await _store.saveMcpJson(_mcpJsonCtrl.text);
    if (!mounted) return;
    if (!saved.ok) {
      SurveyToast.error(context, saved.message);
      return;
    }
    if (!await _authorize('MCP · ${_store.mcpServers.where((s) => s.enabled).map((s) => s.name).join(", ")}') || !mounted) return;
    setState(() => _probeMcpBusy = true);
    try {
      final res = await _store.probeEnabledMcpServers();
      if (!mounted) return;
      if (res.ok) {
        SurveyToast.success(context, res.message);
      } else {
        SurveyToast.info(context, res.message);
      }
    } finally {
      if (mounted) setState(() => _probeMcpBusy = false);
    }
  }

  String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/png';
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final active = _visible;
    return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): _saveProject,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => _findFocus.requestFocus(),
          const SingleActivator(LogicalKeyboardKey.keyL, control: true, shift: true): _filters,
          const SingleActivator(LogicalKeyboardKey.f2): () {
            final record = _visible.where((r) => r.rowIndex == _selected).firstOrNull;
            if (record != null) _editRow(record);
          },
        },
        child: Focus(
            autofocus: true,
            child: DetailScaffold(
              maxWidth: 1420,
              title: '数据智能中心',
              subtitle: _source,
              toolbar: PageActions(
                pageId: draftPageId,
                onImport: _importDataFile,
                buildTable: _buildExportTable,
                onLoadSample: () => _loadSample('leveling4'),
                onClear: _clear,
              ),
              children: [
                SurveySegmentedControl<int>(
                  selected: <int>{_tabIndex},
                  segments: [
                    ButtonSegment<int>(value: 0, label: Text(_l(context, '识别·筛选·判错', 'Inspect & Filter'))),
                    ButtonSegment<int>(value: 1, label: Text(_l(context, 'Gemini 智能算绘', 'Gemini AI Calc'))),
                    ButtonSegment<int>(value: 2, label: Text(_l(context, '模型与 MCP 配置', 'Models & MCP'))),
                  ],
                  onSelectionChanged: (s) => setState(() => _tabIndex = s.first),
                ),
                const SizedBox(height: Insets.m),
                if (_tabIndex == 0) _workspace(report, active),
                if (_tabIndex == 1) _buildAiChatTab(context, report),
                if (_tabIndex == 2) _buildConfigTab(context),
              ],
            )));
  }

  Widget _buildAiChatTab(BuildContext context, SurveyDataAnalysisReport report) {
    final cs = Theme.of(context).colorScheme;
    final quickPrompts = <(String, String)>[
      ('核验当前数据中哪些点超限并给返工建议', 'Audit errors in current data and suggest rework'),
      ('帮我用本地引擎算 A(1000,2000) 到 B(1030,2040) 的坐标反算', 'Compute inverse from A(1000,2000) to B(1030,2040)'),
      ('帮我将纬度 27.7256、经度 106.9274 做 CGCS2000 3°带高斯投影', 'Gauss project lat 27.7256 lon 106.9274 (3-deg zone)'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.smart_toy_outlined, size: 18, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _codex
                          ? 'Codex CLI'
                          : _store.aiConfig.isConfigured
                              ? '${_store.aiConfig.kind.name.toUpperCase()} · ${_store.aiConfig.effectiveModel} (${_l(context, '已挂载 ${SurveyLocalToolsRegistry.builtInTools.length - 1} 本地 + ${_enableExternal ? _store.discoveredMcpTools.length : 0} MCP 工具', '${SurveyLocalToolsRegistry.builtInTools.length - 1} local + ${_enableExternal ? _store.discoveredMcpTools.length : 0} MCP tools')})'
                              : _l(context, '尚未配置大模型 API Key（点击右侧配置）', 'Model API key not configured yet'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _tabIndex = 2),
                    child: Text(_l(context, '去配置', 'Configure')),
                  ),
                ],
              ),
              const SizedBox(height: Insets.s),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (Platform.isWindows)
                    FilterChip(label: const Text('Codex CLI'), selected: _codex, onSelected: _chatBusy ? null : (v) => setState(() => _codex = v)),
                  FilterChip(
                      label: Text(_l(context, '附加筛选结果', 'Attach filtered rows')),
                      selected: _shareData,
                      onSelected: (v) => setState(() => _shareData = v)),
                  if (_shareData)
                    FilterChip(
                        label: Text(_l(context, '仅状态与主数值', 'Status & metric only')),
                        selected: _shareMasked,
                        onSelected: (v) => setState(() => _shareMasked = v)),
                  for (final p in quickPrompts)
                    ActionChip(
                      label: Text(_l(context, p.$1, p.$2)),
                      onPressed: _chatBusy ? null : () => _sendPrompt(_l(context, p.$1, p.$2)),
                    ),
                ],
              ),
              const SizedBox(height: Insets.m),
              for (final msg in _messages) _buildChatBubble(context, msg),
              const SizedBox(height: Insets.s),
              if (_attachedImageName != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.image_outlined, size: 16),
                      const SizedBox(width: 6),
                      Expanded(child: Text(_attachedImageName!, overflow: TextOverflow.ellipsis)),
                      IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () => setState(() {
                          _attachedImageBytes = null;
                          _attachedImageName = null;
                        }),
                      ),
                    ],
                  ),
                ),
              Row(
                children: [
                  IconButton.filledTonal(
                    onPressed: _chatBusy ? null : _attachChatImage,
                    icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                    tooltip: _l(context, '附加手簿/仪器截图', 'Attach image'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _promptCtrl,
                      decoration: InputDecoration(
                        hintText: _l(context, '输入测量任务', 'Enter a survey task'),
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _sendPrompt(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_chatBusy)
                    IconButton(tooltip: _l(context, '停止', 'Stop'), onPressed: _stopChat, icon: const Icon(Icons.stop_circle_outlined))
                  else
                    FilledButton.icon(
                      onPressed: () => _sendPrompt(),
                      icon: const Icon(Icons.send_rounded, size: 16),
                      label: Text(_l(context, '发送', 'Send')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildChatBubble(BuildContext context, _ChatEntry entry) {
    final cs = Theme.of(context).colorScheme;
    final bg = entry.isUser
        ? cs.primaryContainer.withValues(alpha: 0.45)
        : (entry.isError ? cs.errorContainer.withValues(alpha: 0.4) : cs.surfaceContainerHighest.withValues(alpha: 0.55));
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            entry.isUser ? _l(context, '你', 'You') : 'Survey GT AI',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          if (entry.imageLabel != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('[IMG] ${entry.imageLabel}', style: Theme.of(context).textTheme.labelSmall),
            ),
          const SizedBox(height: 4),
          SelectableText(entry.text, style: Theme.of(context).textTheme.bodyMedium),
          if (entry.traces.isNotEmpty) ...[
            const SizedBox(height: 8),
            CollapsibleDetailCard(
              title: _l(context, '确定性工具调用留痕（${entry.traces.length} 次）', 'Tool Execution Traces (${entry.traces.length})'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final t in entry.traces)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        '[${t.source}] ${t.toolName}(${jsonEncode(t.arguments)})\n=> ${jsonEncode(t.resultJson)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildConfigTab(BuildContext context) {
    const cliQuickStart = 'survey_gt_cli.exe analyze leveling4 --status fail --export report.xlsx\n'
        'survey_gt_cli.exe calc inverse --ax 1000 --ay 2000 --bx 1030 --by 2040\n'
        'survey_gt_cli.exe mcp-serve';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile.adaptive(
            title: Text(_l(context, '本次会话允许联网', 'Allow network this session')),
            value: _allowNetwork,
            onChanged: (v) {
              if (!v) _stopChat();
              setState(() {
                _allowNetwork = v;
                if (!v) _enableExternal = false;
              });
            }),
        if (_allowNetwork)
          SwitchListTile.adaptive(
              title: Text(_l(context, '逐次批准外部 MCP 调用', 'Review each external MCP call')),
              value: _enableExternal,
              onChanged: (v) => setState(() => _enableExternal = v)),
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _l(context, '大模型 API 配置（仅存本机）', 'LLM API Configuration (Local Only)'),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: Insets.s),
              SurveySegmentedControl<AiProviderKind>(
                selected: <AiProviderKind>{_editingProvider},
                segments: [
                  const ButtonSegment<AiProviderKind>(value: AiProviderKind.gemini, label: Text('Google Gemini')),
                  ButtonSegment<AiProviderKind>(
                    value: AiProviderKind.openaiCompatible,
                    label: Text(_l(context, 'OpenAI 兼容', 'OpenAI Compat')),
                  ),
                ],
                onSelectionChanged: (s) => setState(() {
                  final v = s.first;
                  _editingProvider = v;
                  if (_modelCtrl.text.trim().isEmpty) {
                    _modelCtrl.text = v.defaultModel;
                  }
                }),
              ),
              const SizedBox(height: Insets.s),
              TextField(
                controller: _apiKeyCtrl,
                obscureText: _obscureApiKey,
                decoration: InputDecoration(
                  labelText: 'API Key',
                  hintText: _editingProvider == AiProviderKind.gemini ? 'AIza...' : 'sk-...',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    icon: Icon(_obscureApiKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
                    onPressed: () => setState(() => _obscureApiKey = !_obscureApiKey),
                  ),
                ),
              ),
              const SizedBox(height: Insets.s),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _modelCtrl,
                      decoration: InputDecoration(
                        labelText: _l(context, '模型名称', 'Model'),
                        hintText: _editingProvider.defaultModel,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: Insets.s),
                  Expanded(
                    child: TextField(
                      controller: _baseUrlCtrl,
                      decoration: InputDecoration(
                        labelText: 'Base URL (${_l(context, '选填', 'Optional')})',
                        hintText: _editingProvider.defaultBaseUrl,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Insets.s),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _saveAiConfig,
                    icon: const Icon(Icons.save_outlined, size: 16),
                    label: Text(_l(context, '保存模型配置', 'Save Model')),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _testAiBusy ? null : _testAiConnection,
                    icon: _testAiBusy
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.wifi_tethering_rounded, size: 16),
                    label: Text(_l(context, '测试连通', 'Test Connection')),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: Insets.m),
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _l(context, 'MCP 服务器配置（标准 mcpServers JSON）', 'MCP Servers (Standard mcpServers JSON)'),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: Insets.s),
              TextField(
                controller: _mcpJsonCtrl,
                minLines: 5,
                maxLines: 10,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: Insets.s),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _probeMcpBusy ? null : _saveAndProbeMcp,
                    icon: _probeMcpBusy
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.hub_outlined, size: 16),
                    label: Text(_l(context, '保存并探测 MCP 工具', 'Save & Probe MCP')),
                  ),
                ],
              ),
              if (_store.mcpStatusMessage.isNotEmpty) ...[
                const SizedBox(height: Insets.s),
                Text(_store.mcpStatusMessage, style: Theme.of(context).textTheme.bodySmall),
              ],
            ],
          ),
        ),
        const SizedBox(height: Insets.m),
        SurfaceCard(
          padding: const EdgeInsets.all(Insets.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _l(context, 'CLI 命令行与内置 MCP Server', 'CLI & Built-in MCP Server'),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(const ClipboardData(text: cliQuickStart));
                      SurveyToast.success(context, _l(context, '已复制 CLI 命令', 'Copied CLI commands'));
                    },
                    icon: const Icon(Icons.copy_all_outlined, size: 16),
                    label: Text(_l(context, '复制', 'Copy')),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SelectableText(
                cliQuickStart,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
