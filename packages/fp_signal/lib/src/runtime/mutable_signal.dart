part of 'engine.dart';

/// Mutable rank-0 source [Signal] that implements [BatchSignalNotifiable],
/// skips equality checks while unobserved, supports custom [equals], and
/// exposes a stable non-writable [readOnly] view.
///
/// Derived [Signal] nodes attach to a [MutableSignal] through its internal
/// derived-child list rather than [addListener] and [removeListener].
/// Subclasses MUST NOT override [addListener] or [removeListener] expecting to
/// observe derived-node subscriptions; implement [BatchSignalNotifiable] or
/// [Signal] directly when tracking all subscriber attachment transitions.
base class MutableSignal<T>
    implements BatchSignalNotifiable<T>, WritableSignal<T> {
  /// Creates a mutable source initialized to [initialValue].
  MutableSignal(T initialValue, {SignalEquals<T>? equals, String? debugLabel})
    : _committed = initialValue,
      _equals = equals,
      _debugLabel = debugLabel {
    _ensureShapeProbeRegistered();
  }

  T _committed;
  T? _staged;
  bool _hasStaged = false;
  int _version = 0;
  bool _isDisposed = false;
  bool _forceNotify = false;
  SignalEquals<T>? _equals;
  final String? _debugLabel;
  final _ListenerList _listeners = _ListenerList();
  final _DerivedChildList _derivedChildren = _DerivedChildList();

  /// Stable non-writable [Signal] view backed by this signal.
  ///
  /// Returns the same cached wrapper instance on repeated reads. Cannot be cast
  /// back to [MutableSignal] or [BatchSignalNotifiable], while participating
  /// natively in [SignalBatch.run], version checks, and `SignalShapeGraph`.
  @override
  Signal<T> get readOnly => _readOnly;

  late final Signal<T> _readOnly = ReadOnlySignal<T>(this);

  /// Current value, returning the latest staged write during [SignalBatch.run].
  @override
  @pragma('vm:prefer-inline')
  T get value =>
      (_hasStaged && _Scheduler.isBatching) ? _staged as T : _committed;

  /// Stages [next] and schedules a batch commit/flush unless disposed.
  @override
  @pragma('vm:prefer-inline')
  set value(T next) {
    if (_isDisposed) return;
    if (!_hasStaged && identical(_committed, next)) return;
    _staged = next;
    _hasStaged = true;
    SignalBatch.schedule(this);
  }

  /// Whether [dispose] has been called on this signal.
  @override
  bool get isDisposed => _isDisposed;

  /// Whether any active listeners are currently registered.
  @override
  bool get hasListeners =>
      !_isDisposed && (_listeners.isNotEmpty || _derivedChildren.isNotEmpty);

  void _addDerivedChild(_DerivedSignal<Object?> child) {
    if (_isDisposed) return;
    _derivedChildren.add(child);
  }

  void _removeDerivedChild(_DerivedSignal<Object?> child) {
    if (_isDisposed) return;
    _derivedChildren.remove(child);
  }

  @override
  @pragma('vm:prefer-inline')
  int get version => _version;

  @override
  String? get debugLabel => _debugLabel;

  @override
  void addListener(SignalListener listener) {
    if (_isDisposed) return;
    _listeners.add(listener);
  }

  @override
  void removeListener(SignalListener listener) {
    if (_isDisposed) return;
    _listeners.remove(listener);
  }

  /// Forces downstream notifications on the next batch commit even when the
  /// value reference did not change.
  ///
  /// Intended for [BatchSignalNotifiable] subclasses such as
  /// `BatchValueNotifier` that expose imperative change notifications.
  void notifyChanged() {
    if (_isDisposed) return;
    _forceNotify = true;
    SignalBatch.schedule(this);
  }

  @override
  bool commitBatch() {
    if (_isDisposed) {
      _staged = null;
      _hasStaged = false;
      _forceNotify = false;
      return false;
    }
    final hasStaged = _hasStaged;
    final forced = _forceNotify;
    if (!hasStaged && !forced) return false;
    final next = hasStaged ? _staged as T : _committed;
    _staged = null;
    _hasStaged = false;
    _forceNotify = false;
    if (!forced && identical(_committed, next)) return false;
    final listening = hasListeners;
    if (!forced && listening) {
      final equals = _equals;
      final equal = equals != null
          ? equals(_committed, next)
          : _committed == next;
      if (_isDisposed) return false;
      if (equal) return false;
    }
    _committed = next;
    _version++;
    _Scheduler.bumpGlobalVersion();
    return listening;
  }

  @override
  void notifyBatchListeners() {
    if (_isDisposed) return;
    if (_derivedChildren.isNotEmpty) {
      _derivedChildren.enqueueAll();
    }
    if (_listeners.isEmpty) return;
    final single = _listeners.singleOrNull;
    if (single != null) {
      single();
      return;
    }
    _listeners.notifyMulti();
  }

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
    _forceNotify = false;
  }

  /// Freezes this signal at its last committed value and releases its direct
  /// listeners.
  ///
  /// Discards a staged write and removes this signal from the batch
  /// scheduler. Later writes and [addListener] calls are ignored, and
  /// [removeListener] stays a safe no-op. The direct listeners include the
  /// subscriptions of downstream derived nodes, but each derived node stays
  /// attached until its own last `removeListener` call. Until then it reads
  /// the frozen value and receives no further notification from this signal.
  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _staged = null;
    _hasStaged = false;
    _forceNotify = false;
    _equals = null;
    _Scheduler.unschedule(this);
    _listeners.clear();
    if (_Scheduler.isFlushing && _derivedChildren.isNotEmpty) {
      _derivedChildren.enqueueAll();
    }
    _derivedChildren.clear();
  }
}

/// Non-writable wrapper view backed by a [MutableSignal].
///
/// Intentionally does not implement [MutableSignal] or
/// [BatchSignalNotifiable] so consumers cannot cast back to writable or mutable
/// coordinator interfaces. Platform adapters may extend it to mix in target
/// read-only listener interfaces.
base class ReadOnlySignal<T> implements Signal<T> {
  /// Creates a read-only view forwarding to [source].
  ReadOnlySignal(MutableSignal<T> source) : _source = source {
    _ensureShapeProbeRegistered();
  }

  final MutableSignal<T> _source;

  @override
  @pragma('vm:prefer-inline')
  T get value => _source.value;

  @override
  void addListener(SignalListener listener) => _source.addListener(listener);

  @override
  void removeListener(SignalListener listener) =>
      _source.removeListener(listener);
}
