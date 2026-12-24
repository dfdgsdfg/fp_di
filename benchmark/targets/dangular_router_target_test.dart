import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../router_harness.dart';

enum _BenchEntry { internal, deepLink }

final class _BenchRoute extends NavigationRoute {
  _BenchRoute(this.name, {CanonicalPath<Object?>? path})
    : path = path ?? (PatternPath.root / name).toCanonical();

  final String name;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      _BenchPage(key: pageKey, name: name, label: name);
}

final class _BenchPage extends Page<void> {
  const _BenchPage({
    required super.key,
    required super.name,
    required this.label,
  });

  final String label;

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, _, _) => Text(label, textDirection: TextDirection.ltr),
  );
}

final class _BenchResolver implements RouteResolver<_BenchEntry> {
  @override
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required _BenchEntry entryType,
    required RouteStackMutationType mutationType,
  }) {
    if (parseResult case RouteParseSuccess(:final routes)) {
      return RouteResolveProceed(routes, mutationType);
    }
    if (parseResult case RouteParseFailure(
      :final reason,
    ) when reason == RouteParseFailureReason.invalidParameters) {
      return RouteResolveRedirect([
        _BenchRoute('invalidFallback'),
      ], RouteStackMutationType.setStack);
    }
    return const RouteResolveRejected('notFound');
  }
}

final class _GateEv extends RouterEvent with CompletableEventMixin {
  _GateEv(this.gate);
  final Completer<void> gate;
}

final class _GateCmd extends Command<RouterState, _GateEv> {
  const _GateCmd();

  @override
  Type get eventType => _GateEv;

  @override
  Future<void> execute(CommandContext<RouterState, _GateEv> context) =>
      context.event.gate.future;
}

final class DangularRouterBenchmarkAdapter implements RouterBenchmarkAdapter {
  DangularRouterBenchmarkAdapter(this.tester);

  final WidgetTester tester;

  @override
  String get targetId => 'dangular_router';

  @override
  String get displayName => 'dangular_router';

  @override
  String get version {
    final root = findRouterWorkspaceRoot();
    return readRouterPubspecVersion(
      '${root.path}/packages/dangular_router/pubspec.yaml',
    );
  }

  @override
  List<BenchmarkCase> buildCases(RouterWorkloadConfig config) =>
      <BenchmarkCase>[
        _buildPushPopSyncCycle(config.opsFor('pushPopSyncCycle')),
        _buildParseResolveMixed(config.opsFor('parseResolveMixed')),
        _buildDelegateWidgetChurn(config.opsFor('delegateWidgetChurn')),
        _buildSessionProxyChurn(config.opsFor('sessionProxyChurn')),
        _buildQueuedPolicyBurst(config.opsFor('queuedPolicyBurst')),
      ];

  BenchmarkCase _buildPushPopSyncCycle(int ops) {
    final root = _BenchRoute('root');
    final pool = List<_BenchRoute>.generate(16, (i) => _BenchRoute('r_$i'));
    late RouterStateMachine router;
    var commits = 0;
    VoidCallback? unlisten;

    return BenchmarkCase.withSetup(
      name: 'pushPopSyncCycle',
      operations: ops,
      setup: () async {
        commits = 0;
        router = RouterStateMachine(initialRoutes: [root]);
        await router.init();
        unlisten = router.state.listen((_) => commits++);
      },
      warmup: (_) {
        for (var i = 0; i < 10; i++) {
          router.add(PushRouterEvent(pool[i & 15]));
          router.add(const PopRouterEvent());
        }
        commits = 0;
      },
      body: (_) {
        commits = 0;
        for (var i = 0; i < ops; i++) {
          router.add(PushRouterEvent(pool[i & 15]));
          router.add(const PopRouterEvent());
        }
      },
      metrics: (_) => <String, Object?>{
        'count': commits,
        'finalValue': router.currentState.length,
      },
      teardown: (_) async {
        unlisten?.call();
        unlisten = null;
        await router.dispose();
      },
    );
  }

  BenchmarkCase _buildParseResolveMixed(int ops) {
    const idParam = PathParam<int>(name: 'id', codec: PathCodecs.integer);
    final itemPattern = PatternPath.root
        .literal('item')
        .param(idParam)
        .withAliases([PatternPath.root.literal('legacy').param(idParam)]);
    final parser = PatternRouteParser([
      RouteDefinition<()>(
        pattern: PatternPath.root / 'root',
        name: 'root',
        builder: (p) => [_BenchRoute('root', path: p)],
      ),
      RouteDefinition<int>(
        pattern: itemPattern,
        name: 'item',
        builder: (p) => [_BenchRoute('item:${p.params}', path: p)],
      ),
    ]);
    final resolver = _BenchResolver();
    final uris = <Uri>[
      Uri.parse('/item/42'),
      Uri.parse('/legacy/42'),
      Uri.parse('/item/bad'),
      Uri.parse('/missing'),
    ];
    late RouterStateMachine router;
    var processed = 0;
    var checksum = 0;

    return BenchmarkCase.withSetup(
      name: 'parseResolveMixed',
      operations: ops,
      setup: () async {
        processed = 0;
        checksum = 0;
        router = RouterStateMachine(
          initialRoutes: [_BenchRoute('root')],
          parser: parser,
          resolver: resolver,
        );
        await router.init();
      },
      warmup: (_) {
        for (var i = 0; i < 8; i++) {
          router.add(
            ResolveRawPathRouterEvent(
              uris[i & 3],
              entryType: _BenchEntry.deepLink,
            ),
          );
        }
        processed = 0;
        checksum = 0;
      },
      body: (_) {
        processed = 0;
        checksum = 0;
        for (var i = 0; i < ops; i++) {
          final uri = uris[i & 3];
          final parsed = parser.parseResult(uri);
          final resolved = resolver.resolve(
            parsed,
            entryType: _BenchEntry.internal,
            mutationType: RouteStackMutationType.setStack,
          );
          final tag = switch (resolved) {
            RouteResolveProceed() => (i & 3) == 0 ? 1 : 2,
            RouteResolveRedirect() => 3,
            RouteResolveRejected() => 4,
          };
          checksum = (checksum + tag) & 0x3fffffff;
          router.add(
            ResolveRawPathRouterEvent(uri, entryType: _BenchEntry.deepLink),
          );
          processed++;
        }
      },
      metrics: (_) => <String, Object?>{
        'count': processed,
        'checksum': checksum,
        'finalValue': processed,
      },
      teardown: (_) => router.dispose(),
    );
  }

  BenchmarkCase _buildDelegateWidgetChurn(int ops) {
    final root = _BenchRoute('root');
    final a = _BenchRoute('a');
    final b = _BenchRoute('b');
    late RouterStateMachine router;
    late NavigationRouterDelegate delegate;
    var ticks = 0;

    return BenchmarkCase.withSetup(
      name: 'delegateWidgetChurn',
      operations: ops,
      setup: () async {
        ticks = 0;
        router = RouterStateMachine(initialRoutes: [root]);
        await router.init();
        delegate = NavigationRouterDelegate(router: router);
        await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      },
      warmup: (_) async {
        router.add(PushRouterEvent(a));
        await tester.pump();
        router.add(const PopRouterEvent());
        await tester.pump();
        ticks = 0;
      },
      body: (_) async {
        ticks = 0;
        for (var i = 0; i < ops; i++) {
          router.add(PushRouterEvent(a));
          await tester.pump();
          ticks++;
          router.add(ReplaceTopRouterEvent(b));
          await tester.pump();
          ticks++;
          router.add(const PopRouterEvent());
          await tester.pump();
          ticks++;
        }
      },
      metrics: (_) => <String, Object?>{
        'count': ticks,
        'finalValue': router.currentState.length,
      },
      teardown: (_) async {
        await tester.pumpWidget(const SizedBox.shrink());
        delegate.dispose();
        await router.dispose();
      },
    );
  }

  BenchmarkCase _buildSessionProxyChurn(int ops) {
    final root = _BenchRoute('root');
    final child = _BenchRoute('session');
    late RouterStateMachine router;
    var events = 0;
    var cycles = 0;

    return BenchmarkCase.withSetup(
      name: 'sessionProxyChurn',
      operations: ops,
      setup: () async {
        events = 0;
        cycles = 0;
        router = RouterStateMachine(initialRoutes: [root]);
        await router.init();
      },
      warmup: (_) {
        for (var i = 0; i < 5; i++) {
          final proxy = SessionRouterProxy(router);
          final unlisten = proxy.state.listen((_) {});
          proxy.add(PushRouterEvent(child));
          proxy.add(const PopRouterEvent());
          proxy.detach();
          unlisten();
        }
        events = 0;
        cycles = 0;
      },
      body: (_) {
        events = 0;
        cycles = 0;
        for (var i = 0; i < ops; i++) {
          final proxy = SessionRouterProxy(router);
          final unlisten = proxy.state.listen((_) => events++);
          proxy.add(PushRouterEvent(child));
          proxy.add(const PopRouterEvent());
          proxy.detach();
          unlisten();
          cycles++;
        }
      },
      metrics: (_) => <String, Object?>{'count': events, 'finalValue': cycles},
      teardown: (_) => router.dispose(),
    );
  }

  BenchmarkCase _buildQueuedPolicyBurst(int ops) {
    final root = _BenchRoute('root');
    final a = _BenchRoute('qa');
    final b = _BenchRoute('qb');
    late RouterStateMachine router;
    var completed = 0;

    return BenchmarkCase.withSetup(
      name: 'queuedPolicyBurst',
      operations: ops,
      setup: () async {
        completed = 0;
        router = RouterStateMachine(
          initialRoutes: [root],
          extraCommands: const [_GateCmd()],
        );
        await router.init();
      },
      warmup: (_) async {
        final gate = Completer<void>();
        final f1 = router.addCompletable(_GateEv(gate));
        final f2 = router.pushRoute(a, policy: RouterQueuePolicy.restartable);
        final f3 = router.pushRoute(b, policy: RouterQueuePolicy.restartable);
        gate.complete();
        await Future.wait([f1, f2, f3]);
        await router.setStack([root]);
        completed = 0;
      },
      body: (_) async {
        completed = 0;
        for (var i = 0; i < ops; i++) {
          final gate = Completer<void>();
          final fGate = router.addCompletable(_GateEv(gate));
          final fDrop = router.pushRoute(
            a,
            policy: RouterQueuePolicy.droppable,
          );
          final fDrop2 = router.pushRoute(
            b,
            policy: RouterQueuePolicy.droppable,
          );
          final fR1 = router.pushRoute(
            a,
            policy: RouterQueuePolicy.restartable,
          );
          final fR2 = router.pushRoute(
            b,
            policy: RouterQueuePolicy.restartable,
          );
          final fReset = router.setStack([root]);
          gate.complete();
          await Future.wait([fGate, fDrop, fDrop2, fR1, fR2, fReset]);
          completed++;
        }
      },
      metrics: (_) => <String, Object?>{
        'count': completed,
        'finalValue': completed,
      },
      teardown: (_) => router.dispose(),
    );
  }
}

void main() {
  testWidgets('dangular_router benchmark suite', (tester) async {
    final env = RouterBenchEnv.fromPlatform();
    await const RouterBenchmarkHarness().runAdapter(
      DangularRouterBenchmarkAdapter(tester),
      env: env,
    );
  });
}
