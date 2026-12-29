import 'dart:async';
import 'dart:math' show Random;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_di/fp_di.dart';
import 'package:fp_di_flutter/fp_di_flutter.dart';
import 'package:fp_di_flutter/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

import '../support/scope_widget_pbt_actions.dart';

PbtAction<_WidgetDiHarness> _initScopeAction({
  required String name,
  required Scope Function(_WidgetDiHarness h) scopeOf,
}) => PbtAction<_WidgetDiHarness>.guided(
  name: name,
  weight: 2,
  guard: (h) {
    final s = scopeOf(h);
    final phase = s.state.phase;
    return !s.isInitialized &&
        !s.isDisposed &&
        phase != ScopePhase.initializing &&
        phase != ScopePhase.disposing &&
        phase != ScopePhase.disposed;
  },
  run: (h, ctx) {
    ctx.classify(name);
    h.pending.add(
      scopeOf(h).initialize().then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          if (error is TemporalViolation) {
            Error.throwWithStackTrace(error, stack);
          }
          h.errorCount++;
        },
      ),
    );
  },
);

PbtAction<_WidgetDiHarness> _disposeScopeAction({
  required String name,
  required Scope Function(_WidgetDiHarness h) scopeOf,
  bool ignoreHolds = false,
}) => PbtAction<_WidgetDiHarness>.guided(
  name: name,
  weight: 1,
  guard: (h) {
    final s = scopeOf(h);
    final phase = s.state.phase;
    if (phase == ScopePhase.disposed) return false;
    if (!ignoreHolds && (phase == ScopePhase.disposing || s.isDisposed)) {
      return false;
    }
    return true;
  },
  run: (h, ctx) {
    ctx.classify(name);
    h.pending.add(
      scopeOf(h)
          .dispose(ignoreHolds: ignoreHolds)
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace stack) {
              if (error is TemporalViolation) {
                Error.throwWithStackTrace(error, stack);
              }
              h.errorCount++;
            },
          ),
    );
  },
);

const _kAppVal = TypedIdentityKey<int>.named('appVal');
const _kSessionVal = TypedIdentityKey<int>.named('sessionVal');
const _kBuilderVal = TypedIdentityKey<String>.named('builderVal');

final class _LifecycleSpy extends StatefulWidget {
  const _LifecycleSpy({
    required this.onMount,
    required this.onUnmount,
    required this.child,
  });

  final VoidCallback onMount;
  final VoidCallback onUnmount;
  final Widget child;

  @override
  State<_LifecycleSpy> createState() => _LifecycleSpyState();
}

class _LifecycleSpyState extends State<_LifecycleSpy> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  void dispose() {
    widget.onUnmount();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

final class _WidgetDiHarness {
  _WidgetDiHarness(this.tester, this.fuzz) {
    final spec = DiTemporalSpecs.lifecycle(allowDispose: true);
    app = TemporalScope(
      Scope(
        module: Module(components: [Component.value(value: 1, key: _kAppVal)]),
      ),
      spec: spec,
      childSpec: (_) => spec,
      onTemporalViolation: (v, _) => violations.add(v),
    );
    sessionA = app.child(
      module: Module(
        components: [
          Component<int>(
            key: _kSessionVal,
            dependency: Dependency<int>(
              create: () => fuzz.schedule<int>('sessionA_create', () => 10),
              dispose: (_) => fuzz.schedule<void>('sessionA_dispose', () {
                sessionADisposeCount++;
              }),
            ),
          ),
        ],
      ),
    );
    sessionB = app.child(
      module: Module(
        components: [
          Component<int>(
            key: _kSessionVal,
            dependency: Dependency<int>(
              create: () => fuzz.schedule<int>('sessionB_create', () => 20),
              dispose: (_) => fuzz.schedule<void>('sessionB_dispose', () {
                sessionBDisposeCount++;
              }),
            ),
          ),
        ],
      ),
    );
    providerScope = ValueNotifier<Scope>(app);
  }

  final WidgetTester tester;
  final AsyncFuzzController fuzz;
  final Random _drainRng = Random(1);
  late final TemporalScope app;
  late final Scope sessionA;
  late final Scope sessionB;
  late final ValueNotifier<Scope> providerScope;
  final violations = <TemporalViolation>[];
  final pending = <Future<Object?>>[];
  final observedLookups = <int?>[];

  bool hostMounted = false;
  bool builderMounted = false;
  bool boundaryMounted = false;
  bool boundaryUseB = false;
  bool watcherMounted = false;
  int builderKeySeq = 0;
  int boundaryContentMounts = 0;
  int watcherMounts = 0;
  int tapCount = 0;
  int errorCount = 0;
  int sessionADisposeCount = 0;
  int sessionBDisposeCount = 0;
  BuildContext? watcherContext;
  AppLifecycleState? lastLifecycleState;

  Scope get boundaryTarget => boundaryUseB ? sessionB : sessionA;

  Widget buildTree() {
    if (!hostMounted) return const SizedBox.shrink();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ScopeProvider.listenable(
        scope: providerScope,
        child: Column(
          children: [
            if (builderMounted)
              ScopeBuilder(
                key: ValueKey<int>(builderKeySeq),
                create: (parent) => parent.child(
                  module: Module(
                    components: [
                      Component.value(
                        value: 'b$builderKeySeq',
                        key: _kBuilderVal,
                      ),
                    ],
                  ),
                ),
                builder: (context, snapshot, _) {
                  final text = snapshot.scope.maybeGet<String>(
                    key: _kBuilderVal,
                  );
                  return Text('builder:${snapshot.phase.name}:${text ?? ''}');
                },
              ),
            if (boundaryMounted)
              ScopeBoundary(
                scope: boundaryTarget,
                debugLabel: boundaryUseB ? 'boundaryB' : 'boundaryA',
                builder: (context, snapshot, _) {
                  final val = context.watchMaybeDi<int>(key: _kSessionVal);
                  final node = context.watchMaybeDiNode<int>(key: _kSessionVal);
                  return _LifecycleSpy(
                    onMount: () => boundaryContentMounts++,
                    onUnmount: () => boundaryContentMounts--,
                    child: GestureDetector(
                      onTap: () => tapCount++,
                      child: Text(
                        'boundary:${val ?? -1}:'
                        '${node?.state.phase.name ?? 'none'}',
                      ),
                    ),
                  );
                },
              ),
            if (watcherMounted)
              _LifecycleSpy(
                onMount: () => watcherMounts++,
                onUnmount: () {
                  watcherMounts--;
                  watcherContext = null;
                },
                child: Builder(
                  builder: (context) {
                    watcherContext = context;
                    final v = context.watchMaybeDi<int>(key: _kAppVal);
                    return Text('watcher:${v ?? -1}');
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> syncTree() async {
    await tester.pumpWidget(buildTree());
  }

  Future<void> _drainPendingFuzz({int limit = 40}) async {
    var drained = 0;
    while (fuzz.hasPending && drained < limit) {
      await fuzz.completeRandom(_drainRng);
      drained++;
    }
  }

  Future<void> teardown() async {
    hostMounted = false;
    builderMounted = false;
    boundaryMounted = false;
    watcherMounted = false;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    providerScope.value = app;

    await _drainPendingFuzz();

    var settled = false;
    final disposeFuture = app.dispose(ignoreHolds: true);
    unawaited(
      disposeFuture.then<void>(
        (_) => settled = true,
        onError: (Object _, StackTrace _) => settled = true,
      ),
    );
    for (var turn = 0; !settled && turn < 120; turn++) {
      if (fuzz.hasPending) {
        await fuzz.completeRandom(_drainRng);
      } else {
        await tester.pump();
      }
    }
    try {
      await disposeFuture;
    } on Object {
      // Expected cancellation or fuzz error during teardown.
    }
    await _drainPendingFuzz();
    for (final future in pending) {
      try {
        await future;
      } on Object {
        // Ignore expected async errors from cancelled operations.
      }
    }
    pending.clear();
    providerScope.dispose();
    expect(violations, isEmpty, reason: 'unexpected TemporalViolation');
  }
}

final class _ThrowingScopeNotifier extends ValueNotifier<Scope> {
  _ThrowingScopeNotifier(super.value);

  @override
  set value(Scope newValue) {
    throw TemporalViolation(
      monitorName: 'swapSpec',
      propertyName: 'swapProp',
      propertyKind: 'always',
      formulaDescription: 'swapFormula',
      reason: 'swap violation',
      stepIndex: 0,
      formattedTrace: const [],
    );
  }
}

void main() {
  testWidgets(
    'ScopeWidgetPbtActions guards and TemporalViolation propagation',
    (tester) async {
      final raw = Scope(
        module: Module(components: [Component.value(value: 7, key: _kAppVal)]),
      );
      await raw.initialize();
      final notifier = ValueNotifier<Scope>(raw);
      final fuzz = AsyncFuzzController();
      var builderMounted = false;
      var boundaryMounted = false;
      var watcherMounted = false;
      BuildContext? leafContext;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ScopeProvider.listenable(
            scope: notifier,
            child: Builder(
              builder: (context) {
                leafContext = context;
                return Text('${context.watchDi<int>(key: _kAppVal)}');
              },
            ),
          ),
        ),
      );

      final mountBuilder = ScopeWidgetPbtActions.mountScopeBuilder<int>(
        isMounted: (_) => builderMounted,
        mount: (_, _) {},
      );
      final unmountBuilder = ScopeWidgetPbtActions.unmountScopeBuilder<int>(
        isMounted: (_) => builderMounted,
        unmount: (_, _) {},
      );
      final replaceKey = ScopeWidgetPbtActions.replaceScopeBuilderKey<int, int>(
        isMounted: (_) => builderMounted,
        keyOf: (h, _) => h + 1,
        apply: (_, _, _) {},
      );
      final mountBoundary = ScopeWidgetPbtActions.mountScopeBoundary<int>(
        isMounted: (_) => boundaryMounted,
        mount: (_, _) {},
      );
      final unmountBoundary = ScopeWidgetPbtActions.unmountScopeBoundary<int>(
        isMounted: (_) => boundaryMounted,
        unmount: (_, _) {},
      );
      final swapBoundary = ScopeWidgetPbtActions.swapScopeBoundaryScope<int>(
        isMounted: (_) => boundaryMounted,
        scopeOf: (_, _) => raw,
        apply: (_, _, _) {},
      );
      final mountWatcher = ScopeWidgetPbtActions.mountWatcher<int>(
        isMounted: (_) => watcherMounted,
        mount: (_, _) {},
      );
      final unmountWatcher = ScopeWidgetPbtActions.unmountWatcher<int>(
        isMounted: (_) => watcherMounted,
        unmount: (_, _) {},
      );

      expect(mountBuilder.isEnabled(0), isTrue);
      expect(unmountBuilder.isEnabled(0), isFalse);
      expect(replaceKey.isEnabled(0), isFalse);
      expect(mountBoundary.isEnabled(0), isTrue);
      expect(unmountBoundary.isEnabled(0), isFalse);
      expect(swapBoundary.isEnabled(0), isFalse);
      expect(mountWatcher.isEnabled(0), isTrue);
      expect(unmountWatcher.isEnabled(0), isFalse);

      builderMounted = true;
      boundaryMounted = true;
      watcherMounted = true;
      expect(mountBuilder.isEnabled(0), isFalse);
      expect(unmountBuilder.isEnabled(0), isTrue);
      expect(replaceKey.isEnabled(0), isTrue);
      expect(mountBoundary.isEnabled(0), isFalse);
      expect(unmountBoundary.isEnabled(0), isTrue);
      expect(swapBoundary.isEnabled(0), isTrue);
      expect(mountWatcher.isEnabled(0), isFalse);
      expect(unmountWatcher.isEnabled(0), isTrue);

      var swallowedErrors = 0;
      final lookupViolation = ScopeWidgetPbtActions.readContextLookup<int, int>(
        contextOf: (_) => leafContext,
        read: (_) {
          throw TemporalViolation(
            monitorName: 'widgetSpec',
            propertyName: 'widgetProp',
            propertyKind: 'always',
            formulaDescription: 'widgetFormula',
            reason: 'violation',
            stepIndex: 0,
            formattedTrace: const [],
          );
        },
        onError: (_, _, _) => swallowedErrors++,
      );
      expect(lookupViolation.isEnabled(0), isTrue);
      final ctx = WidgetPbtContext(
        rng: Random(1),
        fuzz: fuzz,
        onClassify: (_) {},
        onTag: (_, _) {},
      );
      expect(
        () => lookupViolation.execute(0, ctx),
        throwsA(isA<TemporalViolation>()),
      );

      final throwingNotifier = _ThrowingScopeNotifier(raw);
      final nextRaw = Scope();
      final swapAction = ScopeWidgetPbtActions.swapProviderScope<int>(
        notifierOf: (_) => throwingNotifier,
        nextScopeOf: (_, _) => nextRaw,
        onError: (_, _, _) => swallowedErrors++,
      );
      await expectLater(
        Future<void>.value(swapAction.execute(0, ctx)),
        throwsA(isA<TemporalViolation>()),
      );
      expect(swallowedErrors, equals(0));

      await tester.pumpWidget(const SizedBox.shrink());
      expect(lookupViolation.isEnabled(0), isFalse);
      throwingNotifier.dispose();
      notifier.dispose();
      await raw.dispose();
      await nextRaw.dispose();
    },
  );

  testWidgets('ScopeWidgetPbtActions + runWidgetPropertyTest verifies '
      'ScopeProvider, ScopeBuilder, ScopeBoundary, and watchers', (
    tester,
  ) async {
    final actions = <WidgetPbtAction<_WidgetDiHarness>>[
      ScopeWidgetPbtActions.pumpWidget<_WidgetDiHarness>(
        name: 'mount_host',
        weight: 2,
        classification: 'mount_host',
        guard: (h) => !h.hostMounted,
        pumpWidget: (h, _) async {
          h.hostMounted = true;
          await h.syncTree();
        },
      ),
      ScopeWidgetPbtActions.fromPbtAction<_WidgetDiHarness>(
        _initScopeAction(name: 'init_app', scopeOf: (h) => h.app),
      ),
      ScopeWidgetPbtActions.fromPbtAction<_WidgetDiHarness>(
        _initScopeAction(name: 'init_session_a', scopeOf: (h) => h.sessionA),
      ),
      ScopeWidgetPbtActions.fromPbtAction<_WidgetDiHarness>(
        _initScopeAction(name: 'init_session_b', scopeOf: (h) => h.sessionB),
      ),
      ScopeWidgetPbtActions.mountScopeBuilder<_WidgetDiHarness>(
        name: 'mount_scope_builder',
        weight: 2,
        classification: 'mount_scope_builder',
        guard: (h) => h.hostMounted,
        isMounted: (h) => h.builderMounted,
        mount: (h, _) async {
          h.builderMounted = true;
          await h.syncTree();
        },
      ),
      ScopeWidgetPbtActions.replaceScopeBuilderKey<_WidgetDiHarness, int>(
        name: 'replace_scope_builder_key',
        weight: 1,
        classification: 'replace_scope_builder_key',
        guard: (h) => h.hostMounted,
        isMounted: (h) => h.builderMounted,
        keyOf: (h, _) => h.builderKeySeq + 1,
        apply: (h, nextKey, _) async {
          h.builderKeySeq = nextKey;
          await h.syncTree();
        },
      ),
      ScopeWidgetPbtActions.unmountScopeBuilder<_WidgetDiHarness>(
        name: 'unmount_scope_builder',
        weight: 1,
        classification: 'unmount_scope_builder',
        guard: (h) => h.hostMounted,
        isMounted: (h) => h.builderMounted,
        unmount: (h, _) async {
          h.builderMounted = false;
          await h.syncTree();
        },
      ),
      ScopeWidgetPbtActions.mountScopeBoundary<_WidgetDiHarness>(
        name: 'mount_scope_boundary',
        weight: 2,
        classification: 'mount_scope_boundary',
        guard: (h) => h.hostMounted,
        isMounted: (h) => h.boundaryMounted,
        mount: (h, _) async {
          h.boundaryMounted = true;
          await h.syncTree();
        },
      ),
      ScopeWidgetPbtActions.swapScopeBoundaryScope<_WidgetDiHarness>(
        name: 'swap_scope_boundary_scope',
        weight: 2,
        classification: 'swap_scope_boundary_scope',
        guard: (h) => h.hostMounted,
        isMounted: (h) => h.boundaryMounted,
        scopeOf: (h, _) => h.boundaryUseB ? h.sessionA : h.sessionB,
        apply: (h, nextScope, _) async {
          h.boundaryUseB = identical(nextScope, h.sessionB);
          await h.syncTree();
        },
      ),
      ScopeWidgetPbtActions.unmountScopeBoundary<_WidgetDiHarness>(
        name: 'unmount_scope_boundary',
        weight: 1,
        classification: 'unmount_scope_boundary',
        guard: (h) => h.hostMounted,
        isMounted: (h) => h.boundaryMounted,
        unmount: (h, _) async {
          h.boundaryMounted = false;
          await h.syncTree();
        },
      ),
      ScopeWidgetPbtActions.mountWatcher<_WidgetDiHarness>(
        name: 'mount_watcher',
        weight: 2,
        classification: 'mount_watcher',
        guard: (h) => h.hostMounted,
        isMounted: (h) => h.watcherMounted,
        mount: (h, _) async {
          h.watcherMounted = true;
          await h.syncTree();
        },
      ),
      ScopeWidgetPbtActions.readContextLookup<_WidgetDiHarness, int?>(
        name: 'read_context_lookup',
        weight: 2,
        classification: 'read_context_lookup',
        contextOf: (h) => h.watcherContext,
        read: (context) => context.maybeDi<int>(key: _kAppVal),
        onValue: (h, v) => h.observedLookups.add(v),
        onError: (h, _, _) => h.errorCount++,
      ),
      ScopeWidgetPbtActions.unmountWatcher<_WidgetDiHarness>(
        name: 'unmount_watcher',
        weight: 1,
        classification: 'unmount_watcher',
        guard: (h) => h.hostMounted,
        isMounted: (h) => h.watcherMounted,
        unmount: (h, _) async {
          h.watcherMounted = false;
          await h.syncTree();
        },
      ),
      ScopeWidgetPbtActions.swapProviderScope<_WidgetDiHarness>(
        name: 'swap_provider_scope',
        weight: 2,
        classification: 'swap_provider_scope',
        notifierOf: (h) => h.providerScope,
        guard: (h) {
          final target = identical(h.providerScope.value, h.app)
              ? h.sessionB
              : h.app;
          return !target.isDisposed;
        },
        nextScopeOf: (h, _) =>
            identical(h.providerScope.value, h.app) ? h.sessionB : h.app,
        afterSwap: (h, _, _) => h.tester.pump(),
      ),
      ScopeWidgetPbtActions.tapWidget<_WidgetDiHarness>(
        name: 'tap_boundary_child',
        weight: 2,
        classification: 'tap_boundary_child',
        guard: (h) =>
            h.hostMounted && h.boundaryMounted && h.boundaryContentMounts > 0,
        tap: (h, _) => h.tester.tap(find.textContaining('boundary:').first),
        afterTap: (h) => h.tester.pump(),
      ),
      ScopeWidgetPbtActions.fromPbtAction<_WidgetDiHarness>(
        _disposeScopeAction(
          name: 'dispose_session_a',
          scopeOf: (h) => h.sessionA,
        ),
      ),
      ScopeWidgetPbtActions.fromPbtAction<_WidgetDiHarness>(
        _disposeScopeAction(
          name: 'dispose_session_a_force',
          scopeOf: (h) => h.sessionA,
          ignoreHolds: true,
        ),
      ),
      ScopeWidgetPbtActions.pump<_WidgetDiHarness>(
        name: 'pump_frame',
        weight: 1,
        classification: 'pump_frame',
        guard: (h) => h.hostMounted,
        pump: (h, d) => h.tester.pump(d),
      ),
      ScopeWidgetPbtActions.pumpAndSettle<_WidgetDiHarness>(
        name: 'pump_and_settle',
        weight: 1,
        classification: 'pump_and_settle',
        guard: (h) => h.hostMounted,
        pumpAndSettle: (h, _) => h.tester.pumpAndSettle(),
      ),
      ScopeWidgetPbtActions.setAppLifecycleState<_WidgetDiHarness>(
        name: 'set_app_lifecycle_state',
        weight: 1,
        classification: 'set_app_lifecycle_state',
        apply: (h, state, _) => h.lastLifecycleState = state,
      ),
      ScopeWidgetPbtActions.fromPbtAction<_WidgetDiHarness>(
        PbtAction<_WidgetDiHarness>.guided(
          name: 'complete_one_fuzz',
          weight: 4,
          guard: (h) => h.fuzz.hasPending,
          run: (h, ctx) async {
            await h.fuzz.completeRandom(ctx.rng, errorProbability: 0.1);
          },
        ),
      ),
      ScopeWidgetPbtActions.fromPbtAction<_WidgetDiHarness>(
        PbtAction<_WidgetDiHarness>.guided(
          name: 'drain_fuzz',
          weight: 2,
          run: (h, ctx) async {
            for (var turn = 0; turn < 40; turn++) {
              var drained = false;
              var inner = 0;
              while (h.fuzz.hasPending && inner < 400) {
                await h.fuzz.completeRandom(ctx.rng, errorProbability: 0.0);
                drained = true;
                inner++;
              }
              await h.tester.pump();
              if (!drained && !h.fuzz.hasPending) break;
            }
          },
        ),
      ),
    ];

    final result = await runWidgetPropertyTest<_WidgetDiHarness>(
      name: 'ScopeWidgetPbtActionsSuite',
      setup: (_, fuzz) async => _WidgetDiHarness(tester, fuzz),
      pump: ([duration]) => tester.pump(duration),
      teardown: (h) => h.teardown(),
      actions: actions,
      initialPrefixes: const [
        [
          'mount_host',
          'init_app',
          'init_session_a',
          'complete_one_fuzz',
          'drain_fuzz',
          'init_session_b',
          'drain_fuzz',
          'mount_scope_builder',
          'replace_scope_builder_key',
          'unmount_scope_builder',
          'mount_scope_boundary',
          'tap_boundary_child',
          'dispose_session_a',
          'swap_scope_boundary_scope',
          'unmount_scope_boundary',
          'mount_watcher',
          'read_context_lookup',
          'unmount_watcher',
          'swap_provider_scope',
          'pump_frame',
          'pump_and_settle',
          'set_app_lifecycle_state',
        ],
        [
          'mount_host',
          'init_app',
          'init_session_a',
          'drain_fuzz',
          'mount_scope_boundary',
          'dispose_session_a_force',
          'drain_fuzz',
          'pump_frame',
          'unmount_scope_boundary',
        ],
      ],
      runs: 10,
      maxSteps: 26,
      seed: 20261229,
      throwOnFailure: true,
    );

    expect(result.passed, isTrue);
    final stats = result.report!.actionStats;
    for (final action in actions) {
      expect(stats[action.name]?.executed, greaterThan(0), reason: action.name);
    }
    expect(tester.takeException(), isNull);
  });
}
