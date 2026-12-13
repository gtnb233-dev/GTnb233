import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/workspace_layout.dart';
import 'package:survey_pro/ui/pages/tools/control_tools.dart';
import 'package:survey_pro/ui/page_scaffold.dart';
import 'package:survey_pro/ui/widgets/page_actions.dart';
import 'package:survey_pro/ui/widgets/results.dart';

import 'support/app_scope.dart';

Future<DraftStore> openPage(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
  final store = DraftStore();
  await store.load();
  await tester.pumpWidget(WorkspaceHost(
    android: true,
    child: AppScope(
      drafts: store,
      settings: AppSettings(),
      child: const MaterialApp(home: TraversePage()),
    ),
  ));
  await tester.pumpAndSettle();
  return store;
}

Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target.first);
  await tester.pumpAndSettle();
  await tester.tap(target.first);
  await tester.pumpAndSettle();
}

void expectRightAngleResult(WidgetTester tester) {
  final values = tester.widgetList<ResultTile>(find.byType(ResultTile));
  expect(values.map((tile) => tile.value), contains('83.0 / -85.2'));
  expect(find.textContaining('按右角'), findsWidgets);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('right-angle results survive restart, snapshot and undo',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final initial = await openPage(tester);
    expect(initial.read('traverse'), isEmpty);
    // 全局液态玻璃开启时详情页顶栏胶囊启用共享 BackdropGroup 磨砂折射，不回退为普通纯色。
    expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace-detail-header')),
          matching: find.byType(BackdropFilter),
        ),
        findsWidgets);
    await loadPageSample(tester);
    expectRightAngleResult(tester);
    final version = await initial.saveSnapshot('traverse', 'right');
    final reopened = await openPage(tester);
    expectRightAngleResult(tester);
    await tap(tester, find.text('左角'));
    expect(reopened.value('traverse', 'leftAngles'), 'true');
    final actions = tester
        .widget<DetailScaffold>(find.byType(DetailScaffold))
        .toolbar! as PageActions;
    actions.onUndo!();
    await tester.pumpAndSettle();
    expectRightAngleResult(tester);
    actions.onRedo!();
    await tester.pumpAndSettle();
    expect(reopened.value('traverse', 'leftAngles'), 'true');
    expect(await reopened.restoreSnapshot('traverse', version.id), isTrue);
    await tester.pumpAndSettle();
    expectRightAngleResult(tester);
    actions.onClear!();
    await tester.pumpAndSettle();
    expect(reopened.read('traverse'), isEmpty);
  });

  testWidgets('connecting traverse and non-default parameters survive restart',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await openPage(tester);
    await tap(tester, find.text('附合导线'));
    await loadPageSample(tester);
    await tap(tester, find.byKey(const ValueKey('traverse-spec-toggle')));
    await tap(tester, find.byType(ChoiceChip).first);
    await tap(tester, find.text('按坐标分量'));
    await store.flushPage('traverse');
    final next = await openPage(tester);
    expect(next.value('traverse', 'closed'), 'false');
    expect(next.value('traverse', 'leftAngles'), 'true');
    expect(next.value('traverse', 'distribution'), 'byCoordinateComponent');
    expect(next.value('traverse', 'traverseGrade'), 'fourth');
    expect(find.text('终点边'), findsWidgets);
    await tap(tester, find.text('闭合导线'));
    await tap(tester, find.byKey(const ValueKey('traverse-spec-toggle')));
    await tap(tester, find.text('内角和'));
    await next.flushPage('traverse');
    final third = await openPage(tester);
    expect(third.value('traverse', 'forcedConvention'), 'interiorSum');
    expect(find.textContaining('按坐标分量'), findsWidgets);
  });

  testWidgets('legacy survey cannot report a passing result until reviewed',
      (tester) async {
    final old = DraftStore();
    await old.applyExternalFields('traverse', {
      'sx': '536.27',
      'sy': '328.74',
      'startAz': '48.4318',
      'angles': '97.0300\n105.1706\n101.4624\n123.3006\n112.2224',
      'distances': '115.10\n100.09\n108.32\n94.38\n67.58',
    });
    final store = await openPage(tester);
    const review = ValueKey('traverse-confirm-options');
    expect(find.byKey(review), findsOneWidget);
    expect(find.byType(ResultTile), findsNothing);
    await tap(tester, find.text('右角'));
    expect(store.value('traverse', 'optionsConfirmed'), 'false');
    await tap(tester, find.byKey(review));
    expect(find.byKey(review), findsNothing);
    expectRightAngleResult(tester);
    await store.flushPage('traverse');
    await openPage(tester);
    expect(find.byKey(review), findsNothing);
    expectRightAngleResult(tester);
  });
}
