// Typed routes, Parse -> Resolve -> Apply, legacy aliases, and opt-in Web URL
// sync using dangular_router and fp_path.
import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/material.dart';
import 'package:fp_path/fp_path.dart';

/// Entry channel classifying inbound URL navigation policies.
enum CatalogEntryType {
  /// Internal in-app link navigation.
  internal,

  /// External deep link (unknown paths redirect home instead of rejecting).
  deepLink,

  /// Push notification target.
  notification,
}

/// Optional query parameter specifying the active detail tab.
const catalogTabParam = QueryParam<String>(
  name: 'tab',
  codec: PathCodecs.string,
);

/// Integer path parameter identifying an item in `/item/:id`.
const catalogItemIdParam = PathParam<int>(
  name: 'id',
  codec: PathCodecs.integer,
);

/// Home route pattern (`/`).
final catalogHomePattern = PatternPath.root;

/// Item detail route pattern (`/item/:id?tab=...`) with `/legacy/:id` alias.
final catalogItemPattern = PatternPath.root
    .literal('item')
    .param(catalogItemIdParam)
    .query(catalogTabParam)
    .withAliases([
      PatternPath.root
          .literal('legacy')
          .param(catalogItemIdParam)
          .query(catalogTabParam),
    ]);

/// Not-found fallback route pattern (`/not-found`).
final catalogNotFoundPattern = PatternPath.root.literal('not-found');

/// Zero-cost domain route key over [IdentityKey] for catalog pages.
extension type const CatalogRouteKey._(IdentityKey _raw)
    implements IdentityKey {
  /// Home route key.
  static const home = CatalogRouteKey._(ValueIdentityKey<String>('home'));

  /// Initial boot route key.
  static const bootHome = CatalogRouteKey._(
    ValueIdentityKey<String>('boot-home'),
  );

  /// Scoped item route key for [itemId] and optional [tab].
  factory CatalogRouteKey.item(int itemId, [String tab = 'overview']) =>
      CatalogRouteKey._(
        const ValueIdentityKey<String>('item') /
            ValueIdentityKey<int>(itemId) /
            ValueIdentityKey<String>(tab),
      );

  /// Scoped fallback key for [missingUri].
  factory CatalogRouteKey.notFound(String missingUri) => CatalogRouteKey._(
    const ValueIdentityKey<String>('not-found') /
        ValueIdentityKey<String>(missingUri),
  );
}

/// Home page route rendered with a standard Material transition.
final class CatalogHomeRoute extends NavigationRoute {
  /// Creates a [CatalogHomeRoute].
  CatalogHomeRoute(this.runtime);

  /// Owning runtime handling link taps and URL dispatches.
  final CatalogRouterRuntime runtime;

  @override
  CatalogRouteKey get key => CatalogRouteKey.home;

  @override
  PatternPath<Object?> get patternPath => catalogHomePattern;

  @override
  CanonicalPath<Object?> get path => catalogHomePattern.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: 'catalog.home',
    child: _CatalogHomeView(runtime: runtime),
  );
}

/// Item detail route rendered either with instant transitions or Material
/// transitions depending on [instantTransition].
final class CatalogItemRoute extends NavigationRoute {
  /// Creates a [CatalogItemRoute] for [itemId] and optional [tab].
  CatalogItemRoute({
    required this.itemId,
    required this.tab,
    required this.path,
    required this.runtime,
    this.instantTransition = false,
  });

  /// Parsed integer identifier from the URL path.
  final int itemId;

  /// Optional parsed `tab` query parameter.
  final String? tab;

  /// Owning runtime.
  final CatalogRouterRuntime runtime;

  /// Whether to render without a route transition via [NoTransitionRouterPage].
  final bool instantTransition;

  @override
  CatalogRouteKey get key => CatalogRouteKey.item(itemId, tab ?? 'overview');

  @override
  PatternPath<Object?> get patternPath => catalogItemPattern;

  @override
  final CanonicalPath<Object?> path;

  @override
  Page<dynamic> buildPage(LocalKey pageKey) {
    final screen = _CatalogItemView(
      itemId: itemId,
      tab: tab ?? 'overview',
      runtime: runtime,
    );
    if (instantTransition) {
      return NoTransitionRouterPage<void>(
        key: pageKey,
        path: path,
        patternPath: patternPath,
        patternPathName: 'catalog.item.instant',
        child: screen,
      );
    }
    return RouterMaterialPage<void>(
      key: pageKey,
      path: path,
      patternPath: patternPath,
      patternPathName: 'catalog.item',
      child: screen,
    );
  }
}

/// Fallback route displayed when redirect resolution kicks in.
final class CatalogNotFoundRoute extends NavigationRoute {
  /// Creates a [CatalogNotFoundRoute] for [missingUri].
  CatalogNotFoundRoute(this.missingUri, this.runtime);

  /// Original unmatched URI string.
  final String missingUri;

  /// Owning runtime.
  final CatalogRouterRuntime runtime;

  @override
  CatalogRouteKey get key => CatalogRouteKey.notFound(missingUri);

  @override
  PatternPath<Object?> get patternPath => catalogNotFoundPattern;

  @override
  CanonicalPath<Object?> get path => catalogNotFoundPattern.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: 'catalog.notFound',
    child: Scaffold(
      appBar: AppBar(title: const Text('Not Found')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Missing: $missingUri'),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => unawaited(
                runtime.router.setStack([CatalogHomeRoute(runtime)]),
              ),
              child: const Text('Back Home'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Pure synchronous resolver separating Parse from Redirect / Reject policy.
final class CatalogRouteResolver implements RouteResolver<CatalogEntryType> {
  /// Creates a [CatalogRouteResolver].
  CatalogRouteResolver(this.runtime);

  /// Owning runtime used to build fallback routes.
  final CatalogRouterRuntime runtime;

  @override
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required CatalogEntryType entryType,
    required RouteStackMutationType mutationType,
  }) {
    if (parseResult case RouteParseSuccess(:final routes)) {
      return RouteResolveProceed(routes, mutationType);
    }
    final failure = parseResult as RouteParseFailure;
    return switch (entryType) {
      CatalogEntryType.deepLink => RouteResolveRedirect([
        CatalogNotFoundRoute(failure.uri.toString(), runtime),
      ], mutationType),
      CatalogEntryType.internal || CatalogEntryType.notification =>
        RouteResolveRejected('Rejected ${failure.reason}: ${failure.uri}'),
    };
  }
}

/// Holds [RouterStateMachine], [PatternRouteParser], and [NavigationRouterDelegate]
/// with Web URL synchronization enabled.
final class CatalogRouterRuntime {
  CatalogRouterRuntime._({
    required this.router,
    required this.delegate,
    required this.matchedAliases,
  });

  /// Event-queued router managing the navigation stack.
  final RouterStateMachine router;

  /// Delegate synchronizing [router] and exposing Web `currentConfiguration`.
  final NavigationRouterDelegate delegate;

  /// Aliased URI paths recorded by [PatternRouteParser.onAliasMatched].
  final List<String> matchedAliases;

  /// Creates and initializes a [CatalogRouterRuntime].
  static Future<CatalogRouterRuntime> create() async {
    final aliases = <String>[];
    late final CatalogRouterRuntime runtime;

    final parser = PatternRouteParser([
      RouteDefinition<()>(
        pattern: catalogHomePattern,
        name: 'catalog.home',
        builder: (_) => [CatalogHomeRoute(runtime)],
      ),
      RouteDefinition<(int, String)>(
        pattern: catalogItemPattern,
        name: 'catalog.item',
        builder: (CanonicalPath<(int, String)> matched) {
          final (id, tab) = matched.params;
          return [
            CatalogItemRoute(
              itemId: id,
              tab: tab,
              path: matched,
              runtime: runtime,
              instantTransition: tab == 'instant',
            ),
          ];
        },
      ),
    ], onAliasMatched: (uri, _) => aliases.add(uri.path));

    final lateResolver = _LazyResolver(() => CatalogRouteResolver(runtime));
    final home = _DeferredHomeRoute(() => runtime);
    final router = RouterStateMachine(
      initialRoutes: [home],
      parser: parser,
      resolver: lateResolver,
    );
    final delegate = NavigationRouterDelegate(
      router: router,
      entryType: CatalogEntryType.deepLink,
      enableWebUrlSync: true,
    );
    runtime = CatalogRouterRuntime._(
      router: router,
      delegate: delegate,
      matchedAliases: aliases,
    );
    await router.init();
    await router.setStack([CatalogHomeRoute(runtime)]);
    return runtime;
  }

  /// Resolves [rawUri] via `Parse -> Resolve -> Apply` under [entryType].
  Future<void> openUri(
    String rawUri, {
    CatalogEntryType entryType = CatalogEntryType.deepLink,
    RouteStackMutationType mutationType = RouteStackMutationType.push,
  }) => router.addCompletable(
    ResolveRawPathRouterEvent(
      Uri.parse(rawUri),
      entryType: entryType,
      mutationType: mutationType,
    ),
  );

  /// Disposes router and delegate resources.
  Future<void> dispose() async {
    delegate.dispose();
    await router.dispose();
  }
}

final class _LazyResolver implements RouteResolver<CatalogEntryType> {
  _LazyResolver(this.build);
  final RouteResolver<CatalogEntryType> Function() build;
  late final RouteResolver<CatalogEntryType> _inner = build();

  @override
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required CatalogEntryType entryType,
    required RouteStackMutationType mutationType,
  }) => _inner.resolve(
    parseResult,
    entryType: entryType,
    mutationType: mutationType,
  );
}

final class _DeferredHomeRoute extends NavigationRoute {
  _DeferredHomeRoute(this.readRuntime);
  final CatalogRouterRuntime Function() readRuntime;

  @override
  CatalogRouteKey get key => CatalogRouteKey.bootHome;

  @override
  PatternPath<Object?> get patternPath => catalogHomePattern;

  @override
  CanonicalPath<Object?> get path => catalogHomePattern.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: 'catalog.home',
    child: _CatalogHomeView(runtime: readRuntime()),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = await CatalogRouterRuntime.create();
  runApp(CatalogRouterApp(runtime: runtime));
}

/// Root Flutter widget configured with `MaterialApp.router` and Web URL sync.
final class CatalogRouterApp extends StatelessWidget {
  /// Creates a [CatalogRouterApp].
  const CatalogRouterApp({super.key, required this.runtime});

  /// Runtime supplying `routerDelegate`.
  final CatalogRouterRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routeInformationParser: const PassThroughRouteInformationParser(),
      routerDelegate: runtime.delegate,
    );
  }
}

final class _CatalogHomeView extends StatelessWidget {
  const _CatalogHomeView({required this.runtime});
  final CatalogRouterRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Catalog Home')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Home'),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => unawaited(runtime.openUri('/item/42?tab=specs')),
              child: const Text('Open Item 42'),
            ),
            ElevatedButton(
              onPressed: () =>
                  unawaited(runtime.openUri('/legacy/7?tab=instant')),
              child: const Text('Open Legacy Alias'),
            ),
            ElevatedButton(
              onPressed: () => unawaited(runtime.openUri('/unknown')),
              child: const Text('Open Unknown Deep Link'),
            ),
          ],
        ),
      ),
    );
  }
}

final class _CatalogItemView extends StatelessWidget {
  const _CatalogItemView({
    required this.itemId,
    required this.tab,
    required this.runtime,
  });

  final int itemId;
  final String tab;
  final CatalogRouterRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Item $itemId')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Item $itemId ($tab)'),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => unawaited(runtime.router.pop()),
              child: const Text('Pop'),
            ),
          ],
        ),
      ),
    );
  }
}
