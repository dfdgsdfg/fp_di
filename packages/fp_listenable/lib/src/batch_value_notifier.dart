part of 'adapter.dart';

/// Flutter [ValueNotifier]-compatible mutable source extending [MutableSignal]
/// and implementing [BatchValueNotifiable], skipping equality checks while
/// unobserved, supporting custom [equals], and exposing a non-writable
/// [readOnly] view.
base class BatchValueNotifier<T> extends MutableSignal<T>
    implements
        ValueNotifier<T>,
        BatchValueNotifiable<T>,
        WritableValueListenable<T> {
  /// Creates a mutable source initialized to [initialValue].
  BatchValueNotifier(super.initialValue, {super.equals, super.debugLabel});

  /// Dispatches notifications to the registered listeners.
  ///
  /// Satisfies the [ChangeNotifier] interface of [ValueNotifier]. The batch
  /// scheduler notifies through [notifyBatchListeners] after a commit, so a
  /// caller outside a subclass never needs this method.
  @protected
  @override
  void notifyListeners() => notifyBatchListeners();

  /// Stable non-writable view implementing both [ValueListenable] and [Signal].
  ///
  /// Returns the same cached wrapper instance on repeated reads. Cannot be cast
  /// back to [MutableSignal], [BatchValueNotifier], [BatchSignalNotifiable],
  /// or [BatchValueNotifiable], while participating natively in shared batches,
  /// version checks, and static graph inspection.
  @override
  SignalValueListenable<T> get readOnly => _readOnly;

  late final SignalValueListenable<T> _readOnly = _ReadOnlyValueListenable<T>(
    this,
  );
}

/// Non-writable [SignalValueListenable] view extending [ReadOnlySignal].
///
/// Intentionally does not implement [MutableSignal], [BatchValueNotifier],
/// [BatchSignalNotifiable], or [BatchValueNotifiable].
final class _ReadOnlyValueListenable<T> extends ReadOnlySignal<T>
    implements SignalValueListenable<T> {
  _ReadOnlyValueListenable(super.source);
}
