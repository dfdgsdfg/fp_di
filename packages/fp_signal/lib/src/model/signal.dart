/// Synchronous listener callback invoked when a [Signal] notifies dependents.
typedef SignalListener = void Function();

/// Custom equality predicate for filtering redundant updates.
typedef SignalEquals<T> = bool Function(T previous, T next);

/// Synchronous time-varying value (`Time -> T`) supporting direct lookup and
/// push invalidation callbacks.
abstract interface class Signal<T> {
  /// Current value at the caller's observation point.
  T get value;

  /// Registers [listener] to be notified when the signal changes.
  void addListener(SignalListener listener);

  /// Unregisters a previously added [listener].
  void removeListener(SignalListener listener);
}

/// Optional contract for a bridge adapter that wraps an external observable
/// source.
///
/// Several covariant adapters of one external source return the same
/// [sourceIdentity]. An example is the `Signal<int>` and `Signal<Object?>`
/// views of one Flutter `ValueNotifier<int>`. The scheduler and
/// `SignalShapeGraph` treat them as one rank-0 source: a diamond over two such
/// adapters attaches one upstream listener and notifies once for each change.
abstract interface class SignalBridge<T> implements Signal<T> {
  /// Opaque identity object that all covariant adapters of one external
  /// source share.
  ///
  /// The scheduler uses it as an `Expando` key, so it must not be a [String],
  /// a [num], a [bool], `null`, or a record. It should not give access to the
  /// source itself.
  Object get sourceIdentity;

  /// Optional label used by static graph diagnostics.
  String? get debugLabel;
}

/// Contract for a [Signal] that participates natively in `SignalBatch.run`
/// batches, version-stamped memoization, and diamond flushes.
///
/// The scheduler drives each scheduled participant in two steps. First, it
/// calls [commitBatch] on every scheduled participant of a wave. Then it calls
/// [notifyBatchListeners] on each participant whose [commitBatch] returned
/// `true`. A listener therefore never observes a half-committed wave.
abstract interface class BatchSignalNotifiable<T> implements Signal<T> {
  /// Monotonic revision incremented whenever a committed change alters the
  /// value.
  int get version;

  /// Optional label used by static graph diagnostics.
  String? get debugLabel;

  /// Phase 1a: commits the staged write, if any.
  ///
  /// Increments [version] when the committed value changes. Returns `true`
  /// only when Phase 1b must call [notifyBatchListeners]. Does not notify
  /// listeners.
  bool commitBatch();

  /// Phase 1b: dispatches notifications to the registered listeners.
  ///
  /// The scheduler calls this method only after [commitBatch] returned `true`
  /// and after every source of the same wave committed.
  void notifyBatchListeners();

  /// Abort cleanup: discards an uncommitted staged write.
  ///
  /// Does not change [version] and does not notify listeners. The scheduler
  /// calls this method on every source that is still scheduled when a flush
  /// aborts, and on every pending source when `SignalBatch.run` rejects an
  /// asynchronous callback. Implementations must not throw.
  void discardStaged();
}

/// Pure immutable constant signal (identity unit for algebraic laws).
base class ConstantSignal<T> implements Signal<T> {
  /// Creates a constant signal holding [value].
  const ConstantSignal(this.value, {this.debugLabel});

  @override
  final T value;

  /// Optional label used by static graph diagnostics.
  final String? debugLabel;

  @override
  void addListener(SignalListener listener) {}

  @override
  void removeListener(SignalListener listener) {}
}

/// Entry-point constructors for constant [Signal] instances.
abstract final class Signals {
  /// Creates a [ConstantSignal] holding [value].
  static Signal<T> constant<T>(T value, {String? debugLabel}) =>
      ConstantSignal<T>(value, debugLabel: debugLabel);
}
