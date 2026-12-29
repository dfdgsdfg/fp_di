import 'package:flutter/foundation.dart';
import 'package:fp_signal/testing.dart';

import '../runtime/adapter.dart' show ValueListenableSignalBridge;

/// Test-only runtime observer attaching a [TemporalMonitor] to any
/// [ValueListenable] (including [BatchValueNotifier], `readOnly` views, and
/// plain Flutter [ValueNotifier]s).
final class ListenableTemporalObserver<T> {
  ListenableTemporalObserver._(this._inner);

  final SignalTemporalObserver<T> _inner;

  /// Attaches a [TemporalMonitor] built from [spec] to [listenable].
  ///
  /// Bridges [listenable] via [ValueListenableSignalBridge.asSignal] so batched
  /// and unbatched Flutter listenables observe identical snapshot and
  /// violation routing semantics as [SignalTemporalObserver].
  static ListenableTemporalObserver<T> attach<T>(
    ValueListenable<T> listenable, {
    required SignalTemporalSpec<T> spec,
    String? name,
    bool captureInitial = true,
    SignalTemporalViolationHandler? onTemporalViolation,
  }) => ListenableTemporalObserver<T>._(
    SignalTemporalObserver.attach<T>(
      listenable.asSignal(),
      spec: spec,
      name: name ?? spec.debugLabel ?? 'ValueListenable',
      captureInitial: captureInitial,
      onTemporalViolation: onTemporalViolation,
    ),
  );

  /// Attaches an observer when [host]'s
  /// [SignalTemporalSpecifiable.temporalSpec] returns non-null, or returns
  /// `null`.
  static ListenableTemporalObserver<T>? attachHost<T>(
    SignalTemporalSpecifiable<T> host,
    ValueListenable<T> listenable, {
    String? name,
    bool captureInitial = true,
    SignalTemporalViolationHandler? onTemporalViolation,
  }) {
    final spec = host.temporalSpec;
    if (spec == null) return null;
    return attach<T>(
      listenable,
      spec: spec,
      name: name,
      captureInitial: captureInitial,
      onTemporalViolation: onTemporalViolation,
    );
  }

  /// Underlying [TemporalMonitor] recording trace snapshots and coverage.
  TemporalMonitor<T, Never, Never, Never, Never> get monitor => _inner.monitor;

  /// Whether [dispose] has been called on this observer.
  bool get isDisposed => _inner.isDisposed;

  /// Records explicit disposal of an observed notifier and evaluates
  /// `allowDispose: false` liveness obligations.
  void recordDispose() => _inner.recordDispose();

  /// Fails if any liveness obligation remains unresolved at quiescence.
  void checkQuiescence() => _inner.checkQuiescence();

  /// Idempotently detaches from the observed listenable and cancels timers.
  void dispose() => _inner.dispose();
}
