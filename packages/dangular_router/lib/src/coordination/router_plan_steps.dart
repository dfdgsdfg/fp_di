import 'package:dangular_state_machine/contract.dart';

import '../route/contract.dart';
import '../router/contract.dart';

/// Router bridge translating [NavigationRouter] operations into stateless,
/// reusable [CommandPlan] steps.
abstract final class RouterPlanSteps {
  static NavigationRouter _resolveRouter<S, E>(
    NavigationRouter? router,
    CommandPlanContext<S, E> context,
    String stepName,
  ) {
    final resolved = router ?? context.capability<NavigationRouter>();
    if (resolved == null) {
      throw StateError(
        'RouterPlanSteps.$stepName requires an explicit router or a '
        'NavigationRouter capability on the machine.',
      );
    }
    return resolved;
  }

  /// Builds a [CommandPlan] step that pushes a route built by [buildRoute]
  /// onto [router] (or `context.capability<NavigationRouter>()`), awaits
  /// settlement, and optionally continues with [next].
  static CommandPlan<S, E> push<S, E>({
    NavigationRouter? router,
    required NavigationRoute Function(CommandPlanContext<S, E> context)
    buildRoute,
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    CommandPlan<S, E> Function(CommandPlanContext<S, E> context)? next,
  }) => CommandPlan.awaitEffect<S, E, void>((context) {
    final resolved = _resolveRouter(router, context, 'push');
    return resolved.addCompletable(
      CancelGuardedRouterEvent(
        PushRouterEvent(
          buildRoute(context),
          allowDuplicate: allowDuplicate,
          policy: policy,
        ),
        cancelToken: context.cancelToken,
      ),
    );
  }, next: next == null ? null : (_, context) => next(context));

  /// Builds a [CommandPlan] step that pops the top route on [router] (or
  /// `context.capability<NavigationRouter>()`), awaits settlement, and
  /// optionally continues with [next].
  static CommandPlan<S, E> pop<S, E>({
    NavigationRouter? router,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    CommandPlan<S, E> Function(CommandPlanContext<S, E> context)? next,
  }) => CommandPlan.awaitEffect<S, E, void>((context) {
    final resolved = _resolveRouter(router, context, 'pop');
    return resolved.addCompletable(
      CancelGuardedRouterEvent(
        PopRouterEvent(policy: policy),
        cancelToken: context.cancelToken,
      ),
    );
  }, next: next == null ? null : (_, context) => next(context));

  /// Builds a [CommandPlan] step that pops routes until [predicate] matches on
  /// [router] (or `context.capability<NavigationRouter>()`), awaits settlement,
  /// and optionally continues with [next].
  static CommandPlan<S, E> popUntil<S, E>({
    NavigationRouter? router,
    required bool Function(NavigationRoute route) predicate,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    CommandPlan<S, E> Function(CommandPlanContext<S, E> context)? next,
  }) => CommandPlan.awaitEffect<S, E, void>((context) {
    final resolved = _resolveRouter(router, context, 'popUntil');
    return resolved.addCompletable(
      CancelGuardedRouterEvent(
        PopUntilRouterEvent(predicate, policy: policy),
        cancelToken: context.cancelToken,
      ),
    );
  }, next: next == null ? null : (_, context) => next(context));

  /// Builds a [CommandPlan] step that replaces the top route on [router] (or
  /// `context.capability<NavigationRouter>()`) with [buildRoute], awaits
  /// settlement, and optionally continues with [next].
  static CommandPlan<S, E> replaceTop<S, E>({
    NavigationRouter? router,
    required NavigationRoute Function(CommandPlanContext<S, E> context)
    buildRoute,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    CommandPlan<S, E> Function(CommandPlanContext<S, E> context)? next,
  }) => CommandPlan.awaitEffect<S, E, void>((context) {
    final resolved = _resolveRouter(router, context, 'replaceTop');
    return resolved.addCompletable(
      CancelGuardedRouterEvent(
        ReplaceTopRouterEvent(buildRoute(context), policy: policy),
        cancelToken: context.cancelToken,
      ),
    );
  }, next: next == null ? null : (_, context) => next(context));

  /// Builds a [CommandPlan] step that replaces the stack on [router] (or
  /// `context.capability<NavigationRouter>()`) with [buildStack], awaits
  /// settlement, and optionally continues with [next].
  static CommandPlan<S, E> setStack<S, E>({
    NavigationRouter? router,
    required List<NavigationRoute> Function(CommandPlanContext<S, E> context)
    buildStack,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    CommandPlan<S, E> Function(CommandPlanContext<S, E> context)? next,
  }) => CommandPlan.awaitEffect<S, E, void>((context) {
    final resolved = _resolveRouter(router, context, 'setStack');
    return resolved.addCompletable(
      CancelGuardedRouterEvent(
        SetStackRouterEvent(buildStack(context), policy: policy),
        cancelToken: context.cancelToken,
      ),
    );
  }, next: next == null ? null : (_, context) => next(context));
}
