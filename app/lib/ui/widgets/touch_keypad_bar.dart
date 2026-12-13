import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/workspace_layout.dart';
import 'input_focus_traversal.dart';

/// 当前焦点页面可注册的快捷录入动作（供安卓触屏键盘上方悬浮辅助栏调用）。
class FieldEntryController extends ChangeNotifier {
  VoidCallback? _onAddRow;
  bool _disposed = false;

  VoidCallback? get onAddRow => _onAddRow;

  void _safeNotify() {
    if (_disposed) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.transientCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
    } else {
      notifyListeners();
    }
  }

  void register({VoidCallback? onAddRow}) {
    if (_onAddRow == onAddRow) return;
    _onAddRow = onAddRow;
    _safeNotify();
  }

  void unregister(VoidCallback? onAddRow) {
    if (_onAddRow != onAddRow) return;
    _onAddRow = null;
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class FieldEntryScope extends InheritedNotifier<FieldEntryController> {
  const FieldEntryScope({
    super.key,
    required FieldEntryController controller,
    required super.child,
  }) : super(notifier: controller);

  static FieldEntryController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FieldEntryScope>()?.notifier;

  static FieldEntryController? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<FieldEntryScope>()?.notifier;
}

/// 安卓触屏输入法上方悬浮的极简测绘快捷辅助栏。
///
/// 仅在安卓端、软键盘弹出（`viewInsets.bottom > 80`）且当前焦点为可编辑输入框时显示，
/// 提供：上一格、下一格、± 符号切换、°′″ 智能补齐、+新增行（表格页可用）、收起键盘。
class TouchKeypadAccessoryBar extends StatefulWidget {
  const TouchKeypadAccessoryBar({
    super.key,
    this.alwaysShowInTests = false,
  });

  /// 仅用于单元测试直接验证交互按钮，不受测试环境 `viewInsets == 0` 限制。
  final bool alwaysShowInTests;

  @override
  State<TouchKeypadAccessoryBar> createState() =>
      _TouchKeypadAccessoryBarState();
}

class _TouchKeypadAccessoryBarState extends State<TouchKeypadAccessoryBar> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusChanged);
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  EditableTextState? _activeEditable(BuildContext context) {
    final node = FocusManager.instance.primaryFocus;
    final scope = FocusScope.of(context);
    if (node == null || !scope.descendants.contains(node)) {
      return null;
    }
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) return null;
    if (ctx is StatefulElement && ctx.state is EditableTextState) {
      return ctx.state as EditableTextState;
    }
    return ctx.findAncestorStateOfType<EditableTextState>();
  }

  void _toggleSign() {
    final editable = _activeEditable(context);
    if (editable == null) return;
    final ctrl = editable.widget.controller;
    final text = ctrl.text;
    final next = text.startsWith('-') ? text.substring(1) : '-$text';
    ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    editable.widget.onChanged?.call(next);
  }

  void _insertNextDmsSymbol() {
    final editable = _activeEditable(context);
    if (editable == null) return;
    final ctrl = editable.widget.controller;
    final text = ctrl.text;
    final String sym;
    if (!text.contains('°')) {
      sym = '°';
    } else if (!text.contains('′') && !text.contains("'")) {
      sym = '′';
    } else if (!text.contains('″') && !text.contains('"')) {
      sym = '″';
    } else {
      return;
    }
    final sel = ctrl.selection;
    final insertAt = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    final next =
        '${text.substring(0, insertAt)}$sym${text.substring(insertAt)}';
    ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: insertAt + sym.length),
    );
    editable.widget.onChanged?.call(next);
  }

  void _moveFocus({required bool forward}) {
    final node = FocusManager.instance.primaryFocus;
    if (node == null) return;
    if (forward) {
      final editable = _activeEditable(context);
      if (editable?.widget.onEditingComplete != null) {
        editable!.widget.onEditingComplete!();
        return;
      }
      node.nextFocus();
    } else {
      node.previousFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = WorkspaceHost.isAndroid(context);
    final insetBottom = MediaQuery.viewInsetsOf(context).bottom;
    if (!widget.alwaysShowInTests && (!isAndroid || insetBottom <= 80)) {
      return const SizedBox.shrink();
    }
    final activeEditable = _activeEditable(context);
    if (activeEditable == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final entryCtrl = FieldEntryScope.maybeOf(context);
    final onAddRow = entryCtrl?.onAddRow;

    Widget barBtn({
      required Key key,
      required Widget child,
      required String tooltip,
      required VoidCallback onTap,
      bool accent = false,
    }) {
      return Tooltip(
        message: context.tr(tooltip),
        child: Material(
          color: accent
              ? scheme.primary.withValues(alpha: 0.14)
              : (dark ? const Color(0xFF23252B) : const Color(0xFFF1F2F6)),
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: accent ? scheme.primary : scheme.onSurface,
                ),
                child: IconTheme.merge(
                  data: IconThemeData(
                    size: 16,
                    color: accent ? scheme.primary : scheme.onSurface,
                  ),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SkipFocusTraversal(
      child: Material(
        key: const ValueKey('touch-keypad-accessory-bar'),
        color: dark ? const Color(0xFF16171B) : const Color(0xFFFAFAFC),
        child: Container(
          height: 44,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.65),
                width: 0.8,
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              barBtn(
                key: const ValueKey('keypad-bar-prev'),
                tooltip: '上一格',
                onTap: () => _moveFocus(forward: false),
                child: const Icon(Icons.chevron_left_rounded),
              ),
              const SizedBox(width: 6),
              barBtn(
                key: const ValueKey('keypad-bar-next'),
                tooltip: '下一格',
                onTap: () => _moveFocus(forward: true),
                child: const Icon(Icons.chevron_right_rounded),
              ),
              const SizedBox(width: 8),
              barBtn(
                key: const ValueKey('keypad-bar-sign'),
                tooltip: '正负号',
                onTap: _toggleSign,
                child: const Text('±'),
              ),
              const SizedBox(width: 6),
              barBtn(
                key: const ValueKey('keypad-bar-dms'),
                tooltip: '插入度分秒符号',
                onTap: _insertNextDmsSymbol,
                child: const Text('°′″'),
              ),
              if (onAddRow != null) ...[
                const SizedBox(width: 6),
                barBtn(
                  key: const ValueKey('keypad-bar-add-row'),
                  tooltip: '新增一行',
                  accent: true,
                  onTap: onAddRow,
                  child: Text('+ ${context.tr('增行')}'),
                ),
              ],
              const Spacer(),
              barBtn(
                key: const ValueKey('keypad-bar-hide'),
                tooltip: '收起键盘',
                onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                child: const Icon(Icons.keyboard_hide_outlined),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
