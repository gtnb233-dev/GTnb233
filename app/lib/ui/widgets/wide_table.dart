import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../engine/latest_calculation.dart';
import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';
import 'liquid_glass.dart';
import 'overlays.dart';
import 'measurement_columns.dart';

/// 宽表：列数多时横向滚动，绝不撑破页面（320dp 也没问题）；
/// 宽屏时若内容总宽小于容器宽度，则按比例撑满卡片宽度，不留大片空白。
///
/// 增强特性：
/// - 数值列自动右对齐（配合 tabularFigures 小数点垂直对齐）
/// - 隔行斑马纹 + 桌面鼠标悬停行高亮
/// - 横向溢出且列数 >= 2 时可选冻结首列（默认开启）
/// - 点击任意非空单元格复制数值并弹 [SurveyToast] 反馈
class WideTable extends StatefulWidget {
  const WideTable({
    super.key,
    required this.columns,
    required this.rows,
    this.columnWidths,
    this.highlightRows = const <int>{},
    this.errorRows = const <int>{},
    this.rowHints = const <int, String>{},
    this.defaultColumnWidth = 92,
    this.freezeFirstColumn = true,
    this.copyable = true,
    this.onRowSelected,
  });

  final List<String> columns;
  final List<List<String>> rows;

  /// 每列宽度（像素）；缺省 [defaultColumnWidth]。
  final List<double>? columnWidths;

  /// 加粗高亮的行（如教材里最后一行 Xp/Yp）。
  final Set<int> highlightRows;

  /// 检核不过的行：红色 + 底色。
  final Set<int> errorRows;

  /// 行下方的小字提示（如检核不过的原因）。
  final Map<int, String> rowHints;

  final double defaultColumnWidth;

  /// 横向超出宽度时是否冻结首列（点号/站号），默认开启。
  final bool freezeFirstColumn;

  /// 是否支持点击单元格复制内容。
  final bool copyable;
  final ValueChanged<int>? onRowSelected;

  @override
  State<WideTable> createState() => _WideTableState();
}

class _WideTableState extends State<WideTable> {
  final ScrollController _hScroll = ScrollController();
  final _hoveredRow = ValueNotifier<int?>(null);
  // 列精度必须来自整列。只在数据更新时分析，滚动、悬停与尺寸变化复用结果。
  List<int?>? _precision;
  final _columnJob = LatestCalculation();

  @override
  void didUpdateWidget(WideTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 调用方可就地编辑 List，不能只按引用判断列精度。
    _columnJob.cancel();
    _precision = null;
  }

  static List<int?> _analyze(Iterable<List<String>> rows, int columns) =>
      List.generate(columns, (c) {
        if (c == 0) return null;
        final values = rows.where((row) => row.length > c).map((row) => row[c]);
        return isMeasureColumn(values) ? measurementPrecision(values) : null;
      });

  static Future<List<int?>> _inBackground(
          List<List<String>> rows, int columns) =>
      Isolate.run(() => _analyze(rows, columns));

  List<int?> _measureColumns() {
    final rows = widget.rows;
    final columns = widget.columns.length;
    if (rows.length * columns <= 12000) return _analyze(rows, columns);
    // 首屏仅取样做对齐。异步校正整列精度，不改变列宽、行高、原始文本或复制内容。
    _columnJob.submit<List<int?>>(
      work: () => _inBackground(rows, columns),
      accept: (result) {
        if (!listEquals(result, _precision)) {
          setState(() => _precision = result);
        }
      },
      onError: (error, stack) => FlutterError.reportError(FlutterErrorDetails(
          exception: error, stack: stack, library: 'WideTable')),
    );
    return _analyze(rows.take(64), columns);
  }

  @override
  void dispose() {
    _columnJob.dispose();
    _hoveredRow.dispose();
    _hScroll.dispose();
    super.dispose();
  }

  List<double> get _baseWidths {
    final given = widget.columnWidths;
    if (given != null && given.length == widget.columns.length) return given;
    return List<double>.filled(
      widget.columns.length,
      widget.defaultColumnWidth,
    );
  }

  void _copyCell(int col, String text) {
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    unawaited(HapticFeedback.selectionClick());
    final label = col < widget.columns.length
        ? context.tr(widget.columns[col])
        : context.tr('数值');
    SurveyToast.success(
      context,
      context.tr('已复制 {label}：{value}', {'label': label, 'value': text}),
    );
  }

  Color? _rowBackground(ColorScheme scheme, int r) {
    if (widget.errorRows.contains(r)) {
      return IosColors.red(scheme.brightness).withValues(alpha: 0.10);
    }
    if (widget.highlightRows.contains(r)) {
      return scheme.primary.withValues(alpha: 0.08);
    }
    if (_hoveredRow.value == r) {
      return scheme.surfaceContainerHighest.withValues(alpha: 0.34);
    }
    if (r.isOdd) {
      return scheme.surfaceContainerHighest.withValues(alpha: 0.14);
    }
    return null;
  }

  Widget _cell(
    ColorScheme scheme, {
    required String text,
    required double width,
    required bool header,
    required bool alignRight,
    int precision = 0,
    int? row,
    int? col,
    double? fixedHeight,
  }) {
    final highlighted = row != null && widget.highlightRows.contains(row);
    final failed = row != null && widget.errorRows.contains(row);
    final brightness = scheme.brightness;
    final color = header
        ? IosColors.labelSecondary(brightness)
        : failed
            ? scheme.error
            : highlighted
                ? scheme.primary
                : IosColors.labelPrimary(brightness);
    final canCopy = !header && widget.copyable && text.trim().isNotEmpty;
    final canSelect = row != null && widget.onRowSelected != null;

    final inner = Padding(
      padding: EdgeInsets.fromLTRB(
        8,
        6,
        8 + measurementDecimalInset(context, text, precision, 12),
        6,
      ),
      child: Align(
        alignment: alignRight ? Alignment.centerRight : Alignment.centerLeft,
        child: Text(
          header ? context.tr(text) : text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: alignRight ? TextAlign.right : TextAlign.left,
          style: TextStyle(
            fontSize: header ? 11.5 : 12,
            fontWeight: header || highlighted || failed
                ? FontWeight.w700
                : FontWeight.w500,
            color: color,
            fontFamily: kSurveyMono,
            fontFamilyFallback: const ['Noto Sans SC'],
            fontFeatures: const [FontFeature.tabularFigures()],
            height: 1.25,
          ),
        ),
      ),
    );

    return SizedBox(
      width: width,
      height: fixedHeight,
      child: canSelect || (canCopy && col != null)
          ? InkWell(
              onTap: () {
                if (canSelect) widget.onRowSelected!(row);
                if (canCopy && col != null) _copyCell(col, text.trim());
              },
              child: inner,
            )
          : inner,
    );
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: DeferredTransitionChild(
        placeholderHeight: (44.0 * (1 + widget.rows.length)).clamp(88.0, 220.0),
        child: LayoutBuilder(builder: _buildTable),
      ),
    );
  }

  Widget _buildTable(BuildContext context, BoxConstraints constraints) {
    final scheme = Theme.of(context).colorScheme;
    final precision = _precision ??= _measureColumns();
    final baseWidths = _baseWidths;
    final baseTotal = baseWidths.fold<double>(0, (a, b) => a + b);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final minHeight =
        Theme.of(context).platform == TargetPlatform.android ? 48.0 : 44.0;
    final fixedRowHeight =
        math.max(minHeight, (30 * textScale + 12).ceilToDouble());

    final maxW = constraints.maxWidth;
    final expand = maxW.isFinite && baseTotal > 0 && maxW > baseTotal;
    final scale = expand ? maxW / baseTotal : 1.0;
    final widths = [for (final w in baseWidths) w * scale];
    final total = expand ? maxW : baseTotal;
    final needsScroll = !expand && maxW.isFinite && baseTotal > maxW;

    final useFrozenFirst = needsScroll &&
        widget.freezeFirstColumn &&
        widget.rowHints.isEmpty &&
        widget.columns.length >= 2 &&
        widths[0] < maxW * 0.48;

    final dividerColor = scheme.outlineVariant.withValues(alpha: 0.22);
    final viewport = maxW.isFinite ? maxW : total;
    final frozenWidth = useFrozenFirst ? widths.first : 0.0;
    final extent = fixedRowHeight + 1;
    final hinted = widget.rowHints.isNotEmpty;
    const cap = 420.0;
    var height = extent * widget.rows.length;
    final hintStyle = DefaultTextStyle.of(context)
        .style
        .copyWith(fontSize: 11, color: scheme.error);

    // 长表直接封顶，仅短表需要测量提示文本。提示可多行，普通行仍然定高。
    if (hinted && height < cap) {
      for (final entry in widget.rowHints.entries) {
        if (entry.key < 0 || entry.key >= widget.rows.length) continue;
        final tp = TextPainter(
          text: TextSpan(text: context.tr(entry.value), style: hintStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          textHeightBehavior: DefaultTextHeightBehavior.maybeOf(context),
          locale: Localizations.maybeLocaleOf(context),
        )..layout(maxWidth: math.max(0, viewport - 16));
        height += tp.height + 6;
        tp.dispose();
        if (height >= cap) break;
      }
    }
    final reserve = needsScroll ? 10.0 : 0.0;
    final bodyHeight = math.min(math.min(cap, height),
        math.max(0.0, constraints.maxHeight - fixedRowHeight - reserve));

    Widget table(ViewportOffset? offset) {
      Widget cells(int? row) {
        final values = row == null ? widget.columns : widget.rows[row];
        Widget cell(int c) => _cell(
              scheme,
              text: c < values.length ? values[c] : '',
              width: widths[c],
              header: row == null,
              alignRight: precision[c] != null,
              precision: row == null ? 0 : precision[c] ?? 0,
              row: row,
              col: c,
              fixedHeight: fixedRowHeight,
            );
        final strip = Row(
          textDirection: TextDirection.ltr,
          children: [
            for (var c = useFrozenFirst ? 1 : 0; c < widths.length; c++) cell(c)
          ],
        );
        if (offset == null) return strip;
        final movingWidth = total - frozenWidth;
        return Row(textDirection: TextDirection.ltr, children: [
          if (useFrozenFirst)
            DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: dividerColor))),
                child: cell(0)),
          Expanded(
              child: ClipRect(
                  child: OverflowBox(
            alignment: Alignment.centerLeft,
            minWidth: movingWidth,
            maxWidth: movingWidth,
            child: AnimatedBuilder(
              animation: offset,
              child: RepaintBoundary(child: strip),
              builder: (_, child) => Transform.translate(
                  offset:
                      Offset(-offset.pixels.clamp(0.0, total - viewport), 0),
                  child: child),
            ),
          ))),
        ]);
      }

      return Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          height: fixedRowHeight,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
          ),
          child: cells(null),
        ),
        if (bodyHeight > 0)
          SizedBox(
            height: bodyHeight,
            child: ListView.builder(
              primary: false,
              padding: EdgeInsets.zero,
              cacheExtent: extent * 4,
              itemExtent: hinted ? null : extent,
              itemCount: widget.rows.length,
              itemBuilder: (_, r) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MouseRegion(
                      onEnter: (_) => _hoveredRow.value = r,
                      onExit: (_) {
                        if (_hoveredRow.value == r) _hoveredRow.value = null;
                      },
                      child: ValueListenableBuilder<int?>(
                        valueListenable: _hoveredRow,
                        child:
                            SizedBox(height: fixedRowHeight, child: cells(r)),
                        builder: (_, value, child) => Material(
                          color:
                              _rowBackground(scheme, r) ?? Colors.transparent,
                          child: child,
                        ),
                      ),
                    ),
                    if (widget.rowHints[r] case final hint?)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                        child: Text(context.tr(hint), style: hintStyle),
                      ),
                    Divider(
                        height: 1,
                        thickness: useFrozenFirst ? 1 : 0.5,
                        color: dividerColor),
                  ]),
            ),
          ),
        if (needsScroll) SizedBox(height: reserve),
      ]);
    }

    return SizedBox(
      width: viewport,
      height: fixedRowHeight + bodyHeight + reserve,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: !needsScroll
            ? table(null)
            : Scrollbar(
                controller: _hScroll,
                notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
                thumbVisibility: true,
                interactive: true,
                child: Scrollable(
                  controller: _hScroll,
                  axisDirection: AxisDirection.right,
                  physics: const ClampingScrollPhysics(),
                  viewportBuilder: (_, offset) => _TableViewport(
                      offset: offset,
                      contentWidth: total,
                      frozenWidth: frozenWidth,
                      child: table(offset)),
                ),
              ),
      ),
    );
  }
}

// 表头与所有可见行共享同一 ScrollPosition。布局时提交尺寸，避免首帧越界或回调纠偏。
class _TableViewport extends SingleChildRenderObjectWidget {
  const _TableViewport(
      {required this.offset,
      required this.contentWidth,
      required this.frozenWidth,
      required super.child});
  final ViewportOffset offset;
  final double contentWidth;
  final double frozenWidth;

  @override
  _TableViewportBox createRenderObject(BuildContext context) =>
      _TableViewportBox(offset, contentWidth, frozenWidth);
  @override
  void updateRenderObject(BuildContext context, _TableViewportBox box) {
    if (box.offset != offset ||
        box.contentWidth != contentWidth ||
        box.frozenWidth != frozenWidth) {
      box
        ..offset = offset
        ..contentWidth = contentWidth
        ..frozenWidth = frozenWidth
        ..markNeedsLayout();
    }
  }
}

class _TableViewportBox extends RenderProxyBox {
  _TableViewportBox(this.offset, this.contentWidth, this.frozenWidth);
  ViewportOffset offset;
  double contentWidth;
  double frozenWidth;
  @override
  void performLayout() {
    offset.applyViewportDimension(constraints.maxWidth - frozenWidth);
    offset.applyContentDimensions(
        0, math.max(0, contentWidth - constraints.maxWidth));
    super.performLayout();
  }
}
