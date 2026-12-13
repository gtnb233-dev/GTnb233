import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/ui/page_scaffold.dart';
import 'package:survey_pro/ui/pages/tools/coord_tools.dart';
import 'package:survey_pro/ui/widgets/page_actions.dart';
import 'package:survey_pro/ui/widgets/wide_table.dart';

import 'support/app_scope.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
      'inverse sample survives clear, undo and redo through shared actions',
      (tester) async {
    final drafts = DraftStore();
    await tester.pumpWidget(AppScope(
      drafts: drafts,
      settings: AppSettings(),
      child: const MaterialApp(home: InversePage()),
    ));
    await tester.pumpAndSettle();
    PageActions actions() =>
        tester.widget<DetailScaffold>(find.byType(DetailScaffold)).toolbar!
            as PageActions;
    expect(drafts.read('inverse'), isEmpty);
    actions().onLoadSample!();
    await tester.pumpAndSettle();
    final data = Map.of(drafts.read('inverse'));
    expect(data['by'], '2060.000');
    actions().onClear!();
    await tester.pumpAndSettle();
    expect(drafts.read('inverse'), isEmpty);
    expect(actions().canUndo, isTrue);
    actions().onUndo!();
    await tester.pumpAndSettle();
    expect(drafts.read('inverse'), data);
    expect(actions().canRedo, isTrue);
    actions().onRedo!();
    await tester.pumpAndSettle();
    expect(drafts.read('inverse').values.every((v) => v.isEmpty), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'wide table keeps the same row indexes across frozen, hinted and full layouts',
      (tester) async {
    final selected = <int>[];
    Future<void> display(double width, {bool hint = false}) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Center(
                  child: SizedBox(
        width: width,
        child: WideTable(
          columns: const ['ID', 'X', 'Y', 'H'],
          rows: const [
            ['A1', '11.2'],
            ['A2', '22.22', '23.3', '24.4']
          ],
          rowHints: hint ? const {0: 'Missing H'} : const {},
          copyable: false,
          onRowSelected: selected.add,
        ),
      )))));
      await tester.pumpAndSettle();
    }

    await display(244);
    final x = tester.getCenter(find.text('A2')).dx;
    await tester.drag(find.text('22.22'), const Offset(-172, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('A2')).dx, x);
    await tester.tap(find.text('24.4'));
    await tester.tap(find.text('A1'));
    await display(244, hint: true);
    expect(find.text('Missing H'), findsOneWidget);
    await tester.tap(find.text('22.22'));
    await display(600);
    await tester.tap(find.text('11.2'));
    expect(selected, [1, 0, 1, 0]);
  });
}
