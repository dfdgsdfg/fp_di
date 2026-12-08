import 'package:fp_signal/fp_signal.dart';

/// Signature for zero-argument callbacks.
typedef VoidCallback = void Function();

/// Stateless derivation recipe keyed on a source [Signal].
///
/// Tokens should be `static` or top-level `final`/`const` declarations so
/// repeated lookups share one cached instance per state emitter.
final class StateDerived<S, R> {
  /// Creates a [StateDerived] token from [_build].
  const StateDerived(this._build);

  final Signal<R> Function(Signal<S> source) _build;

  /// Builds a derived [Signal] over [source].
  Signal<R> build(Signal<S> source) => _build(source);

  /// Creates an override binding this token to [replacement].
  StateDerivedOverride<S, R> overrideWith(Signal<R> replacement) =>
      StateDerivedOverride<S, R>(this, replacement);
}

/// Pairs a [StateDerived] [token] with a replacement [Signal].
final class StateDerivedOverride<S, R> {
  /// Creates a [StateDerivedOverride] for [token] and [replacement].
  const StateDerivedOverride(this.token, this.replacement);

  /// Token being overridden.
  final StateDerived<S, R> token;

  /// Replacement signal returned on [StateSource.derived].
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

  /// Returns a cached [Signal] derived from [signal] via [token].
  Signal<R> derived<R>(StateDerived<S?, R> token);

  /// Registers a synchronous [listener] and returns its detach callback.
  VoidCallback listen(void Function(S state) listener);
}

/// Seeded [StateSource] guaranteeing a non-null synchronous [signal].
abstract interface class SeededStateSource<S> implements StateSource<S> {
  @override
  Signal<S> get signal;

  /// Returns a cached [Signal] derived from the seeded [signal] via [token].
  Signal<R> derivedSeeded<R>(StateDerived<S, R> token);
}

/// Mutable [StateSource] contract used by state machines and view models.
abstract interface class MutableStateSource<S> implements StateSource<S> {
  /// Stages and commits [nextState] and notifies active listeners.
  void emit(S nextState);

  /// Registers a replacement [Signal] for [token] before its first lookup.
  void overrideDerived<R>(StateDerived<S?, R> token, Signal<R> replacement);

  /// Closes this state source and releases any listeners, streams, or caches.
  void close();
}

/// Mutable [SeededStateSource] contract supporting seeded derived overrides.
abstract interface class MutableSeededStateSource<S>
    implements MutableStateSource<S>, SeededStateSource<S> {
  /// Registers a replacement [Signal] for seeded [token] before first lookup.
  void overrideDerivedSeeded<R>(
    StateDerived<S, R> token,
    Signal<R> replacement,
  );
}
