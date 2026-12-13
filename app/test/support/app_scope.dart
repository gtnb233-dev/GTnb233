import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/state/drafts.dart';
import 'package:survey_pro/state/settings.dart';
import 'package:survey_pro/ui/pages/tools/earthwork_tools.dart';
import 'package:survey_pro/ui/pages/tools/tin_workspace.dart';
import 'package:survey_pro/ui/widgets/results.dart';

/// 测试用：一次挂上 [SettingsScope]、[DraftScope] 与可选 [ControlPointScope]。
///
/// 1.2.0 起计算页都混入了 DraftMixin（草稿自动保存），裸 pump 计算页时
/// 没有 DraftScope 会 assert 失败，所以统一用这个外壳。
class AppScope extends StatelessWidget {
  const AppScope({
    super.key,
    required this.settings,
    required this.child,
    this.drafts,
    this.controlPoints,
  });

  final AppSettings settings;
  final Widget child;

  /// 需要断言草稿内容时传入自己的 store。
  final DraftStore? drafts;
  final ControlPointStore? controlPoints;

  @override
  Widget build(BuildContext context) {
    Widget inner = SettingsScope(settings: settings, child: child);
    if (controlPoints != null) {
      inner = ControlPointScope(store: controlPoints!, child: inner);
    }
    return DraftScope(
      store: drafts ?? DraftStore(),
      child: inner,
    );
  }
}

/// 触发当前页面内置的「填入示例 / 载入教材算例」入口（适配全工具默认空白态）。
Future<void> loadPageSample(WidgetTester tester) async {
  await _tapPageSample(tester);
  if ([AreaPage, EarthworkPage, TinWorkspacePage, TinWorkspaceView]
      .any((type) => find.byType(type).evaluate().isNotEmpty)) {
    await waitForSurveyResults(tester);
  }
}

// pumpAndSettle 只等待 Flutter 帧。后台 isolate 的端口需要真实事件循环。
Future<void> waitForSurveyResults(WidgetTester tester) async {
  final deadline = Stopwatch()..start();
  while (find.byType(ResultGrid).evaluate().isEmpty) {
    if (deadline.elapsed > const Duration(seconds: 5)) {
      fail('Timed out waiting for the survey calculation');
    }
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _tapPageSample(WidgetTester tester) async {
  // 1. 若空态卡中的 load-sample-btn 存在，优先将其滚入视口并点击（不依赖弹窗/MediaQuery 尺寸）。
  final sampleBtn = find.byKey(const ValueKey('load-sample-btn'));
  if (sampleBtn.evaluate().isNotEmpty) {
    final scrollable = Scrollable.maybeOf(sampleBtn.evaluate().first);
    await tester.ensureVisible(sampleBtn.first);
    await tester.pumpAndSettle();
    final hit = sampleBtn.hitTestable();
    if (hit.evaluate().isNotEmpty) {
      await tester.tap(hit.first);
      await tester.pumpAndSettle();
      if (scrollable != null && scrollable.position.pixels > 0) {
        scrollable.position.jumpTo(0);
        await tester.pumpAndSettle();
      }
      return;
    }
  }

  // 2. 通过页面工具栏（detail-action-capsule）的「更多操作 -> 载入教材算例」触发。
  final moreZh = find.byTooltip('更多操作');
  final moreEn = find.byTooltip('More actions');
  final allMore = moreZh.evaluate().isNotEmpty ? moreZh : moreEn;
  final capsule = find.byKey(const ValueKey('detail-action-capsule'));
  final capsuleMore = capsule.evaluate().isNotEmpty
      ? find.descendant(of: capsule, matching: allMore)
      : allMore;
  final more = capsuleMore.evaluate().isNotEmpty ? capsuleMore : allMore;
  if (more.evaluate().isNotEmpty) {
    await tester.tap(more.last);
    await tester.pumpAndSettle();
    final sampleKeyItem = find.byKey(const ValueKey('more-action-sample'));
    if (sampleKeyItem.evaluate().isNotEmpty) {
      await tester.ensureVisible(sampleKeyItem.first);
      await tester.pumpAndSettle();
      await tester.tap(sampleKeyItem.first);
      await tester.pumpAndSettle();
      for (final confirmLabel in const ['载入', 'Load']) {
        final confirm = find.text(confirmLabel);
        if (confirm.evaluate().isNotEmpty) {
          await tester.tap(confirm.first);
          await tester.pumpAndSettle();
          break;
        }
      }
      return;
    }
    for (final label in const [
      '载入教材算例',
      'Load textbook example',
      '填入示例',
      'Load Sample',
    ]) {
      final item = find.text(label);
      if (item.evaluate().isNotEmpty) {
        await tester.ensureVisible(item.first);
        await tester.pumpAndSettle();
        await tester.tap(item.first);
        await tester.pumpAndSettle();
        for (final confirmLabel in const ['载入', 'Load']) {
          final confirm = find.text(confirmLabel);
          if (confirm.evaluate().isNotEmpty) {
            await tester.tap(confirm.first);
            await tester.pumpAndSettle();
            break;
          }
        }
        return;
      }
    }
    // 关闭未命中的菜单
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
  }

  // 3. 回退：将 load-sample-btn 滚入视口并点击。
  if (sampleBtn.evaluate().isNotEmpty) {
    await tester.ensureVisible(sampleBtn.first);
    await tester.pumpAndSettle();
    await tester.tap(sampleBtn.first);
    await tester.pumpAndSettle();
    return;
  }

  // 4. 回退：按按钮文本查找。
  for (final label in const ['教材算例', '填入示例', '示例', 'Load Sample', 'Sample']) {
    final btn = find.text(label);
    if (btn.evaluate().isNotEmpty) {
      await tester.ensureVisible(btn.first);
      await tester.pumpAndSettle();
      await tester.tap(btn.first);
      await tester.pumpAndSettle();
      return;
    }
  }
}
