import 'package:flutter/widgets.dart';
import 'package:fp_path/fp_path.dart';

/// Declarative mapping between a URL [pattern] and its resulting route stack.
final class RouteDefinition {
  /// Creates a [RouteDefinition].
  const RouteDefinition({
    required this.pattern,
    required this.name,
    required this.builder,
  });

  /// URL pattern matched against inbound URIs.
  final PatternPath pattern;

  /// Human-readable name identifying this route definition.
  final String name;

  /// Builds the stack of [AppRoute]s produced for a matched canonical [path].
  final List<AppRoute> Function(CanonicalPath path) builder;
}

/// Base abstraction for a typed navigation entry in a router stack.
abstract class AppRoute {
  /// Creates an [AppRoute].
  const AppRoute();

  /// Pattern path matched by this route, used for route-level filtering.
  PatternPath get patternPath;

  /// Concrete canonical path represented by this route instance.
  CanonicalPath get path;

  /// Logical key identifying this route in the navigator page cache.
  String get key;

  /// Builds the Flutter [Page] corresponding to this route for [pageKey].
  Page<dynamic> buildPage(LocalKey pageKey);
}

/// Base page for URL-addressable modal routes owned by the router.
///
/// Override [createRoute] to supply a dialog or another modal implementation.
class RouterModalPage<T> extends Page<T> {
  /// Creates a [RouterModalPage].
  const RouterModalPage({
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
    super.canPop,
    super.onPopInvoked,
  });

  @override
  Route<T> createRoute(BuildContext context) =>
      throw UnsupportedError('Override RouterModalPage.createRoute.');
}
