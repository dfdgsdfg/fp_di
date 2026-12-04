part of 'engine.dart';

/// Flutter [ValueNotifier]-compatible mutable source that implements
/// [BatchValueNotifiable], skips equality checks while unobserved, supports
/// custom [equals], and exposes a stable non-writable [readOnly] view.
class BatchValueNotifier<T>
    with ChangeNotifier
    implements ValueNotifier<T>, BatchValueNotifiable<T> {
  /// Creates a mutable source initialized to [initialValue].
  BatchValueNotifier(
    T initialValue, {
    ValueEquals<T>? equals,
    String? debugLabel,
  }) : _committed = initialValue,
       _equals = equals,
       _debugLabel = debugLabel;

  T _committed;
  T? _staged;
  bool _hasStaged = false;
  int _version = 0;
  bool _isDisposed = false;
  final ValueEquals<T>? _equals;
  final String? _debugLabel;

  /// Stable non-writable native [ValueListenable] view backed by this notifier.
  ///
  /// Returns the same cached wrapper instance on repeated reads. Cannot be cast
  /// back to [BatchValueNotifier] or [BatchValueNotifiable], while
  /// participating natively in [ListenableBatch.run], version checks, and
  /// static graph inspection.
  late final ValueListenable<T> readOnly = _ReadOnlyValueListenable<T>(this);

  /// Current value, returning the latest staged write during
  /// [ListenableBatch.run].
  @override
  T get value =>
      (_Scheduler.isBatching && _hasStaged) ? _staged as T : _committed;

  @override
  set value(T next) {
    if (_isDisposed) return;
    _staged = next;
    _hasStaged = true;
    ListenableBatch.schedule(this);
  }

  /// Whether [dispose] has been called on this notifier.
  bool get isDisposed => _isDisposed;

  @override
  int get version => _version;

  @override
  String? get debugLabel => _debugLabel;

  @override
  bool get hasListeners => !_isDisposed && super.hasListeners;

  @override
  void addListener(VoidCallback listener) {
    if (_isDisposed) return;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (_isDisposed) return;
    super.removeListener(listener);
  }

  @override
  void notifyListeners() {
    if (_isDisposed) return;
    super.notifyListeners();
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

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _staged = null;
    _hasStaged = false;
    super.dispose();
  }
}

/// Non-writable wrapper view backed by a [BatchValueNotifier].
///
/// Intentionally does not implement [BatchValueNotifier] or
/// [BatchValueNotifiable] so consumers cannot cast back to writable or mutable
/// coordinator interfaces.
final class _ReadOnlyValueListenable<T> implements ValueListenable<T> {
  _ReadOnlyValueListenable(this._notifier);

  final BatchValueNotifier<T> _notifier;

  @override
  T get value => _notifier.value;

  @override
  void addListener(VoidCallback listener) => _notifier.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _notifier.removeListener(listener);
}
