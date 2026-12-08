import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'contract.dart';

/// Priority-ordered single-active [OverlayScheduler] with FIFO ties.
class PriorityOverlayScheduler implements OverlayScheduler {
  /// Creates a [PriorityOverlayScheduler].
  PriorityOverlayScheduler();

  final _emitter = SeededStateEmitter<OverlaySchedulerState>(
    initialState: const OverlaySchedulerState(),
  );
  final _pending = <OverlaySchedulerRoute>[];
  OverlaySchedulerRoute? _active;
  bool _disposed = false;
  @override
  StateSource<OverlaySchedulerState> get state => _emitter;
  @override
  OverlaySchedulerState get currentState => _emitter.value;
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
    _emitter.emit(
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
    _emitter.emit(const OverlaySchedulerState());
    for (final entry in dropped) {
      entry.route.onDismiss(null);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    clear();
    _disposed = true;
    _emitter.close();
  }
}
