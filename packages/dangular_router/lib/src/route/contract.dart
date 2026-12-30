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

  /// Builds the stack of [NavigationRoute]s produced for a matched canonical
  /// [path].
  final List<NavigationRoute> Function(CanonicalPath<P> path) builder;

  /// Builds routes via [builder] when [path] matches [pattern], or `null`.
  List<NavigationRoute>? buildIfMatched(CanonicalPath<Object?> path) {
    final matched = path.match(pattern);
    return matched == null ? null : builder(matched);
  }
}

/// Declares when a [NavigationRoute] preserves its mounted Flutter [Page] and
/// widget state instead of remounting.
///
/// [PageRetention] controls only the Flutter [LocalKey] passed to
/// [NavigationRoute.buildPage] (governing `Page.canUpdate`). The router's
/// stack-entry identity (`RouterState.pageIdentityAt`) always keeps the full
/// scope prefix and canonical path so page-cache invalidation and
/// `PopRouterEvent.forPage` scope isolation remain invariant.
final class PageRetention {
  /// Creates a [PageRetention] configuration.
  const PageRetention({this.onPathChange = false, this.acrossScopes = false});

  /// Remount whenever the canonical path or active route scope changes.
  static const none = PageRetention();

  /// Preserve mounted widget state when the canonical path or query changes
  /// within the same route scope (for example, tabbed shell routes), while
  /// remounting across scope switches.
  static const onPath = PageRetention(onPathChange: true);

  /// Preserve mounted widget state across route scope switches (for example,
  /// public or shared routes), while remounting when the canonical path
  /// changes.
  static const acrossScope = PageRetention(acrossScopes: true);

  /// Preserve mounted widget state across both path changes and route scope
  /// switches.
  static const always = PageRetention(onPathChange: true, acrossScopes: true);

  /// Whether mounted widget state stays alive when [NavigationRoute.path]
  /// changes for the same [NavigationRoute.key] and stack index.
  final bool onPathChange;

  /// Whether mounted widget state stays alive across `RouterProxy` or
  /// `RouterSupervisor` scope switches.
  final bool acrossScopes;

  /// Returns a copy with selectively updated retention flags.
  PageRetention copyWith({bool? onPathChange, bool? acrossScopes}) =>
      PageRetention(
        onPathChange: onPathChange ?? this.onPathChange,
        acrossScopes: acrossScopes ?? this.acrossScopes,
      );

  /// Combines two policies by retaining along any axis enabled in either.
  PageRetention merge(PageRetention other) => PageRetention(
    onPathChange: onPathChange || other.onPathChange,
    acrossScopes: acrossScopes || other.acrossScopes,
  );

  /// Operator alias for [merge].
  PageRetention operator |(PageRetention other) => merge(other);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PageRetention &&
          onPathChange == other.onPathChange &&
          acrossScopes == other.acrossScopes;

  @override
  int get hashCode => Object.hash(onPathChange, acrossScopes);

  @override
  String toString() =>
      'PageRetention(onPathChange: $onPathChange, acrossScopes: $acrossScopes)';
}

/// Base abstraction for a typed navigation entry in a router stack.
abstract class NavigationRoute {
  /// Creates a [NavigationRoute].
  const NavigationRoute();

  /// Pattern path matched by this route, used for route-level filtering.
  PatternPath<Object?> get patternPath;

  /// Concrete canonical path represented by this route instance.
  CanonicalPath<Object?> get path;

  /// Logical [IdentityKey] identifying this route in the navigator page cache.
  IdentityKey get key;

  /// Declares when mounted widget state is preserved across path changes or
  /// route scope switches.
  ///
  /// Defaults to [PageRetention.none].
  PageRetention get pageRetention => PageRetention.none;

  /// Builds the Flutter [Page] corresponding to this route for [pageKey].
  Page<dynamic> buildPage(LocalKey pageKey);
}

/// Read-only route metadata interface implemented by router [Page]s.
abstract interface class RouterPageable {
  /// Concrete canonical path of this page, or `null` for transient pages.
  CanonicalPath<Object?>? get path;

  /// Pattern path associated with this page, when explicitly supplied.
  PatternPath<Object?>? get patternPath;
}
