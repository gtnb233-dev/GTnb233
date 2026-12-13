import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_pro/l10n/survey_strings.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/theme/workspace_layout.dart';
import 'package:survey_pro/ui/pages/tools/elevation_calc_page.dart';
import 'package:survey_pro/ui/pages/tools/elevation_pad.dart';

import 'support/app_scope.dart';

void main() {
  test('Arithmetic uses operator precedence, memory and finite unary results',
      () {
    final p = ElevationPad();
    for (final k in '50.125+1.432-1.210='.split('')) {
      p.press(k);
    }
    expect(p.display, '50.347');
    expect(p.elevationDisplay, isFalse);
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

  test('Scientific trig, inverse trig, DMS, RAD, precedence and Ans reuse', () {
    final p = ElevationPad();

    // DEG 模式：cos(60) = 0.5, tan(45) = 1, sin(30) = 0.5, asin(0.5) = 30
    p.press('cos');
    for (final c in '60)='.split('')) {
      p.press(c);
    }
    expect(p.display, '0.5');
    expect(p.elevationDisplay, isFalse);

    // Ans 复用：Ans * 10 = 5
    p.press('Ans');
    for (final c in '*10='.split('')) {
      p.press(c);
    }
    expect(p.display, '5');

    // tan(45) = 1
    p.press('tan');
    for (final c in '45)='.split('')) {
      p.press(c);
    }
    expect(p.display, '1');

    // sin(30) = 0.5
    p.press('sin');
    for (final c in '30)='.split('')) {
      p.press(c);
    }
    expect(p.display, '0.5');

    // asin(0.5) = 30（角度制）
    p.press('asin');
    for (final c in '0.5)='.split('')) {
      p.press(c);
    }
    expect(p.display, '30');

    // 括号优先级与复合测量表达式
    for (final c in '(2+3)*(4+5)='.split('')) {
      p.press(c);
    }
    expect(p.display, '45');

    // sqrt(120^2 + 85^2)
    p.press('C');
    p.press('√x');
    for (final c in '120'.split('')) {
      p.press(c);
    }
    p.press('x²');
    p.press('+');
    for (final c in '85'.split('')) {
      p.press(c);
    }
    p.press('x²');
    p.press(')');
    p.press('=');
    expect(
      double.parse(p.display),
      closeTo(math.sqrt(120 * 120 + 85 * 85), 1e-9),
    );

    // 100 + 250 * tan(5.5) + 1.52 - 1.60
    p.press('C');
    for (final c in '100+250*'.split('')) {
      p.press(c);
    }
    p.press('tan');
    for (final c in '5.5)+1.52-1.60='.split('')) {
      p.press(c);
    }
    expect(
      double.parse(p.display),
      closeTo(100 + 250 * math.tan(5.5 * math.pi / 180) + 1.52 - 1.60, 1e-9),
    );

    // DMS 模式：tan(5°30'00") 与度分秒互转
    p.setAngleMode(CalcAngleMode.dms);
    p.press('C');
    p.press('tan');
    for (final c in '5'.split('')) {
      p.press(c);
    }
    p.press('dms');
    for (final c in '30'.split('')) {
      p.press(c);
    }
    p.press('dms');
    for (final c in '00'.split('')) {
      p.press(c);
    }
    p.press('dms');
    p.press(')');
    p.press('=');
    expect(p.previous, 'tan(5°30′00″)');
    expect(
      double.parse(p.display),
      closeTo(math.tan(5.5 * math.pi / 180), 1e-10),
    );

    // 直接键入 ASCII 度分秒 250 * tan(5°30'00")
    p.press('C');
    for (final c in "250*tan(5°30'00\")=".split('')) {
      p.typeChar(c);
    }
    expect(
      double.parse(p.display),
      closeTo(250 * math.tan(5.5 * math.pi / 180), 1e-9),
    );

    // ° ′ ″ 结果互转：5.5 <-> 5°30′00″
    p.press('C');
    for (final c in '5.5='.split('')) {
      p.press(c);
    }
    expect(p.display, '5.5');
    p.press('dms');
    expect(p.display, '5°30′00″');
    p.press('dms');
    expect(p.display, '5.5');

    // RAD 模式：sin(π/6) = 0.5, asin(0.5) = π/6
    p.setAngleMode(CalcAngleMode.rad);
    p.press('C');
    p.press('sin');
    p.press('π');
    for (final c in '/6)='.split('')) {
      p.press(c);
    }
    expect(p.display, '0.5');

    p.press('asin');
    for (final c in '0.5)='.split('')) {
      p.press(c);
    }
    expect(double.parse(p.display), closeTo(math.pi / 6, 1e-10));

    // 边界非法输入
    p.setAngleMode(CalcAngleMode.deg);
    p.press('C');
    p.press('tan');
    for (final c in '90)='.split('')) {
      p.press(c);
    }
    expect(p.invalid, isTrue);

    p.press('C');
    p.press('asin');
    for (final c in '2)='.split('')) {
      p.press(c);
    }
    expect(p.invalid, isTrue);
  });

  test('Station readings carry forward, fillSlot and draft restoration', () {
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

    // 科学计算结果一键填入高程槽位
    p.press('C');
    p.press('cos');
    for (final c in '60)='.split('')) {
      p.press(c);
    }
    expect(p.elevationDisplay, isFalse);
    p.fillSlot(0);
    expect(p.inputs[0], '0.5');
    expect(p.elevationDisplay, isTrue);

    final restored = ElevationPad.restore(p.save());
    restored.recall(restored.history.last.value);
    restored.press('+');
    restored.press('1');
    restored.press('=');
    expect(restored.display, '51.186');

    // 旧版 v1.3.0-beta.2 草稿 JSON 恢复兼容性（无 elevationDisplay / expr 字段）
    const legacyJson =
        '{"dismissed":null,"entry":"50.186","prefix":"","previous":"H_A 50 + a 1.571 − b 1.385","slot":null,"inputs":["50","1.571","1.385"],"finished":true,"history":[["H_A 50 + a 1.571 − b 1.385",50.186]]}';
    final legacy = ElevationPad.restore(legacyJson);
    expect(legacy.display, '50.186');
    expect(legacy.elevationDisplay, isTrue);
    expect(legacy.inputs, ['50', '1.571', '1.385']);
  });

  test('Regression: sign toggle precedence, DMS mode output, elevationDisplay reset and edge cases',
      () {
    final p = ElevationPad();

    // 1) ± 符号切换不注入未闭合括号：10 * (-5) + 2 = -48（而非 10 * (-5 + 2) = -30）
    for (final k in ['1', '0', '*', '5', '±', '+', '2', '=']) {
      p.press(k);
    }
    expect(p.display, '-48');

    // cos(-30) 与 10 + 5 ± = 5
    p.press('C');
    p.press('cos');
    for (final k in ['3', '0', '±', ')', '=']) {
      p.press(k);
    }
    expect(double.parse(p.display), closeTo(math.cos(30 * math.pi / 180), 1e-10));

    p.press('C');
    for (final k in ['1', '0', '+', '5', '±', '=']) {
      p.press(k);
    }
    expect(p.display, '5');

    // 2) DMS 模式下反三角与纯度分秒运算自动输出度分秒，正三角仍输出无量纲小数
    p.setAngleMode(CalcAngleMode.dms);
    p.press('C');
    p.press('asin');
    for (final k in '0.5)='.split('')) {
      p.press(k);
    }
    expect(p.display, '30°00′00″');
    p.press('dms');
    expect(p.display, '30');
    p.press('dms');
    expect(p.display, '30°00′00″');

    // 纯度分秒加法自动输出度分秒
    p.press('C');
    for (final c in "5°30'00\"+2°15'30\"=".split('')) {
      p.typeChar(c);
    }
    expect(p.display, '7°45′30″');

    // 切换到 DEG 模式立即恢复十进制度显示
    p.setAngleMode(CalcAngleMode.deg);
    expect(double.parse(p.display), closeTo(7 + 45 / 60 + 30 / 3600, 1e-10));

    // 3) 高程结果后切换科学计算 / CE / DMS / 键盘输入，立即清除 elevationDisplay（不拼 m）
    p.press('C');
    for (final (i, value) in ['50', '1.5', '1.2'].indexed) {
      p.select(i);
      for (final k in value.split('')) {
        p.press(k);
      }
    }
    p.press('=');
    expect(p.elevationDisplay, isTrue);
    expect(p.display, '50.3');

    p.press('cos');
    expect(p.elevationDisplay, isFalse);
    expect(p.display, 'cos(');

    p.recall(50.3, elevation: true);
    expect(p.elevationDisplay, isTrue);
    p.press('CE');
    expect(p.elevationDisplay, isFalse);
    expect(p.display, '0');

    p.recall(50.3, elevation: true);
    p.press('dms');
    expect(p.elevationDisplay, isFalse);
    expect(p.display, '50°18′00″');

    p.recall(50.3, elevation: true);
    for (final c in 'sin(30)'.split('')) {
      p.typeChar(c);
    }
    expect(p.elevationDisplay, isFalse);

    // 4) 孤立 ° ′ ″ 保护、√9 一元前缀、x² 记入历史、负零 DMS 格式化
    p.press('C');
    p.press('tan');
    p.press('dms');
    expect(p.expr, 'tan('); // 无数字时不插入孤立 °

    p.press('C');
    for (final c in '2√9='.split('')) {
      p.typeChar(c);
    }
    expect(p.display, '6');

    p.press('x²');
    expect(p.display, '36');
    expect(p.history.first.expression, '(6)²');
    expect(p.history.first.value, 36);

    expect(ElevationPad.formatDms(-1e-10), '0°00′00″');
  });

  testWidgets(
      'Hardware keys, scientific keypad, 2nd inverse trig, no-m pure display and history recall',
      (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pad = ElevationPad();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: SurveyStrings.delegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, set) => ElevationKeypad(
              pad: pad,
              digits: 3,
              onChanged: () => set(() {}),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 实体键盘 + 小键盘数字（无 character 回退）+ 按键混合：2+3 = 5（不带 m）
    await tester.sendKeyEvent(LogicalKeyboardKey.numpad2);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadAdd, character: '+');
    await tester.tap(find.byKey(const ValueKey('pad-3')));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('5'), findsWidgets);
    expect(find.text('5 m'), findsNothing);

    // 科学按键：cos(60) = 0.5（纯三角结果不带 m）
    await tester.tap(find.byKey(const ValueKey('pad-cos')));
    await tester.tap(find.byKey(const ValueKey('pad-6')));
    await tester.tap(find.byKey(const ValueKey('pad-0')));
    await tester.tap(find.byKey(const ValueKey('pad-)')));
    await tester.tap(find.byKey(const ValueKey('pad-=')));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('elev-display'))).data,
      '0.5',
    );
    expect(find.text('0.5 m'), findsNothing);

    // 2nd 切换反三角：asin(0.5) = 30
    await tester.tap(find.byKey(const ValueKey('pad-2nd')));
    await tester.pump();
    expect(find.text('asin'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pad-sin')));
    await tester.tap(find.byKey(const ValueKey('pad-0')));
    await tester.tap(find.byKey(const ValueKey('pad-.')));
    await tester.tap(find.byKey(const ValueKey('pad-5')));
    await tester.tap(find.byKey(const ValueKey('pad-=')));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('elev-display'))).data,
      '30',
    );

    // 历史回填表达式与结果
    await tester.tap(find.byKey(const ValueKey('pad-C')));
    await tester.tap(find.byIcon(Icons.history));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2+3'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('elev-expression'))).data,
      '2+3',
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('elev-display'))).data,
      '5',
    );

    // 一键填入高程槽位后，显示单位 m
    await tester.tap(find.byKey(const ValueKey('elev-fill-slot')));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('elev-display'))).data,
      '5 m',
    );
    expect(pad.inputs[0], '5');
  });

  testWidgets('ElevationCalcPage removes redundant bottom leveling ExpansionTile',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = AppSettings();
    await settings.setLanguage(AppLanguage.chinese);
    await tester.pumpWidget(
      AppScope(
        settings: settings,
        child: MaterialApp(
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: SurveyStrings.delegates,
          home: const ElevationCalcPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.text('水准高程'), findsNothing);
    expect(find.byKey(const ValueKey('pad-angle-mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-sin')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-cos')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-tan')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-e')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pad-2nd')));
    await tester.pump();
    expect(find.byKey(const ValueKey('pad-Ans')), findsOneWidget);
    expect(find.text('asin'), findsOneWidget);
    expect(find.text('!'), findsOneWidget);
  });

  test('Section 6 scientific pad: %, !, log, ln, 00, livePreview, deg/dms', () {
    final p = ElevationPad();
    // 50% = 0.5
    p.press('5');
    p.press('0');
    p.press('%');
    expect(p.livePreview, '0.5');
    p.press('=');
    expect(p.display, '0.5');

    // 5! = 120
    p.press('AC');
    p.press('5');
    p.press('!');
    expect(p.livePreview, '120');
    p.press('=');
    expect(p.display, '120');

    // log(100) = 2, ln(e) = 1
    p.press('AC');
    p.press('log');
    p.press('1');
    p.press('00');
    p.press(')');
    p.press('=');
    expect(p.display, '2');

    p.press('AC');
    p.press('ln');
    p.press('e');
    p.press(')');
    p.press('=');
    expect(p.display, '1');

    // deg <-> dms toggle & rad mode
    expect(p.angleMode, CalcAngleMode.deg);
    p.press('deg');
    expect(p.angleMode, CalcAngleMode.dms);
    p.press('deg');
    expect(p.angleMode, CalcAngleMode.deg);
    p.press('rad');
    expect(p.angleMode, CalcAngleMode.rad);
    p.press('deg');
    expect(p.angleMode, CalcAngleMode.deg);
  });

  testWidgets(
      'Android portrait iOS 26 liquid glass calculator: mode popover, 6x5+4x5 two-tier sci, open-canvas bloom, convert hub',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = AppSettings();
    await settings.setLanguage(AppLanguage.chinese);
    await tester.pumpWidget(
      WorkspaceHost(
        android: true,
        child: AppScope(
          settings: settings,
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: SurveyStrings.delegates,
            home: const ElevationCalcPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 安卓端对标 ColorOS 常驻居中模式分段胶囊（竖屏 基础|科学|换算），右侧保留历史与设置
    expect(find.byKey(const ValueKey('elevation-calc-mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('calc-history-btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('calc-settings-btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-±')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-%')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-sin')), findsNothing);

    // 开放画布千分位直显算式（5555÷ -> 5,555÷）与按下微移不吞键
    await tester.tap(find.byKey(const ValueKey('pad-5')));
    await tester.tap(find.byKey(const ValueKey('pad-5')));
    await tester.tap(find.byKey(const ValueKey('pad-5')));
    await tester.tap(find.byKey(const ValueKey('pad-5')));
    final divCenter = tester.getCenter(find.byKey(const ValueKey('pad-/')));
    final divGesture = await tester.startGesture(divCenter);
    await tester.pump(const Duration(milliseconds: 50));
    await divGesture.moveBy(const Offset(10, 6));
    await tester.pump(const Duration(milliseconds: 30));
    await divGesture.up();
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('elev-display'))).data,
      '5,555÷',
    );
    await tester.tap(find.byKey(const ValueKey('pad-C')));
    await tester.pumpAndSettle();

    // 实时预览 + 计算
    await tester.tap(find.byKey(const ValueKey('pad-2')));
    await tester.tap(find.byKey(const ValueKey('pad-+')));
    await tester.tap(find.byKey(const ValueKey('pad-3')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('elev-live-preview'))).data,
      '= 5',
    );

    // 空历史时点击历史按钮弹出提示
    await tester.tap(find.byKey(const ValueKey('calc-history-btn')));
    await tester.pump();
    expect(find.text('暂无历史记录'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));

    // 打开右上角锚点设置浮窗
    await tester.tap(find.byKey(const ValueKey('calc-settings-btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('calc-setting-haptic')), findsOneWidget);
    expect(find.byKey(const ValueKey('calc-setting-round')), findsOneWidget);
    expect(find.text('小数显示位数'), findsOneWidget);
    await tester.tapAt(const Offset(10, 800));
    await tester.pumpAndSettle();

    // 通过顶部常驻分段胶囊切至科学模式：上方 6×5 科学网格 + 下方 4×5 宽胶囊数字键
    final modeSeg = find.byKey(const ValueKey('elevation-calc-mode'));
    expect(find.text('= 5'), findsOneWidget);
    await tester.tap(find.descendant(of: modeSeg, matching: find.text('科学')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pad-sin')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-log')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-ln')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-dms')), findsOneWidget);
    expect(find.byKey(const ValueKey('calc-angle-indicator')), findsOneWidget);

    // 通过顶部常驻分段胶囊切至换算页：分组卡片 + 进制 FF -> 255 + 水准转点顺推
    await tester.tap(find.descendant(of: modeSeg, matching: find.text('换算')));
    await tester.pumpAndSettle();
    expect(find.text('水准单站与转点高程'), findsOneWidget);
    expect(find.text('三角高程'), findsOneWidget);
    expect(find.text('测量公式'), findsOneWidget);
    expect(find.text('进制'), findsOneWidget);

    // 进制互转：HEX FF -> DEC 255
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('convert-item-radix')),
      120,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('calc-convert-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('convert-item-radix')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('HEX'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('calc-radix-input')),
        matching: find.byType(TextField),
      ),
      'FF',
    );
    await tester.pumpAndSettle();
    expect(find.text('255'), findsOneWidget);
    expect(find.text('11111111'), findsOneWidget);

    // 返回换算列表 -> 水准单站高程 -> 转点顺推
    await tester.tap(find.byKey(const ValueKey('calc-sub-back')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('convert-item-levelingStation')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('load-sample-btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('50.186'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('elev-lev-carry')));
    await tester.pumpAndSettle();
    final haField = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const ValueKey('elev-lev-ha')),
        matching: find.byType(TextField),
      ),
    );
    expect(haField.controller!.text, '50.186');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android tablet landscape uses spacious 7-col (3:4.8) split and mode popover',
      (tester) async {
    tester.view.physicalSize = const Size(1024, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = AppSettings();
    await settings.setLanguage(AppLanguage.chinese);
    await tester.pumpWidget(
      WorkspaceHost(
        android: true,
        child: AppScope(
          settings: settings,
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: SurveyStrings.delegates,
            home: const ElevationCalcPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final modeSeg = find.byKey(const ValueKey('elevation-calc-mode'));
    expect(modeSeg, findsOneWidget);
    expect(find.descendant(of: modeSeg, matching: find.text('计算')),
        findsOneWidget);
    expect(find.descendant(of: modeSeg, matching: find.text('换算')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('pad-sin')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-7')), findsOneWidget);
    // 校验横屏 3:4.8 分栏中右侧数字键显著宽于左侧科学键且呈舒展宽胶囊（宽/高 >= 1.5）
    final sinRect = tester.getRect(find.byKey(const ValueKey('pad-sin')));
    final sevenRect = tester.getRect(find.byKey(const ValueKey('pad-7')));
    expect(sevenRect.width, greaterThan(sinRect.width));
    expect(sevenRect.width / sevenRect.height, greaterThanOrEqualTo(1.5));

    // 横屏点击顶部「换算」直达换算页，顶部「计算」常驻一键秒切回
    await tester.tap(find.descendant(of: modeSeg, matching: find.text('换算')));
    await tester.pumpAndSettle();
    expect(find.text('水准单站与转点高程'), findsOneWidget);
    await tester.tap(find.descendant(of: modeSeg, matching: find.text('计算')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pad-sin')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ColorOS floating narrow window (280x480) fits with zero overflow',
      (tester) async {
    tester.view.physicalSize = const Size(280, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = AppSettings();
    await settings.setLanguage(AppLanguage.chinese);
    await tester.pumpWidget(
      WorkspaceHost(
        android: true,
        child: AppScope(
          settings: settings,
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: SurveyStrings.delegates,
            home: const ElevationCalcPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('elevation-calc-mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-9')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pad-9')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('elev-display'))).data,
      '9',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Tablet portrait (800x1280) renders 6x5 sci above 4x5 wide capsules with clean Deg baseline',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = AppSettings();
    await settings.setLanguage(AppLanguage.chinese);
    await tester.pumpWidget(
      WorkspaceHost(
        android: true,
        child: AppScope(
          settings: settings,
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: SurveyStrings.delegates,
            home: const ElevationCalcPage(initialTab: 'scientific'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 左下基线纯文本角制，无浮动 DEG 胶囊
    expect(find.text('DEG'), findsNothing);
    expect(find.byKey(const ValueKey('calc-angle-indicator')), findsOneWidget);
    expect(find.text('Deg'), findsOneWidget);

    // 校验 6×5 科学键在上方，4×5 宽胶囊数字键在下方且全宽对齐
    final sinRect = tester.getRect(find.byKey(const ValueKey('pad-sin')));
    final sevenRect = tester.getRect(find.byKey(const ValueKey('pad-7')));
    final eqRect = tester.getRect(find.byKey(const ValueKey('pad-=')));
    final dispRect = tester.getRect(find.byKey(const ValueKey('elev-display')));
    expect(sinRect.bottom, lessThan(sevenRect.top));
    expect(sevenRect.width / sevenRect.height, greaterThanOrEqualTo(1.8));
    expect(eqRect.right, greaterThanOrEqualTo(770));
    expect((eqRect.right - dispRect.right).abs(), lessThanOrEqualTo(12));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Portrait phone (411x914, English) shows all 3 mode tabs unclipped and ASCII superscript power keys',
      (tester) async {
    tester.view.physicalSize = const Size(411, 914);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = AppSettings();
    await settings.setLanguage(AppLanguage.english);
    await tester.pumpWidget(
      WorkspaceHost(
        android: true,
        child: AppScope(
          settings: settings,
          child: MaterialApp(
            locale: const Locale('en', 'US'),
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: SurveyStrings.delegates,
            home: ElevationCalcPage(
              initialTab: 'scientific',
              onExitToHome: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final modeSeg = find.byKey(const ValueKey('elevation-calc-mode'));
    final historyBtn = find.byKey(const ValueKey('calc-history-btn'));
    final convertTxt = find.descendant(of: modeSeg, matching: find.text('Convert'));
    expect(find.descendant(of: modeSeg, matching: find.text('Basic')), findsOneWidget);
    expect(find.descendant(of: modeSeg, matching: find.text('Scientific')), findsOneWidget);
    expect(convertTxt, findsOneWidget);

    // 确认 Convert 标签完全落在右侧历史按钮之前、无横向裁切，且可直接点中切换。
    final convertRect = tester.getRect(convertTxt);
    final historyRect = tester.getRect(historyBtn);
    expect(convertRect.right, lessThan(historyRect.left));

    // 确认幂函数键帽使用 ASCII 底数+上标（非易缺字的 Unicode 修饰上标 ʸ/ˣ）。
    expect(
      find.descendant(of: find.byKey(const ValueKey('pad-^')), matching: find.text('y')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(const ValueKey('pad-ex')), matching: find.text('x')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(const ValueKey('pad-10x')), matching: find.text('x')),
      findsOneWidget,
    );

    await tester.tap(convertTxt);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('calc-convert-scroll')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
