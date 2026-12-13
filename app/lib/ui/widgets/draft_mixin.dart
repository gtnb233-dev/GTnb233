import 'dart:async';

import 'package:flutter/material.dart';

import '../../state/drafts.dart';
import '../../state/recent_results.dart';
import 'inputs.dart' show draftInputText;

/// 计算页的草稿自动保存混入。
///
/// 用法：
/// ```dart
/// class _InversePageState extends DraftFormState<InversePage> {
///   @override String get draftPageId => 'inverse';
///   @override late final Map<String, TextEditingController> draftFields =
///       {'ax': _ax, 'ay': _ay, 'bx': _bx, 'by': _by};
/// }
/// ```
/// 恢复在 `didChangeDependencies` 里做一次（此时 DraftScope 已可读），
/// 之后每个控制器的变化都会写进草稿（DraftStore 自己做 400ms 防抖）。
mixin DraftMixin<T extends StatefulWidget> on State<T> {
  /// 草稿键：同一页面对应一个键，改页面结构时要不要迁移自己判断。
  String get draftPageId;

  /// 参与草稿的字段（字段名 → 控制器）。
  Map<String, TextEditingController> get draftFields;

  /// 第一次进入、且没有草稿时用的初值；草稿里缺某个字段就用它补。
  Map<String, String> get draftDefaults => const {};

  // 非文本计算参数与观测值共同参与落盘、版本快照和撤销。
  Map<String, String> get draftOptions => const {};
  void restoreDraftOptions(Map<String, String> snapshot) {}

  void saveDraftOptions() {
    if (_suppressDraft || _store == null || !_rememberChange()) return;
    drafts.putAll(draftPageId, draftOptions);
  }

  static const int _maxHistory = 40;

  bool _draftBound = false;
  bool _suppressDraft = false;
  final Map<String, VoidCallback> _draftListeners = {};
  final List<Map<String, String>> _undoStack = [];
  final List<Map<String, String>> _redoStack = [];
  Map<String, String> _lastSnapshot = const {};
  DraftStore? _store;
  int _lastRestoreRevision = 0;

  void _onStoreChanged() {
    final store = _store;
    if (store == null || !mounted) return;
    final rev = store.restoreRevision(draftPageId);
    if (rev != _lastRestoreRevision) {
      _lastRestoreRevision = rev;
      final snapshot = store.read(draftPageId);
      _applySnapshot(snapshot);
      onDraftRestored(snapshot);
    }
  }

  /// 子类可覆写，在外部快照恢复或智能导入写回草稿后同步刷新动态行与计算结果。
  void onDraftRestored(Map<String, String> snapshot) {}

  /// 供页面在导出/清空前取用。
  DraftStore get drafts => _store ?? DraftScope.read(context);

  /// 当前页面所属项目分组（可选）。
  String? get draftProject => drafts.projectOf(draftPageId);

  /// 设置当前页面所属项目分组。
  Future<void> setDraftProject(String? project) =>
      drafts.setProject(draftPageId, project);

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  Map<String, String> _captureSnapshot() => {
        ...draftOptions,
        for (final entry in draftFields.entries)
          entry.key: draftInputText(entry.value),
      };

  bool _rememberChange() {
    final current = _captureSnapshot();
    if (_sameSnapshot(current, _lastSnapshot)) return false;
    if (_lastSnapshot.isNotEmpty) {
      _undoStack.add(_lastSnapshot);
      if (_undoStack.length > _maxHistory) _undoStack.removeAt(0);
      _redoStack.clear();
    }
    _lastSnapshot = current;
    return true;
  }

  bool _sameSnapshot(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  void _applySnapshot(Map<String, String> snapshot) {
    _suppressDraft = true;
    try {
      restoreDraftOptions(snapshot);
      draftFields.forEach((field, controller) {
        final next = snapshot[field] ?? '';
        if (controller.text != next) {
          controller.text = next;
        }
      });
    } finally {
      _suppressDraft = false;
    }
    _lastSnapshot = Map<String, String>.from(snapshot);
    final store = _store;
    if (store != null) {
      store.putAll(draftPageId, snapshot);
    }
    if (mounted) setState(() {});
  }

  /// 撤销上一步草稿输入变更。
  void undoDraft() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(Map<String, String>.from(_captureSnapshot()));
    final prev = _undoStack.removeLast();
    _applySnapshot(prev);
  }

  /// 重做已撤销的草稿输入变更。
  void redoDraft() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(Map<String, String>.from(_captureSnapshot()));
    final next = _redoStack.removeLast();
    _applySnapshot(next);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_draftBound) return;
    _draftBound = true;
    final store = DraftScope.read(context);
    _store = store;
    _lastRestoreRevision = store.restoreRevision(draftPageId);
    store.addListener(_onStoreChanged);
    final saved = store.read(draftPageId);
    restoreDraftOptions(saved);
    draftFields.forEach((field, controller) {
      // 仅恢复已存字段；打开空白页和移动光标都不创建草稿。
      final restored = saved[field];
      if (restored != null && controller.text != restored) {
        controller.text = restored;
      }
      void listener() {
        if (!_suppressDraft && _rememberChange()) {
          store.put(draftPageId, field, draftInputText(controller));
          if (draftOptions.isNotEmpty) store.putAll(draftPageId, draftOptions);
        }
      }

      controller.addListener(listener);
      _draftListeners[field] = listener;
    });
    _lastSnapshot = _captureSnapshot();
  }

  /// 清空草稿：先同步恢复空白/初值（屏蔽监听避免回写），再异步删掉已存草稿。
  Future<void> clearDraft() async {
    _undoStack.add(Map<String, String>.from(_captureSnapshot()));
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    _suppressDraft = true;
    try {
      restoreDraftOptions(const {});
      draftFields.forEach((field, controller) {
        final d = draftDefaults[field] ?? '';
        if (controller.text != d) {
          controller.text = d;
        }
      });
    } finally {
      _suppressDraft = false;
    }
    _lastSnapshot = _captureSnapshot();
    final store = _store;
    if (store != null) {
      await store.clear(draftPageId);
    }
  }

  @override
  void dispose() {
    // 先把还在防抖窗口里的内容落盘，再取消监听：只取消不落盘会丢最后一次输入，
    // 只落盘不取消又会留下 pending Timer（widget 测试直接报 A Timer is still pending）。
    final store = _store;
    if (store != null) {
      store.removeListener(_onStoreChanged);
      unawaited(store.flushPage(draftPageId, notify: false));
    }
    draftFields.forEach((field, controller) {
      final l = _draftListeners[field];
      if (l != null) controller.removeListener(l);
    });
    _draftListeners.clear();
    super.dispose();
  }
}

/// 仅用于页面独占控制器的固定表单。动态手簿和外部控制器仍由原组件释放。
abstract class DraftFormState<T extends StatefulWidget> extends State<T>
    with DraftMixin<T> {
  Iterable<FocusNode> get fieldFocusNodes => const [];

  @protected
  void onFormReady() {}

  @override
  void initState() {
    super.initState();
    // 等 didChangeDependencies 恢复草稿后再接收上页带入的坐标。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) onFormReady();
    });
  }

  @protected
  void applyCarriedPoint(
    TextEditingController x,
    TextEditingController y, {
    String? toolId,
  }) {
    final point = RecentResultScope.maybeRead(context)
        ?.consumeCarry(toolId ?? draftPageId);
    if (point == null) return;
    x.text = RecentResultBus.formatMetersForDisplay(context, point.xMeters);
    y.text = RecentResultBus.formatMetersForDisplay(context, point.yMeters);
  }

  @override
  void dispose() {
    // DraftMixin 先移除监听器，再释放表单独占的输入控制器。
    final fields = draftFields.values.toSet();
    super.dispose();
    for (final controller in fields) {
      controller.dispose();
    }
    for (final node in fieldFocusNodes) {
      node.dispose();
    }
  }
}
