import 'package:flutter/widgets.dart';
import 'package:fp_path/fp_path.dart';

import 'contract.dart';

/// Zero-transition [Page] for instant tab or launch screen switches.
class NoTransitionRouterPage<T> extends Page<T> implements RouterPageable {
  /// Creates a [NoTransitionRouterPage].
  NoTransitionRouterPage({
    required this.child,
    this.path,
    this.patternPath,
    super.key,
    String? name,
  }) : super(name: name ?? path?.toString());

  /// Page body widget.
  final Widget child;

  @override
  final CanonicalPath<Object?>? path;

  @override
  final PatternPath<Object?>? patternPath;

  /// Returns a copy of this page replacing [child].
  NoTransitionRouterPage<T> withChild(Widget child) =>
      NoTransitionRouterPage<T>(
        child: child,
        path: path,
        patternPath: patternPath,
        key: key,
        name: name,
      );

  @override
  Route<T> createRoute(BuildContext context) =>
      _NoTransitionRouterPageRoute<T>(this);
}

final class _NoTransitionRouterPageRoute<T> extends PageRoute<T> {
  _NoTransitionRouterPageRoute(NoTransitionRouterPage<T> page)
    : super(settings: page);

  NoTransitionRouterPage<T> get _page => settings as NoTransitionRouterPage<T>;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  bool get maintainState => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _page.child;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
