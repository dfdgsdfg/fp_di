import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'contract.dart';
import 'switching_router.dart';

/// Immutable value combining a target [router] with its scope [id] and
/// optional [pageDecorator] so [SwitchingRouter.fromSignal] commits transitions
/// atomically without torn metadata.
final class RouteScope {
  /// Creates a [RouteScope] targeting [router].
  const RouteScope({required this.router, this.id, this.pageDecorator});

  /// Delegate router active while this scope is selected.
  final NavigationRouter router;

  /// Optional scope identifier mirrored into [RouterState.scopeId].
  final String? id;

  /// Optional page decorator active while this scope is selected.
  final RoutePageDecorator? pageDecorator;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RouteScope &&
          identical(router, other.router) &&
          id == other.id &&
          identical(pageDecorator, other.pageDecorator);

  @override
  int get hashCode => Object.hash(
    identityHashCode(router),
    id,
    identityHashCode(pageDecorator),
  );
}

/// Statically validated directed graph governing legal transitions across
/// route-scope keys of type [K].
typedef RouteScopeGraph<K> = SupervisorPlan<K>;
