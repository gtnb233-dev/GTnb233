import 'package:flutter/widgets.dart';

import '../../export/export_service.dart';

typedef WindowsOpenPage = void Function(
    String name, Object? argument, WidgetBuilder builder);

class WindowsNavigationScope extends InheritedWidget {
  const WindowsNavigationScope(
      {required this.open, required super.child, super.key});

  final WindowsOpenPage open;

  static WindowsNavigationScope? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WindowsNavigationScope>();

  @override
  bool updateShouldNotify(WindowsNavigationScope oldWidget) =>
      open != oldWidget.open;
}

class WindowsPageCommands {
  const WindowsPageCommands(
      {this.draftId, this.exporters = const {}, this.supportsDxf});

  final String? draftId;
  final Map<ExportFormat, VoidCallback> exporters;
  final bool Function()? supportsDxf;
}

class WindowsPageCommandScope extends InheritedWidget {
  const WindowsPageCommandScope(
      {required this.commands, required super.child, super.key});

  final ValueNotifier<WindowsPageCommands> commands;

  static ValueNotifier<WindowsPageCommands>? read(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<WindowsPageCommandScope>()
          ?.commands;

  // Registration runs after layout so the menu can update without rebuilding
  // the work area during its own build. A page gets its own command notifier.
  static void register(BuildContext context, WindowsPageCommands next) {
    final target = read(context);
    if (target == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted && identical(read(context), target)) {
        target.value = next;
      }
    });
  }

  @override
  bool updateShouldNotify(WindowsPageCommandScope oldWidget) =>
      commands != oldWidget.commands;
}
