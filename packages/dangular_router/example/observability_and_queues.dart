// Queue policies (sequential, droppable, restartable), DelegatableEvent
// unwrapping, RouterNavigatorObserver, RouteTransition, and RouterHistoryStore.
import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:fp_path/fp_path.dart';

/// Custom navigation event carrying an async gate for demonstrating policies.
final class AsyncLoadStepEvent extends RouterEvent with CompletableEventMixin {
  /// Creates an [AsyncLoadStepEvent] for [stepName].
  AsyncLoadStepEvent(this.stepName, {this.gate, super.policy});

  /// Step label pushed once the async work finishes.
  final String stepName;

  /// Optional completer simulating async fetch latency.
  final Completer<void>? gate;
}

/// [DelegatableEvent] wrapper demonstrating queue policy type unwrapping in
/// [RouterStateMachine].
final class TrackedStepEvent extends RouterEvent
    with CompletableEventMixin
    implements DelegatableEvent<AsyncLoadStepEvent> {
  /// Creates a [TrackedStepEvent] wrapping [event].
  TrackedStepEvent(this.event, {super.policy});

  @override
  final AsyncLoadStepEvent event;
}

final class _AsyncLoadStepCommand
    extends Command<RouterState, AsyncLoadStepEvent> {
  const _AsyncLoadStepCommand(this.executedSteps);
  final List<String> executedSteps;

  @override
  Future<void> execute(
    CommandContext<RouterState, AsyncLoadStepEvent> context,
  ) async {
    final step = context.event;
    if (step.gate != null) {
      await Future.any<void>([
        step.gate!.future,
        context.cancelToken.whenCancelled,
      ]);
      if (context.cancelToken.isCancelled) return;
    }
    executedSteps.add(step.stepName);
    context.emit(
      RouterState(
        stack: [
          ...context.currentState.stack,
          ObservedStepRoute(step.stepName),
        ],
      ),
    );
  }
}

/// Zero-cost domain route key over [IdentityKey] for observed workflow steps.
extension type const StepRouteKey._(IdentityKey _raw) implements IdentityKey {
  /// Creates a [StepRouteKey] for [stepName].
  factory StepRouteKey(String stepName) =>
      StepRouteKey._(ValueIdentityKey<String>(stepName));
}

/// Simple route tagged with [stepName] for transition and history inspection.
final class ObservedStepRoute extends NavigationRoute {
  /// Creates an [ObservedStepRoute].
  ObservedStepRoute(this.stepName);

  /// Route step label.
  final String stepName;

  @override
  StepRouteKey get key => StepRouteKey(stepName);

  @override
  PatternPath<Object?> get patternPath => PatternPath.root / stepName;

  @override
  CanonicalPath<Object?> get path =>
      (PatternPath.root / stepName).toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: 'step.$stepName',
    child: Center(child: Text('Step: $stepName')),
  );
}

/// Bundles [RouterStateMachine], [RouterHistoryStore],
/// [RouterNavigatorObserver], and [NavigationRouterDelegate] transition telemetry.
final class ObservabilityRuntime {
  ObservabilityRuntime._({
    required this.router,
    required this.historyStore,
    required this.navigatorObserver,
    required this.delegate,
    required this.transitions,
    required this.navigatorRecords,
    required this.executedSteps,
  }) {
    _subscription = navigatorObserver.transitions.listen(navigatorRecords.add);
  }

  /// Event-queued router executing async commands under FIFO policies.
  final RouterStateMachine router;

  /// Bounded ring buffer retaining recent stack snapshots.
  final RouterHistoryStore historyStore;

  /// Navigator observer streaming typed [NavigatorTransitionRecord]s.
  final RouterNavigatorObserver navigatorObserver;

  /// Delegate emitting [RouteTransition] events and decorating pages.
  final NavigationRouterDelegate delegate;

  /// Recorded [RouteTransition] callbacks from
  /// [NavigationRouterDelegate.onTransition].
  final List<RouteTransition> transitions;

  /// Recorded [NavigatorTransitionRecord]s from [RouterNavigatorObserver].
  final List<NavigatorTransitionRecord> navigatorRecords;

  /// Step names that passed queue policy admission and executed.
  final List<String> executedSteps;

  late final StreamSubscription<NavigatorTransitionRecord> _subscription;

  /// Creates and initializes an [ObservabilityRuntime].
  static Future<ObservabilityRuntime> create({int maxHistory = 4}) async {
    final executedSteps = <String>[];
    final transitions = <RouteTransition>[];
    final navigatorRecords = <NavigatorTransitionRecord>[];

    final router = RouterStateMachine(
      initialRoutes: [ObservedStepRoute('home')],
      extraCommands: [_AsyncLoadStepCommand(executedSteps)],
    );
    await router.init();

    final historyStore = RouterHistoryStore(router, maxEntries: maxHistory);
    final navigatorObserver = RouterNavigatorObserver();

    final delegate = NavigationRouterDelegate(
      router: router,
      observers: [navigatorObserver],
      onTransition: transitions.add,
      pageDecorator: (_, page) {
        if (page is RouterMaterialPage<dynamic>) {
          return page.withChild(
            KeyedSubtree(
              key: const ValueKey<String>('observed-page-wrapper'),
              child: page.child,
            ),
          );
        }
        return page;
      },
    );

    return ObservabilityRuntime._(
      router: router,
      historyStore: historyStore,
      navigatorObserver: navigatorObserver,
      delegate: delegate,
      transitions: transitions,
      navigatorRecords: navigatorRecords,
      executedSteps: executedSteps,
    );
  }

  /// Releases subscriptions, observers, history store, delegate, and router.
  Future<void> dispose() async {
    await _subscription.cancel();
    navigatorObserver.dispose();
    historyStore.dispose();
    delegate.dispose();
    await router.dispose();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = await ObservabilityRuntime.create();
  runApp(ObservabilityApp(runtime: runtime));
}

/// Flutter app rendering the observed router and live history length.
final class ObservabilityApp extends StatelessWidget {
  /// Creates an [ObservabilityApp].
  const ObservabilityApp({super.key, required this.runtime});

  /// Owning runtime.
  final ObservabilityRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerDelegate: runtime.delegate,
    );
  }
}
