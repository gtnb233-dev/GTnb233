import 'dart:math' as math;
import 'package:csv/csv.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, MissingPluginException, PlatformException;

import '../../engine/rust_bridge.dart';
import '../../app_info.dart';
import '../../l10n/survey_strings.dart';
import '../../platform/native_bridge_contract.dart';
import '../../state/control_points.dart';
import '../../state/drafts.dart';
import '../../state/live_plot_controller.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'haptics.dart';
import 'live_plot.dart';
import 'outline_symbol.dart';
import 'overlays.dart';

const workspacePointsKey = '_workspace_points';

Map<String, PlotPoint> readWorkspacePoints(DraftStore? store) {
  return {
    for (final entry
        in (store?.read(workspacePointsKey) ?? const <String, String>{})
            .entries)
      if (parseWorkspaceCoordinates(entry.value) case final xy?)
        entry.key:
            PlotPoint(x: xy.$1, y: xy.$2, label: entry.key, draggable: false),
  };
}

(double, double)? parseWorkspaceCoordinates(String value) {
  final parts = value.trim().split(RegExp(r'[,，\s]+'));
  if (parts.length != 2) return null;
  final x = double.tryParse(parts[0]);
  final y = double.tryParse(parts[1]);
  return x != null && y != null && x.isFinite && y.isFinite ? (x, y) : null;
}

Map<String, PlotPoint> decodeWorkspacePoints(String source, bool dxf) {
  final result = <String, PlotPoint>{};
  void add(String id, double x, double y) {
    if (id.isEmpty || !x.isFinite || !y.isFinite || result.containsKey(id)) {
      throw const FormatException();
    }
    result[id] = PlotPoint(x: x, y: y, label: id, draggable: false);
  }

  if (dxf) {
    void vertex(double east, double north) =>
        add('DXF-${result.length + 1}', north, east);
    for (final entity in SurveyHybridEngine.instance.parseDxfEntities(source)) {
      switch (entity) {
        case DxfPointRecord(:final x, :final y):
          vertex(x, y);
        case DxfLineRecord(:final x1, :final y1, :final x2, :final y2):
          vertex(x1, y1);
          vertex(x2, y2);
        case DxfLwPolylineRecord(:final vertices):
          for (final (east, north) in vertices) {
            vertex(east, north);
          }
      }
    }
  } else {
    final content = source.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n');
    final rows = const CsvToListConverter(shouldParseNumbers: false, eol: '\n')
        .convert(content);
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i].map((v) => v.toString().trim()).toList();
      if (row.every((v) => v.isEmpty)) continue;
      if (i == 0 &&
          row.length > 2 &&
          ['x', 'n', 'northing'].contains(row[1].toLowerCase())) {
        continue;
      }
      if (row.length < 3) throw const FormatException();
      final x = double.tryParse(row[1]);
      final y = double.tryParse(row[2]);
      if (x == null || y == null) throw const FormatException();
      add(row[0], x, y);
    }
  }
  if (result.isEmpty) throw const FormatException();
  return result;
}

class WorkspacePointPlot extends StatefulWidget {
  const WorkspacePointPlot({super.key, required this.points, this.selected});
  final List<PlotPoint> points;
  final String? selected;

  @override
  State<WorkspacePointPlot> createState() => _WorkspacePointPlotState();
}

class _WorkspacePointPlotState extends State<WorkspacePointPlot> {
  int? _index;

  @override
  void initState() {
    super.initState();
    final index = widget.points.indexWhere((p) => p.label == widget.selected);
    if (index >= 0) _index = index;
  }

  @override
  Widget build(BuildContext context) {
    final i = _index;
    final point = i == null ? null : widget.points[i];
    final digits = context
            .dependOnInheritedWidgetOfExactType<SettingsScope>()
            ?.notifier
            ?.coordDigits ??
        3;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LivePlot(
          points: widget.points,
          height: math.min(MediaQuery.sizeOf(context).height * .42, 380),
          selectedIndex: i,
          surveyNorthUp: true,
          exportTitle: kAppName,
          onTap: (p) => setState(() => _index = widget.points.indexOf(p)),
        ),
        if (point != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '${point.label}   ${context.tr('X(北)')} ${point.x.toStringAsFixed(digits)}   ${context.tr('Y(东)')} ${point.y.toStringAsFixed(digits)}',
              style: monoNumber(context, size: 14),
            ),
          )
        else
          const LocalText('点选坐标图上的点查看读数'),
      ],
    );
  }
}

/// Reusable global LivePlot panel wired to [LivePlotScope.of(context)].
///
/// Used both in the wide-screen right split pane and the modal LivePlot view.
class WorkspaceLivePlotPanel extends StatefulWidget {
  const WorkspaceLivePlotPanel({
    super.key,
    this.selectedLabel,
    this.coordinate,
    this.height,
    this.expandCanvas = false,
    this.embedded = false,
    this.selectedIndex,
    this.onSelectedIndexChanged,
    this.onClose,
  });

  final String? selectedLabel;
  final (double, double)? coordinate;
  final double? height;
  final bool expandCanvas;
  final bool embedded;
  final int? selectedIndex;
  final ValueChanged<int?>? onSelectedIndexChanged;
  final VoidCallback? onClose;

  @override
  State<WorkspaceLivePlotPanel> createState() => _WorkspaceLivePlotPanelState();
}

class _WorkspaceLivePlotPanelState extends State<WorkspaceLivePlotPanel> {
  int? _selectedIndex;
  bool _bootstrapped = false;
  bool _importing = false;
  LivePlotSnapshot? _lastSnapshot;

  bool get _isControlled => widget.onSelectedIndexChanged != null;

  int? get _effectiveSelectedIndex =>
      _isControlled ? widget.selectedIndex : _selectedIndex;

  void _setSelectedIndex(int? index) {
    if (_isControlled) {
      widget.onSelectedIndexChanged!(index);
      return;
    }
    if (mounted) {
      setState(() => _selectedIndex = index);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = LivePlotScope.of(context);
    if (!_bootstrapped) {
      _bootstrapped = true;
      if (controller.current == null || controller.current!.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _ensureNonEmpty(controller);
        });
      }
    }
  }

  void _ensureNonEmpty(LivePlotController controller) {
    if (controller.current != null && !controller.current!.isEmpty) return;
    if (controller.loadLatestAvailable(
      preferredKind: LivePlotSourceKind.activeDraft,
      allowFallback: false,
    )) {
      return;
    }
    final draftPoints = readWorkspacePoints(DraftScope.maybeRead(context));
    if (draftPoints.isNotEmpty) {
      controller.updateSnapshot(
        _snapshotFromPlotPoints(
          context,
          draftPoints.values.toList(),
          sourceKind: LivePlotSourceKind.activeDraft,
          sourceToolId: 'workspace_points',
          sourceLabel: context.tr('当前草稿'),
          title: context.tr('工作区点位'),
        ),
        sourceKind: LivePlotSourceKind.activeDraft,
      );
      return;
    }
    final cpStore = ControlPointScope.maybeRead(context);
    if (cpStore != null && cpStore.points.isNotEmpty) {
      controller.updateSnapshot(
        _snapshotFromControlPoints(context, cpStore.points),
        sourceKind: LivePlotSourceKind.controlPoints,
      );
      return;
    }
    if (controller.loadLatestAvailable()) {
      return;
    }
    controller.updateSnapshot(
      _buildSampleSnapshot(context),
      sourceKind: LivePlotSourceKind.sample,
    );
  }

  LivePlotSnapshot _snapshotFromPlotPoints(
    BuildContext context,
    List<PlotPoint> points, {
    required LivePlotSourceKind sourceKind,
    required String sourceToolId,
    required String sourceLabel,
    required String title,
  }) {
    return LivePlotSnapshot(
      title: title,
      sourceToolId: sourceToolId,
      sourceLabel: sourceLabel,
      sourceKind: sourceKind,
      points: [
        for (final p in points)
          LivePlotPointData(
            x: p.x,
            y: p.y,
            label: p.label,
            color: p.color,
            emphasis: p.emphasis,
            draggable: p.draggable,
          ),
      ],
      surveyNorthUp: true,
      unit: 'm',
    );
  }

  LivePlotSnapshot _snapshotFromControlPoints(
    BuildContext context,
    List<ControlPoint> points,
  ) {
    return LivePlotSnapshot(
      title: context.tr('控制点库'),
      sourceToolId: 'control_points',
      sourceLabel: context.tr('控制点库'),
      sourceKind: LivePlotSourceKind.controlPoints,
      points: [
        for (final p in points)
          LivePlotPointData(
            x: p.x,
            y: p.y,
            label: p.name,
            emphasis: true,
            draggable: false,
          ),
      ],
      surveyNorthUp: true,
      unit: 'm',
    );
  }

  LivePlotSnapshot _buildSampleSnapshot(BuildContext context) {
    const pA = LivePlotPointData(
      x: 1000.000,
      y: 2000.000,
      label: 'A',
      emphasis: true,
      draggable: false,
    );
    const pB = LivePlotPointData(
      x: 1120.450,
      y: 2085.320,
      label: 'B',
      emphasis: true,
      draggable: false,
    );
    const pC = LivePlotPointData(
      x: 1065.180,
      y: 2210.640,
      label: 'C',
      emphasis: true,
      draggable: false,
    );
    const pP = LivePlotPointData(
      x: 985.720,
      y: 2138.900,
      label: 'P',
      draggable: false,
    );
    return LivePlotSnapshot(
      title: context.tr('示例控制网'),
      sourceToolId: 'sample',
      sourceLabel: context.tr('示例'),
      sourceKind: LivePlotSourceKind.sample,
      points: const [pA, pB, pC, pP],
      lines: const [
        LivePlotLineData(from: pA, to: pB, label: '147.61 m'),
        LivePlotLineData(from: pB, to: pC, label: '136.96 m'),
        LivePlotLineData(from: pC, to: pP, label: '106.99 m'),
        LivePlotLineData(from: pP, to: pA, label: '139.63 m', dashed: true),
      ],
      polygons: const [
        LivePlotPolygonData(points: [pA, pB, pC, pP]),
      ],
      surveyNorthUp: true,
      unit: 'm',
    );
  }

  Future<void> _switchToActiveDraft(LivePlotController controller) async {
    if (controller.loadLatestAvailable(
      preferredKind: LivePlotSourceKind.activeDraft,
      allowFallback: false,
    )) {
      _setSelectedIndex(null);
      return;
    }
    final draftPoints = readWorkspacePoints(DraftScope.maybeRead(context));
    if (draftPoints.isNotEmpty) {
      controller.updateSnapshot(
        _snapshotFromPlotPoints(
          context,
          draftPoints.values.toList(),
          sourceKind: LivePlotSourceKind.activeDraft,
          sourceToolId: 'workspace_points',
          sourceLabel: context.tr('当前草稿'),
          title: context.tr('工作区点位'),
        ),
        sourceKind: LivePlotSourceKind.activeDraft,
      );
      _setSelectedIndex(null);
      return;
    }
    SurveyToast.info(context, '暂无当前草稿绘图数据');
  }

  void _switchToControlPoints(LivePlotController controller) {
    final cpStore = ControlPointScope.maybeRead(context);
    if (cpStore != null && cpStore.points.isNotEmpty) {
      controller.updateSnapshot(
        _snapshotFromControlPoints(context, cpStore.points),
        sourceKind: LivePlotSourceKind.controlPoints,
      );
      _setSelectedIndex(null);
      return;
    }
    if (controller.loadLatestAvailable(
      preferredKind: LivePlotSourceKind.controlPoints,
      allowFallback: false,
    )) {
      _setSelectedIndex(null);
      return;
    }
    SurveyToast.info(context, '控制点库暂无点位');
  }

  Future<void> _importDxfOrCsv(LivePlotController controller) async {
    if (_importing) return;
    _importing = true;
    String? docName;
    try {
      final doc = await NativeFilesBridge.pickDocument(
        extensions: const ['dxf', 'csv', 'dat', 'txt'],
      );
      if (doc == null || !mounted) return;
      docName = doc.name;
      final lowerName = doc.name.toLowerCase();
      final isDxf = lowerName.endsWith('.dxf');
      final sourceLabel = isDxf
          ? 'DXF'
          : (lowerName.endsWith('.dat')
              ? 'DAT'
              : (lowerName.endsWith('.txt') ? 'TXT' : 'CSV'));
      final decoded = decodeWorkspacePoints(doc.text, isDxf);
      if (!mounted) return;
      final store = DraftScope.maybeRead(context);
      if (store != null) {
        final previous = store.read(workspacePointsKey);
        try {
          store.putAll(workspacePointsKey, {
            for (final p in decoded.values) p.label: '${p.x},${p.y}',
          });
          await store.flushPage(workspacePointsKey);
        } catch (error, stack) {
          store.putAll(workspacePointsKey, previous);
          FlutterError.reportError(FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'Survey GT workspace_points',
            context: ErrorDescription('persisting imported points $docName'),
          ));
          if (mounted) {
            SurveyToast.error(context, '点位已解析，但写入本地存储失败');
          }
          return;
        }
      }
      if (!mounted) return;
      controller.updateSnapshot(
        _snapshotFromPlotPoints(
          context,
          decoded.values.toList(),
          sourceKind: LivePlotSourceKind.importedFile,
          sourceToolId: 'import',
          sourceLabel: sourceLabel,
          title: context.tr('导入点位'),
        ),
        sourceKind: LivePlotSourceKind.importedFile,
      );
      _setSelectedIndex(null);
      SurveyToast.success(
        context,
        context.tr('已导入 {count} 个点', {'count': decoded.length}),
      );
    } on FormatException catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Survey GT workspace_points',
        context: ErrorDescription('parsing imported file $docName'),
      ));
      if (mounted) {
        SurveyToast.show(
          context,
          '无法导入，请检查 DXF / CSV / DAT / TXT 文件格式',
          tone: ToastTone.warning,
        );
      }
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Survey GT workspace_points',
        context: ErrorDescription('importing file $docName'),
      ));
      if (mounted) {
        SurveyToast.error(context, '导入点位失败，请重试');
      }
    } finally {
      _importing = false;
    }
  }

  void _loadSample(LivePlotController controller) {
    controller.updateSnapshot(
      _buildSampleSnapshot(context),
      sourceKind: LivePlotSourceKind.sample,
    );
    _setSelectedIndex(null);
  }

  PlotPoint _toPlotPoint(LivePlotPointData p) => PlotPoint(
        x: p.x,
        y: p.y,
        label: p.label,
        color: p.color,
        emphasis: p.emphasis,
        draggable: p.draggable,
      );

  @override
  Widget build(BuildContext context) {
    final controller = LivePlotScope.of(context);
    final digits = context
            .dependOnInheritedWidgetOfExactType<SettingsScope>()
            ?.notifier
            ?.coordDigits ??
        3;
    final scheme = Theme.of(context).colorScheme;
    final snapshot =
        (controller.current != null && !controller.current!.isEmpty)
            ? controller.current!
            : _buildSampleSnapshot(context);
    if (!identical(_lastSnapshot, snapshot)) {
      _lastSnapshot = snapshot;
      if (!_isControlled) {
        _selectedIndex = null;
      }
    }

    final plotPoints = <PlotPoint>[
      for (final p in snapshot.points) _toPlotPoint(p),
    ];

    int? activeIndex = _effectiveSelectedIndex;
    if (widget.coordinate != null) {
      var id = 'X/Y';
      while (plotPoints.any((p) => p.label == id)) {
        id += '′';
      }
      plotPoints.add(
        PlotPoint(
          x: widget.coordinate!.$1,
          y: widget.coordinate!.$2,
          label: id,
          emphasis: true,
          draggable: false,
        ),
      );
      activeIndex ??= plotPoints.length - 1;
    } else if (activeIndex == null && widget.selectedLabel != null) {
      final idx = plotPoints.indexWhere((p) => p.label == widget.selectedLabel);
      if (idx >= 0) activeIndex = idx;
    }

    if (activeIndex != null &&
        (activeIndex < 0 || activeIndex >= plotPoints.length)) {
      activeIndex = null;
    }
    final inspected = activeIndex == null ? null : plotPoints[activeIndex];

    final plotWidget = LivePlot(
      points: plotPoints,
      lines: [
        for (final l in snapshot.lines)
          PlotLine(
            from: _toPlotPoint(l.from),
            to: _toPlotPoint(l.to),
            label: l.label,
            color: l.color,
            dashed: l.dashed,
          ),
      ],
      polygons: [
        for (final pg in snapshot.polygons)
          PlotPolygon(
            points: [for (final p in pg.points) _toPlotPoint(p)],
            fillColor: pg.fillColor,
            strokeColor: pg.strokeColor,
            strokeWidth: pg.strokeWidth,
          ),
      ],
      arcs: [
        for (final a in snapshot.arcs)
          PlotArc(
            centerX: a.centerX,
            centerY: a.centerY,
            startRad: a.startRad,
            sweepRad: a.sweepRad,
            radiusPx: a.radiusPx,
            label: a.label,
            color: a.color,
          ),
      ],
      arrows: [
        for (final a in snapshot.arrows)
          PlotArrow(
            from: _toPlotPoint(a.from),
            to: _toPlotPoint(a.to),
            color: a.color,
            label: a.label,
            dashed: a.dashed,
          ),
      ],
      paths: [
        for (final path in snapshot.paths)
          PlotPath(
            points: [for (final p in path.points) _toPlotPoint(p)],
            color: path.color,
            strokeWidth: path.strokeWidth,
            dashed: path.dashed,
            label: path.label,
          ),
      ],
      labels: [
        for (final lbl in snapshot.labels)
          PlotLabel(
            x: lbl.x,
            y: lbl.y,
            text: lbl.text,
            color: lbl.color,
          ),
      ],
      height: widget.height ??
          math.min(MediaQuery.sizeOf(context).height * .44, 400),
      selectedIndex: activeIndex,
      surveyNorthUp: snapshot.surveyNorthUp,
      interactiveViewport: true,
      showGrid: true,
      showNorth: true,
      showScaleBar: true,
      showToolbar: true,
      unit: snapshot.unit,
      exportTitle: snapshot.title.isEmpty ? kAppName : snapshot.title,
      onTap: (p) {
        SurveyHaptics.selection(context);
        final idx = plotPoints.indexOf(p);
        _setSelectedIndex(idx >= 0 ? idx : null);
      },
    );

    if (widget.embedded) {
      final lineColor = Theme.of(context).colorScheme.outlineVariant;
      Widget compactSourceBtn({
        required String label,
        required bool selected,
        required VoidCallback onTap,
      }) {
        return InkWell(
          borderRadius: BorderRadius.circular(5),
          onTap: () {
            SurveyHaptics.selection(context);
            onTap();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: selected
                  ? scheme.onSurface.withValues(alpha: 0.10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              context.tr(label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  compactSourceBtn(
                    label: '当前草稿',
                    selected:
                        controller.sourceKind == LivePlotSourceKind.activeDraft,
                    onTap: () => _switchToActiveDraft(controller),
                  ),
                  const SizedBox(width: 4),
                  compactSourceBtn(
                    label: '控制点库',
                    selected: controller.sourceKind ==
                        LivePlotSourceKind.controlPoints,
                    onTap: () => _switchToControlPoints(controller),
                  ),
                  const SizedBox(width: 4),
                  compactSourceBtn(
                    label: '导入',
                    selected: controller.sourceKind ==
                        LivePlotSourceKind.importedFile,
                    onTap: () => _importDxfOrCsv(controller),
                  ),
                  const SizedBox(width: 4),
                  compactSourceBtn(
                    label: '示例',
                    selected:
                        controller.sourceKind == LivePlotSourceKind.sample,
                    onTap: () => _loadSample(controller),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: lineColor),
          plotWidget,
          Divider(height: 1, thickness: 1, color: lineColor),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: inspected != null
                ? Text(
                    '${inspected.label}  ${context.tr('X(北)')} ${inspected.x.toStringAsFixed(digits)}  ${context.tr('Y(东)')} ${inspected.y.toStringAsFixed(digits)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: monoNumber(context, size: 12),
                  )
                : Text(
                    context.tr('点选坐标图上的点查看读数'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: widget.expandCanvas ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${snapshot.title} · ${snapshot.sourceLabel}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ),
            if (widget.onClose != null)
              IconButton(
                tooltip: context.tr('关闭'),
                icon: const OutlineSymbol(Icons.close, size: 18),
                onPressed: widget.onClose,
              ),
          ],
        ),
        const SizedBox(height: Insets.xs),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: const LocalText('当前草稿'),
                selected:
                    controller.sourceKind == LivePlotSourceKind.activeDraft,
                onSelected: (_) {
                  SurveyHaptics.selection(context);
                  _switchToActiveDraft(controller);
                },
              ),
              const SizedBox(width: Insets.xs),
              ChoiceChip(
                label: const LocalText('控制点库'),
                selected:
                    controller.sourceKind == LivePlotSourceKind.controlPoints,
                onSelected: (_) {
                  SurveyHaptics.selection(context);
                  _switchToControlPoints(controller);
                },
              ),
              const SizedBox(width: Insets.xs),
              ActionChip(
                avatar:
                    const OutlineSymbol(Icons.file_upload_outlined, size: 16),
                label: const LocalText('导入 DXF / CSV'),
                onPressed: () {
                  SurveyHaptics.selection(context);
                  _importDxfOrCsv(controller);
                },
              ),
              const SizedBox(width: Insets.xs),
              ActionChip(
                avatar:
                    const OutlineSymbol(Icons.auto_graph_outlined, size: 16),
                label: const LocalText('加载示例'),
                onPressed: () {
                  SurveyHaptics.selection(context);
                  _loadSample(controller);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: Insets.s),
        if (widget.expandCanvas) Expanded(child: plotWidget) else plotWidget,
        Padding(
          padding: const EdgeInsets.only(top: Insets.s),
          child: inspected != null
              ? Text(
                  '${inspected.label}   ${context.tr('X(北)')} ${inspected.x.toStringAsFixed(digits)}   ${context.tr('Y(东)')} ${inspected.y.toStringAsFixed(digits)}',
                  textAlign: TextAlign.center,
                  style: monoNumber(context, size: 13.5),
                )
              : const Center(child: LocalText('点选坐标图上的点查看读数')),
        ),
      ],
    );
  }
}

/// 反重力贴边无大边框右侧手风琴侧边栏：
/// 内部仅以 1px 细横线分隔「实时坐标图」「点位坐标明细」「控制点库速查」三个可折叠分区。
class WorkspaceAccordionSidebar extends StatefulWidget {
  const WorkspaceAccordionSidebar({
    super.key,
    this.onClose,
    this.onOpenControlPoints,
  });

  final VoidCallback? onClose;
  final VoidCallback? onOpenControlPoints;

  @override
  State<WorkspaceAccordionSidebar> createState() =>
      _WorkspaceAccordionSidebarState();
}

class _WorkspaceAccordionSidebarState extends State<WorkspaceAccordionSidebar> {
  bool _plotOpen = true;
  bool _pointsOpen = true;
  bool _controlPointsOpen = false;
  int? _selectedPointIndex;
  Object? _lastSnapshotIdentity;
  final _cpQueryCtrl = TextEditingController();
  String _cpQuery = '';

  @override
  void dispose() {
    _cpQueryCtrl.dispose();
    super.dispose();
  }

  Future<void> _copyPoint(
    BuildContext context, {
    required String name,
    required double x,
    required double y,
    double? h,
    required int digits,
  }) async {
    final text = h == null
        ? '$name  X=${x.toStringAsFixed(digits)}  Y=${y.toStringAsFixed(digits)}'
        : '$name  X=${x.toStringAsFixed(digits)}  Y=${y.toStringAsFixed(digits)}  H=${h.toStringAsFixed(digits)}';
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!context.mounted) return;
      SurveyHaptics.light(context);
      SurveyToast.info(
        context,
        context.tr('已复制 {name} 坐标', {'name': name}),
      );
    } on PlatformException catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Survey GT workspace_points',
        context: ErrorDescription('copying coordinates for point $name'),
      ));
      if (!context.mounted) return;
      SurveyToast.error(context, '复制坐标失败，剪贴板正被其他程序占用');
    } on MissingPluginException catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Survey GT workspace_points',
        context: ErrorDescription('clipboard unavailable for point $name'),
      ));
      if (!context.mounted) return;
      SurveyToast.error(context, '当前环境不支持复制到剪贴板');
    }
  }

  Widget _accordionSection({
    required BuildContext context,
    required Key sectionKey,
    required Key toggleKey,
    required String title,
    required String badge,
    required bool open,
    required VoidCallback onToggle,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return KeyedSubtree(
      key: sectionKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: toggleKey,
            onTap: () {
              SurveyHaptics.selection(context);
              onToggle();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            context.tr(title),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        if (badge.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 96),
                            child: Text(
                              badge,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0.0,
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    curve: Motion.ease,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          ClipRect(
            child: AnimatedSize(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              curve: Motion.ease,
              alignment: Alignment.topCenter,
              child: open ? child : const SizedBox(width: double.infinity),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final line = Color(dark ? 0xFF2B2C30 : 0xFFDADCE1);
    final bg = theme.scaffoldBackgroundColor;
    final livePlot = LivePlotScope.of(context);
    final cpStore = ControlPointScope.maybeOf(context);
    final digits = SettingsScope.maybeOf(context)?.coordDigits ?? 3;
    final snapshot = livePlot.current;
    final snapshotIdentity = snapshot == null
        ? null
        : (snapshot.sourceToolId, snapshot.sourceKind, snapshot.title);
    if (_lastSnapshotIdentity != snapshotIdentity) {
      _lastSnapshotIdentity = snapshotIdentity;
      _selectedPointIndex = null;
    }
    final points = snapshot?.points ?? const <LivePlotPointData>[];
    final clampedIndex = (_selectedPointIndex != null &&
            _selectedPointIndex! >= 0 &&
            _selectedPointIndex! < points.length)
        ? _selectedPointIndex
        : null;

    final allControlPoints = cpStore?.points ?? const <ControlPoint>[];
    final q = _cpQuery.trim().toLowerCase();
    final filteredCp = q.isEmpty
        ? allControlPoints
        : allControlPoints
            .where(
              (p) =>
                  p.name.toLowerCase().contains(q) ||
                  p.note.toLowerCase().contains(q),
            )
            .toList(growable: false);

    return ColoredBox(
      color: bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 贴边紧凑顶栏，无大边框，仅底部分隔细线
          SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsets.only(left: 12, right: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.tr('实时坐标图与速查'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      key: const ValueKey('accordion-sidebar-close'),
                      tooltip: context.tr('收起右侧边栏'),
                      onPressed: () {
                        SurveyHaptics.selection(context);
                        widget.onClose!();
                      },
                      icon: const OutlineSymbol(Icons.close, size: 15),
                      style: IconButton.styleFrom(
                        fixedSize: const Size(28, 28),
                        minimumSize: const Size(28, 28),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: line),
          Expanded(
            child: ListView(
              primary: false,
              padding: EdgeInsets.zero,
              children: [
                _accordionSection(
                  context: context,
                  sectionKey: const ValueKey('accordion-section-plot'),
                  toggleKey: const ValueKey('accordion-toggle-plot'),
                  title: '实时坐标图',
                  badge: snapshot?.sourceLabel ?? '',
                  open: _plotOpen,
                  onToggle: () => setState(() => _plotOpen = !_plotOpen),
                  child: WorkspaceLivePlotPanel(
                    embedded: true,
                    height: 212,
                    selectedIndex: clampedIndex,
                    onSelectedIndexChanged: (idx) =>
                        setState(() => _selectedPointIndex = idx),
                  ),
                ),
                Divider(height: 1, thickness: 1, color: line),
                _accordionSection(
                  context: context,
                  sectionKey: const ValueKey('accordion-section-points'),
                  toggleKey: const ValueKey('accordion-toggle-points'),
                  title: '点位坐标明细',
                  badge: '${points.length}',
                  open: _pointsOpen,
                  onToggle: () => setState(() => _pointsOpen = !_pointsOpen),
                  child: points.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 14,
                          ),
                          child: Text(
                            context.tr('暂无点位数据'),
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Divider(height: 1, thickness: 1, color: line),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 56,
                                    child: Text(
                                      context.tr('点号'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      context.tr('X(北)'),
                                      textAlign: TextAlign.right,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      context.tr('Y(东)'),
                                      textAlign: TextAlign.right,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Divider(height: 1, thickness: 1, color: line),
                            for (var i = 0; i < points.length; i++) ...[
                              InkWell(
                                key: ValueKey('accordion-point-row-$i'),
                                onTap: () {
                                  setState(() => _selectedPointIndex = i);
                                  _copyPoint(
                                    context,
                                    name: points[i].label,
                                    x: points[i].x,
                                    y: points[i].y,
                                    digits: digits,
                                  );
                                },
                                child: Container(
                                  color: clampedIndex == i
                                      ? scheme.primary.withValues(alpha: 0.12)
                                      : Colors.transparent,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 56,
                                        child: Text(
                                          points[i].label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontFamily: kSurveyMono,
                                            fontWeight: clampedIndex == i
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                            color: clampedIndex == i
                                                ? scheme.primary
                                                : scheme.onSurface,
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Text(
                                          points[i].x.toStringAsFixed(digits),
                                          textAlign: TextAlign.right,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: monoNumber(context, size: 12)
                                              .copyWith(
                                            color: clampedIndex == i
                                                ? scheme.primary
                                                : scheme.onSurface,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          points[i].y.toStringAsFixed(digits),
                                          textAlign: TextAlign.right,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: monoNumber(context, size: 12)
                                              .copyWith(
                                            color: clampedIndex == i
                                                ? scheme.primary
                                                : scheme.onSurface,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (i + 1 < points.length)
                                Divider(
                                  height: 1,
                                  thickness: 1,
                                  color: line.withValues(alpha: 0.55),
                                ),
                            ],
                          ],
                        ),
                ),
                Divider(height: 1, thickness: 1, color: line),
                _accordionSection(
                  context: context,
                  sectionKey:
                      const ValueKey('accordion-section-control-points'),
                  toggleKey: const ValueKey('accordion-toggle-control-points'),
                  title: '控制点库速查',
                  badge: '${allControlPoints.length}',
                  open: _controlPointsOpen,
                  onToggle: () =>
                      setState(() => _controlPointsOpen = !_controlPointsOpen),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(height: 1, thickness: 1, color: line),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                        child: TextField(
                          key: const ValueKey('accordion-cp-search'),
                          controller: _cpQueryCtrl,
                          onChanged: (v) => setState(() => _cpQuery = v),
                          style: const TextStyle(fontSize: 12),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            hintText: context.tr('筛选点号或备注'),
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              size: 15,
                            ),
                            prefixIconConstraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 30,
                            ),
                            suffixIcon: _cpQuery.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: context.tr('清空'),
                                    onPressed: () {
                                      _cpQueryCtrl.clear();
                                      setState(() => _cpQuery = '');
                                    },
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 14,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      if (filteredCp.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                          child: Text(
                            context.tr('暂无匹配控制点'),
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      else ...[
                        Divider(height: 1, thickness: 1, color: line),
                        for (var i = 0; i < filteredCp.length; i++) ...[
                          InkWell(
                            key: ValueKey(
                              'accordion-cp-row-${filteredCp[i].id}-$i',
                            ),
                            onTap: () => _copyPoint(
                              context,
                              name: filteredCp[i].name,
                              x: filteredCp[i].x,
                              y: filteredCp[i].y,
                              h: filteredCp[i].h,
                              digits: digits,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                filteredCp[i].name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: scheme.onSurface,
                                                ),
                                              ),
                                            ),
                                            if (filteredCp[i].h != null) ...[
                                              const SizedBox(width: 6),
                                              Text(
                                                'H ${filteredCp[i].h!.toStringAsFixed(digits)}',
                                                style: monoNumber(
                                                  context,
                                                  size: 11.5,
                                                ).copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${filteredCp[i].x.toStringAsFixed(digits)}, ${filteredCp[i].y.toStringAsFixed(digits)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: monoNumber(
                                            context,
                                            size: 11.5,
                                          ).copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    context.tr('复制'),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (i + 1 < filteredCp.length)
                            Divider(
                              height: 1,
                              thickness: 1,
                              color: line.withValues(alpha: 0.55),
                            ),
                        ],
                      ],
                      if (widget.onOpenControlPoints != null) ...[
                        Divider(height: 1, thickness: 1, color: line),
                        InkWell(
                          onTap: widget.onOpenControlPoints,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.location_on_outlined,
                                  size: 14,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    context.tr('控制点库'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
