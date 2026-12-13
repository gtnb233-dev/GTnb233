import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:survey_pro/ui/pages/tools_page.dart';

Future<void> revealToolboxItem(WidgetTester tester, Finder target,
    {bool reverse = false}) async {
  final list = find.descendant(
    of: find.byType(ToolsPage),
    matching: find.byType(CustomScrollView),
  );
  final scroll = find
      .descendant(
        of: list,
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(target, reverse ? -180 : 180,
      scrollable: scroll, maxScrolls: 25);
  await tester.pumpAndSettle();
}
