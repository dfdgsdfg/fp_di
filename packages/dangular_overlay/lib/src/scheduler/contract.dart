import 'package:dangular_state_machine/contract.dart';

import '../page/contract.dart';
import '../route/contract.dart';

/// Scheduled overlay entry queued for sequential activation.
sealed class OverlaySchedulerRoute {
  /// Creates an [OverlaySchedulerRoute].
  const OverlaySchedulerRoute();

  /// Overlay route to present when this entry becomes active.
  OverlayRoute<dynamic> get route;

  /// Scheduling priority; lower values activate earlier.
  int get priority;
}

/// Scheduled entry targeting an app-level overlay navigator.
final class AppOverlaySchedulerRoute extends OverlaySchedulerRoute {
  /// Creates an [AppOverlaySchedulerRoute] for [route].
  AppOverlaySchedulerRoute(this.route, {int? priority})
    : priority = priority ?? route.priority;
  @override
  final OverlayRoute<dynamic> route;
  @override
  final int priority;
}

/// Scheduled entry targeting a specific [PageOverlayTarget].
final class PageOverlaySchedulerRoute extends OverlaySchedulerRoute {
  /// Creates a [PageOverlaySchedulerRoute] for [target] and [route].
  PageOverlaySchedulerRoute({
    required this.target,
    required this.route,
    int? priority,
  }) : priority = priority ?? route.priority;

  /// Page overlay target that hosts [route].
  final PageOverlayTarget target;
  @override
  final PageOverlayRoute<dynamic> route;
  @override
  final int priority;
}

/// Immutable snapshot of the [OverlayScheduler] queue state.
final class OverlaySchedulerState {
  /// Creates an [OverlaySchedulerState].
  const OverlaySchedulerState({this.active, this.pendingCount = 0});

  /// Currently active scheduled overlay entry, or `null` when idle.
  final OverlaySchedulerRoute? active;

  /// Number of entries waiting behind [active].
  final int pendingCount;
}

/// Coordinates sequential overlay activation and priority promotion.
///
/// The first idle enqueue activates immediately. Later candidates wait and
/// sort. A listening [OverlayMediator] settles the active entry when its route
/// future completes.
abstract interface class OverlayScheduler {
  /// Reactive stream of scheduler state snapshots.
  StateSource<OverlaySchedulerState> get state;

  /// Current synchronous snapshot of the scheduler state.
  OverlaySchedulerState get currentState;

  /// Whether this scheduler has been disposed.
  bool get isDisposed;

  /// Enqueues [route] for activation according to its priority.
  void enqueue(OverlaySchedulerRoute route);

  /// Removes [entry] synchronously if it is still pending without promoting
  /// another entry, settles `entry.route.onDismiss(null)`, and returns `true`.
  ///
  /// Returns `false` when [entry] is active, absent, or this scheduler is
  /// disposed.
  bool cancel(OverlaySchedulerRoute entry);

  /// Marks the active entry as dismissed and promotes the next pending entry.
  void notifyActiveDismissed();

  /// Removes pending entries matching [predicate] and settles their route
  /// futures with `null`.
  ///
  /// When [includeActive] is `true` and the active entry matches [predicate],
  /// it is also removed, settled with `null`, and replaced by the next
  /// remaining pending entry.
  void removeWhere(
    bool Function(OverlaySchedulerRoute entry) predicate, {
    bool includeActive = false,
  });

  /// Clears the active and pending entries, dismissing their route futures.
  void clear();

  /// Clears pending entries and releases scheduler resources.
  void dispose();
}

/// Optional dispatch-filter capability implemented by [OverlayScheduler]
/// queues that defer pending entries until a mediator predicate allows them.
abstract interface class OverlaySchedulerFilter implements OverlayScheduler {
  /// Updates the dispatch filter evaluated before promoting pending entries
  /// and evaluates queued candidates.
  void setDispatchFilter(bool Function(OverlaySchedulerRoute entry)? predicate);

  /// Evaluates pending entries against the current dispatch filter.
  void evaluate();
}
