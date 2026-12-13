import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:survey_pro/ui/widgets/wide_table.dart';
import 'package:survey_pro/ui/widgets/live_plot.dart';
import 'package:survey_pro/state/live_plot_controller.dart';

Widget host(Widget child, {double width = 320, double scale = 1}) =>
    MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: width,
                    child: MediaQuery(
                        data: MediaQueryData(
                            textScaler: TextScaler.linear(scale),
                            disableAnimations: true),
                        child: child)))));
Map<String, int> stats(WidgetTester t) =>
    (t.state(find.byType(LivePlot)) as dynamic).debugPlotStats
        as Map<String, int>;

void main() {
  testWidgets(
      '10k rows: one horizontal position, lazy body, fixed header and row identity',
      (t) async {
    int? selected;
    final rows = List.generate(
        10000, (i) => ['P$i', for (int c = 1; c < 12; c++) '$i.$c']);
    await t.pumpWidget(host(
        WideTable(
            columns: List.generate(12, (i) => 'C$i'),
            rows: rows,
            copyable: false,
            onRowSelected: (r) => selected = r,
            highlightRows: const {9999}),
        scale: 1.3));
    await t.pumpAndSettle();
    expect(t.widget<ListView>(find.byType(ListView)).shrinkWrap, isFalse);
    expect(t.getSize(find.byType(ListView)).height, 420);
    expect(find.byType(SingleChildScrollView), findsNothing);
    expect(find.byType(Scrollable), findsNWidgets(2));
    expect(find.text('P9999'), findsNothing);
    expect(find.byType(Text).evaluate().length, lessThan(25 * 12));
    final h = t.getCenter(find.text('C0'));
    final x = t.getCenter(find.text('P0')).dx;
    await t.drag(find.text('0.1'), const Offset(-320, 0));
    await t.pumpAndSettle();
    expect(t.getCenter(find.text('P0')).dx, x);
    Rect cell(String text) => t.getRect(find
        .ancestor(of: find.text(text), matching: find.byType(SizedBox))
        .first);
    expect(cell('C5').left, cell('0.5').left);
    expect(cell('C5').right, cell('0.5').right);
    expect(cell('C5').width, 92);
    final list = t.state<ScrollableState>(find.descendant(
        of: find.byType(ListView), matching: find.byType(Scrollable)));
    list.position.jumpTo(list.position.maxScrollExtent);
    await t.pumpAndSettle();
    expect(t.getCenter(find.text('C0')), h);
    expect(find.text('P0'), findsNothing);
    expect(find.byType(Text).evaluate().length, lessThan(25 * 12));
    await t.tap(find.text('P9999'));
    expect(selected, 9999);
    expect(t.takeException(), isNull);
  });
  testWidgets('large table uses the offscreen tail to correct column alignment',
      (t) async {
    final data =
        List.generate(6100, (i) => ['P$i', i == 6099 ? 'status' : '1.0']);
    await t.pumpWidget(
        host(WideTable(columns: const ['ID', 'Value'], rows: data)));
    for (int round = 0; round < 100; round++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
      if (t.widget<Text>(find.text('1.0').first).textAlign == TextAlign.left) {
        break;
      }
    }
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.text('1.0').first).textAlign, TextAlign.left);
  });
  testWidgets('short table resets offsets, wrapping hints and in-place values',
      (t) async {
    final rows = List.generate(500, (i) => ['P$i', '1.0', '2.000', '3']);
    Future<void> pump(double width) => t.pumpWidget(host(
        WideTable(
            columns: const ['ID', 'X', 'Y', 'Z'],
            rows: rows,
            rowHints: const {
              0: 'An observation outside the expected limit must be checked.'
            },
            errorRows: const {0}),
        width: width,
        scale: 1.3));
    await pump(200);
    await t.drag(find.text('1.0').first, const Offset(-180, 0));
    await t.pumpAndSettle();
    rows.removeRange(1, rows.length);
    rows.first[1] = 'invalid';
    await pump(350);
    await t.pumpAndSettle();
    expect(t.getSize(find.byType(ListView)).height, lessThan(420));
    expect(t.widget<Text>(find.text('invalid')).textAlign, TextAlign.left);
    expect(find.textContaining('expected limit'), findsOneWidget);
    expect(t.getTopLeft(find.text('ID')).dx, t.getTopLeft(find.text('P0')).dx);
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'dense north-up labels thin out, hidden point remains selectable, nearest tie uses last index',
      (t) async {
    final pts = List.generate(
        961,
        (i) => PlotPoint(
            x: (i % 31).toDouble(), y: (i ~/ 31).toDouble(), label: 'P$i'));
    pts.add(const PlotPoint(x: 15, y: 15, label: 'tie'));
    PlotPoint? picked;
    await t.pumpWidget(host(LivePlot(
        points: pts,
        surveyNorthUp: true,
        height: 320,
        selectedIndex: 18,
        onTap: (p) => picked = p)));
    await t.pumpAndSettle();
    expect(stats(t)['indexed'], 1);
    expect(stats(t)['lod'], 0);
    expect(stats(t)['layouts'], 3);
    await t.tapAt(t.getCenter(find.byType(LivePlot)));
    expect(picked?.label, 'tie');
    await t.tap(find.byIcon(Icons.add));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.add));
    await t.pumpAndSettle();
    expect(stats(t)['lod'], greaterThan(0));
    expect(stats(t)['layouts'], greaterThan(3));
  });
  testWidgets(
      'pointer overlay stays isolated, zoom reuses text and pressure evicts it',
      (t) async {
    const pts = [
      PlotPoint(x: 0, y: 0, label: 'A'),
      PlotPoint(x: 1, y: 1, label: 'B')
    ];
    await t.pumpWidget(host(LivePlot(
        points: pts,
        lines: [PlotLine(from: pts.first, to: pts.last, label: 'd')],
        fixedSpan: 10)));
    await t.pumpAndSettle();
    final before = stats(t);
    final mouse = await t.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.byType(LivePlot)));
    await t.pumpAndSettle();
    final after = stats(t);
    expect(after['geometry'], before['geometry']);
    expect(after['points'], before['points']);
    expect(after['grid'], before['grid']);
    expect(after['interaction'], greaterThan(before['interaction']!));
    await mouse.removePointer();
    await t.tap(find.byIcon(Icons.add));
    await t.pumpAndSettle();
    expect(stats(t)['hits'], greaterThanOrEqualTo(3));
    t.binding.handleMemoryPressure();
    expect(stats(t)['entries'], 0);
  });
  testWidgets(
      'bounded text cache and crossing segments with off-screen endpoints',
      (t) async {
    const a = PlotPoint(x: -100000, y: 0, label: ''),
        b = PlotPoint(x: 100000, y: 0, label: '');
    final labels =
        List.generate(600, (i) => PlotLabel(x: 0, y: 0, text: 'L$i'));
    await t.pumpWidget(host(LivePlot(
        points: const [],
        fixedSpan: 1,
        labels: labels,
        lines: const [
          PlotLine(from: a, to: b, dashed: true, label: 'crossing')
        ],
        paths: const [
          PlotPath(points: [a, b])
        ],
        arrows: const [PlotArrow(from: a, to: b)])));
    await t.pumpAndSettle();
    expect(stats(t)['entries'], 512);
    expect(stats(t)['layouts'], greaterThanOrEqualTo(601));
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'PNG snapshot bypasses interactive LOD and translates every point',
      (t) async {
    final labels = <String>{};
    final snapshot = LivePlotSnapshot(
        title: 'test',
        sourceToolId: 'test',
        sourceLabel: 'test',
        points: List.generate(
            400,
            (i) => LivePlotPointData(
                x: (i % 20).toDouble(),
                y: (i ~/ 20).toDouble(),
                label: 'P$i')));
    final png = await t.runAsync(() => LivePlot.renderSnapshotPng(snapshot,
            width: 180, height: 180, translate: (label) {
          labels.add(label);
          return label;
        }));
    expect(png?.take(4), [137, 80, 78, 71]);
    expect(labels.length, 400);
  });
}
