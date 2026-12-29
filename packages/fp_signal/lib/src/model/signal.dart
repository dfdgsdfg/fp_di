import 'package:fp_key/contract.dart';

/// Synchronous listener callback invoked when a [Signal] notifies dependents.
typedef SignalListener = void Function();

/// Custom equality predicate for filtering redundant updates.
typedef SignalEquals<T> = bool Function(T previous, T next);

/// Synchronous time-varying value (`Time -> T`) supporting direct lookup and
/// push invalidation callbacks.
///
/// Direct custom implementations of [Signal] or [WritableSignal] are treated by
/// downstream derived graphs as rank-0 external sources. Implement
/// [SignalBridge] for covariant view deduplication or [BatchSignalNotifiable]
/// for native `SignalBatch.run` participation; never wrap derived signals in
/// custom [Signal] decorators, because resetting rank to 0 breaks topological
/// diamond glitch-freedom.
abstract interface class Signal<T> {
  /// Current value at the caller's observation point.
  T get value;

  /// Registers [listener] to be notified when the signal changes.
  void addListener(SignalListener listener);

  /// Unregisters a previously added [listener].
  void removeListener(SignalListener listener);
}

/// Write-side contract for mutable rank-0 [Signal] sources and fakes.
///
/// Exposes [readOnly] encapsulation alongside write and lifecycle members so
/// domain modules and tests can depend on an interface without importing
/// concrete [MutableSignal] or `SignalBatch` internals. Custom implementations
/// are treated as rank-0 external sources; implement [BatchSignalNotifiable] to
/// participate natively in `SignalBatch.run` waves.
abstract interface class WritableSignal<T> implements Signal<T> {
  /// Stages or writes [next] and schedules dependent updates unless disposed.
  set value(T next);

  /// Non-writable [Signal] view backed by this writable source.
  Signal<T> get readOnly;

  /// Whether any active listeners or derived children are attached.
  bool get hasListeners;

  /// Whether [dispose] has been called on this source.
  bool get isDisposed;

  /// Releases direct listeners and freezes further mutations.
  void dispose();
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
  /// Opaque nominal [UniqueIdentityKey] that all covariant adapters of one
  /// external source share.
  UniqueIdentityKey get sourceIdentity;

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
///
/// The [value] getter should return the staged write while
/// `SignalBatch.isBatching` is `true`, and must return the last committed value
/// outside a batch so next-wave writes staged during a flush stay hidden from
/// the current wave.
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

/// Disjoint sum value used by Selective Applicative signal combinators.
sealed class SignalChoice<TLeft, TRight> {
  /// Base const constructor for [SignalChoice] variants.
  const SignalChoice();

  /// Constructs a [SignalLeft] carrying an input [value] for a selective
  /// handler.
  const factory SignalChoice.left(TLeft value) = SignalLeft<TLeft, TRight>;

  /// Constructs a [SignalRight] carrying a settled output [value] that
  /// short-circuits downstream selective handlers.
  const factory SignalChoice.right(TRight value) = SignalRight<TLeft, TRight>;
}

/// Left branch holding an input [value] for a selective handler.
final class SignalLeft<TLeft, TRight> extends SignalChoice<TLeft, TRight> {
  /// Creates a left [SignalChoice] holding [value].
  const SignalLeft(this.value);

  /// Payload passed to the `onLeft` handler when selected.
  final TLeft value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SignalLeft<Object?, Object?> && other.value == value);

  @override
  int get hashCode => Object.hash(SignalLeft, value);

  @override
  String toString() => 'SignalLeft($value)';
}

/// Right branch carrying an already settled output [value] that short-circuits
/// downstream selective handlers.
final class SignalRight<TLeft, TRight> extends SignalChoice<TLeft, TRight> {
  /// Creates a right [SignalChoice] holding [value].
  const SignalRight(this.value);

  /// Settled output or right-branch payload value.
  final TRight value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SignalRight<Object?, Object?> && other.value == value);

  @override
  int get hashCode => Object.hash(SignalRight, value);

  @override
  String toString() => 'SignalRight($value)';
}
