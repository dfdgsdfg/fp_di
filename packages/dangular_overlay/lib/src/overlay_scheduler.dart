import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'overlay_route.dart';
import 'page_overlay.dart';

/// Scheduled overlay entry queued for sequential activation.
sealed class OverlaySchedulerRoute {
  /// Creates an [OverlaySchedulerRoute].
  const OverlaySchedulerRoute();

  /// Overlay route to present when this entry becomes active.
  OverlayRoute<dynamic> get route;

  /// Scheduling priority; lower values activate earlier.
  int get priority;
}

/// Scheduled entry targeting the app-level [OverlayNavigator].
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

/// The first idle enqueue activates immediately. Later candidates wait and
/// sort. The mediator settles the active entry when its route future completes.
abstract interface class OverlayScheduler {
  /// Creates the default [OverlayScheduler] implementation.
  factory OverlayScheduler() = DefaultOverlayScheduler;

  /// Reactive stream of scheduler state snapshots.
  StateSource<OverlaySchedulerState> get state;

  /// Current synchronous snapshot of the scheduler state.
  OverlaySchedulerState get currentState;

  /// Whether this scheduler has been disposed.
  bool get isDisposed;

  /// Enqueues [route] for activation according to its priority.
  void enqueue(OverlaySchedulerRoute route);

  /// Marks the active entry as dismissed and promotes the next pending entry.
  void notifyActiveDismissed();

  /// Clears the active and pending entries, dismissing their route futures.
  void clear();

  /// Clears pending entries and releases scheduler resources.
  void dispose();
}

/// Default single-active scheduler with priority ordering and FIFO ties.
class DefaultOverlayScheduler implements OverlayScheduler {
  final _cell = StateCell<OverlaySchedulerState>(
    initialState: const OverlaySchedulerState(),
  );
  final _pending = <OverlaySchedulerRoute>[];
  OverlaySchedulerRoute? _active;
  bool _disposed = false;
  @override
  StateSource<OverlaySchedulerState> get state => _cell;
  @override
  OverlaySchedulerState get currentState => _cell.value;
  @override
  bool get isDisposed => _disposed;

  @override
  void enqueue(OverlaySchedulerRoute entry) {
    if (_disposed) {
      entry.route.onDismiss(null);
      return;
    }
    _pending.add(entry);
    _promote();
  }

  @override
  void notifyActiveDismissed() {
    if (_disposed) return;
    _active = null;
    _promote();
  }

  void _promote() {
    if (_active == null && _pending.isNotEmpty) {
      var best = 0;
      for (var i = 1; i < _pending.length; i++) {
        if (_pending[i].priority < _pending[best].priority) best = i;
      }
      _active = _pending.removeAt(best);
    }
    _cell.emit(
      OverlaySchedulerState(active: _active, pendingCount: _pending.length),
    );
  }

  /// Cancels all candidates. A listening mediator removes the active route.
  @override
  void clear() {
    if (_disposed) return;
    final dropped = [?_active, ..._pending];
    _pending.clear();
    _active = null;
    _cell.emit(const OverlaySchedulerState());
    for (final entry in dropped) {
      entry.route.onDismiss(null);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    clear();
    _disposed = true;
    _cell.close();
  }
}
