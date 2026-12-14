import 'dart:async';
import 'dart:collection';

import 'package:temporal_prop/temporal_prop.dart';

import '../machine/command_state_machine.dart';
import '../machine/contract.dart';
import '../mixins/contract.dart';
import '../mixins/external_channel_mixin.dart';
import '../temporal/state_machine_temporal.dart';
import '../testing/state_machine_temporal_observer.dart';
import 'event_probe.dart';

/// Equality-comparable state snapshot captured during Track A finite lift.
final class DirectMachineSnapshot<S> {
  /// Creates a [DirectMachineSnapshot].
  const DirectMachineSnapshot({
    this.state,
    required this.hasState,
    this.status = TemporalTransitionStatus.init,
    this.disposed = false,
  });

  /// Current machine state, or `null` when unset.
  final S? state;

  /// Whether the underlying `StateSource` holds a committed state value.
  final bool hasState;

  /// Current view-model transition status (defaults to `init`).
  final TemporalTransitionStatus status;

  /// Whether the machine is disposed.
  final bool disposed;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DirectMachineSnapshot<S> &&
          state == other.state &&
          hasState == other.hasState &&
          status == other.status &&
          disposed == other.disposed;

  @override
  int get hashCode => Object.hash(state, hasState, status, disposed);

  @override
  String toString() {
    final stateLabel = hasState ? '$state' : '<unset>';
    final suffix = disposed ? ', disposed=true' : '';
    return 'DirectMachineSnapshot(state=$stateLabel, status=${status.name}'
        '$suffix)';
  }
}

/// Configuration for Track A direct finite `ModelChecker` exploration.
final class DirectFiniteModelConfig<
  SM extends CommandStateMachine<S, E>,
  S,
  N,
  E,
  ExtE,
  ExtN
> {
  /// Creates a Track A direct finite model configuration.
  const DirectFiniteModelConfig({
    required this.create,
    required this.probes,
    this.spec,
    this.externalProbes = const [],
    this.canonicalizeState,
    this.checker = const ModelChecker(),
    this.fairness = const [],
    this.checkDeadlock = false,
    this.modelName,
  });

  /// Factory returning a fresh uninitialized [SM] instance.
  final SM Function() create;

  /// Finite event probes expanded into model actions.
  final List<EventProbe<SM, E>> probes;

  /// Optional external [TemporalSpec] factory overriding
  /// `StateMachineTemporalSpecifiable.temporalSpec`.
  final TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec;

  /// Optional finite external event probes expanded into model actions.
  final List<ExternalEventProbe<SM, ExtE>> externalProbes;

  /// Optional state canonicalizer reducing symmetric concrete states.
  final S Function(S state)? canonicalizeState;

  /// `ModelChecker` parameters (`maxStates`, `maxDepth`, etc.).
  final ModelChecker checker;

  /// Fairness assumptions applied to liveness checking.
  final List<FairnessConstraint> fairness;

  /// Whether zero-successor states fail with `Deadlock`.
  final bool checkDeadlock;

  /// Optional display name for the derived `TemporalModel`.
  final String? modelName;
}

/// Runs Track A direct finite state-space discovery and lifts [specOverride],
/// [config.spec], or [StateMachineTemporalSpecifiable.temporalSpec] onto the
/// discovered `TemporalModel`.
ModelCheckResult<DirectMachineSnapshot<S>> runDirectFiniteModelCheck<
  SM extends CommandStateMachine<S, E>,
  S,
  N,
  E,
  ExtE,
  ExtN
>(
  DirectFiniteModelConfig<SM, S, N, E, ExtE, ExtN> config, {
  TemporalSpec<S, N, E, ExtE, ExtN> Function()? specOverride,
}) {
  final actions = _expandFiniteActions(config.probes, config.externalProbes);
  final prevEnabled = TemporalRegistry.enabled;
  TemporalRegistry.enabled = false;
  var timerAttempted = false;
  try {
    return runZoned(
      () => _exploreAndVerify<SM, S, N, E, ExtE, ExtN>(
        config,
        actions,
        specOverride: specOverride,
        checkTimer: () {
          if (timerAttempted) {
            throw StateError(_asyncDiagnostic('Timer creation'));
          }
        },
      ),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, f) {
          timerAttempted = true;
          throw StateError(_asyncDiagnostic('Timer creation'));
        },
        createPeriodicTimer: (self, parent, zone, period, f) {
          timerAttempted = true;
          throw StateError(_asyncDiagnostic('Periodic timer creation'));
        },
      ),
    );
  } finally {
    TemporalRegistry.enabled = prevEnabled;
  }
}

ModelCheckResult<DirectMachineSnapshot<S>>
_exploreAndVerify<SM extends CommandStateMachine<S, E>, S, N, E, ExtE, ExtN>(
  DirectFiniteModelConfig<SM, S, N, E, ExtE, ExtN> config,
  List<_DirectAction<SM, S, E, ExtE>> actions, {
  TemporalSpec<S, N, E, ExtE, ExtN> Function()? specOverride,
  required void Function() checkTimer,
}) {
  final sm0 = config.create();
  late final DirectMachineSnapshot<S> initialSnapshot;
  late final TemporalSpec<S, dynamic, E, dynamic, dynamic> rawSpec;
  try {
    _syncInit(sm0);
    checkTimer();
    final spec =
        specOverride?.call() ??
        config.spec?.call() ??
        _extractHostSpec<S, E>(sm0);
    if (spec == null) {
      throw StateError(
        'DirectFiniteModelConfig requires either an explicit spec or '
        '${sm0.runtimeType} to implement StateMachineTemporalSpecifiable '
        'with a non-null temporalSpec.',
      );
    }
    rawSpec = spec;
    initialSnapshot = _snapshotOf(sm0, config.canonicalizeState);
  } finally {
    _syncDispose(sm0);
  }

  final prefixes = <DirectMachineSnapshot<S>, List<int>>{
    initialSnapshot: const [],
  };
  final edges =
      <
        DirectMachineSnapshot<S>,
        Map<String, _DirectEdge<S, N, E, ExtE, ExtN>>
      >{};
  final queue = Queue<DirectMachineSnapshot<S>>()..add(initialSnapshot);

  while (queue.isNotEmpty) {
    final current = queue.removeFirst();
    final prefix = prefixes[current]!;
    final stateEdges = edges.putIfAbsent(current, () => {});

    final probeMachine = config.create();
    final enabledIndices = <int>[];
    try {
      _replayPrefix(probeMachine, prefix, actions);
      for (var i = 0; i < actions.length; i++) {
        if (!probeMachine.isDisposing &&
            !probeMachine.isDisposed &&
            actions[i].isEnabled(probeMachine)) {
          enabledIndices.add(i);
        }
      }
    } finally {
      _syncDispose(probeMachine);
    }

    for (final actionIndex in enabledIndices) {
      final action = actions[actionIndex];
      final stepMachine = config.create();
      final recorder = _DirectStepRecorder<N, ExtN>();
      stepMachine.registerObserver(recorder);
      final removeExtTap = stepMachine is ExternalChannelMixin
          ? attachExternalNotificationTap<ExtN>(
              stepMachine
                  as ExternalChannelMixin<dynamic, ExtN, dynamic, dynamic>,
              (n) => recorder.extNotification = n,
            )
          : null;
      final removeChannelTap = attachMachineChannelTap(
        stepMachine,
        onTransition: (_) => recorder.statusChanged = true,
        onNotification: (n) {
          if (n is N) {
            recorder.notification = n;
          }
        },
      );
      late final DirectMachineSnapshot<S> nextSnapshot;
      late final ({E? event, ExtE? extEvent}) sent;
      try {
        _replayPrefix(stepMachine, prefix, actions);
        checkTimer();
        recorder.reset();
        sent = action.dispatch(stepMachine);
        checkTimer();
        if (stateMachineHasPendingWork(stepMachine)) {
          throw StateError(_asyncDiagnostic('Unsettled command work'));
        }
        nextSnapshot = _snapshotOf(stepMachine, config.canonicalizeState);
      } finally {
        removeChannelTap();
        removeExtTap?.call();
        _syncDispose(stepMachine);
      }

      stateEdges[action.name] = _DirectEdge<S, N, E, ExtE, ExtN>(
        next: nextSnapshot,
        event: sent.event,
        extEvent: sent.extEvent,
        notification: recorder.notification,
        extNotification: recorder.extNotification,
        failure: recorder.failure,
        stateChanged: recorder.stateChanged,
        statusChanged: recorder.statusChanged,
      );

      if (!prefixes.containsKey(nextSnapshot)) {
        if (prefixes.length >= config.checker.maxStates) {
          throw StateError(
            'Track A direct finite discovery exceeded '
            'maxStates=${config.checker.maxStates}. Provide '
            'canonicalizeState or use Track B (TemporalModelBinding).',
          );
        }
        prefixes[nextSnapshot] = List<int>.unmodifiable([
          ...prefix,
          actionIndex,
        ]);
        queue.add(nextSnapshot);
      }
    }
  }

  final modelActions = <ModelAction<DirectMachineSnapshot<S>>>[
    for (final action in actions)
      ModelAction<DirectMachineSnapshot<S>>(
        name: action.name,
        guard: (s) => edges[s]?.containsKey(action.name) ?? false,
        step: (s) => <DirectMachineSnapshot<S>>[edges[s]![action.name]!.next],
      ),
  ];

  final baseModel = TemporalModel<DirectMachineSnapshot<S>>(
    name: config.modelName ?? '$SM',
    initialStates: <DirectMachineSnapshot<S>>[initialSnapshot],
    actions: modelActions,
    fairness: config.fairness,
    checkDeadlock: config.checkDeadlock,
    isTerminalState: config.checkDeadlock ? (s) => s.disposed : null,
  );

  TemporalSnapshot<ST, NT, ET, ExtET, ExtNT> project<ST, NT, ET, ExtET, ExtNT>(
    DirectMachineSnapshot<S> state, {
    DirectMachineSnapshot<S>? prevState,
    String? actionName,
  }) {
    if (prevState == null || actionName == null) {
      return TemporalSnapshot<ST, NT, ET, ExtET, ExtNT>(
        stepIndex: 0,
        kind: TemporalStepKind.create,
        state: state.state as ST?,
        hasState: state.hasState,
        status: state.status,
        disposed: state.disposed,
      );
    }
    final edge = edges[prevState]?[actionName];
    if (edge == null) {
      return TemporalSnapshot<ST, NT, ET, ExtET, ExtNT>(
        stepIndex: 1,
        kind: TemporalStepKind.stateChange,
        label: actionName,
        prevState: prevState.state as ST?,
        state: state.state as ST?,
        hasState: state.hasState,
        status: state.status,
        disposed: state.disposed,
      );
    }
    final TemporalStepKind kind;
    if (edge.failure != null) {
      kind = TemporalStepKind.failure;
    } else if (edge.stateChanged && edge.event != null) {
      kind = TemporalStepKind.transition;
    } else if (edge.stateChanged) {
      kind = TemporalStepKind.stateChange;
    } else if (edge.notification != null) {
      kind = TemporalStepKind.notification;
    } else if (edge.extNotification != null) {
      kind = TemporalStepKind.externalNotification;
    } else if (edge.extEvent != null) {
      kind = TemporalStepKind.externalEvent;
    } else if (edge.event != null) {
      kind = TemporalStepKind.event;
    } else if (edge.statusChanged) {
      kind = TemporalStepKind.transitionStatus;
    } else {
      kind = TemporalStepKind.stateChange;
    }
    return TemporalSnapshot<ST, NT, ET, ExtET, ExtNT>(
      stepIndex: 1,
      kind: kind,
      label: actionName,
      prevState: prevState.state as ST?,
      state: state.state as ST?,
      hasState: state.hasState,
      event: edge.event as ET?,
      notification: edge.notification as NT?,
      status: state.status,
      externalEvent: edge.extEvent as ExtET?,
      externalNotification: edge.extNotification as ExtNT?,
      failure: edge.failure,
      disposed: state.disposed,
    );
  }

  final TemporalModel<DirectMachineSnapshot<S>> lifted;
  if (rawSpec is TemporalSpec<S, N, E, ExtE, ExtN>) {
    lifted =
        TemporalSpecBridge.lift<DirectMachineSnapshot<S>, S, N, E, ExtE, ExtN>(
          baseModel,
          rawSpec,
          project: project<S, N, E, ExtE, ExtN>,
        );
  } else {
    lifted =
        TemporalSpecBridge.lift<
          DirectMachineSnapshot<S>,
          S,
          dynamic,
          E,
          dynamic,
          dynamic
        >(
          baseModel,
          rawSpec,
          project: project<S, dynamic, E, dynamic, dynamic>,
        );
  }
  return config.checker.verify<DirectMachineSnapshot<S>>(lifted);
}

List<_DirectAction<SM, S, E, ExtE>>
_expandFiniteActions<SM extends CommandStateMachine<S, E>, S, E, ExtE>(
  List<EventProbe<SM, E>> probes,
  List<ExternalEventProbe<SM, ExtE>> externalProbes,
) {
  final actions = <_DirectAction<SM, S, E, ExtE>>[];
  final usedNames = <String>{};
  String nextName(String base, Object? value, int index, int total) {
    final preferred = total == 1 ? base : '$base($value)';
    if (usedNames.add(preferred)) return preferred;
    var candidate = '$base#$index';
    while (!usedNames.add(candidate)) {
      candidate = '${candidate}_';
    }
    return candidate;
  }

  for (final probe in probes) {
    final values = probe.values;
    if (values == null) {
      throw ArgumentError.value(
        probe.name,
        'probes',
        'DirectFiniteModelConfig supports only EventProbe.finite.',
      );
    }
    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      final name = nextName(probe.name, value, i, values.length);
      actions.add(
        _DirectAction<SM, S, E, ExtE>(
          name: name,
          isEnabled: probe.isEnabled,
          dispatch: (sm) {
            sm.add(value);
            return (event: value, extEvent: null);
          },
        ),
      );
    }
  }

  for (final probe in externalProbes) {
    final values = probe.values;
    if (values == null) {
      throw ArgumentError.value(
        probe.name,
        'externalProbes',
        'DirectFiniteModelConfig supports only ExternalEventProbe.finite.',
      );
    }
    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      final name = nextName(probe.name, value, i, values.length);
      actions.add(
        _DirectAction<SM, S, E, ExtE>(
          name: name,
          isEnabled: (sm) =>
              sm is ExternalEventSink<ExtE> && probe.isEnabled(sm),
          dispatch: (sm) {
            (sm as ExternalEventSink<ExtE>).onExternalEvent(value);
            return (event: null, extEvent: value);
          },
        ),
      );
    }
  }
  return actions;
}

void _syncInit(CommandStateMachine<dynamic, dynamic> sm) {
  final result = sm.init();
  if (result is Future<void>) {
    unawaited(result.catchError((Object _) {}));
    throw StateError(_asyncDiagnostic('Asynchronous init()'));
  }
  if (stateMachineHasPendingWork(sm)) {
    throw StateError(_asyncDiagnostic('Pending work in init()'));
  }
}

void _syncDispose(CommandStateMachine<dynamic, dynamic> sm) {
  final result = sm.dispose();
  if (result is Future<void>) {
    unawaited(result.catchError((Object _) {}));
  }
}

void _replayPrefix<SM extends CommandStateMachine<S, E>, S, E, ExtE>(
  SM sm,
  List<int> prefix,
  List<_DirectAction<SM, S, E, ExtE>> actions,
) {
  _syncInit(sm);
  for (final idx in prefix) {
    actions[idx].dispatch(sm);
    if (stateMachineHasPendingWork(sm)) {
      throw StateError(_asyncDiagnostic('Unsettled command work'));
    }
  }
}

DirectMachineSnapshot<S> _snapshotOf<S>(
  CommandStateMachine<S, dynamic> sm,
  S Function(S state)? canonicalize,
) {
  final hasState = sm.state.hasValue;
  final raw = hasState ? sm.state.value : null;
  final state = hasState && raw != null && canonicalize != null
      ? canonicalize(raw)
      : raw;
  return DirectMachineSnapshot<S>(
    state: state,
    hasState: hasState,
    status: parseMachineTransitionStatus(sm.machineStatusTag),
    disposed: sm.isDisposed,
  );
}

TemporalSpec<S, dynamic, E, dynamic, dynamic>? _extractHostSpec<S, E>(
  CommandStateMachine<S, E> machine,
) {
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
  final resolved = host.temporalSpec;
  if (resolved is TemporalSpec<S, dynamic, E, dynamic, dynamic>) {
    return resolved;
  }
  return null;
}

String _asyncDiagnostic(String detail) =>
    '$detail detected during Track A DirectFiniteModelConfig exploration. '
    'Track A requires synchronous finite state machines; use Track B '
    '(TemporalModelBinding) for async or timer-backed machines.';

final class _DirectAction<SM, S, E, ExtE> {
  const _DirectAction({
    required this.name,
    required this.isEnabled,
    required this.dispatch,
  });

  final String name;
  final bool Function(SM sm) isEnabled;
  final ({E? event, ExtE? extEvent}) Function(SM sm) dispatch;
}

final class _DirectEdge<S, N, E, ExtE, ExtN> {
  const _DirectEdge({
    required this.next,
    this.event,
    this.extEvent,
    this.notification,
    this.extNotification,
    this.failure,
    this.stateChanged = false,
    this.statusChanged = false,
  });

  final DirectMachineSnapshot<S> next;
  final E? event;
  final ExtE? extEvent;
  final N? notification;
  final ExtN? extNotification;
  final Object? failure;
  final bool stateChanged;
  final bool statusChanged;
}

final class _DirectStepRecorder<N, ExtN> implements StateMachineObserver {
  bool stateChanged = false;
  bool statusChanged = false;
  N? notification;
  ExtN? extNotification;
  Object? failure;

  void reset() {
    stateChanged = false;
    statusChanged = false;
    notification = null;
    extNotification = null;
    failure = null;
  }

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}

  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}

  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {
    stateChanged = true;
  }

  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {
    failure = error;
  }

  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
}
