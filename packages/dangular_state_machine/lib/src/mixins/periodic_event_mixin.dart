import 'dart:async';

import '../state_machine_base.dart';

/// Mixin that periodically dispatches an event until stopped or disposed.
mixin PeriodicEventMixin<S, E> on StateMachineBase<S, E> {
  Timer? _periodicTimer;
  bool _periodicDisposerRegistered = false;

  /// Default interval used when [startPeriodicEvent] omits a duration.
  Duration get periodicInterval => const Duration(seconds: 1);

  /// Produces the event dispatched on each periodic tick.
  E periodicEvent();

  /// Starts dispatching [periodicEvent] every [interval] or [periodicInterval].
  void startPeriodicEvent([Duration? interval]) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    stopPeriodicEvent();
    if (!_periodicDisposerRegistered) {
      _periodicDisposerRegistered = true;
      registerDisposer(stopPeriodicEvent);
    }
    _periodicTimer = Timer.periodic(interval ?? periodicInterval, (_) {
      if (isDisposing || isDisposed || cancelToken.isCancelled) {
        stopPeriodicEvent();
        return;
      }
      add(periodicEvent());
    });
  }

  /// Cancels any active periodic event timer.
  void stopPeriodicEvent() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
  }
}
