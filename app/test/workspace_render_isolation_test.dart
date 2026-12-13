import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/app_theme.dart';
import 'package:survey_pro/theme/workspace_layout.dart';
import 'package:survey_pro/ui/page_scaffold.dart';
import 'package:survey_pro/ui/workspace_page_route.dart';

import 'support/app_scope.dart';

class _PaintCounter extends CustomPainter {
  int paints = 0;

  @override
  void paint(Canvas canvas, Size size) {
    paints++;
    canvas.drawRect(Offset.zero & size, Paint());
  }

  @override
  bool shouldRepaint(_PaintCounter oldDelegate) => oldDelegate != this;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('tool history, usage, order and sidebar notify local subscribers only',
      () async {
    final settings = AppSettings();
    addTearDown(settings.dispose);
    await settings.load();
    int app = 0, recent = 0, usage = 0, catalog = 0, sidebar = 0;
    settings.addListener(() => app++);
    settings.recentTool.addListener(() => recent++);
    settings.toolUsage.addListener(() => usage++);
    settings.toolCatalog.addListener(() => catalog++);
    settings.sidebarVisibility.addListener(() => sidebar++);
    for (var i = 0; i < 2; i++) {
      await settings.setLastTool('traverse', draftId: 'traverse/1');
    }
    await settings.setToolSortMode(ToolSortMode.custom);
    await settings.setCustomToolOrder(['traverse', 'polar']);
    await settings.setSidebarCollapsed(false);
    expect([app, recent, usage, catalog, sidebar], [0, 1, 2, 4, 1]);
    final saved = AppSettings();
    addTearDown(saved.dispose);
    await saved.load();
    expect(saved.toolSortMode, ToolSortMode.custom);
    expect(saved.customToolOrder, ['traverse', 'polar']);
    expect(saved.toolUsageCount('traverse'), 2);
    expect(saved.lastDraftId, 'traverse/1');
    expect(saved.sidebarCollapsed, isFalse);
  });

  testWidgets('cached pages adopt width only when selected', (tester) async {
    final sizes = <double>[];
    final page = LayoutBuilder(builder: (_, bounds) {
      sizes.add(bounds.maxWidth);
      return const SizedBox.expand();
    });
    Future<void> show(int active, double width) async {
      await tester.pumpWidget(MaterialApp(
        home: Center(
            child: SizedBox(
          width: width,
          height: 480,
          child: WorkspacePageDeck(
            active: active,
            opaqueSwitch: true,
            duration: Duration.zero,
            pages: {1: page, 2: const SizedBox.expand()},
          ),
        )),
      ));
      await tester.pumpAndSettle();
    }

    await show(1, 700);
    await show(2, 700);
    await show(2, 540);
    expect(sizes, [700]);
    await show(1, 540);
    expect(sizes, [700, 540]);
  });

  for (final beside in [true, false]) {
    testWidgets('independent scroll and fixed right pane, beside=$beside',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 660);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final plot = _PaintCounter();
      await tester.pumpWidget(WorkspaceHost(
          android: true,
          child: AppScope(
            settings: AppSettings(),
            child: MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: DetailScaffold(
                title: 'Demo',
                resultsBesideInputs: beside,
                sideVisual: CustomPaint(
                    key: const ValueKey('plot'),
                    painter: plot,
                    size: const Size(420, 1100)),
                bottomSection:
                    const SizedBox(height: 220, key: ValueKey('table')),
                children: const [SizedBox(height: 1700, key: ValueKey('form'))],
              ),
            ),
          )));
      await tester.pumpAndSettle();
      final target = find.byKey(const ValueKey('plot'));
      final form = find.byKey(const ValueKey('form'));
      final start = tester.getTopLeft(target);
      final initial = tester.getTopLeft(form);
      final paints = plot.paints;
      await tester.dragFrom(const Offset(160, 470), const Offset(0, -220));
      await tester.pumpAndSettle();
      final moved = tester.getTopLeft(form);
      expect(moved.dy, lessThan(initial.dy));
      expect(tester.getTopLeft(target), start);
      expect(plot.paints, paints);
      await tester.dragFrom(const Offset(790, 470), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(target).dy, lessThan(start.dy));
      expect(tester.getTopLeft(form), moved);
      if (!beside) {
        final table = find.byKey(const ValueKey('table'), skipOffstage: false);
        await tester.ensureVisible(table);
        await tester.pumpAndSettle();
        expect(tester.getSize(table).width, greaterThan(1000));
        expect(
            tester
                .getBottomRight(
                    find.byKey(const ValueKey('workspace-detail-visuals')))
                .dy,
            lessThanOrEqualTo(tester.getTopLeft(table).dy));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
