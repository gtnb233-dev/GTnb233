import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/survey_strings.dart';
import '../nav/tools.dart';
import '../ui/tool_router.dart';
import '../ui/widgets/overlays.dart';
import 'control_points.dart';
import 'settings.dart';

/// 任一计算页产出的临时成果点（坐标单位统一按米存储，与 survey_core / ControlPointStore 一致）。
@immutable
class RecentComputedPoint {
  const RecentComputedPoint({
    required this.name,
    required this.xMeters,
    required this.yMeters,
    this.hMeters,
    required this.sourceToolId,
    required this.sourceLabel,
    required this.createdAt,
  });

  final String name;
  final double xMeters;
  final double yMeters;
  final double? hMeters;
  final String sourceToolId;
  final String sourceLabel;
  final DateTime createdAt;

  bool sameCoords(RecentComputedPoint other) =>
      (xMeters - other.xMeters).abs() < 1e-4 &&
      (yMeters - other.yMeters).abs() < 1e-4 &&
      ((hMeters == null && other.hMeters == null) ||
          (hMeters != null &&
              other.hMeters != null &&
              (hMeters! - other.hMeters!).abs() < 1e-4));
}

/// 跨工具「最近计算成果」轻量总线。
///
/// 1. 保留最近 3 个刚算出的临时成果点，供坐标录入行的点号联想下拉置顶引用；
/// 2. 支持「带入下一工具」一次性接力传参，目标页面打开后自动消费并填入主坐标槽；
/// 3. 提供一键写入 [ControlPointStore] 的去重更新辅助方法。
class RecentResultBus extends ChangeNotifier {
  RecentResultBus();

  static const int maxRecentPoints = 3;

  final List<RecentComputedPoint> _recent = <RecentComputedPoint>[];
  RecentComputedPoint? _pendingCarry;
  String? _pendingTargetToolId;

  List<RecentComputedPoint> get recentPoints => List.unmodifiable(_recent);

  /// 记录刚算出的临时点（自动按坐标去重，最多保留最新 3 条）。
  void recordPoint({
    required String name,
    required double xMeters,
    required double yMeters,
    double? hMeters,
    required String sourceToolId,
    required String sourceLabel,
  }) {
    if (!xMeters.isFinite || !yMeters.isFinite) return;
    final cleanName = name.trim().isEmpty ? 'P' : name.trim();
    final next = RecentComputedPoint(
      name: cleanName,
      xMeters: xMeters,
      yMeters: yMeters,
      hMeters: hMeters != null && hMeters.isFinite ? hMeters : null,
      sourceToolId: sourceToolId,
      sourceLabel: sourceLabel,
      createdAt: DateTime.now(),
    );
    final idx = _recent.indexWhere((p) => p.sameCoords(next));
    if (idx == 0 && _recent.first.name == next.name) return;
    if (idx >= 0) {
      _recent.removeAt(idx);
    }
    _recent.insert(0, next);
    if (_recent.length > maxRecentPoints) {
      _recent.removeRange(maxRecentPoints, _recent.length);
    }
    notifyListeners();
  }

  /// 暂存待接力到下一工具的成果点，随后跳转到目标工具。
  void stageCarry(RecentComputedPoint point, {required String targetToolId}) {
    recordPoint(
      name: point.name,
      xMeters: point.xMeters,
      yMeters: point.yMeters,
      hMeters: point.hMeters,
      sourceToolId: point.sourceToolId,
      sourceLabel: point.sourceLabel,
    );
    _pendingCarry = point;
    _pendingTargetToolId = targetToolId;
    notifyListeners();
  }

  /// 目标页面初始化或切入时消费待接力成果点（单次生效）。
  RecentComputedPoint? consumeCarry(String toolId) {
    if (_pendingCarry == null || _pendingTargetToolId != toolId) return null;
    final pt = _pendingCarry;
    _pendingCarry = null;
    _pendingTargetToolId = null;
    return pt;
  }

  void clear() {
    _recent.clear();
    _pendingCarry = null;
    _pendingTargetToolId = null;
    notifyListeners();
  }

  /// 一键将计算成果点写入控制点库（若同名存在则更新，否则新增）。
  static Future<bool> saveToControlPoints(
    BuildContext context,
    RecentComputedPoint point,
  ) async {
    final store = ControlPointScope.maybeRead(context);
    if (store == null) return false;
    final existing = store.byName(point.name);
    if (existing != null) {
      await store.update(
        existing.copyWith(
          x: point.xMeters,
          y: point.yMeters,
          h: point.hMeters ?? existing.h,
          note: point.sourceLabel,
        ),
      );
      if (context.mounted) {
        SurveyToast.success(
          context,
          context.tr('已更新控制点 {name}', {'name': point.name}),
        );
      }
      return true;
    }
    await store.add(
      name: point.name,
      x: point.xMeters,
      y: point.yMeters,
      h: point.hMeters,
      group: '计算成果',
      note: point.sourceLabel,
    );
    if (context.mounted) {
      SurveyToast.success(
        context,
        context.tr('已存入控制点库：{name}', {'name': point.name}),
      );
    }
    return true;
  }

  /// 将成果点带入指定目标工具并跳转。
  static void carryToTool(
    BuildContext context, {
    required RecentComputedPoint point,
    required String targetToolId,
  }) {
    final bus = RecentResultScope.maybeRead(context);
    bus?.stageCarry(point, targetToolId: targetToolId);
    if (targetToolId == 'resection') {
      final tool = toolById('intersection');
      if (tool != null) {
        unawaited(openTool(context, tool, draftId: 'intersection/resection'));
      }
      return;
    }
    final tool = toolById(targetToolId);
    if (tool != null) {
      unawaited(openTool(context, tool));
    }
  }

  /// 按当前全局长度单位格式化米制坐标文本。
  static String formatMetersForDisplay(BuildContext context, double meters) {
    final s = SettingsScope.maybeRead(context);
    final u = s?.lengthUnit ?? LengthUnit.meter;
    final d = u.displayDigits(s?.coordDigits ?? 3);
    return u.fromMeters(meters).toStringAsFixed(d);
  }
}

/// 将 [RecentResultBus] 注入组件树，供各工具页与坐标联想行共享。
class RecentResultScope extends InheritedNotifier<RecentResultBus> {
  const RecentResultScope({
    super.key,
    required RecentResultBus bus,
    required super.child,
  }) : super(notifier: bus);

  static RecentResultBus? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RecentResultScope>()?.notifier;

  static RecentResultBus? maybeRead(BuildContext context) => context
      .getInheritedWidgetOfExactType<RecentResultScope>()
      ?.notifier;
}
