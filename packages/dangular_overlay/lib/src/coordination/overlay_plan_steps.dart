import 'dart:async';

import 'package:dangular_state_machine/contract.dart';

import '../navigator/contract.dart';
import '../route/contract.dart';
import '../scheduler/contract.dart';

/// Overlay bridge translating [OverlayNavigator] and [OverlayScheduler]
/// lifecycles into stateless, reusable [CommandPlan] steps.
abstract final class OverlayPlanSteps {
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
        activeRoute = route;
        unawaited(resolved.push(route));
        return route.future;
      },
      onCancel: () {
        final route = activeRoute;
        final nav = activeNav;
        if (route == null || route.isDismissed) return;
        if (nav != null && !nav.isDisposed) {
          unawaited(nav.pop(route.key));
        } else {
          route.onDismiss(null);
        }
      },
      next: next,
    );
  });

  /// Builds a [CommandPlan] step that enqueues an [OverlaySchedulerRoute] on
  /// [scheduler], awaits dismissal, and removes pending entries synchronously
  /// via [OverlayScheduler.cancel] before falling back to navigator or page
  /// popping when already active.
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
    OverlaySchedulerRoute? activeEntry;
    OverlayRoute<R>? activeRoute;
    return CommandPlan.awaitEffect<S, E, R?>(
      (context) {
        final entry = buildEntry(context);
        final route = extractRoute(entry);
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
        switch (entry) {
          case PageOverlaySchedulerRoute(:final target):
            if (target.isAlive) {
              target.popPageOverlay(route.key);
            } else {
              route.onDismiss(null);
            }
          case AppOverlaySchedulerRoute():
            final nav = activeNav;
            if (nav != null && !nav.isDisposed) {
              unawaited(nav.pop(route.key));
            } else {
              route.onDismiss(null);
            }
        }
      },
      next: next,
    );
  });
}
