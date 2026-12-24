import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

import 'router_state_machine_test.dart' show TestRoute, ObservedRouter;

enum _Entry { internal, deepLink, notification }

final class _Resolver implements RouteResolver<_Entry> {
  final calls = <(_Entry, RouteStackMutationType)>[];
  @override
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required _Entry entryType,
    required RouteStackMutationType mutationType,
  }) {
    calls.add((entryType, mutationType));
    if (parseResult case RouteParseSuccess(:final routes)) {
      return RouteResolveProceed(routes, mutationType);
    }
    if (entryType == _Entry.deepLink) {
      return RouteResolveRedirect([
        TestRoute('fallback'),
      ], RouteStackMutationType.setStack);
    }
    return const RouteResolveRejected('Unknown internal or notification route');
  }
}

final class _StubParser implements RouteParser {
  _StubParser(this.result);
  final RouteParseResult result;
  @override
  RouteParseResult parseResult(Uri uri) => result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = PathParam<int>(name: 'id', codec: PathCodecs.integer);
  final pattern = PatternPath.root.literal('item').param(id).withAliases([
    PatternPath.root.literal('legacy').param(id),
  ]);
  PatternRouteParser parser() => PatternRouteParser([
    RouteDefinition<int>(
      pattern: pattern,
      name: 'item',
      builder: (path) => [
        TestRoute('root'),
        TestRoute('item:${path.params}', path: path),
      ],
    ),
    RouteDefinition<()>(
      pattern: PatternPath.root / 'single',
      name: 'single',
      builder: (path) => [TestRoute('single', path: path)],
    ),
    RouteDefinition<()>(
      pattern: PatternPath.root / 'empty',
      name: 'empty',
      builder: (_) => [],
    ),
  ]);

  test('V-T-NV-RTR-002 parser canonicalizes primary and alias URLs', () {
    final routes = parser();
    for (final uri in ['/item/42', '/legacy/42']) {
      final result = routes.parseResult(Uri.parse(uri));
      expect(result, isA<RouteParseSuccess>());
      final success = result as RouteParseSuccess;
      expect(success.path.toString(), '/item/42');
      expect(success.path.match(pattern)?.params, 42);
      expect(success.routes.length, 2);
      expect(
        success.routes.last.key,
        const ValueIdentityKey<String>('item:42'),
      );
      expect(() => success.routes.clear(), throwsUnsupportedError);
    }
    expect(
      (routes.parseResult(Uri.parse('/item/bad')) as RouteParseFailure).reason,
      RouteParseFailureReason.invalidParameters,
    );
    expect(
      (routes.parseResult(Uri.parse('/unknown')) as RouteParseFailure).reason,
      RouteParseFailureReason.notFound,
    );
    expect(
      (routes.parseResult(Uri.parse('/empty')) as RouteParseFailure).reason,
      RouteParseFailureReason.emptyRoutes,
    );
  });

  test('V-T-NV-RTR-002 required query validation has no fallback policy', () {
    const page = QueryParam<int>(name: 'page', codec: PathCodecs.integer);
    final routes = PatternRouteParser([
      RouteDefinition<int>(
        pattern: (PatternPath.root / 'search').query(page),
        name: 'search',
        builder: (path) => [TestRoute('search:${path.params}', path: path)],
      ),
    ]);
    expect(
      (routes.parseResult(Uri.parse('/search')) as RouteParseFailure).reason,
      RouteParseFailureReason.invalidParameters,
    );
    expect(
      (routes.parseResult(Uri.parse('/search?page=no')) as RouteParseFailure)
          .reason,
      RouteParseFailureReason.invalidParameters,
    );
    expect(
      routes.parseResult(Uri.parse('/search?page=2')),
      isA<RouteParseSuccess>(),
    );
  });

  test(
    'V-T-NV-RTR-002 proceed, redirect, and rejection depend on entry type',
    () async {
      final resolver = _Resolver();
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        parser: parser(),
        resolver: resolver,
      );
      await router.init();
      addTearDown(router.dispose);
      Future<void> resolve(
        String path,
        _Entry entry, [
        RouteStackMutationType type = RouteStackMutationType.setStack,
      ]) => router.addCompletable(
        ResolveRawPathRouterEvent(
          Uri.parse(path),
          entryType: entry,
          mutationType: type,
        ),
      );
      await resolve('/legacy/7', _Entry.internal);
      expect(router.currentState.currentPath.toString(), '/item/7');
      final snapshot = router.currentState;
      await resolve('/missing', _Entry.notification);
      expect(identical(router.currentState, snapshot), isTrue);
      await resolve('/missing', _Entry.internal);
      expect(identical(router.currentState, snapshot), isTrue);
      await resolve('/missing', _Entry.deepLink);
      expect(
        router.currentState.currentRoute.key,
        const ValueIdentityKey<String>('fallback'),
      );
      await resolve(
        '/item/8',
        _Entry.notification,
        RouteStackMutationType.push,
      );
      expect(router.currentState.length, 3);
      await resolve(
        '/item/9',
        _Entry.internal,
        RouteStackMutationType.replaceTop,
      );
      expect(router.currentState.currentPath.toString(), '/item/9');
      await resolve('/item/9', _Entry.internal, RouteStackMutationType.none);
      expect(router.currentState.length, 4);
      await resolve('/item/9', _Entry.internal, RouteStackMutationType.pop);
      expect(router.currentState.length, 3);
      await resolve(
        '/item/8',
        _Entry.internal,
        RouteStackMutationType.popUntil,
      );
      expect(router.currentState.length, 1);
      expect(resolver.calls.first, (
        _Entry.internal,
        RouteStackMutationType.setStack,
      ));
      expect(router.errors, isEmpty);
    },
  );

  test(
    'V-T-NV-RTR-002 initial paths accept one non-root route per lifecycle',
    () async {
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        parser: parser(),
        resolver: _Resolver(),
      );
      await router.init();
      addTearDown(router.dispose);
      final delegate = NavigationRouterDelegate(
        router: router,
        entryType: _Entry.deepLink,
        enableWebUrlSync: true,
      );
      addTearDown(delegate.dispose);
      await delegate.setInitialRoutePath('/');
      await delegate.setInitialRoutePath('/legacy/1');
      expect(delegate.currentConfiguration, '/item/1');
      await router.pushRoute(TestRoute('manual'));
      await delegate.setInitialRoutePath('/legacy/1');
      await delegate.setInitialRoutePath('/item/2');
      expect(delegate.currentConfiguration, '/manual');
      await delegate.setNewRoutePath('/item/3');
      expect(delegate.currentConfiguration, '/item/3');
      final another = NavigationRouterDelegate(
        router: router,
        entryType: _Entry.deepLink,
      );
      addTearDown(another.dispose);
      await another.setInitialRoutePath('/item/4');
      expect(router.currentState.currentPath.toString(), '/item/4');
      expect(another.currentConfiguration, isNull);
    },
  );

  test(
    'V-T-NV-RTR-002 web parser passes encoded URLs in both directions',
    () async {
      const parser = PassThroughRouteInformationParser();
      const raw = '/item/4?return=%2Fhome';
      expect(
        await parser.parseRouteInformation(
          RouteInformation(uri: Uri.parse(raw)),
        ),
        raw,
      );
      expect(parser.restoreRouteInformation(raw).uri.toString(), raw);
    },
  );

  test(
    'RouterStateMachine accepts a custom RouteParser implementation',
    () async {
      final target = TestRoute('stub');
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        parser: _StubParser(RouteParseSuccess(target.path, [target])),
        resolver: _Resolver(),
      );
      await router.init();
      addTearDown(router.dispose);
      await router.addCompletable(
        ResolveRawPathRouterEvent(
          Uri.parse('/anything'),
          entryType: _Entry.internal,
        ),
      );
      expect(
        router.currentState.currentRoute.key,
        const ValueIdentityKey<String>('stub'),
      );
    },
  );

  test(
    'ResolveRawPathRouterEvent skips state emit on no-op push and popUntil',
    () async {
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        parser: parser(),
        resolver: _Resolver(),
      );
      await router.init();
      addTearDown(router.dispose);
      await router.addCompletable(
        ResolveRawPathRouterEvent(
          Uri.parse('/single'),
          entryType: _Entry.internal,
          mutationType: RouteStackMutationType.push,
        ),
      );
      var changes = 0;
      final unlisten = router.state.listen((_) => changes++);
      addTearDown(unlisten);
      await router.addCompletable(
        ResolveRawPathRouterEvent(
          Uri.parse('/single'),
          entryType: _Entry.internal,
          mutationType: RouteStackMutationType.push,
        ),
      );
      await router.addCompletable(
        ResolveRawPathRouterEvent(
          Uri.parse('/single'),
          entryType: _Entry.internal,
          mutationType: RouteStackMutationType.popUntil,
        ),
      );
      expect(changes, 0);
      expect(router.currentState.currentPath.toString(), '/single');
    },
  );
}
