import 'dart:async';

import 'package:dangular_state_machine/contract.dart';

import '../navigator/contract.dart';
import '../page/contract.dart';
import '../route/contract.dart';
import '../scheduler/contract.dart';

/// Overlay bridge translating [OverlayNavigator] and [OverlayScheduler]
/// lifecycles into stateless, reusable [CommandPlan] steps.
abstract final class OverlayPlanSteps {
  static OverlayNavigator _resolveConcreteNavigator(
    OverlayNavigator navigator,
  ) {
    var current = navigator;
    while (current is OverlayNavigatorHost) {
      final active = current.activeNavigator;
      if (active == null) break;
      current = active;
    }
    return current;
  }

  static void _popExactAppRoute(
    OverlayRoute<dynamic> route, {
    OverlayNavigator? originNavigator,
    OverlayNavigator? proxyNavigator,
  }) {
    if (originNavigator != null &&
        !originNavigator.isDisposed &&
        originNavigator.state.value.stack.any((r) => identical(r, route))) {
      unawaited(originNavigator.pop(route.key));
      return;
    }
    if (proxyNavigator != null &&
        !identical(proxyNavigator, originNavigator) &&
        !proxyNavigator.isDisposed &&
        proxyNavigator.state.value.stack.any((r) => identical(r, route))) {
      unawaited(proxyNavigator.pop(route.key));
      return;
    }
    if (!route.isDismissed) {
      route.onDismiss(null);
    }
  }

  /// Builds a [CommandPlan] step that pushes an [OverlayRoute] onto [navigator]
  /// (or `context.capability<OverlayNavigator>()`), awaits dismissal, and
  /// forwards the nullable result to [next].
  static CommandPlan<S, E> show<S, E, R>({
    OverlayNavigator? navigator,
    required OverlayRoute<R> Function(CommandPlanContext<S, E> context)
    buildRoute,
    CommandPlan<S, E> Function(R? result, CommandPlanContext<S, E> context)?
    next,
  }) => CommandPlan<S, E>.branch((_) {
    OverlayNavigator? activeNav;
    OverlayNavigator? originNav;
    OverlayRoute<R>? activeRoute;
    return CommandPlan.awaitEffect<S, E, R?>(
      (context) {
        final resolved = navigator ?? context.capability<OverlayNavigator>();
        if (resolved == null) {
          throw StateError(
            'OverlayPlanSteps.show requires an explicit navigator or an '
            'OverlayNavigator capability on the machine.',
          );
        }
        final route = buildRoute(context);
        activeNav = resolved;
        originNav = _resolveConcreteNavigator(resolved);
        activeRoute = route;
        unawaited(
          resolved
              .addCompletable(
                CancelGuardedOverlayEvent(
                  PushOverlayEvent(route),
                  cancelToken: context.cancelToken,
                ),
              )
              .catchError((Object _, StackTrace _) {
                route.onDismiss(null);
              }),
        );
        return route.future;
      },
      onCancel: () {
        final route = activeRoute;
        if (route == null || route.isDismissed) return;
        _popExactAppRoute(
          route,
          originNavigator: originNav,
          proxyNavigator: activeNav,
        );
      },
      next: next,
    );
  });

  /// Builds a [CommandPlan] step that enqueues an [OverlaySchedulerRoute] on
  /// [scheduler], awaits dismissal, and removes pending entries synchronously
  /// via [OverlayScheduler.cancel] before withdrawing active entries safely
  /// across `OverlayNavigatorProxy` and `PageOverlayTarget` boundaries.
  static CommandPlan<S, E> schedule<S, E, R>({
    required OverlayScheduler scheduler,
    OverlayNavigator? navigator,
    required OverlaySchedulerRoute Function(CommandPlanContext<S, E> context)
    buildEntry,
    required OverlayRoute<R> Function(OverlaySchedulerRoute entry) extractRoute,
    CommandPlan<S, E> Function(R? result, CommandPlanContext<S, E> context)?
    next,
  }) => CommandPlan<S, E>.branch((_) {
    OverlayNavigator? activeNav;
    OverlayNavigator? originNav;
    OverlaySchedulerRoute? activeEntry;
    OverlayRoute<R>? activeRoute;
    return CommandPlan.awaitEffect<S, E, R?>(
      (context) {
        final entry = buildEntry(context);
        final route = extractRoute(entry);
        if (!identical(entry.route, route)) {
          throw ArgumentError(
            'OverlayPlanSteps.schedule extractRoute must return entry.route.',
          );
        }
        OverlayNavigator? resolved;
        if (entry is AppOverlaySchedulerRoute) {
          resolved = navigator ?? context.capability<OverlayNavigator>();
          if (resolved == null) {
            throw StateError(
              'OverlayPlanSteps.schedule requires an explicit navigator or an '
              'OverlayNavigator capability for AppOverlaySchedulerRoute.',
            );
          }
        }
        activeNav = resolved;
        originNav = resolved == null
            ? null
            : _resolveConcreteNavigator(resolved);
        activeEntry = entry;
        activeRoute = route;
        scheduler.enqueue(entry);
        return route.future;
      },
      onCancel: () {
        final entry = activeEntry;
        final route = activeRoute;
        if (entry == null || route == null || route.isDismissed) return;
        if (scheduler.cancel(entry)) return;
        if (identical(scheduler.currentState.active, entry)) {
          scheduler.removeWhere(
            (candidate) => identical(candidate, entry),
            includeActive: true,
          );
        }
        switch (entry) {
          case PageOverlaySchedulerRoute(:final target):
            final Object candidate = target;
            if (candidate is StateMachine<PageOverlayState, dynamic> &&
                !candidate.state.value.stack.any((r) => identical(r, route))) {
              if (!route.isDismissed) route.onDismiss(null);
              return;
            }
            if (target.isAlive) {
              target.popPageOverlay(route.key);
            } else if (!route.isDismissed) {
              route.onDismiss(null);
            }
          case AppOverlaySchedulerRoute():
            _popExactAppRoute(
              route,
              originNavigator: originNav,
              proxyNavigator: activeNav,
            );
        }
      },
      next: next,
    );
  });

  /// Builds a [CommandPlan] step that schedules an app-level [OverlayRoute] on
  /// [scheduler] without duplicating route extraction.
  static CommandPlan<S, E> scheduleApp<S, E, R>({
    required OverlayScheduler scheduler,
    OverlayNavigator? navigator,
    required OverlayRoute<R> Function(CommandPlanContext<S, E> context)
    buildRoute,
    int? priority,
    CommandPlan<S, E> Function(R? result, CommandPlanContext<S, E> context)?
    next,
  }) => schedule<S, E, R>(
    scheduler: scheduler,
    navigator: navigator,
    buildEntry: (context) =>
        AppOverlaySchedulerRoute(buildRoute(context), priority: priority),
    extractRoute: (entry) => entry.route as OverlayRoute<R>,
    next: next,
  );

  /// Builds a [CommandPlan] step that schedules a [PageOverlayRoute] targeting
  /// [target] on [scheduler] without duplicating route extraction.
  static CommandPlan<S, E> schedulePage<S, E, R>({
    required OverlayScheduler scheduler,
    required PageOverlayTarget target,
    required PageOverlayRoute<R> Function(CommandPlanContext<S, E> context)
    buildRoute,
    int? priority,
    CommandPlan<S, E> Function(R? result, CommandPlanContext<S, E> context)?
    next,
  }) => schedule<S, E, R>(
    scheduler: scheduler,
    buildEntry: (context) => PageOverlaySchedulerRoute(
      target: target,
      route: buildRoute(context),
      priority: priority,
    ),
    extractRoute: (entry) => entry.route as OverlayRoute<R>,
    next: next,
  );
}
