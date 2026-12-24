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

/// Creates a [RouterStateMachine] starting at `home` and recording async step
/// executions into [executedSteps].
RouterStateMachine createObservabilityRouter({
  required List<String> executedSteps,
}) => RouterStateMachine(
  initialRoutes: [ObservedStepRoute('home')],
  extraCommands: [_AsyncLoadStepCommand(executedSteps)],
);

/// Decorates Material pages with a keyed subtree wrapper for observability.
Page<dynamic> decorateObservedPage(NavigationRoute route, Page<dynamic> page) {
  if (page is RouterMaterialPage<dynamic>) {
    return page.withChild(
      KeyedSubtree(
        key: const ValueKey<String>('observed-page-wrapper'),
        child: page.child,
      ),
    );
  }
  return page;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final executedSteps = <String>[];
  final router = createObservabilityRouter(executedSteps: executedSteps);
  await router.init();

  final historyStore = RouterHistoryStore(router, maxEntries: 4);
  final navigatorObserver = RouterNavigatorObserver();
  final delegate = NavigationRouterDelegate(
    router: router,
    observers: [navigatorObserver],
    pageDecorator: decorateObservedPage,
  );
  // Keep references alive for app lifetime.
  historyStore.current;
  runApp(ObservabilityApp(routerDelegate: delegate));
}

/// Flutter app rendering the observed router delegate.
final class ObservabilityApp extends StatelessWidget {
  /// Creates an [ObservabilityApp].
  const ObservabilityApp({super.key, required this.routerDelegate});

  /// Delegate emitting transition telemetry and decorating pages.
  final NavigationRouterDelegate routerDelegate;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerDelegate: routerDelegate,
    );
  }
}
