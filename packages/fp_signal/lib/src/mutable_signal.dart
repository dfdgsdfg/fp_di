part of 'engine.dart';

/// Mutable rank-0 source [Signal] that implements [BatchSignalNotifiable],
/// skips equality checks while unobserved, supports custom [equals], and
/// exposes a stable non-writable [readOnly] view.
base class MutableSignal<T> implements BatchSignalNotifiable<T> {
  /// Creates a mutable source initialized to [initialValue].
  MutableSignal(T initialValue, {SignalEquals<T>? equals, String? debugLabel})
    : _committed = initialValue,
      _equals = equals,
      _debugLabel = debugLabel;

  T _committed;
  T? _staged;
  bool _hasStaged = false;
  int _version = 0;
  bool _isDisposed = false;
  final SignalEquals<T>? _equals;
  final String? _debugLabel;
  final List<SignalListener> _listeners = <SignalListener>[];

  /// Stable non-writable [Signal] view backed by this signal.
  ///
  /// Returns the same cached wrapper instance on repeated reads. Cannot be cast
  /// back to [MutableSignal] or [BatchSignalNotifiable], while participating
  /// natively in [SignalBatch.run], version checks, and [SignalGraphShape].
  Signal<T> get readOnly => _readOnly;

  late final Signal<T> _readOnly = ReadOnlySignal<T>(this);

  /// Current value, returning the latest staged write during [SignalBatch.run].
  @override
  T get value =>
      (_Scheduler.isBatching && _hasStaged) ? _staged as T : _committed;

  /// Stages [next] and schedules a batch commit/flush unless disposed.
  set value(T next) {
    if (_isDisposed) return;
    _staged = next;
    _hasStaged = true;
    SignalBatch.schedule(this);
  }

  /// Whether [dispose] has been called on this signal.
  bool get isDisposed => _isDisposed;

  /// Whether any active listeners are currently registered.
  bool get hasListeners => !_isDisposed && _listeners.isNotEmpty;

  @override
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

  /// Dispatches notifications to currently registered listeners.
  void notifyListeners() {
    if (_isDisposed || _listeners.isEmpty) return;
    final snapshot = List<SignalListener>.of(_listeners, growable: false);
    for (final listener in snapshot) {
      if (_isDisposed) return;
      if (_listeners.contains(listener)) {
        listener();
      }
    }
  }

  bool _commitStaged() {
    if (_isDisposed || !_hasStaged) return false;
    final next = _staged as T;
    _staged = null;
    _hasStaged = false;
    if (identical(_committed, next)) return false;
    final listening = hasListeners;
    if (listening) {
      final equal = _equals != null
          ? _equals(_committed, next)
          : _committed == next;
      if (equal) return false;
    }
    _committed = next;
    _version++;
    return listening;
  }

  @override
  void flushBatch() {
    if (_commitStaged()) {
      notifyListeners();
    }
  }

  /// Releases listeners and prevents future writes or registrations.
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _staged = null;
    _hasStaged = false;
    _listeners.clear();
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
  ReadOnlySignal(MutableSignal<T> source) : _source = source;

  final MutableSignal<T> _source;

  @override
  T get value => _source.value;

  @override
  void addListener(SignalListener listener) => _source.addListener(listener);

  @override
  void removeListener(SignalListener listener) =>
      _source.removeListener(listener);
}
