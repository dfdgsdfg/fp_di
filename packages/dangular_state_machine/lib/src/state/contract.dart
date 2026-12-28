import 'package:fp_signal/fp_signal.dart';

/// Signature for zero-argument callbacks.
typedef VoidCallback = void Function();

/// Stateless selector recipe keyed on a source [Signal].
///
/// Tokens should be `static` or top-level `final`/`const` declarations so
/// repeated lookups share one cached instance per state emitter.
final class StateSelector<S, R> {
  /// Creates a [StateSelector] token from [_build].
  const StateSelector(this._build);

  final Signal<R> Function(Signal<S> source) _build;

  /// Builds a derived [Signal] over [source].
  Signal<R> build(Signal<S> source) => _build(source);

  /// Creates an override binding this selector to [replacement].
  StateSelectorOverride<S, R> overrideWith(Signal<R> replacement) =>
      StateSelectorOverride<S, R>(this, replacement);
}

/// Pairs a [StateSelector] [selector] with a replacement [Signal].
final class StateSelectorOverride<S, R> {
  /// Creates a [StateSelectorOverride] for [selector] and [replacement].
  const StateSelectorOverride(this.selector, this.replacement);

  /// Selector being overridden.
  final StateSelector<S, R> selector;

  /// Replacement signal returned on [StateSource.selectBy].
  final Signal<R> replacement;
}

/// Read-only observable state container.
abstract interface class StateSource<S> {
  /// Current state value, or `null` if no state has been emitted.
  S? get valueOrNull;

  /// Current state value; throws if no state has been emitted.
  S get value;

  /// Whether a state value has been emitted.
  bool get hasValue;

  /// Non-throwing synchronous [Signal] view of the current state.
  Signal<S?> get signal;

  /// Broadcast stream of committed state updates, replaying current state once
  /// when [hasValue] is true.
  Stream<S> get stream;

  /// Returns a cached [Signal] derived from [signal] via [selector].
  Signal<R> selectBy<R>(StateSelector<S?, R> selector);

  /// Registers a synchronous [listener] and returns its detach callback.
  VoidCallback listen(void Function(S state) listener);
}

/// Seeded [StateSource] guaranteeing a non-null synchronous [signal].
abstract interface class SeededStateSource<S> implements StateSource<S> {
  @override
  Signal<S> get signal;

  /// Returns a cached [Signal] derived from the seeded [signal] via [selector].
  Signal<R> selectSeeded<R>(StateSelector<S, R> selector);
}

/// Mutable [StateSource] contract used by state machines and view models.
///
/// Custom implementations injected into a machine or supervisor must invoke
/// [listen] callbacks on batch commit rather than on pre-commit staged writes
/// so `SignalBatch` atomicity is preserved.
abstract interface class MutableStateSource<S> implements StateSource<S> {
  /// Stages and commits [nextState] and notifies active listeners.
  void emit(S nextState);

  /// Registers a replacement [Signal] for [selector] before its first lookup.
  void overrideSelector<R>(
    StateSelector<S?, R> selector,
    Signal<R> replacement,
  );

  /// Closes this state source and releases any listeners, streams, or caches.
  void close();
}

/// Mutable [SeededStateSource] contract supporting seeded selector overrides.
abstract interface class MutableSeededStateSource<S>
    implements MutableStateSource<S>, SeededStateSource<S> {
  /// Registers a replacement [Signal] for seeded [selector] before first
  /// lookup.
  void overrideSelectorSeeded<R>(
    StateSelector<S, R> selector,
    Signal<R> replacement,
  );
}
