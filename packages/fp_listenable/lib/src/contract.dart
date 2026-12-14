import 'package:flutter/foundation.dart';
import 'package:fp_signal/contract.dart';

/// Custom equality predicate for filtering redundant updates.
typedef ValueEquals<T> = SignalEquals<T>;

/// Read-only intersection view implementing both [Signal] and Flutter
/// [ValueListenable].
///
/// Used as the return type of `BatchValueNotifier.readOnly` and derived
/// `*ValueListenable` combinators so callers can use one object across
/// `fp_signal` and `fp_listenable` APIs.
abstract interface class SignalValueListenable<T>
    implements Signal<T>, ValueListenable<T> {}

/// Write-side contract for mutable [SignalValueListenable] sources and
/// standalone fakes.
///
/// Intentionally does not implement [ValueNotifier] or `ChangeNotifier` so
/// domain modules and standalone fakes avoid `@protected notifyListeners`
/// coupling. Direct custom implementations act as rank-0 external sources;
/// implement [BatchValueNotifiable] for native batch participation, and never
/// wrap derived listenables in external decorators so topological ranks stay
/// intact.
abstract interface class WritableValueListenable<T>
    implements WritableSignal<T>, SignalValueListenable<T> {
  /// Non-writable [SignalValueListenable] view backed by this source.
  @override
  SignalValueListenable<T> get readOnly;
}

/// Contract for a [ValueListenable] that participates natively in
/// `ListenableBatch.run` / `SignalBatch.run` batches, version-stamped
/// memoization, and diamond flushes.
abstract interface class BatchValueNotifiable<T>
    implements BatchSignalNotifiable<T>, SignalValueListenable<T> {}
