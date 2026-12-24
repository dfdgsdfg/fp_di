part of 'adapter.dart';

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

/// Bridge views of one [Signal], one for each requested type argument.
final Expando<Map<Type, _SignalAsValueListenable<Object?>>>
_asValueListenableCache = Expando<Map<Type, _SignalAsValueListenable<Object?>>>(
  'fp_listenable.asValueListenable',
);

/// Bridge views of one [ValueListenable], one for each requested type
/// argument.
final Expando<Map<Type, _ValueListenableSignalAdapter<Object?>>>
_asSignalCache = Expando<Map<Type, _ValueListenableSignalAdapter<Object?>>>(
  'fp_listenable.asSignal',
);

/// Opaque identity that all [asSignal] views of one [ValueListenable] share.
final Expando<UniqueIdentityKey> _sourceIdentityCache =
    Expando<UniqueIdentityKey>('fp_listenable.sourceIdentity');

@pragma('vm:never-inline')
ValueListenable<T> _cachedAsValueListenable<T>(Signal<T> signal) {
  final byType = _asValueListenableCache[signal] ??=
      <Type, _SignalAsValueListenable<Object?>>{};
  final exact = byType[T];
  if (exact != null) {
    return exact as ValueListenable<T>;
  }
  for (final candidate in byType.values) {
    if (candidate is ValueListenable<T>) {
      return candidate as ValueListenable<T>;
    }
  }
  final wrapped = _SignalAsValueListenable<T>(signal);
  byType[T] = wrapped;
  return wrapped;
}

@pragma('vm:never-inline')
Signal<T> _cachedAsSignal<T>(ValueListenable<T> listenable) {
  final byType = _asSignalCache[listenable] ??=
      <Type, _ValueListenableSignalAdapter<Object?>>{};
  final exact = byType[T];
  if (exact != null) {
    return exact as Signal<T>;
  }
  for (final candidate in byType.values) {
    if (candidate is Signal<T>) {
      return candidate as Signal<T>;
    }
  }
  final adapter = _ValueListenableSignalAdapter<T>(listenable);
  byType[T] = adapter;
  return adapter;
}

/// Bridges any pure-Dart [Signal] to Flutter [ValueListenable].
extension SignalValueListenableBridge<T> on Signal<T> {
  /// Exposes this [Signal] as a Flutter [ValueListenable].
  ///
  /// Returns `this` directly when already a [ValueListenable], unwraps a
  /// bridged external [ValueListenable], or returns a cached read-only
  /// [ValueListenable] forwarding to `this`. A call at a supertype argument
  /// reuses a cached view of a subtype argument, and a new view never
  /// replaces the cached view of another type argument.
  @pragma('vm:prefer-inline')
  ValueListenable<T> asValueListenable() {
    if (this is ValueListenable<T>) {
      return this as ValueListenable<T>;
    }
    if (this is _ValueListenableSignalAdapter<Object?>) {
      final source = (this as _ValueListenableSignalAdapter<Object?>)._source;
      if (source is ValueListenable<T>) {
        return source;
      }
    }
    return _cachedAsValueListenable<T>(this);
  }
}

/// Bridges any Flutter [ValueListenable] to pure-Dart [Signal].
extension ValueListenableSignalBridge<T> on ValueListenable<T> {
  /// Exposes this [ValueListenable] as a pure-Dart [Signal].
  ///
  /// Returns `this` directly when already a [Signal], unwraps an
  /// [SignalValueListenableBridge.asValueListenable] wrapper cleanly without
  /// adding an extra listener hop,
  /// or returns a cached identity-stable [Signal] adapter for plain external
  /// Flutter listenables. A call at a supertype argument reuses a cached
  /// adapter of a subtype argument, and a new adapter never replaces the
  /// cached adapter of another type argument. All adapters of one listenable
  /// share one [SignalBridge.sourceIdentity].
  @pragma('vm:prefer-inline')
  Signal<T> asSignal() {
    if (this is Signal<T>) {
      return this as Signal<T>;
    }
    if (this is _SignalAsValueListenable<Object?>) {
      final signal = (this as _SignalAsValueListenable<Object?>)._signal;
      if (signal is Signal<T>) {
        return signal;
      }
    }
    return _cachedAsSignal<T>(this);
  }
}

/// Projects any Flutter [ValueListenable] onto an opaque nominal
/// [UniqueIdentityKey] without allocating a [SignalBridge] adapter.
extension ValueListenableIdentityKeyBridge<T> on ValueListenable<T> {
  /// Opaque nominal [UniqueIdentityKey] identifying the backing source or
  /// derived node of this listenable without exposing writable handles.
  ///
  /// Delegates to [SignalIdentityKeyBridge.identityKey] when already a
  /// [Signal] or wrapping one via
  /// [SignalValueListenableBridge.asValueListenable]; otherwise returns the
  /// shared cached [UniqueIdentityKey] aligned with
  /// [ValueListenableSignalBridge.asSignal] and `ValueShapeGraph.of` without
  /// allocating an adapter.
  @pragma('vm:prefer-inline')
  UniqueIdentityKey get identityKey {
    if (this is Signal<Object?>) {
      return SignalIdentityKeyBridge(this as Signal<Object?>).identityKey;
    }
    if (this is _SignalAsValueListenable<Object?>) {
      return SignalIdentityKeyBridge(
        (this as _SignalAsValueListenable<Object?>)._signal,
      ).identityKey;
    }
    return _sourceIdentityCache[this] ??= UniqueIdentityKey('$runtimeType');
  }
}

/// Disambiguating identity-key projection on [SignalValueListenable] when
/// both `fp_signal` and `fp_listenable` are imported in one library.
extension SignalValueListenableIdentityKeyBridge<T>
    on SignalValueListenable<T> {
  /// Opaque nominal [UniqueIdentityKey] identifying the backing source or
  /// derived node of this listenable without exposing writable handles.
  @pragma('vm:prefer-inline')
  UniqueIdentityKey get identityKey =>
      SignalIdentityKeyBridge(this).identityKey;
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
  @pragma('vm:prefer-inline')
  T get value => _signal.value;

  @override
  void addListener(VoidCallback listener) => _signal.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _signal.removeListener(listener);
}

/// Pure-Dart [Signal] adapter over a plain external Flutter [ValueListenable].
///
/// Implements [SignalBridge], so the covariant adapters of one listenable
/// share one scheduler node and label the listenable type in graph shapes.
/// The [sourceIdentity] is an opaque object, so a consumer cannot reach a
/// writable source through it.
final class _ValueListenableSignalAdapter<T> implements SignalBridge<T> {
  _ValueListenableSignalAdapter(this._source)
    : _sourceIdentity = _sourceIdentityCache[_source] ??= UniqueIdentityKey(
        '${_source.runtimeType}',
      );

  final ValueListenable<T> _source;
  final UniqueIdentityKey _sourceIdentity;

  @override
  UniqueIdentityKey get sourceIdentity => _sourceIdentity;

  @override
  String? get debugLabel => '${_source.runtimeType}';

  @override
  @pragma('vm:prefer-inline')
  T get value => _source.value;

  @override
  void addListener(SignalListener listener) => _source.addListener(listener);

  @override
  void removeListener(SignalListener listener) =>
      _source.removeListener(listener);
}
