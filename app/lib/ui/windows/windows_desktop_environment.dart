import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/survey_strings.dart';

class WindowsDesktopPreferences extends ChangeNotifier {
  static const widthKey = 'windows_desktop_sidebar_width';
  static const scaleKey = 'windows_desktop_ui_scale';
  static const collapsedKey = 'windows_desktop_sidebar_collapsed';

  double width = 252;
  double scale = 1;
  bool collapsed = false;
  bool _edited = false;
  bool _disposed = false;

  Future<void> load() async {
    final storage = await SharedPreferences.getInstance();
    if (_edited || _disposed) return;
    double read(String key, double fallback, double min, double max) {
      final value = storage.getDouble(key);
      return value != null && value.isFinite ? value.clamp(min, max) : fallback;
    }

    width = read(widthKey, 252, 200, 360);
    scale = read(scaleKey, 1, .8, 1.4);
    collapsed = storage.getBool(collapsedKey) ?? false;
    notifyListeners();
  }

  void resize(double delta) {
    _edited = true;
    width = (width + delta).clamp(200, 360);
    notifyListeners();
  }

  Future<void> saveWidth() async {
    final value = width;
    await (await SharedPreferences.getInstance()).setDouble(widthKey, value);
  }

  Future<void> setScale(double value) async {
    _edited = true;
    scale = ((value * 10).round() / 10).clamp(.8, 1.4);
    notifyListeners();
    final saved = scale;
    await (await SharedPreferences.getInstance()).setDouble(scaleKey, saved);
  }

  Future<void> toggleSidebar() async {
    _edited = true;
    collapsed = !collapsed;
    notifyListeners();
    final saved = collapsed;
    await (await SharedPreferences.getInstance()).setBool(collapsedKey, saved);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class WindowsDesktopEnvironment extends StatefulWidget {
  const WindowsDesktopEnvironment({required this.child, super.key});

  final Widget child;

  @override
  State<WindowsDesktopEnvironment> createState() =>
      _WindowsDesktopEnvironmentState();
}

class WindowsDesktopEnvironmentScope extends InheritedWidget {
  const WindowsDesktopEnvironmentScope({
    required this.preferences,
    required this.notify,
    required super.child,
    super.key,
  });

  final WindowsDesktopPreferences preferences;
  final void Function(String, String, Duration, String?, VoidCallback?) notify;

  static WindowsDesktopEnvironmentScope? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WindowsDesktopEnvironmentScope>();

  @override
  bool updateShouldNotify(WindowsDesktopEnvironmentScope oldWidget) =>
      preferences != oldWidget.preferences;
}

class _WindowsNotice {
  _WindowsNotice(this.title, this.message, this.actionLabel, this.action);

  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? action;
  Timer? timer;
  Timer? fadeTimer;
  bool fading = false;

  void cancelTimers() {
    timer?.cancel();
    fadeTimer?.cancel();
  }
}

class _WindowsDesktopEnvironmentState extends State<WindowsDesktopEnvironment> {
  final _prefs = WindowsDesktopPreferences();
  final _notices = <_WindowsNotice>[];

  @override
  void initState() {
    super.initState();
    unawaited(_prefs.load());
  }

  void _remove(_WindowsNotice entry) {
    entry.cancelTimers();
    setState(() => _notices.remove(entry));
  }

  void _notify(String title, String message, Duration duration, String? label,
      VoidCallback? action) {
    final entry = _WindowsNotice(title, message, label, action);
    setState(() {
      if (_notices.length == 3) _notices.removeAt(0).cancelTimers();
      _notices.add(entry);
    });
    entry.timer = Timer(duration, () => _remove(entry));
    const fadeDuration = Duration(milliseconds: 140);
    if (!MediaQuery.disableAnimationsOf(context) && duration > fadeDuration) {
      entry.fadeTimer = Timer(
          duration - fadeDuration, () => setState(() => entry.fading = true));
    }
  }

  @override
  void dispose() {
    for (final notice in _notices) {
      notice.cancelTimers();
    }
    _prefs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final metrics = MediaQuery.of(context);
    return WindowsDesktopEnvironmentScope(
      preferences: _prefs,
      notify: _notify,
      child: ListenableBuilder(
        listenable: _prefs,
        child: widget.child,
        builder: (context, child) => LayoutBuilder(
          builder: (context, box) {
            final scale = _prefs.scale;
            final logicalSize =
                Size(box.maxWidth / scale, box.maxHeight / scale);
            // Lay out all routes at the scaled logical size before painting.
            return ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: logicalSize.width,
                maxWidth: logicalSize.width,
                minHeight: logicalSize.height,
                maxHeight: logicalSize.height,
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topLeft,
                  child: MediaQuery(
                    data: metrics.copyWith(
                      size: logicalSize,
                      devicePixelRatio: metrics.devicePixelRatio * scale,
                      padding: metrics.padding / scale,
                      viewPadding: metrics.viewPadding / scale,
                      viewInsets: metrics.viewInsets / scale,
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        child!,
                        if (_notices.isNotEmpty)
                          Positioned(
                            right: 16,
                            bottom: 16,
                            width: (logicalSize.width - 32).clamp(0, 350),
                            child: Material(
                              type: MaterialType.transparency,
                              child: Column(
                                key: const ValueKey('windows-toast-stack'),
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final notice in _notices)
                                    _noticeCard(context, notice),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _noticeCard(BuildContext context, _WindowsNotice notice) {
    final theme = Theme.of(context);
    return TweenAnimationBuilder<double>(
      key: ObjectKey(notice),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 140),
      tween: Tween(begin: 0, end: notice.fading ? 0 : 1),
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child),
      child: Semantics(
        liveRegion: true,
        child: Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.fromLTRB(13, 4, 4, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            color: theme.colorScheme.surfaceContainerHigh,
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                  child: Text(notice.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  key: const ValueKey('windows-toast-close'),
                  icon: Icon(Icons.close,
                      size: 16, semanticLabel: context.tr('关闭')),
                  onPressed: () => _remove(notice),
                ),
              ]),
              if (notice.message != notice.title)
                Text(notice.message,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              if (notice.actionLabel != null && notice.action != null)
                TextButton(
                  onPressed: () {
                    _remove(notice);
                    notice.action!();
                  },
                  child: Text(notice.actionLabel!),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
