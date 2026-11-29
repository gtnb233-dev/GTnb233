import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/survey_strings.dart';
import '../../platform/native_bridge_contract.dart';

class WindowsCaption extends StatefulWidget {
  const WindowsCaption({required this.menu, super.key});

  final Widget menu;

  @override
  State<WindowsCaption> createState() => _WindowsCaptionState();
}

class _WindowsCaptionState extends State<WindowsCaption>
    with WidgetsBindingObserver {
  final _drag = GlobalKey();
  Rect? _lastRegion;
  bool _maximized = false;
  static const _channel = MethodChannel(kSurveyThemeChannel);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void didChangeMetrics() {
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final value = await NativeWindowBridge.windowIsMaximized();
    if (mounted && value != _maximized) setState(() => _maximized = value);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _sendRegion() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final box = _drag.currentContext?.findRenderObject();
      if (!mounted || box is! RenderBox || !box.hasSize) return;
      final region = box.localToGlobal(Offset.zero) & box.size;
      if (_lastRegion == region) return;
      _lastRegion = region;
      try {
        await _channel.invokeMethod<void>(
            'windowSetCaptionDragRegion', <double>[region.left, region.right]);
      } on MissingPluginException {
        // Widget tests and older runners have no custom hit testing.
      } on PlatformException {
        // The other caption controls remain available.
      }
    });
  }

  Widget _button(String id, String label, IconData icon, VoidCallback action,
      {bool close = false}) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: context.tr(label),
      child: TextButton(
        key: ValueKey('windows-caption-$id'),
        onPressed: action,
        style: ButtonStyle(
          fixedSize: const WidgetStatePropertyAll(Size(46, 34)),
          minimumSize: const WidgetStatePropertyAll(Size.zero),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const WidgetStatePropertyAll(BeveledRectangleBorder()),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          foregroundColor: WidgetStateProperty.resolveWith((states) =>
              close && states.contains(WidgetState.hovered)
                  ? Colors.white
                  : colors.onSurface),
          backgroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.hovered)
                  ? (close
                      ? const Color(0xFFC42B1C)
                      : colors.onSurface.withValues(alpha: .08))
                  : Colors.transparent),
        ),
        child: Icon(icon, size: 14, semanticLabel: context.tr(label)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, bounds) {
          _sendRegion();
          return SizedBox(
            height: 34,
            child: Row(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                      maxWidth: (bounds.maxWidth - 150).clamp(0, 620)),
                  child: widget.menu,
                ),
                Expanded(
                    child: SizedBox(
                        key: _drag,
                        child: const SizedBox.expand(
                          key: ValueKey('windows-caption-drag'),
                        ))),
                _button('minimize', '最小化窗口', Icons.remove,
                    NativeWindowBridge.windowMinimize),
                _button('maximize', _maximized ? '还原窗口' : '最大化窗口',
                    _maximized ? Icons.filter_none : Icons.crop_square,
                    () async {
                  final value = await NativeWindowBridge.windowMaximizeToggle();
                  if (mounted) setState(() => _maximized = value);
                }),
                _button('close', '关闭窗口', Icons.close,
                    NativeWindowBridge.windowClose,
                    close: true),
              ],
            ),
          );
        },
      );
}
