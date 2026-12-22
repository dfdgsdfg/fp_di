import 'package:flutter/widgets.dart';
import 'package:fp_path/fp_path.dart';

/// Declarative mapping between a URL [pattern] and its resulting route stack.
final class RouteDefinition<P> {
  /// Creates a [RouteDefinition].
  const RouteDefinition({
    required this.pattern,
    required this.name,
    required this.builder,
  });

  /// URL pattern matched against inbound URIs.
  final PatternPath<P> pattern;

  /// Human-readable name identifying this route definition.
  final String name;

  /// Builds the stack of [AppRoute]s produced for a matched canonical [path].
  final List<AppRoute> Function(CanonicalPath<P> path) builder;

  /// Builds routes via [builder] when [path] matches [pattern], or `null`.
  List<AppRoute>? buildIfMatched(CanonicalPath<Object?> path) {
    final matched = path.match(pattern);
    return matched == null ? null : builder(matched);
  }
}

/// Base abstraction for a typed navigation entry in a router stack.
abstract class AppRoute {
  /// Creates an [AppRoute].
  const AppRoute();

  /// Pattern path matched by this route, used for route-level filtering.
  PatternPath<Object?> get patternPath;

  /// Concrete canonical path represented by this route instance.
  CanonicalPath<Object?> get path;

  /// Logical key identifying this route in the navigator page cache.
  String get key;

  /// Generalized boundary [IdentityKey] derived from [key].
  IdentityKey get identityKey => ValueIdentityKey<String>(key);

  /// Builds the Flutter [Page] corresponding to this route for [pageKey].
  Page<dynamic> buildPage(LocalKey pageKey);
}

/// Read-only route metadata interface implemented by router [Page]s.
abstract interface class RouterPageable {
  /// Concrete canonical path of this page, or `null` for transient pages.
  CanonicalPath<Object?>? get path;

  /// Pattern path associated with this page, when explicitly supplied.
  PatternPath<Object?>? get patternPath;

  /// Pattern label for analytics and screen-class attribution.
  String? get patternPathName;
}
