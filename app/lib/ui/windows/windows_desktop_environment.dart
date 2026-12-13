import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';

class WindowsDesktopPreferences extends ChangeNotifier {
  static const widthKey = 'windows_desktop_sidebar_width';
  static const scaleKey = 'windows_desktop_ui_scale';
  static const collapsedKey = 'windows_desktop_sidebar_collapsed';
  static const rightWidthKey = 'windows_desktop_right_sidebar_width';
  static const rightOpenKey = 'windows_desktop_right_sidebar_open';

  double width = 252;
  double scale = 1;
  bool collapsed = false;
  double rightWidth = 328;
  bool rightOpen = false;
  final Set<String> _editedKeys = <String>{};
  Future<void> _writes = Future<void>.value();
  bool _disposed = false;

  Future<void> _enqueueWrite(
    String key,
    Future<bool> Function(SharedPreferences storage) action,
  ) {
    final pending = _writes.then((_) async {
      final storage = await SharedPreferences.getInstance();
      final ok = await action(storage);
      if (!ok) {
        FlutterError.reportError(FlutterErrorDetails(
          exception: StateError('SharedPreferences returned false for $key'),
          library: 'Survey GT windows_desktop_preferences',
        ));
      }
    });
    _writes = pending.catchError((Object error, StackTrace stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Survey GT windows_desktop_preferences',
        context: ErrorDescription('persisting desktop preference $key'),
      ));
    });
    return _writes;
  }

  Future<void> load() async {
    try {
      final storage = await SharedPreferences.getInstance();
      if (_disposed) return;
      double readDouble(String key, double fallback, double min, double max) {
        final raw = storage.get(key);
        final value = raw is num ? raw.toDouble() : null;
        return value != null && value.isFinite
            ? value.clamp(min, max)
            : fallback;
      }

      bool readBool(String key, bool fallback) {
        final raw = storage.get(key);
        return raw is bool ? raw : fallback;
      }

      if (!_editedKeys.contains(widthKey)) {
        width = readDouble(widthKey, 252, 200, 360);
      }
      if (!_editedKeys.contains(scaleKey)) {
        scale = readDouble(scaleKey, 1, .8, 1.4);
      }
      if (!_editedKeys.contains(collapsedKey)) {
        collapsed = readBool(collapsedKey, false);
      }
      if (!_editedKeys.contains(rightWidthKey)) {
        rightWidth = readDouble(rightWidthKey, 328, 240, 460);
      }
      if (!_editedKeys.contains(rightOpenKey)) {
        rightOpen = readBool(rightOpenKey, false);
      }
      notifyListeners();
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Survey GT windows_desktop_preferences',
        context: ErrorDescription('loading Windows desktop preferences'),
      ));
    }
  }

  void resize(double delta) {
    _editedKeys.add(widthKey);
    width = (width + delta).clamp(200, 360);
    notifyListeners();
  }

  Future<void> saveWidth() {
    final value = width;
    return _enqueueWrite(widthKey, (s) => s.setDouble(widthKey, value));
  }

  void resizeRight(double delta, {double maxWidth = 460}) {
    _editedKeys.add(rightWidthKey);
    final upper = maxWidth.clamp(240.0, 460.0);
    final base = rightWidth.clamp(240.0, upper);
    rightWidth = (base + delta).clamp(240.0, upper);
    notifyListeners();
  }

  Future<void> saveRightWidth() {
    final value = rightWidth;
    return _enqueueWrite(
      rightWidthKey,
      (s) => s.setDouble(rightWidthKey, value),
    );
  }

  Future<void> setRightSidebarOpen(bool value) {
    if (rightOpen == value) return Future<void>.value();
    _editedKeys.add(rightOpenKey);
    rightOpen = value;
    notifyListeners();
    final saved = value;
    return _enqueueWrite(rightOpenKey, (s) => s.setBool(rightOpenKey, saved));
  }

  Future<void> toggleRightSidebar() => setRightSidebarOpen(!rightOpen);

  Future<void> resetWidth() {
    _editedKeys.add(widthKey);
    width = 252;
    notifyListeners();
    return _enqueueWrite(widthKey, (s) => s.setDouble(widthKey, 252));
  }

  Future<void> setScale(double value) {
    _editedKeys.add(scaleKey);
    scale = ((value * 10).round() / 10).clamp(.8, 1.4);
    notifyListeners();
    final saved = scale;
    return _enqueueWrite(scaleKey, (s) => s.setDouble(scaleKey, saved));
  }

  Future<void> toggleSidebar() {
    _editedKeys.add(collapsedKey);
    collapsed = !collapsed;
    notifyListeners();
    final saved = collapsed;
    return _enqueueWrite(collapsedKey, (s) => s.setBool(collapsedKey, saved));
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
        builder: (context, child) {
          final scale = _prefs.scale;
          // Keep the real viewport and DPR. Text is laid out and rasterized at
          // its final size, and chrome dimensions follow the zoom preference.
          return MediaQuery(
            data: metrics.copyWith(
              textScaler:
                  TextScaler.linear(metrics.textScaler.scale(1) * scale),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                child!,
                if (_notices.isNotEmpty)
                  Positioned(
                    right: 16 * scale,
                    bottom: 16 * scale,
                    width:
                        (metrics.size.width - 32 * scale).clamp(0, 350 * scale),
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        key: const ValueKey('windows-toast-stack'),
                        children: [
                          for (final notice in _notices)
                            _noticeCard(context, notice),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _noticeCard(BuildContext context, _WindowsNotice notice) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      key: ObjectKey(notice),
      duration: reduceMotion
          ? Duration.zero
          : (notice.fading ? Motion.exit : Motion.base),
      curve: notice.fading ? Motion.exitCurve : Motion.ease,
      tween: Tween(begin: 0, end: notice.fading ? 0 : 1),
      builder: (context, t, child) {
        final dy = reduceMotion
            ? 0.0
            : (notice.fading ? (1 - t) * 4.0 : (1 - t) * 10.0);
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, dy),
            child: child,
          ),
        );
      },
      child: Semantics(
        liveRegion: true,
        child: Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.fromLTRB(13, 4, 4, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            color: theme.colorScheme.surfaceContainerHigh,
            border: Border.all(color: theme.colorScheme.outlineVariant),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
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
