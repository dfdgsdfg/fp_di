import 'package:flutter/material.dart';
import 'package:fp_path/fp_path.dart';

import 'contract.dart';

/// [MaterialPage] carrying typed route metadata and a [withChild] copy helper.
class RouterMaterialPage<T> extends MaterialPage<T> implements RouterPageable {
  /// Creates a [RouterMaterialPage] bound to [path].
  RouterMaterialPage({
    required this.path,
    required super.child,
    this.patternPath,
    String? patternPathName,
    super.key,
    super.maintainState,
    super.fullscreenDialog,
    super.allowSnapshotting,
    super.arguments,
    super.restorationId,
  }) : _patternPathName = patternPathName,
       super(name: path.toString());

  @override
  final CanonicalPath<Object?> path;

  @override
  final PatternPath<Object?>? patternPath;

  final String? _patternPathName;

  @override
  String get patternPathName =>
      _patternPathName ?? (patternPath ?? path.toPattern()).toString();

  /// Returns a copy of this page replacing [child].
  RouterMaterialPage<T> withChild(Widget child) => RouterMaterialPage<T>(
    path: path,
    child: child,
    patternPath: patternPath,
    patternPathName: _patternPathName,
    key: key,
    maintainState: maintainState,
    fullscreenDialog: fullscreenDialog,
    allowSnapshotting: allowSnapshotting,
    arguments: arguments,
    restorationId: restorationId,
  );
}

/// Zero-transition [Page] for instant tab or launch screen switches.
class NoTransitionRouterPage<T> extends Page<T> implements RouterPageable {
  /// Creates a [NoTransitionRouterPage].
  NoTransitionRouterPage({
    required this.child,
    this.path,
    this.patternPath,
    String? patternPathName,
    super.key,
    String? name,
  }) : _patternPathName = patternPathName,
       super(name: name ?? path?.toString());

  /// Page body widget.
  final Widget child;

  @override
  final CanonicalPath<Object?>? path;

  @override
  final PatternPath<Object?>? patternPath;

  final String? _patternPathName;

  @override
  String? get patternPathName =>
      _patternPathName ?? (patternPath ?? path?.toPattern())?.toString();

  /// Returns a copy of this page replacing [child].
  NoTransitionRouterPage<T> withChild(Widget child) =>
      NoTransitionRouterPage<T>(
        child: child,
        path: path,
        patternPath: patternPath,
        patternPathName: _patternPathName,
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
