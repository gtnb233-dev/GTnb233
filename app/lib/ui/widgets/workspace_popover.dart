import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/settings.dart';
import '../../theme/tokens.dart';
import '../windows/windows_desktop_scope.dart';
import 'liquid_glass.dart';

/// A dismissible menu attached to a button or list row in the root overlay.
Future<T?> showWorkspacePopover<T>({
  required BuildContext anchor,
  required String label,
  required WidgetBuilder builder,
  double width = 240,
  bool trailing = false,
  bool placeBesideAnchor = false,
}) {
  final navigator = Navigator.of(anchor, rootNavigator: true);
  final trigger = anchor.findRenderObject()! as RenderBox;
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final origin = trigger.localToGlobal(Offset.zero, ancestor: overlay);
  final edge = trailing == (Directionality.of(anchor) == TextDirection.ltr);
  return navigator.push(_WorkspacePopover<T>(
    anchor: origin & trigger.size,
    label: label,
    builder: builder,
    width: width,
    alignRight: edge,
    placeBesideAnchor: placeBesideAnchor,
    reduceMotion: MediaQuery.disableAnimationsOf(anchor),
    themes: InheritedTheme.capture(from: anchor, to: navigator.context),
  ));
}

class _WorkspacePopover<T> extends PopupRoute<T> {
  _WorkspacePopover({
    required this.anchor,
    required this.label,
    required this.builder,
    required this.width,
    required this.alignRight,
    required this.placeBesideAnchor,
    required this.reduceMotion,
    required this.themes,
  });

  final Rect anchor;
  final String label;
  final WidgetBuilder builder;
  final double width;
  final bool alignRight;
  final bool placeBesideAnchor;
  final bool reduceMotion;
  final CapturedThemes themes;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => label;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 170);

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : Motion.exit;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    final safe = MediaQuery.viewPaddingOf(context);
    final scheme = Theme.of(context).colorScheme;
    final flatDesktop = WindowsNavigationScope.read(context) != null ||
        Theme.of(context).platform == TargetPlatform.windows;
    final glassOn = !flatDesktop &&
        (SettingsScope.maybeOf(context)?.floatingGlassNav ?? false);
    const innerPad = Insets.s;
    return CustomSingleChildLayout(
      key: const ValueKey('workspace-popover'),
      delegate: _PopoverLayout(
        anchor,
        width,
        alignRight,
        placeBesideAnchor,
        safe,
      ),
      child: Builder(builder: (context) {
        final screen = MediaQuery.sizeOf(context);
        final below = screen.height - safe.bottom - anchor.bottom;
        final above = anchor.top - safe.top;
        final body = Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          namesRoute: true,
          label: label,
          child: ListTileTheme(
            data: ListTileThemeData(
              shape: RoundedRectangleBorder(
                borderRadius: Radii.concentricBorder(
                  Radii.sheet,
                  innerPad,
                ),
              ),
            ),
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.symmetric(
                horizontal: innerPad + 2,
                vertical: innerPad - 2,
              ),
              child: Builder(builder: builder),
            ),
          ),
        );
        return AnimatedBuilder(
          animation: animation,
          child: body,
          builder: (context, child) {
            final curve = animation.status == AnimationStatus.reverse
                ? Motion.exitCurve
                : Motion.ease;
            final t = reduceMotion ? 1.0 : curve.transform(animation.value);
            final surface = glassOn
                ? LiquidGlassSurface(
                    borderRadius: BorderRadius.circular(Radii.sheet),
                    blurSigma: animation.isCompleted ? 14 : 0,
                    elevated: true,
                    child: Material(
                      type: MaterialType.transparency,
                      child: child,
                    ),
                  )
                : Material(
                    elevation: 8,
                    color: scheme.surfaceContainerHigh,
                    surfaceTintColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Radii.sheet),
                      side: BorderSide(color: scheme.outlineVariant, width: .7),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: child,
                  );
            return Opacity(
              opacity: t,
              child: Transform.scale(
                alignment:
                    Alignment(alignRight ? 1 : -1, below >= above ? -1 : 1),
                scale: .88 + .12 * t,
                child: RepaintBoundary(child: themes.wrap(surface)),
              ),
            );
          },
        );
      }),
    );
  }
}

class _PopoverLayout extends SingleChildLayoutDelegate {
  _PopoverLayout(
    this.anchor,
    this.width,
    this.alignRight,
    this.placeBesideAnchor,
    this.safe,
  );

  final Rect anchor;
  final double width;
  final bool alignRight;
  final bool placeBesideAnchor;
  final EdgeInsets safe;
  static const _margin = 8.0;
  static const _gap = 5.0;

  double _above(Size size) => anchor.top - safe.top - _gap - _margin;
  double _below(Size size) =>
      size.height - safe.bottom - anchor.bottom - _gap - _margin;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final available = math.max(0.0, size.width - safe.horizontal - _margin * 2);
    final besideSpace =
        size.width - safe.right - _margin - (anchor.right + _gap);
    final maxH = placeBesideAnchor && besideSpace >= math.min(available, width)
        ? math.max(0.0, size.height - safe.vertical - _margin * 2)
        : math.max(0.0, math.max(_above(size), _below(size)));
    return BoxConstraints.tightFor(width: math.min(available, width)).copyWith(
      maxHeight: maxH,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = safe.left + _margin;
    final right =
        math.max(left, size.width - safe.right - _margin - childSize.width);
    final floor = safe.top + _margin;
    final ceiling =
        math.max(floor, size.height - safe.bottom - _margin - childSize.height);
    if (placeBesideAnchor && anchor.right + _gap <= right) {
      return Offset(
        (anchor.right + _gap).clamp(left, right),
        anchor.top.clamp(floor, ceiling),
      );
    }
    final x = alignRight ? anchor.right - childSize.width : anchor.left;
    final y = _below(size) >= _above(size)
        ? anchor.bottom + _gap
        : anchor.top - _gap - childSize.height;
    return Offset(x.clamp(left, right), y.clamp(floor, ceiling));
  }

  @override
  bool shouldRelayout(_PopoverLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      width != oldDelegate.width ||
      alignRight != oldDelegate.alignRight ||
      placeBesideAnchor != oldDelegate.placeBesideAnchor ||
      safe != oldDelegate.safe;
}
