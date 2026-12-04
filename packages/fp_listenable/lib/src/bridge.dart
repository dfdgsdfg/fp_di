part of 'adapter.dart';

/// Custom equality predicate for filtering redundant updates.
typedef ValueEquals<T> = SignalEquals<T>;

/// Read-only intersection view implementing both [Signal] and Flutter
/// [ValueListenable].
///
/// Used as the return type of [BatchValueNotifier.readOnly] and derived
/// `*ValueListenable` combinators so callers can use one object across
/// `fp_signal` and `fp_listenable` APIs.
abstract interface class SignalValueListenable<T>
    implements Signal<T>, ValueListenable<T> {}

/// Pure immutable constant observable bridging [ConstantSignal] and
/// [ValueListenable].
final class ConstantValueListenable<T> extends ConstantSignal<T>
    implements SignalValueListenable<T> {
  /// Creates a constant observable holding [value].
  const ConstantValueListenable(super.value, {super.debugLabel});
}

/// Entry-point constructors for constant [ValueListenable] instances.
abstract final class ValueListenables {
  /// Creates a [ConstantValueListenable] holding [value].
  static ValueListenable<T> constant<T>(T value, {String? debugLabel}) =>
      ConstantValueListenable<T>(value, debugLabel: debugLabel);
}

/// Contract for a [ValueListenable] that participates natively in
/// [ListenableBatch.run] / [SignalBatch.run] batches, version-stamped
/// memoization, and diamond flushes.
abstract interface class BatchValueNotifiable<T>
    implements BatchSignalNotifiable<T>, SignalValueListenable<T> {}

/// Thin Flutter-side batch coordinator delegating directly to [SignalBatch].
abstract final class ListenableBatch {
  /// True while execution is inside a [ListenableBatch.run] or
  /// [SignalBatch.run] batch.
  static bool get isBatching => SignalBatch.isBatching;

  /// Executes [fn] inside the shared synchronous deferred coalescing batch.
  ///
  /// Delegates to [SignalBatch.run]: the outermost batch flushes staged writes
  /// on return or throw without rollback, and a callback that returns a
  /// [Future] throws an [ArgumentError].
  static R run<R>(R Function() fn) => SignalBatch.run(fn);

  /// Schedules [notifiable] for the next rank-0 flush on [SignalBatch].
  static void schedule(BatchSignalNotifiable<Object?> notifiable) =>
      SignalBatch.schedule(notifiable);
}

final Expando<_SignalAsValueListenable<Object?>> _asValueListenableCache =
    Expando<_SignalAsValueListenable<Object?>>(
      'fp_listenable.asValueListenable',
    );

final Expando<_ValueListenableSignalAdapter<Object?>> _asSignalCache =
    Expando<_ValueListenableSignalAdapter<Object?>>('fp_listenable.asSignal');

/// Bridges any pure-Dart [Signal] to Flutter [ValueListenable].
extension SignalValueListenableBridge<T> on Signal<T> {
  /// Exposes this [Signal] as a Flutter [ValueListenable].
  ///
  /// Returns `this` directly when already a [ValueListenable], unwraps a
  /// bridged external [ValueListenable], or returns a cached read-only
  /// [ValueListenable] forwarding to `this`.
  ValueListenable<T> asValueListenable() {
    if (this is ValueListenable<T>) {
      return this as ValueListenable<T>;
    }
    if (this is _ValueListenableSignalAdapter<T>) {
      return (this as _ValueListenableSignalAdapter<T>)._source;
    }
    final existing = _asValueListenableCache[this];
    if (existing is ValueListenable<T>) {
      return existing as ValueListenable<T>;
    }
    final wrapped = _SignalAsValueListenable<T>(this);
    _asValueListenableCache[this] = wrapped;
    return wrapped;
  }
}

/// Bridges any Flutter [ValueListenable] to pure-Dart [Signal].
extension ValueListenableSignalBridge<T> on ValueListenable<T> {
  /// Exposes this [ValueListenable] as a pure-Dart [Signal].
  ///
  /// Returns `this` directly when already a [Signal], unwraps an
  /// [asValueListenable] wrapper cleanly without adding an extra listener hop,
  /// or returns a cached identity-stable [Signal] adapter for plain external
  /// Flutter listenables.
  Signal<T> asSignal() {
    if (this is Signal<T>) {
      return this as Signal<T>;
    }
    if (this is _SignalAsValueListenable<T>) {
      return (this as _SignalAsValueListenable<T>)._signal;
    }
    final existing = _asSignalCache[this];
    if (existing is Signal<T>) {
      return existing as Signal<T>;
    }
    final adapter = _ValueListenableSignalAdapter<T>(this);
    _asSignalCache[this] = adapter;
    return adapter;
  }
}

/// Non-writable [ValueListenable] wrapper over a pure-Dart [Signal].
///
/// Intentionally does not implement [Signal], [MutableSignal],
/// [BatchSignalNotifiable], [BatchValueNotifier], or [BatchValueNotifiable], so
/// consumers cannot cast a read-only bridged signal back to mutable interfaces,
/// while [ValueListenableSignalBridge.asSignal] unwraps it directly.
final class _SignalAsValueListenable<T> implements ValueListenable<T> {
  _SignalAsValueListenable(this._signal);

  final Signal<T> _signal;

  @override
  T get value => _signal.value;

  @override
  void addListener(VoidCallback listener) => _signal.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _signal.removeListener(listener);
}

/// Pure-Dart [Signal] adapter over a plain external Flutter [ValueListenable].
final class _ValueListenableSignalAdapter<T> implements Signal<T> {
  _ValueListenableSignalAdapter(this._source);

  final ValueListenable<T> _source;

  @override
  T get value => _source.value;

  @override
  void addListener(SignalListener listener) => _source.addListener(listener);

  @override
  void removeListener(SignalListener listener) =>
      _source.removeListener(listener);
}
