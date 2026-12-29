import 'dart:async';

import 'package:dangular_state_machine/contract.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:fp_listenable/testing.dart';
import 'package:temporal_prop_core/runtime.dart';

import '../temporal/view_model_temporal.dart';
import '../view_model/contract.dart';

/// Violation handler invoked when [ViewModelTemporalObserver] catches a
/// [TemporalViolation] outside a capturing [TemporalTestZone].
typedef ViewModelTemporalViolationHandler =
    void Function(TemporalViolation violation, StackTrace stackTrace);

final class _VmReifiedDispatch {
  const _VmReifiedDispatch({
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
// ViewModel reference after observer.dispose() clears _viewModel.
_VmReifiedDispatch _buildVmDispatch<S1, N1, E1, ExtE1, ExtN1>(
  TemporalMonitor<S1, N1, E1, ExtE1, ExtN1> monitor,
) => _VmReifiedDispatch(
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
/// [ViewModel] (including [CommandViewModel] and [FakeViewModel]) over 6+2
/// channels.
final class ViewModelTemporalObserver<S, N, E, ExtE, ExtN>
    implements ViewModelObserver, ExternalChannelObserver {
  ViewModelTemporalObserver._(
    this._viewModel,
    this._monitor,
    this._dispatch,
    this._captureInitial,
    this._registerInRegistry,
    this._onTemporalViolation,
  );

  ViewModel<S, N, E>? _viewModel;
  final TemporalMonitor<S, N, E, ExtE, ExtN> _monitor;
  final _VmReifiedDispatch _dispatch;
  final bool _captureInitial;
  final bool _registerInRegistry;
  final ViewModelTemporalViolationHandler? _onTemporalViolation;
  bool _created = false;
  bool _disposed = false;

  /// Attaches a [TemporalMonitor] built from [spec] to [viewModel].
  static ViewModelTemporalObserver<S, N, E, ExtE, ExtN>
  attach<S, N, E, ExtE, ExtN>(
    ViewModel<S, N, E> viewModel, {
    required TemporalSpec<S, N, E, ExtE, ExtN> spec,
    String? name,
    bool captureInitial = true,
    bool registerInRegistry = false,
    ViewModelTemporalViolationHandler? onTemporalViolation,
  }) {
    final resolvedName =
        name ?? spec.debugLabel ?? viewModel.runtimeType.toString();
    return spec.withReifiedTypes<
      ViewModelTemporalObserver<S, N, E, ExtE, ExtN>
    >(<S1, N1, E1, ExtE1, ExtN1>(reifiedSpec) {
      late final TemporalMonitor<S1, N1, E1, ExtE1, ExtN1> reifiedMonitor;
      if (viewModel.isDisposing || viewModel.isDisposed) {
        reifiedMonitor = reifiedSpec.createMonitor(name: resolvedName)
          ..disposeMonitor();
        final dispatch = _buildVmDispatch<S1, N1, E1, ExtE1, ExtN1>(
          reifiedMonitor,
        );
        return ViewModelTemporalObserver<S, N, E, ExtE, ExtN>._(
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
          viewModel,
          build: () {
            reifiedMonitor = reifiedSpec.createMonitor(name: resolvedName);
            return reifiedMonitor;
          },
        );
      } else {
        reifiedMonitor = reifiedSpec.createMonitor(name: resolvedName);
      }

      final dispatch = _buildVmDispatch<S1, N1, E1, ExtE1, ExtN1>(
        reifiedMonitor,
      );

      final observer = ViewModelTemporalObserver<S, N, E, ExtE, ExtN>._(
        viewModel,
        reifiedMonitor as TemporalMonitor<S, N, E, ExtE, ExtN>,
        dispatch,
        captureInitial,
        registerInRegistry,
        onTemporalViolation,
      );
      try {
        viewModel.registerObserver(observer);
        if (!observer._created) {
          observer.onCreate(viewModel);
        }
      } catch (_) {
        observer.dispose();
        rethrow;
      }
      return observer;
    });
  }

  /// Attaches an observer when [viewModel] implements
  /// [StateMachineTemporalSpecifiable] with a non-null
  /// [StateMachineTemporalSpecifiable.temporalSpec], or returns `null`
  /// otherwise.
  ///
  /// Throws [ArgumentError] if [viewModel] implements
  /// [StateMachineTemporalSpecifiable] with incompatible channel type
  /// arguments for `<S, N, E, ExtE, ExtN>`.
  static ViewModelTemporalObserver<S, N, E, ExtE, ExtN>?
  attachHost<S, N, E, ExtE, ExtN>(
    ViewModel<S, N, E> viewModel, {
    String? name,
    bool captureInitial = true,
    bool registerInRegistry = false,
    ViewModelTemporalViolationHandler? onTemporalViolation,
  }) {
    final Object host = viewModel;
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
        '${viewModel.runtimeType} implements StateMachineTemporalSpecifiable '
        'with channel types incompatible with <$S, $N, $E, $ExtE, $ExtN>.',
      );
    }
    final spec = host.temporalSpec;
    if (spec == null) return null;
    return attach<S, N, E, ExtE, ExtN>(
      viewModel,
      spec: spec,
      name: name,
      captureInitial: captureInitial,
      registerInRegistry: registerInRegistry,
      onTemporalViolation: onTemporalViolation,
    );
  }

  /// Attaches an `fp_listenable` [ListenableTemporalObserver] directly to
  /// [viewModel]'s `state.listenable` timeline.
  static ListenableTemporalObserver<S?> attachStateListenable<S>(
    ViewModel<S, dynamic, dynamic> viewModel, {
    required SignalTemporalSpec<S?> spec,
    String? name,
    bool captureInitial = true,
    SignalTemporalViolationHandler? onTemporalViolation,
  }) => ListenableTemporalObserver.attach<S?>(
    viewModel.state.listenable,
    spec: spec,
    name: name ?? '${viewModel.runtimeType}.state',
    captureInitial: captureInitial,
    onTemporalViolation: onTemporalViolation,
  );

  /// Attaches an `fp_listenable` [ListenableTemporalObserver] to
  /// [viewModel]'s seeded `transition.listenable` timeline.
  static ListenableTemporalObserver<TransitionStatus>
  attachTransitionListenable(
    ViewModel<dynamic, dynamic, dynamic> viewModel, {
    required SignalTemporalSpec<TransitionStatus> spec,
    String? name,
    bool captureInitial = true,
    SignalTemporalViolationHandler? onTemporalViolation,
  }) => ListenableTemporalObserver.attach<TransitionStatus>(
    viewModel.transition.listenable,
    spec: spec,
    name: name ?? '${viewModel.runtimeType}.transition',
    captureInitial: captureInitial,
    onTemporalViolation: onTemporalViolation,
  );

  /// Attaches an `fp_listenable` [ListenableTemporalObserver] to the derived
  /// listenable selected by [selector] on [viewModel].
  static ListenableTemporalObserver<R> attachSelectorListenable<S, R>(
    ViewModel<S, dynamic, dynamic> viewModel,
    StateSelector<S?, R> selector, {
    required SignalTemporalSpec<R> spec,
    String? name,
    bool captureInitial = true,
    SignalTemporalViolationHandler? onTemporalViolation,
  }) => ListenableTemporalObserver.attach<R>(
    viewModel.state.selectListenable<R>(selector),
    spec: spec,
    name: name ?? '${viewModel.runtimeType}.selector',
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
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) {
    if (_disposed) return;
    _guard(
      () => _monitor.onTransitionStatus(status.toTemporalTransitionStatus()),
    );
  }

  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) {
    if (_disposed) return;
    _guard(() => _dispatch.onNotification(notification));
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

  /// Idempotently detaches from the view model and cancels monitor timers.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      final viewModel = _viewModel;
      _viewModel = null;
      if (viewModel != null) {
        viewModel.unregisterObserver(this);
        if (_registerInRegistry &&
            identical(
              TemporalRegistry.monitorOf<
                dynamic,
                dynamic,
                dynamic,
                dynamic,
                dynamic
              >(viewModel),
              _monitor,
            )) {
          TemporalRegistry.detach(viewModel);
        }
      }
    } finally {
      _monitor.disposeMonitor();
    }
  }
}
