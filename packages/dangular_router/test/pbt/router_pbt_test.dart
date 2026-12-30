import 'dart:async';
import 'dart:math';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart'
    show CoordinationTemporalObserver;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../support/router_pbt_actions.dart';

const _seed = 0x6b003;
const _guard = Duration(seconds: 2);

class _Route extends NavigationRoute {
  _Route(this.name) : path = (PatternPath.root / name).toCanonical();
  final String name;
  @override
  IdentityKey get key => ValueIdentityKey<String>(name);
  @override
  final CanonicalPath<Object?> path;
  @override
  PatternPath<Object?> get patternPath => path.toPattern();
  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      RouterModalPage<void>(key: pageKey);
}

class _Custom extends RouterEvent with CompletableEventMixin {
  _Custom(this.route, [this.gate]);
  final NavigationRoute route;
  final Completer<void>? gate;
}

class _CustomCommand extends Command<RouterState, _Custom> {
  const _CustomCommand();
  @override
  Type get eventType => _Custom;
  @override
  FutureOr<void> execute(CommandContext<RouterState, _Custom> context) {
    void emit() => context.emit(
      RouterState(stack: [...context.currentState.stack, context.event.route]),
    );
    final gate = context.event.gate;
    if (gate != null) return gate.future.then((_) => emit());
    emit();
  }
}

void main() {
  for (var trial = 0; trial < 120; trial++) {
    final seed = _seed + trial;
    test('V-T-VR-QL-003 router seed=$seed trial=$trial', () async {
      final random = Random(seed);
      final routes = List.generate(5, (i) => _Route('route$i'));
      final router = RouterStateMachine(
        initialRoutes: [routes.first],
        extraCommands: const [_CustomCommand()],
      );
      await router.init();
      final proxy = RouterProxy(initialRouter: router);
      final futures = <Future<void>>[];
      var model = <NavigationRoute>[routes.first];
      final detachStep = 8 + random.nextInt(10);
      final disposeStep = 22 + random.nextInt(12);
      final gate = Completer<void>();
      var changes = 0;
      final unlisten = router.state.listen((state) {
        changes++;
        expect(
          state.stack,
          isNotEmpty,
          reason: 'seed=$seed emitted empty stack',
        );
      });
      try {
        for (var step = 0; step < 40; step++) {
          if (step == detachStep) await proxy.dispose();
          if (step == disposeStep) {
            // Dispose with both a running custom command and queued events.
            final held = _Custom(routes.last, gate);
            futures.add(router.addCompletable(held));
            futures.add(held.completer.future);
            futures.add(router.addCompletable(PushRouterEvent(routes.first)));
            futures.add(router.addCompletable(const PopRouterEvent()));
            await router.dispose();
            await Future.wait(futures).timeout(_guard);
            gate.complete();
          }
          final NavigationRouter target = random.nextBool() ? router : proxy;
          final inactive =
              router.isDisposed ||
              (identical(target, proxy) && proxy.isDisposed);
          final before = List<NavigationRoute>.of(router.currentState.stack);
          final beforeChanges = changes;
          final route = routes[random.nextInt(routes.length)];
          // Cycle operations, but shuffle their inputs and the dispatch target.
          final operation = (step + trial) % 8;
          late Future<void> done;
          switch (operation) {
            case 0:
            case 1:
              final duplicate = operation == 1;
              final pushed = random.nextBool() ? route : model.last;
              done = target.pushRoute(pushed, allowDuplicate: duplicate);
              if (!inactive && (duplicate || model.last.path != pushed.path)) {
                model.add(pushed);
              }
            case 2:
              done = target.pop();
              if (!inactive && model.length > 1) model.removeLast();
            case 3:
              done = target.popUntil((r) => r.path == route.path);
              if (!inactive) {
                while (model.length > 1 && model.last.path != route.path) {
                  model.removeLast();
                }
              }
            case 4:
              done = target.replaceTop(route);
              if (!inactive) model[model.length - 1] = route;
            case 5:
              final next = List<NavigationRoute>.generate(
                1 + random.nextInt(4),
                (_) => routes[random.nextInt(routes.length)],
              );
              done = target.setStack(next);
              if (!inactive) model = List.of(next);
            case 6:
              final custom = _Custom(route);
              done = target.addCompletable(custom);
              futures.add(custom.completer.future);
              if (!inactive) model.add(route);
            default:
              done = target.addCompletable(PushRouterEvent(route));
              if (!inactive && model.last.path != route.path) model.add(route);
          }
          futures.add(done);
          if (identical(target, proxy) && proxy.isDisposed) {
            // A detached call must settle within one microtask turn.
            var settled = false;
            unawaited(done.then((_) => settled = true));
            await Future<void>.value();
            expect(
              settled,
              isTrue,
              reason: 'detached step=$step operation=$operation',
            );
          }
          await done.timeout(_guard);
          expect(
            router.currentState.stack,
            orderedEquals(model),
            reason: 'step=$step operation=$operation',
          );
          expect(router.currentState.stack, isNotEmpty);
          if (inactive) {
            expect(router.currentState.stack, orderedEquals(before));
            expect(changes, beforeChanges);
          }
          if (!router.isDisposed) {
            final length = router.currentState.length;
            final duplicate = router.pushRoute(
              router.currentState.currentRoute,
            );
            futures.add(duplicate);
            await duplicate.timeout(_guard);
            expect(router.currentState.length, length);
          }
        }
        // Exercise every proxy entry point after detachment, including add().
        await proxy.dispose();
        final frozen = router.currentState;
        final count = changes;
        proxy.add(PushRouterEvent(routes.first));
        await Future.wait([
          proxy.pushRoute(routes.last, allowDuplicate: true),
          proxy.pop(),
          proxy.popUntil((_) => false),
          proxy.replaceTop(routes.last),
          proxy.setStack([routes.last]),
          proxy.addCompletable(_Custom(routes.last)),
          ...futures,
        ]).timeout(_guard);
        expect(router.currentState, same(frozen));
        expect(changes, count);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await router.dispose();
        unlisten();
      }
    });
  }

  test('adversarial RouteExitTracker TemporalGenerator injects '
      'completed.completeError, mid-session removes, duplicate pushes, and '
      'verifies zero uncaught zone errors and full settlement', () async {
    final uncaughtZoneErrors = <Object>[];
    var errorCompletions = 0;
    var normalCompletions = 0;
    var midSessionRemoves = 0;
    var duplicatePushes = 0;
    final done = Completer<void>();

    runZonedGuarded(
      () => unawaited(() async {
        try {
          final generator = TemporalGenerator<_ExitTrackerFuzzHarness>(
            name: 'RouteExitTrackerAdversarialPbt',
            create: (_, _) => _ExitTrackerFuzzHarness(uncaughtZoneErrors),
            dispose: (h) => h.teardown(
              onErrorComplete: () => errorCompletions++,
              onNormalComplete: () => normalCompletions++,
            ),
            actions: [
              RouterPbtActions.exitTrackerPush<_ExitTrackerFuzzHarness>(
                name: 'push_new_transition_route',
                weight: 4,
                guard: (h) => !h.disposed && h.allEntries.length < 8,
                trackerOf: (h) => h.tracker,
                routeOf: (h, _) => h.createRoute().route,
                onAfter: (h, route) {
                  h.modelMounted.add(route);
                  h.record('push_new_transition_route');
                },
              ),
              RouterPbtActions.exitTrackerPush<_ExitTrackerFuzzHarness>(
                name: 'push_duplicate_route',
                weight: 2,
                guard: (h) => !h.disposed && h.modelMounted.isNotEmpty,
                trackerOf: (h) => h.tracker,
                routeOf: (h, ctx) => h.modelMounted.elementAt(
                  ctx.rng.nextInt(h.modelMounted.length),
                ),
                onAfter: (h, _) {
                  duplicatePushes++;
                  h.record('push_duplicate_route');
                },
              ),
              RouterPbtActions.exitTrackerPop<_ExitTrackerFuzzHarness>(
                name: 'pop_mounted_route',
                weight: 4,
                guard: (h) => !h.disposed && h.modelMounted.isNotEmpty,
                trackerOf: (h) => h.tracker,
                routeOf: (h, ctx) => h.modelMounted.elementAt(
                  ctx.rng.nextInt(h.modelMounted.length),
                ),
                onAfter: (h, route) {
                  if (h.isPendingRoute(route)) {
                    h.modelExiting.add(route);
                  }
                  h.record('pop_mounted_route');
                },
              ),
              RouterPbtActions.exitTrackerRemove<_ExitTrackerFuzzHarness>(
                name: 'remove_mid_session_unpushed_route',
                weight: 3,
                guard: (h) => !h.disposed && h.allEntries.length < 8,
                trackerOf: (h) => h.tracker,
                routeOf: (h, _) => h.createRoute().route,
                onAfter: (h, route) {
                  midSessionRemoves++;
                  h.modelExiting.add(route);
                  h.record('remove_mid_session_unpushed_route');
                },
              ),
              RouterPbtActions.exitTrackerReplace<_ExitTrackerFuzzHarness>(
                name: 'replace_route',
                weight: 2,
                guard: (h) => !h.disposed && h.modelMounted.isNotEmpty,
                trackerOf: (h) => h.tracker,
                newRouteOf: (h, _) => h.createRoute().route,
                oldRouteOf: (h, ctx) => h.modelMounted.elementAt(
                  ctx.rng.nextInt(h.modelMounted.length),
                ),
                onAfter: (h, newRoute, oldRoute) {
                  if (newRoute != null) h.modelMounted.add(newRoute);
                  if (oldRoute != null && h.isPendingRoute(oldRoute)) {
                    h.modelExiting.add(oldRoute);
                  }
                  h.record('replace_route');
                },
              ),
              RouterPbtActions.exitTrackerCompleteRoute<
                _ExitTrackerFuzzHarness
              >(
                name: 'complete_route_with_error_or_ok',
                weight: 5,
                guard: (h) => h.pendingEntries.isNotEmpty,
                completerOf: (h, ctx) {
                  final pending = h.pendingEntries;
                  final chosen = pending[ctx.rng.nextInt(pending.length)];
                  h.lastCompletedRoute = chosen.route;
                  return chosen.completer;
                },
                withErrorOf: (_, ctx) => ctx.rng.nextBool(),
                onAfter: (h, withError) {
                  if (withError) {
                    errorCompletions++;
                  } else {
                    normalCompletions++;
                  }
                  final completedRoute = h.lastCompletedRoute;
                  if (completedRoute != null) {
                    h.modelMounted.remove(completedRoute);
                    h.modelExiting.remove(completedRoute);
                  }
                  h.pendingMicrotaskFlush = true;
                },
              ),
              PbtAction<_ExitTrackerFuzzHarness>.guided(
                name: 'drain_microtasks',
                weight: 4,
                run: (h, _) async {
                  await Future<void>.delayed(Duration.zero);
                  h.pendingMicrotaskFlush = false;
                  h.record('drain_microtasks');
                },
              ),
              RouterPbtActions.waitForExit<_ExitTrackerFuzzHarness>(
                name: 'wait_for_exit',
                weight: 2,
                trackerOf: (h) => h.tracker,
                predicateOf: (h, ctx) {
                  if (h.modelMounted.isEmpty) return (_) => false;
                  final target = h.modelMounted.elementAt(
                    ctx.rng.nextInt(h.modelMounted.length),
                  );
                  return (r) => identical(r, target);
                },
                timeout: const Duration(milliseconds: 50),
                onPending: (h, f) => h.waitFutures.add(f),
                onAfter: (h) => h.record('wait_for_exit'),
              ),
              RouterPbtActions.awaitExitTrackerSettled<_ExitTrackerFuzzHarness>(
                name: 'await_settled',
                weight: 2,
                trackerOf: (h) => h.tracker,
                onPending: (h, f) => h.settledFutures.add(f),
                onAfter: (h) => h.record('await_settled'),
              ),
              RouterPbtActions.disposeExitTracker<_ExitTrackerFuzzHarness>(
                name: 'dispose_exit_tracker',
                weight: 1,
                guard: (h) => !h.disposed,
                trackerOf: (h) => h.tracker,
                onAfter: (h) {
                  h.markDisposed();
                  h.record('dispose_exit_tracker');
                },
              ),
            ],
          );

          final result = await runTemporalGenerator(
            generator,
            runs: 40,
            maxSteps: 18,
            seed: 20261230,
          );
          expect(result.passed, isTrue, reason: '${result.failure}');
          expect(errorCompletions, greaterThan(0));
          expect(normalCompletions, greaterThan(0));
          expect(midSessionRemoves, greaterThan(0));
          expect(duplicatePushes, greaterThan(0));
          done.complete();
        } catch (error, stackTrace) {
          if (!done.isCompleted) done.completeError(error, stackTrace);
        }
      }()),
      (error, _) => uncaughtZoneErrors.add(error),
    );
    await done.future;
    expect(uncaughtZoneErrors, isEmpty);
  });

  test('single commandLane stateful PBT verifies RouterStateMachine with '
      'CoordinationTemporalObserver across dynamic policies, guarded events, '
      'and CommandPlan ensure', () async {
    var droppableDrops = 0;
    var restartableReplacements = 0;
    var preStartCancels = 0;
    var inflightCancels = 0;
    var plansExecuted = 0;
    var ensureStepsExecuted = 0;

    RouterQueuePolicy randomPolicy(PbtContext ctx) =>
        RouterQueuePolicy.values[ctx.rng.nextInt(
          RouterQueuePolicy.values.length,
        )];

    final actions = <PbtAction<_RouterLaneCoordHarness>>[
      RouterPbtActions.push<_RouterLaneCoordHarness>(
        name: 'router_push_dynamic',
        weight: 4,
        routerOf: (h) => h.router,
        routeOf: (h, ctx) => h.pickRoute(ctx),
        policyOf: (_, ctx) => randomPolicy(ctx),
        onPending: (h, _, future) => h.pending.add(future),
      ),
      RouterPbtActions.pop<_RouterLaneCoordHarness>(
        name: 'router_pop_dynamic',
        weight: 2,
        routerOf: (h) => h.router,
        policyOf: (_, ctx) => randomPolicy(ctx),
        onPending: (h, future) => h.pending.add(future),
      ),
      RouterPbtActions.replaceTop<_RouterLaneCoordHarness>(
        name: 'router_replace_top_dynamic',
        weight: 2,
        routerOf: (h) => h.router,
        routeOf: (h, ctx) => h.pickRoute(ctx),
        policyOf: (_, ctx) => randomPolicy(ctx),
        onPending: (h, _, future) => h.pending.add(future),
      ),
      RouterPbtActions.dispatch<_RouterLaneCoordHarness>(
        name: 'router_dispatch_fuzz_push',
        weight: 5,
        routerOf: (h) => h.router,
        eventOf: (h, ctx) => _FuzzPushEvent(
          h.nextId++,
          h.pickRoute(ctx),
          policy: randomPolicy(ctx),
          onInflightCancel: () => inflightCancels++,
        ),
        onPending: (h, event, future) => h.trackEvent(event, future),
      ),
      RouterPbtActions.dispatchGuarded<_RouterLaneCoordHarness>(
        name: 'router_dispatch_guarded',
        weight: 4,
        routerOf: (h) => h.router,
        createCancelSource: (h, _) => h.newSource(),
        preCancel: (_, ctx) => ctx.rng.nextInt(5) == 0,
        eventOf: (h, ctx) => ctx.rng.nextBool()
            ? _FuzzPushEvent(
                h.nextId++,
                h.pickRoute(ctx),
                policy: randomPolicy(ctx),
                onInflightCancel: () => inflightCancels++,
              )
            : PushRouterEvent(h.pickRoute(ctx), policy: randomPolicy(ctx)),
        onPendingWithSource: (h, event, future, _) =>
            h.trackEvent(event, future),
      ),
      RouterPbtActions.runPlan<_RouterLaneCoordHarness>(
        name: 'router_run_plan_on_lane',
        weight: 3,
        routerOf: (h) => h.router,
        createCancelSource: (h, ctx) =>
            ctx.rng.nextBool() ? h.newSource() : null,
        buildPlan: (h, ctx) {
          final planId = h.nextId++;
          final stepRoute = h.pickRoute(ctx);
          final ensureRoute = h.pickRoute(ctx);
          return CommandPlan.awaitEffect<RouterState, RouterEvent, void>((_) {
                plansExecuted++;
                return h.fuzz.schedule<void>('router-plan:$planId', () {});
              })
              .then(CommandPlan.dispatch(PushRouterEvent(stepRoute)))
              .ensure(
                CommandPlan.awaitEffect<RouterState, RouterEvent, void>((_) {
                  ensureStepsExecuted++;
                }).then(CommandPlan.dispatch(PushRouterEvent(ensureRoute))),
              );
        },
        onStarted: (h, future, _) => h.pending.add(future),
      ),
      RouterPbtActions.cancelToken<_RouterLaneCoordHarness>(
        name: 'router_cancel_token',
        weight: 4,
        guard: (h) => h.openSources.isNotEmpty,
        selectSource: (h, ctx) => h.openSources.isEmpty
            ? null
            : h.openSources.removeAt(ctx.rng.nextInt(h.openSources.length)),
      ),
      PbtAction<_RouterLaneCoordHarness>.guided(
        name: 'complete_one_fuzz',
        weight: 6,
        guard: (h) => h.fuzz.hasPending,
        run: (h, ctx) {
          unawaited(h.fuzz.completeRandom(ctx.rng, errorProbability: 0.1));
        },
      ),
      RouterPbtActions.disposeRouter<_RouterLaneCoordHarness>(
        name: 'router_dispose_mid_flight',
        weight: 1,
        routerOf: (h) => h.router,
        onPending: (h, future) => h.pending.add(future),
      ),
    ];

    final generator = TemporalGenerator<_RouterLaneCoordHarness>(
      name: 'RouterSingleCommandLaneCoordPbt',
      create: (_, fuzz) => _RouterLaneCoordHarness(
        fuzz,
        onUnstartedEvent: (event, reason) {
          if (reason == UnstartedEventReason.policyDropped) {
            if (event.policy == RouterQueuePolicy.droppable) {
              droppableDrops++;
            } else if (event.policy == RouterQueuePolicy.restartable) {
              restartableReplacements++;
            }
          } else if (reason == UnstartedEventReason.cancelled) {
            preStartCancels++;
          }
        },
      ),
      dispose: (h) => h.dispose(),
      actions: actions,
    );

    final result = await runTemporalGenerator<_RouterLaneCoordHarness>(
      generator,
      runs: 50,
      maxSteps: 26,
      seed: 20261230,
      throwOnFailure: true,
      shrink: true,
    );
    expect(result.passed, isTrue, reason: '${result.failure}');
    final report = result.report!;
    expect(report.vacuousProperties, isEmpty);
    for (final entry in report.actionStats.entries) {
      expect(entry.value.executed, greaterThan(0), reason: entry.key);
    }
    expect(droppableDrops, greaterThan(0));
    expect(restartableReplacements, greaterThan(0));
    expect(preStartCancels, greaterThan(0));
    expect(inflightCancels, greaterThan(0));
    expect(plansExecuted, greaterThan(0));
    expect(ensureStepsExecuted, greaterThan(0));
  });
}

final class _FaultTransitionRoute extends PageRoute<void> {
  _FaultTransitionRoute(this._completed);

  final Completer<void> _completed;

  @override
  Future<void> get completed => _completed.future;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 50);

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => const SizedBox.shrink();
}

final class _TrackedRouteEntry {
  _TrackedRouteEntry(this.route, this.completer);

  final _FaultTransitionRoute route;
  final Completer<void> completer;
}

final class _ExitTrackerSnap {
  const _ExitTrackerSnap({
    required this.uncaughtCount,
    required this.hasExitingRoute,
    required this.expectedHasExiting,
    required this.microtaskFlushed,
  });

  final int uncaughtCount;
  final bool hasExitingRoute;
  final bool expectedHasExiting;
  final bool microtaskFlushed;
}

final class _ExitTrackerFuzzHarness
    with TemporalHostMixin<_ExitTrackerSnap, Never, String, Never, Never> {
  _ExitTrackerFuzzHarness(this.uncaughtZoneErrors) {
    initTemporalMonitor(
      initialState: const _ExitTrackerSnap(
        uncaughtCount: 0,
        hasExitingRoute: false,
        expectedHasExiting: false,
        microtaskFlushed: true,
      ),
      hasInitialState: true,
    );
  }

  final List<Object> uncaughtZoneErrors;
  final RouteExitTracker tracker = RouteExitTracker();
  final List<_TrackedRouteEntry> allEntries = <_TrackedRouteEntry>[];
  final Set<Route<dynamic>> modelMounted = Set<Route<dynamic>>.identity();
  final Set<Route<dynamic>> modelExiting = Set<Route<dynamic>>.identity();
  final List<Future<bool>> waitFutures = <Future<bool>>[];
  final List<Future<void>> settledFutures = <Future<void>>[];
  Route<dynamic>? lastCompletedRoute;
  bool pendingMicrotaskFlush = false;
  bool disposed = false;

  @override
  TemporalSpec<_ExitTrackerSnap, Never, String, Never, Never>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'zero_uncaught_zone_errors',
      holds: (s) => !s.hasState || s.state!.uncaughtCount == 0,
    ),
    TemporalSpec.invariant(
      'has_exiting_route_matches_model_after_flush',
      holds: (s) =>
          !s.hasState ||
          !s.state!.microtaskFlushed ||
          s.state!.hasExitingRoute == s.state!.expectedHasExiting,
    ),
  ]);

  _TrackedRouteEntry createRoute() {
    final completer = Completer<void>();
    final entry = _TrackedRouteEntry(
      _FaultTransitionRoute(completer),
      completer,
    );
    allEntries.add(entry);
    return entry;
  }

  bool isPendingRoute(Route<dynamic> route) => allEntries.any(
    (e) => identical(e.route, route) && !e.completer.isCompleted,
  );

  List<_TrackedRouteEntry> get pendingEntries =>
      allEntries.where((e) => !e.completer.isCompleted).toList(growable: false);

  void record(String action) {
    recordTemporal(
      (m) => m.onStateChange(
        _ExitTrackerSnap(
          uncaughtCount: uncaughtZoneErrors.length,
          hasExitingRoute: tracker.hasExitingRoute,
          expectedHasExiting: !disposed && modelExiting.isNotEmpty,
          microtaskFlushed: !pendingMicrotaskFlush,
        ),
        label: action,
      ),
    );
  }

  void markDisposed() {
    disposed = true;
    pendingMicrotaskFlush = false;
    modelMounted.clear();
    modelExiting.clear();
  }

  Future<void> teardown({
    required void Function() onErrorComplete,
    required void Function() onNormalComplete,
  }) async {
    var flip = false;
    for (final entry in allEntries.toList()) {
      if (!entry.completer.isCompleted) {
        if (flip) {
          entry.completer.completeError(
            StateError('teardown injected error'),
            StackTrace.current,
          );
          onErrorComplete();
        } else {
          entry.completer.complete();
          onNormalComplete();
        }
        flip = !flip;
      }
    }
    await Future<void>.delayed(Duration.zero);
    expect(tracker.hasExitingRoute, isFalse);
    await tracker.settled.timeout(_guard);
    for (final wait in waitFutures) {
      await wait.timeout(_guard);
    }
    for (final settled in settledFutures) {
      await settled.timeout(_guard);
    }
    // Register a route before dispose (when still live) and fail its
    // completed future after dispose to verify zero unhandled async errors.
    Completer<void>? postDisposeCompleter;
    if (!disposed) {
      postDisposeCompleter = Completer<void>();
      final lateRoute = _FaultTransitionRoute(postDisposeCompleter);
      tracker.didRemove(lateRoute, null);
      tracker.dispose();
      markDisposed();
    }
    if (postDisposeCompleter != null) {
      postDisposeCompleter.completeError(
        StateError('post-dispose late error'),
        StackTrace.current,
      );
      await Future<void>.delayed(Duration.zero);
    }
    expect(tracker.hasExitingRoute, isFalse);
    expect(uncaughtZoneErrors, isEmpty);
    disposeTemporalMonitor();
  }
}

final class _FuzzPushEvent extends RouterEvent with CompletableEventMixin {
  _FuzzPushEvent(this.id, this.route, {super.policy, this.onInflightCancel});

  final int id;
  final NavigationRoute route;
  final VoidCallback? onInflightCancel;
}

final class _FuzzPushCommand extends Command<RouterState, _FuzzPushEvent> {
  const _FuzzPushCommand(this.fuzz);

  final AsyncFuzzController fuzz;

  @override
  Type get eventType => _FuzzPushEvent;

  @override
  Future<void> execute(
    CommandContext<RouterState, _FuzzPushEvent> context,
  ) async {
    final ev = context.event;
    final task = fuzz.schedule<void>(
      'rpush:${ev.id}',
      () {},
      onError: () => StateError('router-fuzz-err:${ev.id}'),
    );
    final race = Completer<void>();
    final detach = context.cancelToken.addListener(() {
      ev.onInflightCancel?.call();
      if (!race.isCompleted) race.complete();
    });
    unawaited(
      task.then(
        (_) {
          if (!race.isCompleted) race.complete();
        },
        onError: (Object error, StackTrace stack) {
          if (!race.isCompleted) race.completeError(error, stack);
        },
      ),
    );
    try {
      await race.future;
    } finally {
      detach();
    }
    if (!context.cancelToken.isCancelled) {
      final stack = context.currentState.stack;
      if (stack.last.path != ev.route.path) {
        context.emit(RouterState(stack: [...stack, ev.route]));
      }
    }
  }
}

final class _FuzzRouter extends RouterStateMachine {
  _FuzzRouter({
    required super.initialRoutes,
    required AsyncFuzzController fuzz,
    required this.onUnstartedEvent,
  }) : super(extraCommands: [_FuzzPushCommand(fuzz)]);

  final void Function(RouterEvent event, UnstartedEventReason reason)
  onUnstartedEvent;

  @override
  void onUnstartedEventSettled(
    RouterEvent event,
    UnstartedEventReason reason,
  ) => onUnstartedEvent(event, reason);
}

final class _RouterLaneCoordHarness {
  _RouterLaneCoordHarness(this.fuzz, {required this.onUnstartedEvent})
    : routes = List.generate(5, (i) => _Route('lane_r$i')) {
    router = _FuzzRouter(
      initialRoutes: [routes.first],
      fuzz: fuzz,
      onUnstartedEvent: onUnstartedEvent,
    );
    router.init();
    observer = CoordinationTemporalObserver.attach(
      router,
      includeLiveness: true,
    );
  }

  final AsyncFuzzController fuzz;
  final void Function(RouterEvent event, UnstartedEventReason reason)
  onUnstartedEvent;
  final List<_Route> routes;
  late final _FuzzRouter router;
  late final CoordinationTemporalObserver observer;
  final openSources = <CancelSource>[];
  final allSources = <CancelSource>[];
  final trackedEvents = <CompletableEvent>[];
  final pending = <Future<Object?>>[];
  int nextId = 1;
  bool disposed = false;

  NavigationRoute pickRoute(PbtContext ctx) =>
      routes[ctx.rng.nextInt(routes.length)];

  CancelSource newSource() {
    final source = CancelSource();
    openSources.add(source);
    allSources.add(source);
    return source;
  }

  void trackEvent(RouterEvent event, Future<void> future) {
    if (event is CompletableEvent) {
      trackedEvents.add(event as CompletableEvent);
    } else if (event is CancelGuardedRouterEvent &&
        event.event is CompletableEvent) {
      trackedEvents.add(event.event as CompletableEvent);
    }
    pending.add(future);
  }

  void _drainFuzz() {
    var guard = 0;
    while (fuzz.hasPending && guard++ < 100) {
      fuzz.completeAt(0);
    }
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    final all = Future.wait<Object?>(pending).catchError((_) => <Object?>[]);
    var done = false;
    unawaited(all.whenComplete(() => done = true));
    for (var i = 0; i < 80 && (!done || fuzz.hasPending); i++) {
      _drainFuzz();
      await Future<void>.delayed(Duration.zero);
    }
    await all.timeout(_guard);
    await router.dispose();
    expect(router.currentState.stack, isNotEmpty);
    for (final ev in trackedEvents) {
      expect(ev.completer.isCompleted, isTrue);
    }
    expect(observer.traceState.laneHolders, isEmpty);
    for (final source in allSources) {
      source.dispose();
    }
    observer.dispose();
  }
}
