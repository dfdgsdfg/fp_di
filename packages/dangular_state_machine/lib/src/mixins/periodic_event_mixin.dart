import 'dart:async';

import '../cancel/contract.dart';
import '../machine/command_state_machine.dart';
import 'contract.dart';

/// Mixin that periodically dispatches an event until stopped or disposed.
mixin PeriodicEventMixin<S, E> on CommandStateMachine<S, E>
    implements PeriodicEventControllable {
  Timer? _periodicTimer;
  CancelListener? _detachPeriodicCancel;
  bool _periodicDisposerRegistered = false;

  @override
  Duration get periodicInterval => const Duration(seconds: 1);

  /// Produces the event dispatched on each periodic tick.
  E periodicEvent();

  @override
  void startPeriodicEvent([Duration? interval]) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    stopPeriodicEvent();
    if (!_periodicDisposerRegistered) {
      _periodicDisposerRegistered = true;
      registerDisposer(stopPeriodicEvent);
    }
    _detachPeriodicCancel = cancelToken.addListener(stopPeriodicEvent);
    if (isDisposing || isDisposed || cancelToken.isCancelled) {
      stopPeriodicEvent();
      return;
    }
    _periodicTimer = Timer.periodic(interval ?? periodicInterval, (_) {
      if (isDisposing || isDisposed || cancelToken.isCancelled) {
        stopPeriodicEvent();
        return;
      }
      try {
        add(periodicEvent());
      } catch (error, stack) {
        reportError(error, stack);
      }
    });
  }

  @override
  void stopPeriodicEvent() {
    _detachPeriodicCancel?.call();
    _detachPeriodicCancel = null;
    _periodicTimer?.cancel();
    _periodicTimer = null;
  }
}
