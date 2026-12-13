import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../state/control_points.dart';
import '../../state/recent_results.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'input_focus_traversal.dart';
import 'inputs.dart';
import 'overlays.dart';
import 'workspace_popover.dart';

/// 剪贴板坐标单行解析结果。
@immutable
class PastedCoordinate {
  const PastedCoordinate({
    this.name,
    required this.x,
    required this.y,
    this.h,
    this.swappedFromCass = false,
  });

  final String? name;
  final String x;
  final String y;
  final String? h;
  final bool swappedFromCass;
}

/// 解析用户直接粘贴进 X/Y 输入框的整行坐标字符串。
///
/// 支持格式：
/// - `X, Y` / `X Y` / `X\tY`（两数直接拆分为 X、Y）
/// - `点号, X, Y[, H]`（点号后接 2~3 个数字）
/// - 南方 CASS `点号,编码,东Y,北X[,H]`（第 1 列点号、第 2 列空或非数字编码、后接东 Y 北 X，自动转为北 X 东 Y）
PastedCoordinate? parsePastedCoordinate(String raw) {
  final line = raw.trim().split(RegExp(r'\r?\n')).first.trim();
  if (line.isEmpty) return null;

  // 1) 南方 CASS 逗号格式：`点号,编码,东Y,北X[,H]`
  if (line.contains(',') || line.contains('，')) {
    final rawCols = line.split(RegExp(r'[,，]')).map((e) => e.trim()).toList();
    if (rawCols.length >= 4 &&
        double.tryParse(rawCols[0]) == null &&
        (rawCols[1].isEmpty || double.tryParse(rawCols[1]) == null) &&
        double.tryParse(rawCols[2]) != null &&
        double.tryParse(rawCols[3]) != null) {
      return PastedCoordinate(
        name: rawCols[0].isEmpty ? null : rawCols[0],
        x: rawCols[3],
        y: rawCols[2],
        h: rawCols.length >= 5 && double.tryParse(rawCols[4]) != null
            ? rawCols[4]
            : null,
        swappedFromCass: true,
      );
    }
  }

  // 2) 通用分隔符：`X,Y` / `X Y` / `点号 X Y [H]`
  final parts = line
      .split(RegExp(r'[,，;；\t\s]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  if (parts.length < 2) return null;

  if (double.tryParse(parts[0]) != null && double.tryParse(parts[1]) != null) {
    return PastedCoordinate(
      x: parts[0],
      y: parts[1],
      h: parts.length >= 3 && double.tryParse(parts[2]) != null
          ? parts[2]
          : null,
    );
  }
  if (parts.length >= 3 &&
      double.tryParse(parts[0]) == null &&
      double.tryParse(parts[1]) != null &&
      double.tryParse(parts[2]) != null) {
    return PastedCoordinate(
      name: parts[0],
      x: parts[1],
      y: parts[2],
      h: parts.length >= 4 && double.tryParse(parts[3]) != null
          ? parts[3]
          : null,
    );
  }
  return null;
}

/// 我国工程测量高斯平面坐标 X(北)/Y(东) 疑似颠倒启发式检测（温和提示，绝不强拦）。
///
/// 常见北坐标 X 为 7 位（约 150 万 ~ 650 万 m），东坐标 Y 为 6 位（约 10 万 ~ 99 万 m）
/// 或含带号 8 位（约 1300 万 ~ 4600 万 m）。当 X 落入东坐标量级且 Y 落入北坐标量级时提醒。
bool detectPossibleXySwap(double? xMeters, double? yMeters) {
  if (xMeters == null || yMeters == null) return false;
  if (!xMeters.isFinite || !yMeters.isFinite) return false;
  final ax = xMeters.abs();
  final ay = yMeters.abs();
  final yLooksNorth = ay >= 1500000 && ay <= 6500000;
  if (!yLooksNorth) return false;
  final xLooksEast6 = ax >= 100000 && ax <= 999999;
  final xLooksEastZone8 = ax >= 13000000 && ax <= 46000000;
  return xLooksEast6 || xLooksEastZone8;
}

class _SmartCoordPasteFormatter extends TextInputFormatter {
  const _SmartCoordPasteFormatter({required this.onParsed});

  final void Function(PastedCoordinate parsed) onParsed;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final delta = newValue.text.length - oldValue.text.length;
    if (delta > 1 &&
        RegExp(r'[,，;；\t\s]').hasMatch(newValue.text.trim())) {
      final parsed = parsePastedCoordinate(newValue.text);
      if (parsed != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => onParsed(parsed));
        return TextEditingValue(
          text: parsed.x,
          selection: TextSelection.collapsed(offset: parsed.x.length),
        );
      }
    }
    return newValue;
  }
}

/// 统一「坐标点录入行」：
///
/// 1. 内置紧凑点号联想入口（下拉顶部置顶最近 3 个刚算出的临时成果点，下接控制点库实时匹配）；
/// 2. 在 X 框直接粘贴 `X,Y`、`点号 X Y` 或南方 CASS `点号,编码,东Y,北X` 自动拆分填充；
/// 3. 检测到 X(北)/Y(东) 量级疑似颠倒时展示温和非阻塞提示条，支持一键对调。
class CoordinatePairInput extends StatefulWidget {
  const CoordinatePairInput({
    super.key,
    required this.title,
    required this.xController,
    required this.yController,
    this.hController,
    this.nameController,
    this.xFocusNode,
    this.yFocusNode,
    this.xLabel = 'X (北)',
    this.yLabel = 'Y (东)',
    this.hLabel = 'H (高程)',
    this.xHint,
    this.yHint,
    this.xPrefixTag = 'X',
    this.yPrefixTag = 'Y',
    this.lengthUnit,
    this.unit = 'm',
    this.trailing,
    this.showPointLookup = true,
    this.onChanged,
    this.onFieldSubmitted,
  });

  final String title;
  final TextEditingController xController;
  final TextEditingController yController;
  final TextEditingController? hController;
  final TextEditingController? nameController;
  final FocusNode? xFocusNode;
  final FocusNode? yFocusNode;
  final String xLabel;
  final String yLabel;
  final String hLabel;
  final String? xHint;
  final String? yHint;
  final String? xPrefixTag;
  final String? yPrefixTag;
  final LengthUnit? lengthUnit;
  final String unit;
  final Widget? trailing;
  final bool showPointLookup;
  final VoidCallback? onChanged;
  final VoidCallback? onFieldSubmitted;

  @override
  State<CoordinatePairInput> createState() => _CoordinatePairInputState();
}

class _CoordinatePairInputState extends State<CoordinatePairInput> {
  final _lookupFocus = FocusNode();
  TextEditingController? _internalNameCtrl;
  String _query = '';
  bool _dropdownOpen = false;
  String? _selectedPointName;

  TextEditingController get _nameCtrl =>
      widget.nameController ?? (_internalNameCtrl ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    widget.xController.addListener(_onCoordsChanged);
    widget.yController.addListener(_onCoordsChanged);
  }

  @override
  void didUpdateWidget(covariant CoordinatePairInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.xController != widget.xController) {
      oldWidget.xController.removeListener(_onCoordsChanged);
      widget.xController.addListener(_onCoordsChanged);
    }
    if (oldWidget.yController != widget.yController) {
      oldWidget.yController.removeListener(_onCoordsChanged);
      widget.yController.addListener(_onCoordsChanged);
    }
  }

  @override
  void dispose() {
    _lookupFocus.dispose();
    widget.xController.removeListener(_onCoordsChanged);
    widget.yController.removeListener(_onCoordsChanged);
    _internalNameCtrl?.dispose();
    super.dispose();
  }

  void _toggleLookup() {
    setState(() {
      _dropdownOpen = !_dropdownOpen;
      if (_dropdownOpen) {
        _query = '';
        _nameCtrl.clear();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _dropdownOpen) _lookupFocus.requestFocus();
        });
      } else {
        _lookupFocus.unfocus();
      }
    });
  }

  void _onCoordsChanged() {
    if (mounted) setState(() {});
  }

  void _applyMeters({
    required String name,
    required double xMeters,
    required double yMeters,
    double? hMeters,
  }) {
    final s = SettingsScope.maybeRead(context);
    final u = s?.lengthUnit ?? LengthUnit.meter;
    final d = u.displayDigits(s?.coordDigits ?? 3);
    _nameCtrl.text = name;
    _selectedPointName = name;
    widget.xController.text = fmt(u.fromMeters(xMeters), d);
    widget.yController.text = fmt(u.fromMeters(yMeters), d);
    if (widget.hController != null && hMeters != null) {
      widget.hController!.text = fmt(u.fromMeters(hMeters), d);
    }
    _query = '';
    _dropdownOpen = false;
    _lookupFocus.unfocus();
    setState(() {});
    widget.onChanged?.call();
  }

  void _applyPasted(PastedCoordinate parsed) {
    if (parsed.name != null && parsed.name!.isNotEmpty) {
      _nameCtrl.text = parsed.name!;
      _selectedPointName = parsed.name!;
    }
    widget.xController.text = parsed.x;
    widget.yController.text = parsed.y;
    if (widget.hController != null && parsed.h != null) {
      widget.hController!.text = parsed.h!;
    }
    widget.onChanged?.call();
    if (mounted) {
      SurveyToast.info(
        context,
        context.tr(parsed.swappedFromCass
            ? '已自动识别 CASS 坐标并拆分至 X / Y'
            : '已自动拆分粘贴的 X / Y 坐标'),
        duration: const Duration(milliseconds: 1600),
      );
    }
  }

  void _swapXy() {
    final tmp = widget.xController.text;
    widget.xController.text = widget.yController.text;
    widget.yController.text = tmp;
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = SettingsScope.maybeOf(context);
    final u = s?.lengthUnit ?? LengthUnit.meter;
    final recentBus = RecentResultScope.maybeOf(context);
    final cpStore = ControlPointScope.maybeOf(context);

    final rawX = double.tryParse(widget.xController.text.trim());
    final rawY = double.tryParse(widget.yController.text.trim());
    final xMeters = rawX == null ? null : u.toMeters(rawX);
    final yMeters = rawY == null ? null : u.toMeters(rawY);
    final maybeSwapped = detectPossibleXySwap(xMeters, yMeters);

    final q = _query.trim().toLowerCase();
    final recentMatches = <RecentComputedPoint>[
      for (final p in recentBus?.recentPoints ?? const <RecentComputedPoint>[])
        if (q.isEmpty ||
            p.name.toLowerCase().contains(q) ||
            p.sourceLabel.toLowerCase().contains(q))
          p,
    ];
    final cpMatches = <ControlPoint>[
      for (final p in cpStore?.points ?? const <ControlPoint>[])
        if (q.isEmpty ||
            p.name.toLowerCase().contains(q) ||
            p.group.toLowerCase().contains(q))
          p,
    ].take(5).toList();

    final totalAvailable =
        (recentBus?.recentPoints.length ?? 0) + (cpStore?.points.length ?? 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      context.tr(widget.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  if (widget.showPointLookup) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: SkipFocusTraversal(
                        child: InkWell(
                          key: ValueKey('coord-lookup-${widget.title}'),
                          onTap: _toggleLookup,
                          borderRadius: BorderRadius.circular(Radii.pill),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: _dropdownOpen
                                  ? scheme.primary.withValues(alpha: 0.14)
                                  : scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(Radii.pill),
                              border: Border.all(
                                color: _dropdownOpen
                                    ? scheme.primary.withValues(alpha: 0.45)
                                    : scheme.outlineVariant
                                        .withValues(alpha: 0.5),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _dropdownOpen
                                      ? Icons.close_rounded
                                      : Icons.search_rounded,
                                  size: 13,
                                  color: _dropdownOpen
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    _selectedPointName != null && !_dropdownOpen
                                        ? _selectedPointName!
                                        : context.tr('点号联想'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      color: _dropdownOpen
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                if (totalAvailable > 0 && !_dropdownOpen) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    '$totalAvailable',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (widget.trailing != null)
              SkipFocusTraversal(child: widget.trailing!),
          ],
        ),
        if (_dropdownOpen) ...[
          const SizedBox(height: 6),
          SkipFocusTraversal(
            child: Container(
              key: ValueKey('coord-suggestions-${widget.title}'),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(Radii.field),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                    child: SizedBox(
                      height: 30,
                      child: TextField(
                        key: ValueKey('coord-lookup-input-${widget.title}'),
                        controller: _nameCtrl,
                        focusNode: _lookupFocus,
                        onChanged: (v) => setState(() => _query = v),
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurface,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: context.tr('搜索最近点或控制点'),
                          hintStyle: TextStyle(
                            fontSize: 11.5,
                            color:
                                scheme.onSurfaceVariant.withValues(alpha: 0.7),
                          ),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 14,
                            color: scheme.onSurfaceVariant,
                          ),
                          prefixIconConstraints:
                              const BoxConstraints(minWidth: 26),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (recentMatches.isEmpty && cpMatches.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Text(
                        context.tr('暂无可联想点，可先计算或存入控制点库'),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  for (final r in recentMatches)
                    InkWell(
                      onTap: () => _applyMeters(
                        name: r.name,
                        xMeters: r.xMeters,
                        yMeters: r.yMeters,
                        hMeters: r.hMeters,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                context.tr('最近'),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              r.name,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${fmt(u.fromMeters(r.xMeters), 3)}, ${fmt(u.fromMeters(r.yMeters), 3)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: scheme.onSurfaceVariant,
                                  fontFamily: kSurveyMono,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  for (final cp in cpMatches)
                    InkWell(
                      onTap: () => _applyMeters(
                        name: cp.name,
                        xMeters: cp.x,
                        yMeters: cp.y,
                        hMeters: cp.h,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.place_outlined,
                              size: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              cp.name,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${fmt(u.fromMeters(cp.x), 3)}, ${fmt(u.fromMeters(cp.y), 3)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: scheme.onSurfaceVariant,
                                  fontFamily: kSurveyMono,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: Insets.s),
        Row(
          children: [
            Expanded(
              child: NumberField(
                label: widget.xLabel,
                controller: widget.xController,
                focusNode: widget.xFocusNode,
                prefixTag: widget.xPrefixTag,
                lengthUnit: widget.lengthUnit,
                unit: widget.lengthUnit == null ? widget.unit : null,
                hint: widget.xHint,
                extraFormatters: [
                  _SmartCoordPasteFormatter(onParsed: _applyPasted),
                ],
                onChanged: (_) => widget.onChanged?.call(),
                onSubmitted: (_) {
                  if (widget.yFocusNode != null) {
                    widget.yFocusNode!.requestFocus();
                  } else {
                    FocusScope.of(context).nextFocus();
                  }
                },
              ),
            ),
            const SizedBox(width: Insets.m),
            Expanded(
              child: NumberField(
                label: widget.yLabel,
                controller: widget.yController,
                focusNode: widget.yFocusNode,
                prefixTag: widget.yPrefixTag,
                lengthUnit: widget.lengthUnit,
                unit: widget.lengthUnit == null ? widget.unit : null,
                hint: widget.yHint,
                extraFormatters: [
                  _SmartCoordPasteFormatter(onParsed: _applyPasted),
                ],
                onChanged: (_) => widget.onChanged?.call(),
                onSubmitted: (_) {
                  if (widget.onFieldSubmitted != null) {
                    widget.onFieldSubmitted!();
                  } else {
                    FocusScope.of(context).nextFocus();
                  }
                },
              ),
            ),
            if (widget.hController != null) ...[
              const SizedBox(width: Insets.m),
              Expanded(
                child: NumberField(
                  label: widget.hLabel,
                  controller: widget.hController!,
                  lengthUnit: widget.lengthUnit,
                  unit: widget.lengthUnit == null ? widget.unit : null,
                  onChanged: (_) => widget.onChanged?.call(),
                  onSubmitted: (_) => widget.onFieldSubmitted?.call(),
                ),
              ),
            ],
          ],
        ),
        if (maybeSwapped) ...[
          const SizedBox(height: 6),
          SkipFocusTraversal(
            child: Container(
              key: ValueKey('xy-swap-hint-${widget.title}'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: IosColors.orange(scheme.brightness).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(Radii.field),
                border: Border.all(
                  color: IosColors.orange(scheme.brightness)
                      .withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.swap_horiz_rounded,
                    size: 15,
                    color: IosColors.orange(scheme.brightness),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      context.tr('X/Y 量级疑似颠倒（北坐标常为 7 位）'),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  TextButton(
                    key: ValueKey('xy-swap-apply-${widget.title}'),
                    onPressed: _swapXy,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      context.tr('一键对调'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: IosColors.orange(scheme.brightness),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 成果点快捷操作条：「存入控制点库」 + 「带入下一工具」。
class PointResultActions extends StatelessWidget {
  const PointResultActions({
    super.key,
    required this.point,
    this.excludeToolId,
  });

  final RecentComputedPoint point;
  final String? excludeToolId;

  static const _carryTargets = <(String, String)>[
    ('inverse', '坐标反算'),
    ('polar', '坐标正算 / 极坐标放样'),
    ('stakeout', '放样数据计算'),
    ('intersection', '交会计算'),
    ('resection', '三点后方交会'),
    ('traverse', '导线平差'),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final targets = _carryTargets
        .where((e) => e.$1 != excludeToolId)
        .toList(growable: false);

    return SkipFocusTraversal(
      child: Padding(
        padding: const EdgeInsets.only(top: Insets.s),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('result-save-control-point'),
              onPressed: () =>
                  unawaited(RecentResultBus.saveToControlPoints(context, point)),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                side: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.7),
                ),
              ),
              icon: const Icon(Icons.bookmark_add_outlined, size: 15),
              label: Text(
                context.tr('存入控制点库'),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            Builder(
              builder: (anchor) => FilledButton.tonalIcon(
                key: const ValueKey('result-carry-next-tool'),
                onPressed: () async {
                  final picked = await showWorkspacePopover<String>(
                    anchor: anchor,
                    label: context.tr('带入下一工具'),
                    width: 210,
                    builder: (popCtx) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final (id, title) in targets)
                          ListTile(
                            key: ValueKey('carry-target-$id'),
                            dense: true,
                            title: Text(
                              popCtx.tr(title),
                              style: const TextStyle(fontSize: 13),
                            ),
                            trailing: const Icon(
                              Icons.arrow_forward_rounded,
                              size: 15,
                            ),
                            onTap: () => Navigator.of(popCtx).pop(id),
                          ),
                      ],
                    ),
                  );
                  if (picked != null && context.mounted) {
                    RecentResultBus.carryToTool(
                      context,
                      point: point,
                      targetToolId: picked,
                    );
                  }
                },
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                icon: const Icon(Icons.shortcut_rounded, size: 15),
                label: Text(
                  context.tr('带入下一工具'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
