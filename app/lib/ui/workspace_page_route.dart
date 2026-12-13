import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' show Theme;
import 'package:flutter/rendering.dart' show RenderProxyBox;

import '../theme/workspace_layout.dart';
import 'widgets/liquid_glass.dart';

/// Tracks the logical destination as soon as Navigator changes the stack.
class WorkspaceNavigatorObserver extends NavigatorObserver {
  WorkspaceNavigatorObserver(this.onChanged);

  final VoidCallback onChanged;
  Route<dynamic>? topRoute;
  String? get activeName => topRoute is WorkspaceToolRoute
      ? (topRoute! as WorkspaceToolRoute)._active.name
      : topRoute?.settings.name;
  Object? get activeArgument => topRoute is WorkspaceToolRoute
      ? (topRoute! as WorkspaceToolRoute)._active.argument
      : topRoute?.settings.arguments;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    final previous = (activeName, activeArgument);
    this.topRoute = topRoute;
    if (previous != (activeName, activeArgument)) onChanged();
  }
}

const workspaceSidebarDuration = Duration(milliseconds: 180);
const workspaceSlideDuration = Duration(milliseconds: 260);
const workspaceMotionCurve = Cubic(0.22, 1, 0.36, 1);
const _fadeThroughSplit = .30;

double _outgoingOpacity(double progress) =>
    1 - Curves.easeIn.transform((progress / _fadeThroughSplit).clamp(0, 1));

double _incomingProgress(double progress) => Curves.easeOutCubic.transform(
      ((progress - _fadeThroughSplit) / (1 - _fadeThroughSplit)).clamp(0, 1),
    );

/// Directional navigation keeps the foreground opaque. A sidebar push/pop
/// coordinates its fade with the route below through the delegated transition.
class WorkspacePageRoute<T> extends CupertinoPageRoute<T> {
  WorkspacePageRoute({
    required super.builder,
    super.settings,
    this.sidebarEntrance = false,
    this.reduceMotion = false,
    this.fullWidth = false,
  }) : super(allowSnapshotting: false);

  final bool sidebarEntrance;
  final bool reduceMotion;
  final bool fullWidth;
  bool _sidebarExit = false;

  void prepareSidebarExit() {
    _sidebarExit = true;
    controller?.reverseDuration = reverseTransitionDuration;
  }

  @override
  Duration get transitionDuration => reduceMotion
      ? Duration.zero
      : sidebarEntrance
          ? workspaceSidebarDuration
          : workspaceSlideDuration;

  @override
  Duration get reverseTransitionDuration => reduceMotion
      ? Duration.zero
      : _sidebarExit
          ? workspaceSidebarDuration
          : workspaceSlideDuration;

  bool _fadeThrough(Animation<double> animation, {required bool compact}) =>
      !compact &&
      (animation.status == AnimationStatus.reverse
          ? _sidebarExit
          : sidebarEntrance);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: super.buildPage(context, animation, secondaryAnimation),
    );
  }

  @override
  DelegatedTransitionBuilder get delegatedTransition =>
      _buildPreviousTransition;

  Widget _buildPreviousTransition(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    final compact = fullWidth || workspaceUsesCompactLayout(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final direction = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    return ClipRect(
      child: AnimatedBuilder(
        animation: secondaryAnimation,
        child: child,
        builder: (context, child) {
          final value = secondaryAnimation.value;
          final progress = popGestureInProgress
              ? value
              : workspaceMotionCurve.transform(value);
          final fade = _sidebarExit &&
              secondaryAnimation.status == AnimationStatus.reverse &&
              !compact &&
              !reduceMotion;
          final reversing =
              secondaryAnimation.status == AnimationStatus.reverse;
          final incoming = _incomingProgress(1 - value);
          final moving = !secondaryAnimation.isCompleted &&
              !secondaryAnimation.isDismissed;
          final slide = !fade && !reduceMotion && !sidebarEntrance;
          Widget result = FractionalTranslation(
            translation: Offset(
                slide ? -direction * (compact ? .25 : .06) * progress : 0, 0),
            child: Stack(
              fit: StackFit.expand,
              children: [
                child!,
                if (slide && compact && progress > 0)
                  IgnorePointer(
                    child: ColoredBox(
                      color: Color.fromRGBO(0, 0, 0, .12 * progress),
                    ),
                  ),
              ],
            ),
          );
          if (fade && reversing) {
            result = Transform.scale(
              scale: .985 + .015 * incoming,
              child: result,
            );
          }
          // RenderOpacity 在 opacity == 1.0 时零 saveLayer，同时满足覆盖测试契约。
          result = Opacity(
            opacity:
                fade ? (reversing ? incoming : _outgoingOpacity(value)) : 1,
            child: result,
          );
          return GlassBlurSuspensionScope(
            suspended: moving || GlassBlurSuspensionScope.isSuspended(context),
            child: result,
          );
        },
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final compact = fullWidth || workspaceUsesCompactLayout(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final direction = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    final page = RepaintBoundary(
      child: ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor, child: child),
    );
    final native = compact
        ? super.buildTransitions(
            context,
            kAlwaysCompleteAnimation,
            kAlwaysDismissedAnimation,
            page,
          )
        : page;
    // Retain Flutter’s Cupertino edge gesture recognizer without Cupertino’s
    // own slide translation so only our single FractionalTranslation runs.
    final content = native is CupertinoPageTransition ? native.child : native;
    return ClipRect(
      child: AnimatedBuilder(
        animation: animation,
        child: content,
        builder: (context, child) {
          final value = animation.value;
          final progress = popGestureInProgress || reduceMotion
              ? value
              : workspaceMotionCurve.transform(value);
          final fade =
              _fadeThrough(animation, compact: compact) && !reduceMotion;
          final reversing = animation.status == AnimationStatus.reverse;
          final fastEntrance = fade && !reversing;
          final motionChild = Opacity(
            opacity: fade
                ? (reversing
                    ? _outgoingOpacity(1 - value)
                    : .92 + .08 * progress)
                : 1,
            child: child,
          );
          return GlassBlurSuspensionScope(
            suspended: !animation.isCompleted ||
                GlassBlurSuspensionScope.isSuspended(context),
            child: FractionalTranslation(
              translation: Offset(
                  fade || reduceMotion
                      ? 0
                      : direction * (compact ? 1 : .12) * (1 - progress),
                  0),
              child: ColoredBox(
                key: const ValueKey('workspace-opaque-transition-surface'),
                color: fastEntrance
                    ? Theme.of(context).scaffoldBackgroundColor
                    : const Color(0x00000000),
                child: motionChild,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A single wide-screen destination holds up to four recently visited tools.
/// Keeping the route shallow preserves Back and leaves sheets on their own routes.
class WorkspaceToolRoute extends WorkspacePageRoute<void> {
  WorkspaceToolRoute((String, Object?) key, WidgetBuilder builder,
      {required bool fromSidebar, required bool reduceMotion})
      : this._(ValueNotifier([_ToolSlot(key, builder)]), key, fromSidebar,
            reduceMotion);

  WorkspaceToolRoute._(ValueNotifier<List<_ToolSlot>> slots,
      (String, Object?) initial, bool fromSidebar, bool reduceMotion)
      : _slots = slots,
        super(
          sidebarEntrance: fromSidebar,
          reduceMotion: reduceMotion,
          settings: RouteSettings(name: initial.$1, arguments: initial.$2),
          builder: (_) => _ToolStack(slots: slots),
        );

  final ValueNotifier<List<_ToolSlot>> _slots;

  _ToolSlot get _active => _slots.value.last;

  bool select((String, Object?) key, WidgetBuilder builder) {
    final slots = _slots.value;
    if (_active.key == key) return false;
    FocusManager.instance.primaryFocus?.unfocus();
    final entry = slots.where((slot) => slot.key == key).firstOrNull ??
        _ToolSlot(key, builder);
    final next = [...slots.where((slot) => slot != entry), entry];
    if (next.length > 4) next.removeAt(0);
    _slots.value = next;
    return slots.contains(entry);
  }

  @override
  void dispose() {
    _slots.dispose();
    super.dispose();
  }
}

class _ToolSlot {
  _ToolSlot(this.key, WidgetBuilder builder) : page = Builder(builder: builder);

  final (String, Object?) key;
  final Widget page;
  String get name => key.$1;
  Object? get argument => key.$2;
}

class _ToolStack extends StatelessWidget {
  const _ToolStack({required this.slots});

  final ValueListenable<List<_ToolSlot>> slots;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: slots,
        builder: (context, entries, _) => WorkspacePageDeck(
          pages: {for (final entry in entries) entry.key: entry.page},
          active: entries.last.key,
          duration: const Duration(milliseconds: 135),
          opaqueSwitch: true,
        ),
      );
}

/// Keep visited pages mounted, but paint only one page at each animation frame.
class WorkspacePageDeck extends StatefulWidget {
  const WorkspacePageDeck({
    super.key,
    required this.pages,
    required this.active,
    required this.duration,
    this.opaqueSwitch = false,
  });

  final Map<Object, Widget> pages;
  final Object active;
  final Duration duration;
  final bool opaqueSwitch;

  @override
  State<WorkspacePageDeck> createState() => _WorkspacePageDeckState();
}

class _WorkspacePageDeckState extends State<WorkspacePageDeck>
    with SingleTickerProviderStateMixin {
  late final _visited = {widget.active};
  final _snapshot = SnapshotController();
  late final _motion = AnimationController(vsync: this, value: 1)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _snapshot.allowSnapshotting = false;
      }
    });
  Object? _outgoing;
  Widget? _outgoingPage;
  double _startOpacity = 1;

  bool get _showOutgoing =>
      !widget.opaqueSwitch &&
      _outgoing != null &&
      _motion.value < _fadeThroughSplit;

  double get _curveProgress => workspaceMotionCurve.transform(_motion.value);

  double get _opacity => widget.opaqueSwitch
      ? (0.72 + 0.28 * _curveProgress).clamp(0.0, 1.0)
      : _showOutgoing
          ? _startOpacity * _outgoingOpacity(_motion.value)
          : _outgoing == null
              ? _startOpacity +
                  (1 - _startOpacity) *
                      Curves.easeOutCubic.transform(_motion.value)
              : _incomingProgress(_motion.value);

  @override
  void didUpdateWidget(covariant WorkspacePageDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    _visited.retainAll(widget.pages.keys);
    _visited.add(widget.active);
    if (oldWidget.active == widget.active) return;
    final visible = _showOutgoing ? _outgoing : oldWidget.active;
    final visiblePage =
        _showOutgoing ? _outgoingPage : oldWidget.pages[visible];
    _startOpacity = _opacity;
    _outgoing = visible == widget.active ? null : visible;
    _outgoingPage = _outgoing == null ? null : visiblePage;
    _motion.duration = widget.duration;
    if (widget.duration == Duration.zero ||
        MediaQuery.disableAnimationsOf(context)) {
      _motion.value = 1;
      _snapshot.allowSnapshotting = false;
    } else {
      // 只在 Android 工具切换期间缓存当前页。连点切页先释放上一帧，避免旧图残留。
      if (_snapshot.allowSnapshotting) _snapshot.clear();
      _snapshot.allowSnapshotting =
          widget.opaqueSwitch && WorkspaceHost.isAndroid(context);
      _motion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _motion,
        builder: (context, _) {
          final moving = !_motion.isCompleted;
          final visible = _showOutgoing ? _outgoing : widget.active;
          final retained = {
            for (final key in _visited) key: widget.pages[key]!,
            if (moving &&
                _outgoingPage != null &&
                !_visited.contains(_outgoing))
              _outgoing!: _outgoingPage!,
          };
          return GlassBlurSuspensionScope(
            suspended: moving || GlassBlurSuspensionScope.isSuspended(context),
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final entry in retained.entries)
                  _slot(entry.key, entry.value, visible: entry.key == visible),
              ],
            ),
          );
        },
      );

  Widget _slot(Object key, Widget page, {required bool visible}) {
    final active = key == widget.active && visible && _opacity > 0;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final moving = !_motion.isCompleted;
    final opaqueAnimating = widget.opaqueSwitch && visible && active && moving;
    final t = _curveProgress;
    final dx = opaqueAnimating ? 0.028 * (1 - t) * (rtl ? -1 : 1) : 0.0;
    final scale = opaqueAnimating
        ? 0.986 + 0.014 * t
        : (!widget.opaqueSwitch && visible && active && _outgoing != null
            ? .985 + .015 * _opacity
            : 1.0);
    // 固定子树层级：静止态使用零位移与 1.0 缩放，避免动画起止时增删祖先节点导致页面 State 重建。
    return Offstage(
      key: ValueKey(key),
      offstage: !visible,
      child: _RetainedViewport(
        visible: visible,
        child: TickerMode(
          enabled: active,
          child: ExcludeFocus(
            excluding: !active,
            child: ExcludeSemantics(
              excluding: !active,
              child: IgnorePointer(
                ignoring: !active,
                child: Opacity(
                  opacity: visible ? _opacity : 1,
                  child: FractionalTranslation(
                    translation: Offset(dx, 0),
                    child: Transform.scale(
                      scale: scale,
                      child: WorkspaceEntranceScope(
                        pending: moving,
                        child: widget.opaqueSwitch &&
                                WorkspaceHost.isAndroid(context)
                            ? SnapshotWidget(
                                controller: _snapshot,
                                mode: SnapshotMode.permissive,
                                autoresize: true,
                                child: RepaintBoundary(child: page),
                              )
                            : RepaintBoundary(child: page),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Offstage 仍会传递新约束。隐藏页沿用上次可见尺寸，重新显示时才适配当前窗口。
class _RetainedViewport extends SingleChildRenderObjectWidget {
  const _RetainedViewport({required this.visible, required super.child});

  final bool visible;

  @override
  _RenderRetainedViewport createRenderObject(BuildContext context) =>
      _RenderRetainedViewport(visible);

  @override
  void updateRenderObject(
      BuildContext context, _RenderRetainedViewport renderObject) {
    renderObject.visible = visible;
  }
}

class _RenderRetainedViewport extends RenderProxyBox {
  _RenderRetainedViewport(this._visible);

  bool _visible;
  BoxConstraints? _lastVisible;

  set visible(bool value) {
    if (_visible == value) return;
    _visible = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    if (_visible || _lastVisible == null) _lastVisible = constraints;
    child!.layout(_lastVisible!, parentUsesSize: true);
    size = constraints.constrain(child!.size);
  }
}

/// Restore inputs on first paint and defer heavier derived results until the
/// compact route is visible. Normal editing and desktop startup stay synchronous.
void afterWorkspaceEntrance(State state, VoidCallback work) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!state.mounted) return;
    final route = ModalRoute.of(state.context);
    final animation = route?.animation;
    if (route is! WorkspacePageRoute ||
        animation == null ||
        animation.isCompleted) {
      work();
      return;
    }

    void onStatus(AnimationStatus status) {
      if (status != AnimationStatus.completed) return;
      animation.removeStatusListener(onStatus);
      if (state.mounted) work();
    }

    animation.addStatusListener(onStatus);
    route.popped.then((_) => animation.removeStatusListener(onStatus));
  });
}
