import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/engine/latest_calculation.dart';
import 'package:survey_pro/engine/rust_bridge.dart';
import 'package:survey_pro/state/live_plot_controller.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/ui/page_scaffold.dart';
import 'package:survey_pro/ui/pages/tools/earthwork_jobs.dart';
import 'package:survey_pro/ui/pages/tools/earthwork_tools.dart';
import 'package:survey_pro/ui/pages/tools/tin_workspace.dart';
import 'package:survey_pro/ui/widgets/page_actions.dart';
import 'package:survey_pro/ui/widgets/results.dart';
import 'package:survey_pro/ui/widgets/table_input.dart';

import 'support/app_scope.dart';

const _polygon = (
  text: 'A,0,0\nB,4,0\nC,4,3\nD,0,3',
  unit: LengthUnit.meter,
  coordDigits: 3,
  secDigits: 1,
);
const _grid = (
  grid: true,
  first: '10',
  second: '0.35 0.62 0.18\n0.05 -0.22 -0.48\n-0.60 -0.75 -0.31',
  unit: LengthUnit.meter,
  isZh: false
);
const _tin = (
  points: TinWorkspaceController.pointsDefault,
  triangles: TinWorkspaceController.trianglesDefault,
  height: TinWorkspaceController.heightDefault
);

(String?, double, double, double) _backendCheck(
    SurveyHybridEngine _, String? path) {
  final engine = path == null
      ? SurveyHybridEngine.dartFallback()
      : SurveyHybridEngine.fromLibraryPath(path);
  return (
    Isolate.current.debugName,
    solveArea(engine, _polygon).metrics!.area,
    solveVolume(engine, _grid).grid!.net,
    solveTin(engine, _tin).result.netVolume
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('30 edits wait 250ms after last input, calculate bypasses timer',
      (tester) async {
    final jobs = LatestCalculation();
    addTearDown(jobs.dispose);
    final values = <int>[];
    void request(int n, {bool delayed = true}) {
      jobs.submit<int>(
          delayed: delayed,
          work: () async => n,
          accept: values.add,
          onError: (e, s) => fail('$e'));
    }

    for (var i = 0; i < 30; i++) {
      request(i);
      if (i < 29) await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 249));
    expect(values, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(values, [29]);
    request(30);
    request(31, delayed: false);
    await tester.pump();
    expect(values, [29, 31]);
    await tester.pump(const Duration(milliseconds: 500));
    expect(values, [29, 31]);
  });

  testWidgets('stale replies and errors, replacement and disposal',
      (tester) async {
    final jobs = LatestCalculation();
    final started = <int>[];
    final accepted = <int>[];
    final errors = <Object>[];
    final gates = List.generate(6, (_) => Completer<int>());
    void request(int i, {bool delayed = false}) {
      jobs.submit<int>(
          delayed: delayed,
          work: () {
            started.add(i);
            return gates[i].future;
          },
          accept: accepted.add,
          onError: (e, _) => errors.add(e));
    }

    request(0);
    request(1, delayed: true);
    gates[0].complete(0);
    await tester.pump();
    expect(accepted, isEmpty);
    await tester.pump(const Duration(milliseconds: 250));
    request(2);
    request(3);
    expect(started, [0, 1]);
    gates[1].completeError(const FormatException());
    await tester.pump();
    expect(started, [0, 1, 3]);
    expect(errors, isEmpty);
    gates[3].complete(3);
    await tester.pump();
    request(4);
    request(5, delayed: true);
    jobs.dispose();
    gates[4].complete(4);
    await tester.pump(const Duration(seconds: 1));
    expect(started, [0, 1, 3, 4]);
    expect(accepted, [3]);
  });

  test('real isolate preserves Rust and Dart results and units', () async {
    final run = SurveyHybridEngine.runInBackground;
    final dart = await run(null as String?, _backendCheck);
    expect(dart.$1, isNot(Isolate.current.debugName));
    expect(dart.$2, 12);
    final dll = File('build/native_assets/windows/survey_rust_core.dll');
    if (Platform.isWindows && dll.existsSync()) {
      final native = await run(dll.absolute.path, _backendCheck);
      expect(native.$2, dart.$2);
      expect(native.$3, closeTo(dart.$3, 1e-10));
      expect(native.$4, closeTo(dart.$4, 1e-10));
    }
    for (final u in LengthUnit.values) {
      final k = u.unitsPerMeter;
      final area = await run((
        text: '0 0\n${4 * k} 0\n${4 * k} ${3 * k}\n0 ${3 * k}',
        unit: u,
        coordDigits: 5,
        secDigits: 3
      ), solveArea);
      expect(area.metrics!.area, 12);
      expect(area.metrics!.perimeter, 14);
      expect(area.coordinates.last.last, '3.00000');
      expect(area.edges.last[1], '3.000');
      final output = await run((
        grid: false,
        first: '${2 * k * k}\n${4 * k * k}',
        second: '${10 * k}',
        unit: u,
        isZh: false
      ), solveVolume);
      expect(output.section!.total, 30);
      expect(output.rows.last.last, '30.00');
      final grid = await run((
        grid: true,
        first: '${10 * k}',
        second: '$k $k\n$k $k',
        unit: u,
        isZh: false
      ), solveVolume);
      expect(grid.grid!.cut, 100);
    }
    final bad = await run((
      grid: true,
      first: '1',
      second: '2 1\n2',
      unit: LengthUnit.meter,
      isZh: false
    ), solveVolume);
    expect(bad.issue, VolumeIssue.ragged);
    await expectLater(
        run((points: _tin.points, triangles: '1 2 8', height: '10'), solveTin),
        throwsFormatException);
  });

  testWidgets('area editing invalidates export until latest snapshot is ready',
      (tester) async {
    final live = LivePlotController();
    final settings = AppSettings();
    await tester.pumpWidget(AppScope(
        settings: settings,
        child: LivePlotScope(
            controller: live, child: const MaterialApp(home: AreaPage()))));
    await tester.pumpAndSettle();
    await loadPageSample(tester);
    final table = tester.widget<TableInputSheet>(find.byType(TableInputSheet));
    PageActions actions() =>
        tester.widget<DetailScaffold>(find.byType(DetailScaffold)).toolbar!
            as PageActions;
    expect(actions().buildTable!().rows, hasLength(5));
    table.controllers.single.text = _polygon.text;
    table.onChanged!();
    await tester.pump(const Duration(milliseconds: 249));
    expect(actions().buildTable!().rows, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    await waitForSurveyResults(tester);
    expect(actions().buildTable!().rows.last.last, '3.000');
    expect(live.current!.points.last.x, 2);
    final previous = live.current;
    table.controllers.single.text = '0 0\n1 0\n1 1';
    table.onChanged!();
    actions().onClear!();
    await tester.pump(const Duration(milliseconds: 500));
    expect(actions().buildTable!().rows, hasLength(1));
    expect(live.current, same(previous));
    await tester.pumpWidget(const SizedBox.shrink());
    live.dispose();
    settings.dispose();
  });

  testWidgets('a mode switch or clear suppresses pending data and plot writes',
      (tester) async {
    final live = LivePlotController();
    final settings = AppSettings();
    await tester.pumpWidget(AppScope(
        settings: settings,
        child: LivePlotScope(
            controller: live,
            child: const MaterialApp(home: EarthworkPage()))));
    await tester.pumpAndSettle();
    final table = tester.widget<TableInputSheet>(find.byType(TableInputSheet));
    table.controllers.first.text = '10\\n20';
    table.controllers.last.text = '4';
    table.onChanged!();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text('方格网法'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(live.current, isNull);
    expect(find.byType(MatrixTableInput), findsOneWidget);
    await loadPageSample(tester);
    expect(live.current!.points, hasLength(9));
    final previous = live.current;
    final matrix =
        tester.widget<MatrixTableInput>(find.byType(MatrixTableInput));
    matrix.controller.text = '1 2\\n3 4';
    matrix.onChanged!(matrix.controller.text);
    final page = tester.widget<DetailScaffold>(find.byType(DetailScaffold));
    (page.toolbar! as PageActions).onClear!();
    await tester.pump(const Duration(milliseconds: 500));
    expect(live.current, same(previous));
    expect(find.byType(ResultGrid), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    live.dispose();
    settings.dispose();
  });

  testWidgets('large result tables build visible rows and can reach last row',
      (tester) async {
    final rows = List.generate(1000, (i) => ['R$i', '1.250']);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DataSheet(
                columns: const ['ID', 'H'],
                rows: rows,
                columnPrecision: DataSheet.measureColumns(rows, 2)))));
    expect(find.text('R0'), findsOneWidget);
    expect(find.text('R999'), findsNothing);
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    // Variable-height rows refine the estimated end as they are laid out.
    for (var i = 0; i < 5 && find.text('R999').evaluate().isEmpty; i++) {
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(find.text('R999'), findsOneWidget);
  });
}
