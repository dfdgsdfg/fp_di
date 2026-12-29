import 'package:dangular_state_machine/dangular_state_machine.dart';

import '../route/contract.dart';
import 'contract.dart';

/// Priority-ordered single-active [OverlayScheduler] with FIFO ties and
/// optional duplicate-key deduplication.
final class PriorityOverlayScheduler implements OverlaySchedulerFilter {
  /// Creates a [PriorityOverlayScheduler].
  ///
  /// When [deduplicateByKey] is `true` (default), enqueuing an entry whose
  /// target and `route.key` already match the active or a pending entry drops
  /// the duplicate and settles its `route.future` with `null`.
  PriorityOverlayScheduler({
    this.deduplicateByKey = true,
    bool Function(OverlaySchedulerRoute entry)? canDispatch,
  }) : _canDispatch = canDispatch;

  /// Whether duplicate-key enqueues are dropped while matching entries remain
  /// active or pending.
  final bool deduplicateByKey;

  final _emitter = SeededStateEmitter<OverlaySchedulerState>(
    initialState: const OverlaySchedulerState(),
  );
  final _pending = <OverlaySchedulerRoute>[];
  bool Function(OverlaySchedulerRoute entry)? _canDispatch;
  OverlaySchedulerRoute? _active;
  bool _disposed = false;

  /// Updates the dispatch filter evaluated before promoting pending entries
  /// and evaluates queued candidates.
  @override
  void setDispatchFilter(
    bool Function(OverlaySchedulerRoute entry)? predicate,
  ) {
    if (_disposed) return;
    _canDispatch = predicate;
    _promote();
  }

  /// Evaluates pending entries against the current dispatch filter.
  @override
  void evaluate() {
    if (_disposed) return;
    _promote();
  }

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

  bool _containsRouteInstance(OverlayRoute<dynamic> route) {
    final active = _active;
    if (active != null && identical(active.route, route)) return true;
    return _pending.any((queued) => identical(queued.route, route));
  }

  bool _containsCandidate(OverlaySchedulerRoute entry) {
    final active = _active;
    if (active != null &&
        !active.route.isDismissed &&
        _sameCandidateKey(active, entry)) {
      return true;
    }
    return _pending.any(
      (queued) => !queued.route.isDismissed && _sameCandidateKey(queued, entry),
    );
  }

  @override
  void enqueue(OverlaySchedulerRoute entry) {
    if (_disposed) {
      entry.route.onDismiss(null);
      return;
    }
    // Ignore already-settled routes or duplicate references to the exact same
    // active/pending route instance so re-enqueuing never settles a live route
    // or breaks single-active guarantees.
    if (entry.route.isDismissed || _containsRouteInstance(entry.route)) {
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
  bool cancel(OverlaySchedulerRoute entry) {
    if (_disposed) return false;
    final index = _pending.indexWhere((queued) => identical(queued, entry));
    if (index == -1) return false;
    final removed = _pending.removeAt(index);
    _emitter.emit(
      OverlaySchedulerState(active: _active, pendingCount: _pending.length),
    );
    removed.route.onDismiss(null);
    return true;
  }

  @override
  void notifyActiveDismissed() {
    if (_disposed) return;
    if (_active == null && _pending.isEmpty) return;
    _active = null;
    _promote();
  }

  void _promote() {
    _pending.removeWhere((entry) => entry.route.isDismissed);
    if (_active == null && _pending.isNotEmpty) {
      final canDispatch = _canDispatch;
      var best = -1;
      for (var i = 0; i < _pending.length; i++) {
        final candidate = _pending[i];
        if (canDispatch != null && !canDispatch(candidate)) continue;
        if (best == -1 || candidate.priority < _pending[best].priority) {
          best = i;
        }
      }
      if (best != -1) {
        _active = _pending.removeAt(best);
      }
    }
    final nextState = OverlaySchedulerState(
      active: _active,
      pendingCount: _pending.length,
    );
    if (nextState != _emitter.value) {
      _emitter.emit(nextState);
    }
  }

  @override
  void removeWhere(
    bool Function(OverlaySchedulerRoute entry) predicate, {
    bool includeActive = false,
  }) {
    if (_disposed) return;
    // Evaluate predicate across active and pending before mutating state so a
    // throwing predicate never leaves _active or _pending half-mutated.
    final removeActive =
        includeActive && _active != null && predicate(_active!);
    final pendingIndicesToRemove = <int>[];
    for (var i = 0; i < _pending.length; i++) {
      if (predicate(_pending[i])) {
        pendingIndicesToRemove.add(i);
      }
    }
    if (!removeActive && pendingIndicesToRemove.isEmpty) return;

    final dropped = <OverlaySchedulerRoute>[];
    if (removeActive) {
      dropped.add(_active!);
      _active = null;
    }
    for (var i = pendingIndicesToRemove.length - 1; i >= 0; i--) {
      dropped.add(_pending.removeAt(pendingIndicesToRemove[i]));
    }
    _promote();
    for (final entry in dropped) {
      entry.route.onDismiss(null);
    }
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
