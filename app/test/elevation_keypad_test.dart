import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:survey_pro/ui/pages/tools/elevation_pad.dart';

void main() {
  test('Arithmetic uses operator precedence, memory and finite unary results',
      () {
    final p = ElevationPad();
    for (final k in '50.125+1.432-1.210='.split('')) {
      p.press(k);
    }
    expect(p.display, '50.347');
    expect(p.history.single.expression, '50.125+1.432-1.210');
    p.press('M+');
    p.press('C');
    p.press('MR');
    expect(p.display, '50.347');
    p.press('C');
    for (final k in '2+3*4='.split('')) {
      p.press(k);
    }
    expect(p.display, '14');
    p.press('CE');
    p.press('0');
    p.press('1/x');
    expect(p.invalid, isTrue);
  });
  test('Station readings carry forward and history survives draft restoration',
      () {
    final p = ElevationPad();
    for (final (i, value) in ['50', '1.571', '1.385'].indexed) {
      p.select(i);
      for (final k in value.split('')) {
        p.press(k);
      }
    }
    expect(p.sight, closeTo(51.571, 1e-10));
    expect(p.diff, closeTo(.186, 1e-10));
    expect(p.records.single.value, closeTo(50.186, 1e-10));
    p.carry();
    expect(p.inputs, ['50.186', '', '']);
    expect(p.records.length, 1);
    final restored = ElevationPad.restore(p.save());
    restored.recall(restored.history.single.value);
    restored.press('+');
    restored.press('1');
    restored.press('=');
    expect(restored.display, '51.186');
  });
  testWidgets('Hardware keys, keypad, history sheet and recall share a display',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pad = ElevationPad();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: StatefulBuilder(
                    builder: (context, set) => ElevationKeypad(
                        pad: pad, digits: 3, onChanged: () => set(() {})))))));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadAdd, character: '+');
    await tester.tap(find.byKey(const ValueKey('pad-3')));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('5 m'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pad-C')));
    await tester.tap(find.byIcon(Icons.history));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2+3'));
    await tester.pumpAndSettle();
    expect(find.text('5 m'), findsOneWidget);
  });
}
