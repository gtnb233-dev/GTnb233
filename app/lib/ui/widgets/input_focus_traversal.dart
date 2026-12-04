import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 仅限当前页面可见文本输入框（[EditableText]）的焦点遍历策略。
///
/// 在输入区按 Tab / Shift+Tab 时，仅在当前独立 [FocusScope] 内的可编辑文本输入格之间
/// 按行从左到右、从上到下循环切换，绝不误聚焦到行尾删除图标、选项 Chip、工具栏按钮、
/// 结果复制按钮、侧边栏或其他页面。
class InputOnlyFocusTraversalPolicy extends FocusTraversalPolicy
    with DirectionalFocusTraversalPolicyMixin {
  InputOnlyFocusTraversalPolicy({
    this.rowTolerancePx = 10.0,
    super.requestFocusCallback,
  });

  /// 同一视觉行的纵向中心容差（像素），避免同行控件因 1~2px 基线微差导致左右顺序反转。
  final double rowTolerancePx;

  static bool _isOffstage(RenderObject renderObject) {
    RenderObject? current = renderObject;
    while (current != null) {
      if (current is RenderOffstage && current.offstage) {
        return true;
      }
      current = current.parent;
    }
    return false;
  }

  static bool isEditableInputNode(FocusNode node) {
    if (!node.canRequestFocus || node.skipTraversal) return false;
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) return false;
    final editable = ctx.findAncestorWidgetOfExactType<EditableText>();
    if (editable == null || !identical(editable.focusNode, node)) {
      return false;
    }
    if (editable.readOnly) return false;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return false;
    }
    if (_isOffstage(renderObject)) return false;
    return renderObject.size.width > 0 && renderObject.size.height > 0;
  }

  static Rect? _globalRect(FocusNode node) {
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) return null;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    final topLeft = renderObject.localToGlobal(Offset.zero);
    return topLeft & renderObject.size;
  }

  List<FocusNode> _sortedInputsInScope(FocusNode currentNode) {
    final scope = currentNode is FocusScopeNode
        ? currentNode
        : currentNode.enclosingScope;
    if (scope == null) return const <FocusNode>[];
    final inputs = <FocusNode>[];
    void walk(FocusNode node) {
      for (final child in node.children) {
        if (child is FocusScopeNode) {
          // 保持页面作用域隔离，不跨入其他独立 FocusScope。
          continue;
        }
        if (isEditableInputNode(child)) {
          inputs.add(child);
        }
        walk(child);
      }
    }

    walk(scope);
    return sortDescendants(inputs, currentNode).toList(growable: false);
  }

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    final entries = <(FocusNode, Rect)>[];
    final unpositioned = <FocusNode>[];
    for (final node in descendants) {
      if (!isEditableInputNode(node)) continue;
      final rect = _globalRect(node);
      if (rect == null) {
        unpositioned.add(node);
      } else {
        entries.add((node, rect));
      }
    }
    if (entries.length <= 1) {
      return [
        for (final e in entries) e.$1,
        ...unpositioned,
      ];
    }
    // 先按中心 Y 严格弱序排列，再按视觉行容差分桶、行内按 X 排序，避免非传递比较器导致乱序。
    entries.sort((a, b) {
      final dy = a.$2.center.dy.compareTo(b.$2.center.dy);
      if (dy != 0) return dy;
      final dx = a.$2.left.compareTo(b.$2.left);
      if (dx != 0) return dx;
      return a.$2.top.compareTo(b.$2.top);
    });
    final ordered = <FocusNode>[];
    var rowStart = 0;
    while (rowStart < entries.length) {
      final anchorY = entries[rowStart].$2.center.dy;
      var rowEnd = rowStart + 1;
      while (rowEnd < entries.length &&
          (entries[rowEnd].$2.center.dy - anchorY).abs() <= rowTolerancePx) {
        rowEnd++;
      }
      final row = entries.sublist(rowStart, rowEnd)
        ..sort((a, b) {
          final dx = a.$2.left.compareTo(b.$2.left);
          if (dx != 0) return dx;
          return a.$2.top.compareTo(b.$2.top);
        });
      for (final item in row) {
        ordered.add(item.$1);
      }
      rowStart = rowEnd;
    }
    ordered.addAll(unpositioned);
    return ordered;
  }

  @override
  bool next(FocusNode currentNode) => _move(currentNode, forward: true);

  @override
  bool previous(FocusNode currentNode) => _move(currentNode, forward: false);

  bool _move(FocusNode currentNode, {required bool forward}) {
    final inputs = _sortedInputsInScope(currentNode);
    if (inputs.isEmpty) {
      // 返回 true 阻止焦点继续冒泡逃逸到顶栏、侧栏或其他页面。
      return true;
    }
    final index = inputs.indexOf(currentNode);
    final FocusNode target;
    if (index < 0) {
      target = forward ? inputs.first : inputs.last;
    } else if (forward) {
      target = inputs[(index + 1) % inputs.length];
    } else {
      target = inputs[(index - 1 + inputs.length) % inputs.length];
    }
    requestFocusCallback(target);
    return true;
  }
}

/// 页面级独立输入焦点遍历容器。
///
/// 每个页面持有独立 [FocusScopeNode]，切页后自动隔离并释放；在容器内按 Tab / Shift+Tab
/// 严格仅在当前页面可见输入框之间循环切换。
class InputOnlyFocusTraversalGroup extends StatefulWidget {
  const InputOnlyFocusTraversalGroup({
    super.key,
    required this.child,
    this.debugLabel,
    this.canRequestFocus = true,
  });

  final Widget child;
  final String? debugLabel;
  final bool canRequestFocus;

  @override
  State<InputOnlyFocusTraversalGroup> createState() =>
      _InputOnlyFocusTraversalGroupState();
}

class _InputOnlyFocusTraversalGroupState
    extends State<InputOnlyFocusTraversalGroup> {
  late final FocusScopeNode _scopeNode = FocusScopeNode(
    debugLabel: widget.debugLabel ?? 'InputOnlyPageScope',
  );
  late final InputOnlyFocusTraversalPolicy _policy =
      InputOnlyFocusTraversalPolicy();

  @override
  void dispose() {
    _scopeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      node: _scopeNode,
      canRequestFocus: widget.canRequestFocus,
      child: FocusTraversalGroup(
        policy: _policy,
        child: widget.child,
      ),
    );
  }
}

/// 将非输入控件从键盘 Tab 遍历链中排除，同时完整保留鼠标点击与触摸交互。
class SkipFocusTraversal extends StatelessWidget {
  const SkipFocusTraversal({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocusTraversal(child: child);
  }
}
