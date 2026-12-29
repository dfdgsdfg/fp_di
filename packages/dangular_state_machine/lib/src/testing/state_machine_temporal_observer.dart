import 'dart:async';

import 'package:fp_signal/testing.dart';
import 'package:temporal_prop_core/runtime.dart';

import '../machine/command_state_machine.dart';
import '../machine/contract.dart';
import '../mixins/contract.dart';
import '../state/contract.dart';
import '../temporal/state_machine_temporal.dart';

/// Violation handler invoked when [StateMachineTemporalObserver] catches a
/// [TemporalViolation] outside a capturing [TemporalTestZone].
typedef StateMachineTemporalViolationHandler =
    void Function(TemporalViolation violation, StackTrace stackTrace);

/// Converts a pure [CommandStateMachine.machineStatusTag] into its
/// [TemporalTransitionStatus] equivalent.
TemporalTransitionStatus parseMachineTransitionStatus(String statusTag) =>
    switch (statusTag) {
      'init' => TemporalTransitionStatus.init,
      'busy' => TemporalTransitionStatus.busy,
      'idle' => TemporalTransitionStatus.idle,
      'failure' => TemporalTransitionStatus.failure,
      _ => TemporalTransitionStatus.init,
    };

final class _SmReifiedDispatch {
  const _SmReifiedDispatch({
    required this.onCreate,
    required this.onEvent,
    required this.onStateChange,
    required this.onNotification,
    required this.onExternalEvent,
    required this.onExternalNotification,
  });

  final void Function(Object? initialState, bool hasInitialState) onCreate;
  final void Function(Object event) onEvent;
  final void Function(Object? nextState) onStateChange;
  final void Function(Object? notification) onNotification;
  final void Function(Object externalEvent) onExternalEvent;
  final void Function(Object externalNotification) onExternalNotification;
}

// Built outside attach() so Dart does not share a closure Context holding the
// StateMachine reference after observer.dispose() clears _machine.
_SmReifiedDispatch _buildSmDispatch<S1, N1, E1, ExtE1, ExtN1>(
  TemporalMonitor<S1, N1, E1, ExtE1, ExtN1> monitor,
) => _SmReifiedDispatch(
  onCreate: (initial, hasInitial) {
    if (hasInitial && initial is S1) {
      monitor.onCreate(initialState: initial, hasInitialState: true);
    } else {
      monitor.onCreate();
    }
  },
  onEvent: (event) {
    if (event is E1) monitor.onEvent(event as E1);
  },
  onStateChange: (next) {
    if (next is S1) monitor.onStateChange(next);
  },
  onNotification: (notification) {
    if (notification is N1) monitor.onNotification(notification);
  },
  onExternalEvent: (externalEvent) {
    if (externalEvent is ExtE1) {
      monitor.onExternalEvent(externalEvent as ExtE1);
    }
  },
  onExternalNotification: (externalNotification) {
    if (externalNotification is ExtN1) {
      monitor.onExternalNotification(externalNotification as ExtN1);
    }
  },
);

/// Test-only runtime observer attaching a [TemporalMonitor] externally to any
/// [StateMachine] and optional [ExternalChannelObserver] channels.
final class StateMachineTemporalObserver<S, N, E, ExtE, ExtN>
    implements StateMachineObserver, ExternalChannelObserver {
  StateMachineTemporalObserver._(
    this._machine,
    this._monitor,
    this._dispatch,
    this._captureInitial,
    this._registerInRegistry,
    this._onTemporalViolation,
  );

  StateMachine<S, E>? _machine;
  final TemporalMonitor<S, N, E, ExtE, ExtN> _monitor;
  final _SmReifiedDispatch _dispatch;
  final bool _captureInitial;
  final bool _registerInRegistry;
  final StateMachineTemporalViolationHandler? _onTemporalViolation;
  VoidCallback? _detachChannelTap;
  bool _created = false;
  bool _disposed = false;

  /// Attaches a [TemporalMonitor] built from [spec] to [machine].
  static StateMachineTemporalObserver<S, N, E, ExtE, ExtN>
  attach<S, N, E, ExtE, ExtN>(
    StateMachine<S, E> machine, {
    required TemporalSpec<S, N, E, ExtE, ExtN> spec,
    String? name,
    bool captureInitial = true,
    bool registerInRegistry = false,
    StateMachineTemporalViolationHandler? onTemporalViolation,
  }) {
    final resolvedName =
        name ?? spec.debugLabel ?? machine.runtimeType.toString();
    return spec.withReifiedTypes<
      StateMachineTemporalObserver<S, N, E, ExtE, ExtN>
    >(<S1, N1, E1, ExtE1, ExtN1>(reifiedSpec) {
      late final TemporalMonitor<S1, N1, E1, ExtE1, ExtN1> reifiedMonitor;
      final isClosing = machine.isDisposing || machine.isDisposed;
      if (isClosing) {
        reifiedMonitor = reifiedSpec.createMonitor(name: resolvedName)
          ..disposeMonitor();
        final dispatch = _buildSmDispatch<S1, N1, E1, ExtE1, ExtN1>(
          reifiedMonitor,
        );
        return StateMachineTemporalObserver<S, N, E, ExtE, ExtN>._(
          null,
          reifiedMonitor as TemporalMonitor<S, N, E, ExtE, ExtN>,
          dispatch,
          captureInitial,
          false,
          onTemporalViolation,
        ).._disposed = true;
      }
      if (registerInRegistry && TemporalRegistry.enabled) {
        TemporalRegistry.attach<S1, N1, E1, ExtE1, ExtN1>(
          machine,
          build: () {
            reifiedMonitor = reifiedSpec.createMonitor(name: resolvedName);
            return reifiedMonitor;
          },
        );
      } else {
        reifiedMonitor = reifiedSpec.createMonitor(name: resolvedName);
      }

      final dispatch = _buildSmDispatch<S1, N1, E1, ExtE1, ExtN1>(
        reifiedMonitor,
      );

      final observer = StateMachineTemporalObserver<S, N, E, ExtE, ExtN>._(
        machine,
        reifiedMonitor as TemporalMonitor<S, N, E, ExtE, ExtN>,
        dispatch,
        captureInitial,
        registerInRegistry,
        onTemporalViolation,
      );
      try {
        if (machine is CommandStateMachine<S, E>) {
          observer._detachChannelTap = attachMachineChannelTap(
            machine,
            onTransition: (statusTag) => observer._guard(
              () => observer._monitor.onTransitionStatus(
                parseMachineTransitionStatus(statusTag),
              ),
            ),
            onNotification: (notification) => observer._guard(
              () => observer._dispatch.onNotification(notification),
            ),
          );
        }
        machine.registerObserver(observer);
        if (!observer._created) {
          observer.onCreate(machine);
        }
      } catch (_) {
        observer.dispose();
        rethrow;
      }
      return observer;
    });
  }

  /// Attaches an observer when [machine] implements
  /// [StateMachineTemporalSpecifiable] with a non-null
  /// [StateMachineTemporalSpecifiable.temporalSpec], or returns `null`
  /// otherwise.
  ///
  /// Throws [ArgumentError] if [machine] implements
  /// [StateMachineTemporalSpecifiable] with incompatible channel type
  /// arguments for `<S, N, E, ExtE, ExtN>`.
  static StateMachineTemporalObserver<S, N, E, ExtE, ExtN>?
  attachHost<S, N, E, ExtE, ExtN>(
    StateMachine<S, E> machine, {
    String? name,
    bool captureInitial = true,
    bool registerInRegistry = false,
    StateMachineTemporalViolationHandler? onTemporalViolation,
  }) {
    final Object host = machine;
    if (host
        is! StateMachineTemporalSpecifiable<
          dynamic,
          dynamic,
          dynamic,
          dynamic,
          dynamic
        >) {
      return null;
    }
    if (host is! StateMachineTemporalSpecifiable<S, N, E, ExtE, ExtN>) {
      throw ArgumentError(
        '${machine.runtimeType} implements StateMachineTemporalSpecifiable '
        'with channel types incompatible with <$S, $N, $E, $ExtE, $ExtN>.',
      );
    }
    final spec = host.temporalSpec;
    if (spec == null) return null;
    return attach<S, N, E, ExtE, ExtN>(
      machine,
      spec: spec,
      name: name,
      captureInitial: captureInitial,
      registerInRegistry: registerInRegistry,
      onTemporalViolation: onTemporalViolation,
    );
  }

  /// Attaches an `fp_signal` [SignalTemporalObserver] directly to [machine]'s
  /// `state.signal` timeline.
  static SignalTemporalObserver<S?> attachStateSignal<S>(
    StateMachine<S, dynamic> machine, {
    required SignalTemporalSpec<S?> spec,
    String? name,
    bool captureInitial = true,
    SignalTemporalViolationHandler? onTemporalViolation,
  }) => SignalTemporalObserver.attach<S?>(
    machine.state.signal,
    spec: spec,
    name: name ?? '${machine.runtimeType}.state',
    captureInitial: captureInitial,
    onTemporalViolation: onTemporalViolation,
  );

  /// Attaches an `fp_signal` [SignalTemporalObserver] to the derived [Signal]
  /// produced by [selector] on [machine].
  static SignalTemporalObserver<R> attachSelectorSignal<S, R>(
    StateMachine<S, dynamic> machine,
    StateSelector<S?, R> selector, {
    required SignalTemporalSpec<R> spec,
    String? name,
    bool captureInitial = true,
    SignalTemporalViolationHandler? onTemporalViolation,
  }) => SignalTemporalObserver.attach<R>(
    machine.state.selectBy<R>(selector),
    spec: spec,
    name: name ?? '${machine.runtimeType}.selector',
    captureInitial: captureInitial,
    onTemporalViolation: onTemporalViolation,
  );

  /// Underlying [TemporalMonitor] recording snapshots and coverage.
  TemporalMonitor<S, N, E, ExtE, ExtN> get monitor => _monitor;

  /// Whether [dispose] has been called on this observer.
  bool get isDisposed => _disposed;

  void _guard(void Function() action) {
    if (_disposed) return;
    try {
      action();
    } on TemporalViolation catch (violation, stackTrace) {
      final handler = _onTemporalViolation;
      if (handler != null) {
        handler(violation, stackTrace);
      } else {
        Zone.current.handleUncaughtError(violation, stackTrace);
      }
    }
  }

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {
    if (_created || _disposed) return;
    _created = true;
    if (!_captureInitial) return;
    final hasInitial = sm.state.hasValue;
    final initial = hasInitial ? sm.state.value : null;
    _guard(() => _dispatch.onCreate(initial, hasInitial));
  }

  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {
    if (_disposed) return;
    _guard(() => _dispatch.onEvent(event));
  }

  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {
    if (_disposed) return;
    _guard(() => _dispatch.onStateChange(next));
  }

  @override
  void onExternalEvent(
    StateMachine<dynamic, dynamic> sm,
    Object externalEvent,
  ) {
    if (_disposed) return;
    _guard(() => _dispatch.onExternalEvent(externalEvent));
  }

  @override
  void onExternalNotification(
    StateMachine<dynamic, dynamic> sm,
    Object externalNotification,
  ) {
    if (_disposed) return;
    _guard(() => _dispatch.onExternalNotification(externalNotification));
  }

  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {
    if (_disposed || error is TemporalViolation) return;
    _guard(() => _monitor.onFailure(error));
  }

  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {
    if (_disposed) return;
    recordDispose();
    dispose();
  }

  /// Records disposal on the monitor and evaluates `allowDispose: false`
  /// liveness obligations. Safe no-op after [dispose].
  void recordDispose() {
    if (_disposed) return;
    _guard(_monitor.onDispose);
  }

  /// Fails if any liveness obligation remains unresolved at quiescence.
  void checkQuiescence() => _monitor.checkQuiescence();

  /// Idempotently detaches from the machine and cancels monitor timers.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      _detachChannelTap?.call();
      _detachChannelTap = null;
      final machine = _machine;
      _machine = null;
      if (machine != null) {
        machine.unregisterObserver(this);
        if (_registerInRegistry &&
            identical(
              TemporalRegistry.monitorOf<
                dynamic,
                dynamic,
                dynamic,
                dynamic,
                dynamic
              >(machine),
              _monitor,
            )) {
          TemporalRegistry.detach(machine);
        }
      }
    } finally {
      _monitor.disposeMonitor();
    }
  }
}
