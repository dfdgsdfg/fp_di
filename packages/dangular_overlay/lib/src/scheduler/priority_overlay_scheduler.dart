import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'contract.dart';

/// Priority-ordered single-active [OverlayScheduler] with FIFO ties and
/// optional duplicate-key deduplication.
class PriorityOverlayScheduler implements OverlayScheduler {
  /// Creates a [PriorityOverlayScheduler].
  ///
  /// When [deduplicateByKey] is `true` (default), enqueuing an entry whose
  /// target and `route.key` already match the active or a pending entry drops
  /// the duplicate and settles its `route.future` with `null`.
  PriorityOverlayScheduler({this.deduplicateByKey = true});

  /// Whether duplicate-key enqueues are dropped while matching entries remain
  /// active or pending.
  final bool deduplicateByKey;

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

  bool _sameCandidateKey(OverlaySchedulerRoute a, OverlaySchedulerRoute b) =>
      switch ((a, b)) {
        (AppOverlaySchedulerRoute(), AppOverlaySchedulerRoute()) =>
          a.route.key == b.route.key,
        (PageOverlaySchedulerRoute aPage, PageOverlaySchedulerRoute bPage) =>
          identical(aPage.target, bPage.target) &&
              aPage.route.key == bPage.route.key,
        _ => false,
      };

  bool _containsCandidate(OverlaySchedulerRoute entry) {
    final active = _active;
    if (active != null && _sameCandidateKey(active, entry)) return true;
    return _pending.any((queued) => _sameCandidateKey(queued, entry));
  }

  @override
  void enqueue(OverlaySchedulerRoute entry) {
    if (_disposed) {
      entry.route.onDismiss(null);
      return;
    }
    if (deduplicateByKey && _containsCandidate(entry)) {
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
