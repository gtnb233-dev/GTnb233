import 'package:flutter/material.dart';
import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';
import 'outline_symbol.dart';

class WorkspaceSidebarScope extends InheritedWidget {
  const WorkspaceSidebarScope({
    super.key,
    required this.open,
    required this.overlay,
    this.persistentRail = false,
    required this.onToggle,
    required super.child,
  });

  final bool open;
  final bool overlay;

  /// 为 true 时表示左侧常驻可折叠导航轨（安卓平板 72dp ↔ 248dp），
  /// 折叠按钮由导航轨顶栏统一承载，右侧工作区顶栏不再重复渲染汉堡按钮。
  final bool persistentRail;
  final VoidCallback onToggle;

  static WorkspaceSidebarScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceSidebarScope>();

  @override
  bool updateShouldNotify(WorkspaceSidebarScope oldWidget) =>
      open != oldWidget.open ||
      overlay != oldWidget.overlay ||
      persistentRail != oldWidget.persistentRail ||
      onToggle != oldWidget.onToggle;
}

class WorkspaceSidebarControl extends StatelessWidget {
  const WorkspaceSidebarControl(
      {super.key, required this.open, required this.onToggle});
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: kTopBarButtonSize,
      child: IconButton(
        key: const ValueKey('sidebar-toggle-btn'),
        tooltip: context.tr(open ? '收起侧边栏' : '展开侧边栏'),
        onPressed: onToggle,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          minimumSize: const Size.square(kTopBarButtonSize),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.zero,
          shape: const CircleBorder(),
          foregroundColor: scheme.onSurface,
        ),
        constraints: const BoxConstraints.tightFor(
          width: kTopBarButtonSize,
          height: kTopBarButtonSize,
        ),
        icon: OutlineSymbol(
          open ? Icons.menu_open_rounded : Icons.menu_rounded,
          size: 20,
          color: scheme.onSurface,
        ),
      ),
    );
  }
}
