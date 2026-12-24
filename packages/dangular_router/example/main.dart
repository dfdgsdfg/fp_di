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

NavigationRouter _routerOf(BuildContext context) =>
    (Router.of(context).routerDelegate as NavigationRouterDelegate).router;

Future<void> _openUri(
  BuildContext context,
  String rawUri, {
  CatalogEntryType entryType = CatalogEntryType.deepLink,
  RouteStackMutationType mutationType = RouteStackMutationType.push,
}) => _routerOf(context).addCompletable(
  ResolveRawPathRouterEvent(
    Uri.parse(rawUri),
    entryType: entryType,
    mutationType: mutationType,
  ),
);

/// Home page route rendered with a standard Material transition.
final class CatalogHomeRoute extends NavigationRoute {
  /// Creates a [CatalogHomeRoute].
  const CatalogHomeRoute();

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
    child: const _CatalogHomeView(),
  );
}

/// Item detail route rendered either with instant transitions or Material
/// transitions depending on [instantTransition].
final class CatalogItemRoute extends NavigationRoute {
  /// Creates a [CatalogItemRoute] for [itemId] and optional [tab].
  const CatalogItemRoute({
    required this.itemId,
    required this.tab,
    required this.path,
    this.instantTransition = false,
  });

  /// Parsed integer identifier from the URL path.
  final int itemId;

  /// Optional parsed `tab` query parameter.
  final String? tab;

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
    final screen = _CatalogItemView(itemId: itemId, tab: tab ?? 'overview');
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
  const CatalogNotFoundRoute(this.missingUri);

  /// Original unmatched URI string.
  final String missingUri;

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
    child: _CatalogNotFoundView(missingUri: missingUri),
  );
}

/// Pure synchronous resolver separating Parse from Redirect / Reject policy.
final class CatalogRouteResolver implements RouteResolver<CatalogEntryType> {
  /// Creates a [CatalogRouteResolver].
  const CatalogRouteResolver();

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
        CatalogNotFoundRoute(failure.uri.toString()),
      ], mutationType),
      CatalogEntryType.internal || CatalogEntryType.notification =>
        RouteResolveRejected('Rejected ${failure.reason}: ${failure.uri}'),
    };
  }
}

/// Creates a [RouterStateMachine] configured with catalog definitions,
/// legacy aliases, and synchronous redirect policy.
RouterStateMachine createCatalogRouter({
  void Function(Uri uri, PatternPath<Object?> pattern)? onAliasMatched,
}) {
  final parser = PatternRouteParser([
    RouteDefinition<()>(
      pattern: catalogHomePattern,
      name: 'catalog.home',
      builder: (_) => const [CatalogHomeRoute()],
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
            instantTransition: tab == 'instant',
          ),
        ];
      },
    ),
  ], onAliasMatched: onAliasMatched);

  return RouterStateMachine(
    initialRoutes: const [CatalogHomeRoute()],
    parser: parser,
    resolver: const CatalogRouteResolver(),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final router = createCatalogRouter();
  await router.init();
  final delegate = NavigationRouterDelegate(
    router: router,
    entryType: CatalogEntryType.deepLink,
    enableWebUrlSync: true,
  );
  runApp(CatalogRouterApp(routerDelegate: delegate));
}

/// Root Flutter widget configured with `MaterialApp.router` and Web URL sync.
final class CatalogRouterApp extends StatelessWidget {
  /// Creates a [CatalogRouterApp].
  const CatalogRouterApp({super.key, required this.routerDelegate});

  /// Delegate driving `MaterialApp.router` and Web `currentConfiguration`.
  final NavigationRouterDelegate routerDelegate;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routeInformationParser: const PassThroughRouteInformationParser(),
      routerDelegate: routerDelegate,
    );
  }
}

final class _CatalogHomeView extends StatelessWidget {
  const _CatalogHomeView();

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
              onPressed: () =>
                  unawaited(_openUri(context, '/item/42?tab=specs')),
              child: const Text('Open Item 42'),
            ),
            ElevatedButton(
              onPressed: () =>
                  unawaited(_openUri(context, '/legacy/7?tab=instant')),
              child: const Text('Open Legacy Alias'),
            ),
            ElevatedButton(
              onPressed: () => unawaited(_openUri(context, '/unknown')),
              child: const Text('Open Unknown Deep Link'),
            ),
          ],
        ),
      ),
    );
  }
}

final class _CatalogItemView extends StatelessWidget {
  const _CatalogItemView({required this.itemId, required this.tab});

  final int itemId;
  final String tab;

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
              onPressed: () => unawaited(_routerOf(context).pop()),
              child: const Text('Pop'),
            ),
          ],
        ),
      ),
    );
  }
}

final class _CatalogNotFoundView extends StatelessWidget {
  const _CatalogNotFoundView({required this.missingUri});

  final String missingUri;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Not Found')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Missing: $missingUri'),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => unawaited(
                _routerOf(context).setStack(const [CatalogHomeRoute()]),
              ),
              child: const Text('Back Home'),
            ),
          ],
        ),
      ),
    );
  }
}
