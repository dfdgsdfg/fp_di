import 'package:temporal_prop_core/contract.dart' show TemporalViolation;
import 'package:temporal_prop_core/runtime.dart';

import '../../contract.dart';
import '../temporal/signal_temporal.dart';

/// Violation handler invoked when [SignalTemporalObserver] catches a
/// [TemporalViolation] outside a capturing [TemporalTestZone].
typedef SignalTemporalViolationHandler =
    void Function(TemporalViolation violation, StackTrace stackTrace);

/// Test-only runtime observer attaching a [TemporalMonitor] to any [Signal].
final class SignalTemporalObserver<T> {
  SignalTemporalObserver._(
    this._signal,
    this._monitor,
    this._onTemporalViolation,
  );

  Signal<T>? _signal;
  final TemporalMonitor<T, Never, Never, Never, Never> _monitor;
  SignalTemporalViolationHandler? _onTemporalViolation;
  bool _disposed = false;
  bool _recordedDispose = false;

  /// Attaches a [TemporalMonitor] built from [spec] to [signal].
  ///
  /// Records the initial snapshot via `hasInitialState: true` when
  /// [captureInitial] is `true`, and subscribes to [signal] notifications. If
  /// initial capture or listener attachment throws, disposes the monitor
  /// cleanly before rethrowing so no orphaned timers leak.
  static SignalTemporalObserver<T> attach<T>(
    Signal<T> signal, {
    required SignalTemporalSpec<T> spec,
    String? name,
    bool captureInitial = true,
    SignalTemporalViolationHandler? onTemporalViolation,
  }) {
    final monitor = spec.createMonitor(
      name: name ?? spec.debugLabel ?? 'Signal',
    );
    final observer = SignalTemporalObserver<T>._(
      signal,
      monitor,
      onTemporalViolation,
    );
    try {
      if (captureInitial) {
        monitor.onCreate(initialState: signal.value, hasInitialState: true);
      }
      signal.addListener(observer._onNotify);
    } catch (_) {
      observer._disposed = true;
      observer._signal = null;
      observer._onTemporalViolation = null;
      monitor.disposeMonitor();
      rethrow;
    }
    return observer;
  }

  /// Attaches an observer when [host]'s
  /// [SignalTemporalSpecifiable.temporalSpec] returns non-null, or returns
  /// `null` otherwise.
  static SignalTemporalObserver<T>? attachHost<T>(
    SignalTemporalSpecifiable<T> host,
    Signal<T> signal, {
    String? name,
    bool captureInitial = true,
    SignalTemporalViolationHandler? onTemporalViolation,
  }) {
    final spec = host.temporalSpec;
    if (spec == null) return null;
    return attach<T>(
      signal,
      spec: spec,
      name: name,
      captureInitial: captureInitial,
      onTemporalViolation: onTemporalViolation,
    );
  }

  /// Underlying [TemporalMonitor] recording trace snapshots and coverage.
  TemporalMonitor<T, Never, Never, Never, Never> get monitor => _monitor;

  /// Whether [dispose] has been called on this observer.
  bool get isDisposed => _disposed;

  void _runMonitored(void Function() action) {
    try {
      action();
    } on TemporalViolation catch (violation, stackTrace) {
      final handler = _onTemporalViolation;
      if (handler != null) {
        handler(violation, stackTrace);
      } else {
        rethrow;
      }
    }
  }

  void _onNotify() {
    final signal = _signal;
    if (_disposed || _recordedDispose || signal == null) return;
    _runMonitored(() => _monitor.onStateChange(signal.value));
  }

  /// Records explicit disposal of an observed source signal and evaluates
  /// `allowDispose: false` liveness obligations.
  ///
  /// Safe no-op after [recordDispose] or [dispose] has been called.
  void recordDispose() {
    if (_disposed || _recordedDispose) return;
    _recordedDispose = true;
    _runMonitored(_monitor.onDispose);
  }

  /// Fails if any liveness obligation remains unresolved at quiescence.
  void checkQuiescence() => _runMonitored(_monitor.checkQuiescence);

  /// Idempotently detaches from the observed signal and cancels monitor timers.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final signal = _signal;
    _signal = null;
    _onTemporalViolation = null;
    try {
      signal?.removeListener(_onNotify);
    } finally {
      _monitor.disposeMonitor();
    }
  }
}
