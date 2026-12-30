import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:temporal_prop/temporal_prop.dart' show runTemporalGenerator;
import 'package:test/test.dart';

import '../support/verification.dart';

final class _AtomicEvent with CompletableEventMixin {
  _AtomicEvent(this.tag);
  final String tag;
}

final class _ExtraCmdEvent {
  const _ExtraCmdEvent();
}

final class _ExtraDelegatedEvent {
  const _ExtraDelegatedEvent();
}

final class _ExtraPlanEvent {
  const _ExtraPlanEvent();
}

final class _DummyCap {
  const _DummyCap(this.value);
  final int value;
}

final class _NoopExtraCmd extends Command<int, _ExtraCmdEvent> {
  @override
  Type get eventType => _ExtraCmdEvent;

  @override
  void execute(CommandContext<int, _ExtraCmdEvent> context) {}
}

final class _NoopDelegatedCmd extends Command<int, _ExtraDelegatedEvent> {
  @override
  Type get eventType => _ExtraDelegatedEvent;

  @override
  void execute(CommandContext<int, _ExtraDelegatedEvent> context) {}
}

final class _StreamFeedEvent {
  const _StreamFeedEvent();
}

final class _StreamFeedCmd extends Command<int, _StreamFeedEvent> {
  _StreamFeedCmd(this.stream);
  final Stream<int> stream;

  @override
  Type get eventType => _StreamFeedEvent;

  @override
  Future<void> execute(CommandContext<int, _StreamFeedEvent> context) async {
    await context.emit.onEach<int>(
      stream,
      onData: context.emit.call,
      onError: (_, _) {},
    );
  }
}

final class _StreamMachine extends CommandStateMachine<int, Object> {
  _StreamMachine(Stream<int> stream) : super(initialState: 0) {
    on(_StreamFeedCmd(stream), dispatch: DispatchPolicy.cancelGroups([group]));
  }

  final group = CancelGroup('stream_group');
}

final class _WrappedAtomicEvent implements DelegatableEvent<_AtomicEvent> {
  _WrappedAtomicEvent(this.event);
  @override
  final _AtomicEvent event;
}

final class _AtomicCmd extends Command<int, _AtomicEvent> {
  _AtomicCmd(this.fuzz);
  final AsyncFuzzController fuzz;

  @override
  Type get eventType => _AtomicEvent;

  @override
  Future<void> execute(CommandContext<int, _AtomicEvent> context) async {
    final task = fuzz.schedule<void>('atomic:${context.event.tag}', () {});
    final race = Completer<void>();
    final detach = context.cancelToken.addListener(() {
      if (!race.isCompleted) race.complete();
    });
    unawaited(
      task.then(
        (_) {
          if (!race.isCompleted) race.complete();
        },
        onError: (Object error, StackTrace stack) {
          if (!race.isCompleted) race.completeError(error, stack);
        },
      ),
    );
    try {
      await race.future;
    } finally {
      detach();
    }
    if (!context.cancelToken.isCancelled) {
      context.emit(context.currentState + 1);
    }
  }
}

final _doubledSelector = StateSelector<int?, int>(
  (source) => source.map((value) => (value ?? 0) * 2),
);

final _tripledSeededSelector = StateSelector<int, int>(
  (source) => source.map((value) => value * 3),
);

final class _AtomicMachine extends CommandStateMachine<int, Object>
    with
        ExternalChannelMixin<int, int, int, Object>,
        PeriodicEventMixin<int, Object>,
        ShadowStateMixin<int, int, Object> {
  _AtomicMachine(this.fuzz) : super(initialState: 0) {
    on(_AtomicCmd(fuzz), dispatch: DispatchPolicy.cancelGroups([group]));
  }

  final AsyncFuzzController fuzz;
  final group = CancelGroup('atomic_group');
  int externalSeen = 0;
  int periodicCount = 0;

  @override
  Duration get periodicInterval => const Duration(seconds: 30);

  @override
  Object periodicEvent() => _AtomicEvent('periodic_${periodicCount++}');

  @override
  void handleExternalEvent(int event) {
    externalSeen += event;
    emitExternalNotification(externalSeen);
  }
}

final class _RecordingObserver extends StateMachineObserver {
  int changes = 0;

  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {
    changes++;
  }
}

final class _AtomicSmHarness {
  _AtomicSmHarness(this.fuzz) {
    machine = _AtomicMachine(fuzz);
    sub = machine.state.stream.listen(seenStates.add);
    cancelSignal = MutableSignal<bool>(false);
    derivedToken = cancelTokenWhen(cancelSignal);
    tokenSignal = derivedToken.asSignal();
    overrideSignal = MutableSignal<int>(100);
    valueSignal = MutableSignal<int>(0);
    seededEmitter = SeededStateEmitter<int>(initialState: 1);
    seededOverride = MutableSignal<int>(42);
    temporalObserver =
        StateMachineTemporalObserver.attach<int, Never, Object, int, int>(
          machine,
          spec: TemporalSpec.invariant(
            'non-negative',
            holds: (s) => !s.hasState || s.state! >= 0,
          ),
        );
  }

  final AsyncFuzzController fuzz;
  late final _AtomicMachine machine;
  StreamSubscription<int>? sub;
  late final MutableSignal<bool> cancelSignal;
  late final CancelToken derivedToken;
  late final Signal<bool> tokenSignal;
  late final MutableSignal<int> overrideSignal;
  late final MutableSignal<int> valueSignal;
  late final SeededStateEmitter<int> seededEmitter;
  late final MutableSignal<int> seededOverride;
  late final StateMachineTemporalObserver<int, Never, Object, int, int>
  temporalObserver;
  final subscriptions = <StreamSubscription<dynamic>>[];
  final observers = <StateMachineObserver>[];
  final coordObservers = <CoordinationTemporalObserver>[];
  final stateDetaches = <VoidCallback>[];
  final signalListeners = <SignalListener>[];
  final tokenListeners = <SignalListener>[];
  final seenStates = <int>[];
  final extNotices = <int>[];
  final pending = <Future<Object?>>[];
  final sources = <CancelSource>[];
  int nextId = 0;
  int expectedErrors = 0;
  int shadowReads = 0;
  int signalChanges = 0;
  int tokenChanges = 0;
  int capReads = 0;
  int quiescenceChecks = 0;
  bool selectorOverridden = false;
  bool selectorRead = false;
  bool seededOverridden = false;
  bool boolDisposerRegistered = false;
  bool extraCmdRegistered = false;
  bool delegatedCmdRegistered = false;
  bool planCmdRegistered = false;
  bool temporalDisposed = false;
  bool armed = false;

  CancelSource? activeSource() {
    for (final source in sources) {
      if (!source.token.isCancelled) return source;
    }
    return null;
  }

  Future<void> dispose() async {
    machine.stopPeriodicEvent();
    for (final detach in stateDetaches) {
      detach();
    }
    stateDetaches.clear();
    if (selectorRead) {
      final selected = machine.state.selectBy(_doubledSelector);
      for (final listener in signalListeners) {
        selected.removeListener(listener);
      }
    }
    signalListeners.clear();
    for (final listener in tokenListeners) {
      tokenSignal.removeListener(listener);
    }
    tokenListeners.clear();
    for (final source in sources) {
      if (!source.token.isCancelled) {
        source.cancel(const ExternalCancelReason('harness_dispose'));
      }
      source.dispose();
    }
    sources.clear();
    await Future<void>.sync(machine.dispose);
    await sub?.cancel();
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    subscriptions.clear();
    overrideSignal.dispose();
    valueSignal.dispose();
    cancelSignal.dispose();
    seededEmitter.close();
    seededOverride.dispose();
    if (!temporalDisposed) {
      temporalDisposed = true;
      temporalObserver.dispose();
    }
    for (final observer in coordObservers) {
      observer.dispose();
    }
    coordObservers.clear();
  }
}

enum _SupPhase { a, b, c }

final class _SupChild extends CommandStateMachine<int, Object> {
  _SupChild(this.id, {super.parentCancelToken}) : super(initialState: id) {
    on(_SupNoopCmd(), dispatch: DispatchPolicy.cancelGroups([group]));
  }
  final int id;
  final group = CancelGroup('sup_child');
}

final class _SupNoopCmd extends Command<int, _AtomicEvent> {
  @override
  Type get eventType => _AtomicEvent;

  @override
  void execute(CommandContext<int, _AtomicEvent> context) {
    context.emit(context.currentState + 1);
  }
}

final class _AtomicSupHarness {
  _AtomicSupHarness(this.fuzz) {
    plan = SupervisorPlan<_SupPhase>(
      initial: _SupPhase.a,
      transitions: {
        _SupPhase.a: {_SupPhase.b},
        _SupPhase.b: {_SupPhase.c, _SupPhase.a},
        _SupPhase.c: {_SupPhase.a},
      },
    );
    source = StateMachinePlanKeySource<_SupPhase>(plan: plan);
    supervisor = StateMachineSupervisor<_SupPhase, int, Object>.fromSignal(
      keySignal: source.keySignal,
      plan: plan,
      create: (key, token) =>
          _SupChild(key.index + 1, parentCancelToken: token),
    );
  }

  final AsyncFuzzController fuzz;
  late final SupervisorPlan<_SupPhase> plan;
  late final StateMachinePlanKeySource<_SupPhase> source;
  late final StateMachineSupervisor<_SupPhase, int, Object> supervisor;
  final observers = <StateMachineObserver>[];
  final planSources = <CancelSource>[];
  final pending = <Future<Object?>>[];
  int nextId = 0;
  int errorCount = 0;
  int rejectedTransitions = 0;
  int acceptedTransitions = 0;

  Future<void> dispose() async {
    await Future.wait(pending);
    for (final source in planSources) {
      if (!source.token.isCancelled) {
        source.cancel(const ExternalCancelReason('sup_harness_dispose'));
      }
      source.dispose();
    }
    planSources.clear();
    await Future<void>.sync(supervisor.dispose);
    source.dispose();
  }
}

final class _FuzzHarness {
  _FuzzHarness(this.fuzz) {
    streamController = StreamController<int>.broadcast(sync: true);
    streamMachine = _StreamMachine(streamController.stream);
  }

  final AsyncFuzzController fuzz;
  late final StreamController<int> streamController;
  late final _StreamMachine streamMachine;
  final pending = <Future<void>>[];
  int nextId = 0;
  int nextStreamValue = 1;
  int succeeded = 0;
  int failed = 0;
  int flushes = 0;
  int yields = 0;
  int streamErrors = 0;
  Duration elapsed = Duration.zero;
  bool armed = false;
  final completedLabels = <String>[];

  void scheduleTask(String prefix) {
    final label = '$prefix:${nextId++}';
    final future = fuzz.schedule<void>(
      label,
      () => succeeded++,
      onError: () {
        failed++;
        return StateError('fuzz_fail:$label');
      },
    );
    pending.add(
      future.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  Future<void> flush(int rounds) async {
    flushes += rounds;
    for (var i = 0; i < rounds; i++) {
      await Future<void>.value();
    }
  }

  Future<void> dispose() async {
    await fuzz.drainAll();
    await Future.wait(pending);
    await Future<void>.sync(streamMachine.dispose);
    if (!streamController.isClosed) {
      await streamController.close();
    }
  }
}

void main() {
  test('StateMachinePbtActions cover every atomic builder including dynamic '
      'listeners, observers, mixins, selectors, disposers, and closed '
      'boundary calls', () async {
    final actions = <PbtAction<_AtomicSmHarness>>[
      StateMachinePbtActions.init<_AtomicSmHarness, int, Object>(
        weight: 4,
        classification: 'init',
        machineOf: (h) => h.machine,
      ),
      StateMachinePbtActions.init<_AtomicSmHarness, int, Object>(
        name: 'init_repeat_allowed',
        weight: 1,
        allowAlreadyInitialized: true,
        allowClosed: true,
        machineOf: (h) => h.machine,
        onError: (h, _, _) => h.expectedErrors++,
      ),
      StateMachinePbtActions.overrideSelector<_AtomicSmHarness, int, int>(
        name: 'override_selector',
        weight: 2,
        classification: 'override_selector',
        targetOf: (h) => h.machine,
        guard: (h) => !h.selectorOverridden && !h.selectorRead,
        selectorOf: (_, _) => _doubledSelector,
        replacementOf: (h, _) => h.overrideSignal,
        apply: (h, selector, replacement) {
          h.machine.overrideSelector(selector, replacement);
          h.selectorOverridden = true;
        },
        onError: (h, _, _) => h.expectedErrors++,
      ),
      StateMachinePbtActions.overrideSelectorSeeded<_AtomicSmHarness, int, int>(
        name: 'override_selector_seeded',
        weight: 2,
        guard: (h) => !h.seededOverridden,
        selectorOf: (_, _) => _tripledSeededSelector,
        replacementOf: (h, _) => h.seededOverride,
        apply: (h, selector, replacement) {
          h.seededEmitter.overrideSelectorSeeded(selector, replacement);
          h.seededOverridden = true;
        },
        onError: (h, _, _) => h.expectedErrors++,
      ),
      StateMachinePbtActions.registerCommand<
        _AtomicSmHarness,
        int,
        Object,
        _ExtraCmdEvent
      >(
        name: 'register_extra_command',
        weight: 2,
        machineOf: (h) => h.machine,
        guard: (h) => !h.extraCmdRegistered,
        buildCommand: (_, _) => _NoopExtraCmd(),
        onAfter: (h, _) => h.extraCmdRegistered = true,
      ),
      StateMachinePbtActions.registerDelegatedCommand<
        _AtomicSmHarness,
        int,
        Object
      >(
        name: 'register_extra_delegated',
        weight: 2,
        machineOf: (h) => h.machine,
        guard: (h) => !h.delegatedCmdRegistered,
        buildCommand: (_, _) => _NoopDelegatedCmd(),
        onAfter: (h, _) => h.delegatedCmdRegistered = true,
      ),
      StateMachinePbtActions.registerPlanCommand<
        _AtomicSmHarness,
        int,
        Object,
        _ExtraPlanEvent
      >(
        name: 'register_extra_plan',
        weight: 2,
        machineOf: (h) => h.machine,
        guard: (h) => !h.planCmdRegistered,
        buildPlanFactory: (_, _) =>
            (_) => const CommandPlan<int, Object>.empty(),
        onAfter: (h) => h.planCmdRegistered = true,
      ),
      StateMachinePbtActions.registerCapability<
        _AtomicSmHarness,
        int,
        Object,
        _DummyCap
      >(
        name: 'register_capability',
        weight: 2,
        machineOf: (h) => h.machine,
        buildCapability: (_, ctx) => _DummyCap(ctx.rng.nextInt(100)),
      ),
      StateMachinePbtActions.readCapability<
        _AtomicSmHarness,
        int,
        Object,
        _DummyCap
      >(
        name: 'read_capability',
        weight: 2,
        machineOf: (h) => h.machine,
        onRead: (h, _) => h.capReads++,
      ),
      StateMachinePbtActions.reportError<_AtomicSmHarness, int, Object>(
        name: 'report_error',
        weight: 2,
        allowClosed: true,
        machineOf: (h) => h.machine,
      ),
      StateMachinePbtActions.checkTemporalQuiescence<_AtomicSmHarness>(
        name: 'check_quiescence',
        weight: 1,
        guard: (h) => !h.temporalDisposed,
        check: (h) {
          h.quiescenceChecks++;
          h.temporalObserver.checkQuiescence();
        },
      ),
      StateMachinePbtActions.disposeTemporalObserver<_AtomicSmHarness>(
        name: 'dispose_temporal_observer',
        weight: 1,
        guard: (h) => !h.temporalDisposed,
        disposeObserver: (h, _) {
          h.temporalDisposed = true;
          h.temporalObserver.dispose();
        },
      ),
      StateMachinePbtActions.attachCoordinationObserver<
        _AtomicSmHarness,
        int,
        Object
      >(
        name: 'attach_coordination_observer',
        weight: 1,
        machineOf: (h) => h.machine,
        onAttached: (h, observer) => h.coordObservers.add(observer),
      ),
      StateMachinePbtActions.disposeCoordinationObserver<_AtomicSmHarness>(
        name: 'dispose_coordination_observer',
        weight: 1,
        guard: (h) => h.coordObservers.isNotEmpty,
        selectObserver: (h, _) =>
            h.coordObservers.isEmpty ? null : h.coordObservers.removeLast(),
      ),
      StateMachinePbtActions.disposeCancelSource<_AtomicSmHarness>(
        name: 'dispose_cancel_source',
        weight: 2,
        guard: (h) => h.sources.isNotEmpty,
        selectSource: (h, _) =>
            h.sources.isEmpty ? null : h.sources.removeLast(),
      ),
      StateMachinePbtActions.registerDisposer<_AtomicSmHarness, int, Object>(
        name: 'register_bool_failing_disposer',
        weight: 2,
        classification: 'register_disposer',
        machineOf: (h) => h.machine,
        guard: (h) => !h.boolDisposerRegistered,
        buildDisposer: (_, _) =>
            () => Future<bool>.error(StateError('non_void_disposer_failure')),
        onAfter: (h) => h.boolDisposerRegistered = true,
      ),
      StateMachinePbtActions.dispatch<_AtomicSmHarness, int, Object>(
        name: 'dispatch_event',
        weight: 3,
        classification: 'dispatch',
        machineOf: (h) => h.machine,
        buildEvent: (h, _) => _AtomicEvent('e${h.nextId++}'),
        onPending: (h, _, future) => h.pending.add(future),
      ),
      StateMachinePbtActions.dispatchWithCancel<_AtomicSmHarness, int, Object>(
        name: 'dispatch_with_cancel',
        weight: 2,
        classification: 'dispatch_with_cancel',
        machineOf: (h) => h.machine,
        createCancelSource: (h, _) {
          final source = CancelSource();
          h.sources.add(source);
          return source;
        },
        preCancel: (_, _) => true,
        buildEvent: (h, _, _) => _AtomicEvent('ec${h.nextId++}'),
        onPending: (h, _, future, _) => h.pending.add(future),
      ),
      StateMachinePbtActions.dispatch<_AtomicSmHarness, int, Object>(
        name: 'dispatch_uninit_or_closed',
        weight: 1,
        allowUninitialized: true,
        allowClosed: true,
        useCompletable: false,
        machineOf: (h) => h.machine,
        buildEvent: (h, _) => _AtomicEvent('boundary${h.nextId++}'),
        onError: (h, _, _, _) => h.expectedErrors++,
      ),
      StateMachinePbtActions.burstDispatch<_AtomicSmHarness, int, Object>(
        name: 'burst_dispatch',
        weight: 2,
        classification: 'burst',
        machineOf: (h) => h.machine,
        buildEvents: (h, _) => [
          _AtomicEvent('b${h.nextId++}'),
          _AtomicEvent('b${h.nextId++}'),
        ],
        onPending: (h, _, future) => h.pending.add(future),
        onError: (h, _, _, _) => h.expectedErrors++,
      ),
      StateMachinePbtActions.runSignalBatch<_AtomicSmHarness>(
        name: 'run_signal_batch',
        weight: 2,
        classification: 'signal_batch',
        guard: (h) =>
            h.machine.isInitialized &&
            !h.machine.isDisposing &&
            !h.machine.isDisposed,
        body: (h, _) {
          h.machine.add(_AtomicEvent('sb${h.nextId++}'));
          h.valueSignal.value = h.valueSignal.value + 1;
        },
        onError: (h, _, _) => h.expectedErrors++,
      ),
      StateMachinePbtActions.runPlan<_AtomicSmHarness, int, Object>(
        name: 'run_plan',
        weight: 3,
        classification: 'plan',
        machineOf: (h) => h.machine,
        createCancelSource: (h, _) {
          final source = CancelSource();
          h.sources.add(source);
          return source;
        },
        buildPlan: (h, _) =>
            CommandPlan<int, Object>.dispatch(_AtomicEvent('p${h.nextId++}')),
        onStarted: (h, future, _) => h.pending.add(future),
        onError: (h, _, _) => h.expectedErrors++,
      ),
      StateMachinePbtActions.cancelGroup<_AtomicSmHarness, int, Object>(
        weight: 2,
        classification: 'cancel_group',
        machineOf: (h) => h.machine,
        groupOf: (h, _) => h.machine.group,
      ),
      StateMachinePbtActions.cancelToken<_AtomicSmHarness>(
        weight: 2,
        classification: 'cancel_token',
        guard: (h) => h.activeSource() != null,
        selectSource: (h, _) => h.activeSource(),
      ),
      StateMachinePbtActions.registerObserver<_AtomicSmHarness>(
        name: 'register_observer',
        weight: 2,
        classification: 'observer',
        targetOf: (h) => h.machine,
        createObserver: (_, _) => _RecordingObserver(),
        onRegistered: (h, observer) => h.observers.add(observer),
      ),
      StateMachinePbtActions.registerThrowingObserver<_AtomicSmHarness>(
        name: 'register_throwing_observer',
        weight: 2,
        classification: 'throwing_observer',
        targetOf: (h) => h.machine,
        throwOnChange: true,
        oneShot: true,
        onRegistered: (h, observer) => h.observers.add(observer),
      ),
      StateMachinePbtActions.registerThrowingCommandObserver<_AtomicSmHarness>(
        name: 'register_throwing_command_observer',
        weight: 2,
        classification: 'throwing_command_observer',
        targetOf: (h) => h.machine,
        throwOnComplete: true,
        oneShot: true,
        onRegistered: (h, observer) => h.observers.add(observer),
      ),
      StateMachinePbtActions.unregisterObserver<_AtomicSmHarness>(
        name: 'unregister_observer',
        weight: 2,
        targetOf: (h) => h.machine,
        guard: (h) => h.observers.isNotEmpty,
        selectObserver: (h, _) =>
            h.observers.isEmpty ? null : h.observers.removeLast(),
      ),
      StateMachinePbtActions.attachStateListener<_AtomicSmHarness, int>(
        name: 'attach_state_listener',
        weight: 2,
        sourceOf: (h) => h.machine.state,
        onState: (h, state) => h.seenStates.add(state),
        onAttached: (h, detach) => h.stateDetaches.add(detach),
      ),
      StateMachinePbtActions.attachThrowingStateListener<_AtomicSmHarness, int>(
        name: 'attach_throwing_state_listener',
        weight: 2,
        sourceOf: (h) => h.machine.state,
        oneShot: true,
        onAttached: (h, detach) => h.stateDetaches.add(detach),
      ),
      StateMachinePbtActions.detachStateListener<_AtomicSmHarness>(
        name: 'detach_state_listener',
        weight: 2,
        guard: (h) => h.stateDetaches.isNotEmpty,
        selectDetach: (h, _) =>
            h.stateDetaches.isEmpty ? null : h.stateDetaches.removeLast(),
      ),
      StateMachinePbtActions.subscribeStream<_AtomicSmHarness, int>(
        name: 'subscribe_ext_stream',
        weight: 2,
        streamOf: (h) => h.machine.externalNotifications,
        guard: (h) => !h.machine.isDisposing && !h.machine.isDisposed,
        onData: (h, value) => h.extNotices.add(value),
        onSubscribed: (h, subscription) => h.subscriptions.add(subscription),
      ),
      StateMachinePbtActions.attachSignalListener<_AtomicSmHarness, int>(
        name: 'attach_select_signal_listener',
        weight: 2,
        signalOf: (h) {
          h.selectorRead = true;
          return h.machine.state.selectBy(_doubledSelector);
        },
        onChanged: (h) => h.signalChanges++,
        onAttached: (h, listener) => h.signalListeners.add(listener),
      ),
      StateMachinePbtActions.detachSignalListener<_AtomicSmHarness, int>(
        name: 'detach_select_signal_listener',
        weight: 2,
        guard: (h) => h.selectorRead && h.signalListeners.isNotEmpty,
        signalOf: (h) => h.machine.state.selectBy(_doubledSelector),
        selectListener: (h, _) =>
            h.signalListeners.isEmpty ? null : h.signalListeners.removeLast(),
      ),
      StateMachinePbtActions.attachSignalListener<_AtomicSmHarness, bool>(
        name: 'attach_token_signal_listener',
        weight: 2,
        signalOf: (h) => h.tokenSignal,
        onChanged: (h) => h.tokenChanges++,
        onAttached: (h, listener) => h.tokenListeners.add(listener),
      ),
      StateMachinePbtActions.detachSignalListener<_AtomicSmHarness, bool>(
        name: 'detach_token_signal_listener',
        weight: 2,
        guard: (h) => h.tokenListeners.isNotEmpty,
        signalOf: (h) => h.tokenSignal,
        selectListener: (h, _) =>
            h.tokenListeners.isEmpty ? null : h.tokenListeners.removeLast(),
      ),
      StateMachinePbtActions.externalEvent<_AtomicSmHarness, int>(
        name: 'ext_event',
        weight: 2,
        classification: 'ext',
        sinkOf: (h) => h.machine,
        buildEvent: (_, ctx) => ctx.rng.nextInt(5) + 1,
      ),
      StateMachinePbtActions.emitExternalNotification<_AtomicSmHarness, int>(
        name: 'emit_ext_notice',
        weight: 2,
        classification: 'ext_out',
        emitterOf: (h) => h.machine,
        buildNotification: (_, ctx) => ctx.rng.nextInt(10),
      ),
      StateMachinePbtActions.startPeriodicEvent<_AtomicSmHarness>(
        name: 'start_periodic',
        weight: 2,
        targetOf: (h) => h.machine,
        intervalOf: (_, _) => const Duration(seconds: 30),
      ),
      StateMachinePbtActions.stopPeriodicEvent<_AtomicSmHarness>(
        name: 'stop_periodic',
        weight: 2,
        targetOf: (h) => h.machine,
      ),
      StateMachinePbtActions.readShadowState<_AtomicSmHarness, int>(
        name: 'read_shadow',
        weight: 2,
        targetOf: (h) => h.machine,
        onRead: (h, _) => h.shadowReads++,
        onError: (h, _, _) => h.expectedErrors++,
      ),
      StateMachinePbtActions.writeShadowState<_AtomicSmHarness, int>(
        name: 'write_shadow',
        weight: 2,
        targetOf: (h) => h.machine,
        buildValue: (_, ctx) => ctx.rng.nextInt(100),
      ),
      StateMachinePbtActions.mutateSignal<_AtomicSmHarness, int>(
        name: 'mutate_signal',
        weight: 2,
        signalOf: (h) => h.valueSignal,
        nextValueOf: (_, ctx) => ctx.rng.nextInt(50),
      ),
      StateMachinePbtActions.pulseBooleanSignal<_AtomicSmHarness>(
        name: 'pulse_bool_signal',
        weight: 2,
        signalOf: (h) => h.cancelSignal,
      ),
      StateMachinePbtActions.pauseSubscription<_AtomicSmHarness>(
        name: 'pause_pool_subscription',
        weight: 2,
        subscriptionsOf: (h) => h.subscriptions,
      ),
      StateMachinePbtActions.resumeSubscription<_AtomicSmHarness>(
        name: 'resume_pool_subscription',
        weight: 2,
        subscriptionsOf: (h) => h.subscriptions,
      ),
      StateMachinePbtActions.cancelSubscription<_AtomicSmHarness>(
        name: 'cancel_pool_subscription',
        weight: 2,
        guard: (h) => h.subscriptions.isNotEmpty,
        selectSubscription: (h, _) =>
            h.subscriptions.isEmpty ? null : h.subscriptions.removeLast(),
      ),
      StateMachinePbtActions.pauseSubscription<_AtomicSmHarness>(
        weight: 2,
        subscriptionOf: (h) => h.sub,
      ),
      StateMachinePbtActions.resumeSubscription<_AtomicSmHarness>(
        weight: 2,
        subscriptionOf: (h) => h.sub,
      ),
      StateMachinePbtActions.cancelSubscription<_AtomicSmHarness>(
        weight: 1,
        subscriptionOf: (h) => h.sub,
        onAfter: (h) => h.sub = null,
      ),
      StateMachinePbtActions.dispose<_AtomicSmHarness>(
        weight: 1,
        classification: 'dispose',
        targetOf: (h) => h.machine,
      ),
      StateMachinePbtActions.dispose<_AtomicSmHarness>(
        name: 'dispose_repeat_allowed',
        weight: 1,
        allowClosed: true,
        guard: (h) => h.machine.isDisposed,
        targetOf: (h) => h.machine,
      ),
      FuzzPbtActions.completeOne<_AtomicSmHarness>(
        weight: 4,
        fuzzOf: (h) => h.fuzz,
        yieldMicrotask: false,
      ),
      FuzzPbtActions.completeAllPending<_AtomicSmHarness>(
        weight: 2,
        fuzzOf: (h) => h.fuzz,
      ),
    ];

    List<int> prefix(List<String> names) => [
      for (final name in names) actions.indexWhere((a) => a.name == name),
    ];

    final generator = TemporalGenerator<_AtomicSmHarness>(
      name: 'AtomicSmActionsTest',
      create: (_, fuzz) => _AtomicSmHarness(fuzz),
      dispose: (h) => h.dispose(),
      actions: actions,
      initialPrefixes: [
        prefix([
          'dispatch_uninit_or_closed',
          'read_shadow',
          'override_selector',
          'override_selector_seeded',
          'register_extra_command',
          'register_extra_delegated',
          'register_extra_plan',
          'register_capability',
          'read_capability',
          'register_bool_failing_disposer',
          'init',
          'init_repeat_allowed',
          'register_observer',
          'register_throwing_observer',
          'register_throwing_command_observer',
          'attach_coordination_observer',
          'attach_state_listener',
          'attach_throwing_state_listener',
          'subscribe_ext_stream',
          'pause_pool_subscription',
          'resume_pool_subscription',
          'cancel_pool_subscription',
          'attach_select_signal_listener',
          'attach_token_signal_listener',
          'mutate_signal',
          'pulse_bool_signal',
          'write_shadow',
          'read_shadow',
          'start_periodic',
          'stop_periodic',
          'dispatch_event',
          'dispatch_with_cancel',
          'burst_dispatch',
          'run_signal_batch',
          'run_plan',
          'pause_subscription',
          'resume_subscription',
          'cancel_token',
          'dispose_cancel_source',
          'cancel_group',
          'report_error',
          'check_quiescence',
          'dispose_temporal_observer',
          'dispose_coordination_observer',
          'ext_event',
          'emit_ext_notice',
          'complete_one_fuzz',
          'drain_fuzz',
          'detach_state_listener',
          'detach_select_signal_listener',
          'detach_token_signal_listener',
          'unregister_observer',
          'cancel_subscription',
          'dispose',
          'dispose_repeat_allowed',
        ]),
      ],
    );

    final result = await runTemporalGenerator(
      generator,
      runs: 10,
      maxSteps: 60,
      seed: 42,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue);
    final stats = result.report!.actionStats;
    for (final action in actions) {
      expect(stats[action.name]?.executed, greaterThan(0), reason: action.name);
    }
    expect(
      result.report!.classifications.keys,
      containsAll([
        'init',
        'override_selector',
        'register_disposer',
        'dispatch',
        'dispatch_with_cancel',
        'burst',
        'signal_batch',
        'plan',
        'cancel_group',
        'cancel_token',
        'observer',
        'throwing_observer',
        'throwing_command_observer',
        'ext',
        'ext_out',
        'dispose',
      ]),
    );
  });

  test(
    'SupervisorPbtActions and StateMachinePbtActions cover supervisor '
    'dispatch, observers, key source try/dispose, and awaitSettled',
    () async {
      final actions = <PbtAction<_AtomicSupHarness>>[
        SupervisorPbtActions.dispatch<
          _AtomicSupHarness,
          _SupPhase,
          int,
          Object
        >(
          name: 'supervisor_dispatch_pre_init',
          weight: 2,
          allowUninitialized: true,
          allowClosed: true,
          supervisorOf: (h) => h.supervisor,
          buildEvent: (h, _) =>
              _WrappedAtomicEvent(_AtomicEvent('pre_${h.nextId++}')),
          onPending: (h, _, future) => h.pending.add(future),
        ),
        SupervisorPbtActions.init<_AtomicSupHarness, _SupPhase, int, Object>(
          weight: 3,
          supervisorOf: (h) => h.supervisor,
          onPending: (h, future) => h.pending.add(future),
        ),
        SupervisorPbtActions.dispatch<
          _AtomicSupHarness,
          _SupPhase,
          int,
          Object
        >(
          name: 'supervisor_dispatch_active',
          weight: 3,
          supervisorOf: (h) => h.supervisor,
          buildEvent: (h, _) => _AtomicEvent('act_${h.nextId++}'),
          onPending: (h, _, future) => h.pending.add(future),
        ),
        StateMachinePbtActions.dispatch<_AtomicSupHarness, int, Object>(
          name: 'sm_interface_dispatch_on_supervisor',
          weight: 2,
          machineOf: (h) => h.supervisor,
          buildEvent: (h, _) =>
              _WrappedAtomicEvent(_AtomicEvent('sm_${h.nextId++}')),
          onPending: (h, _, future) => h.pending.add(future),
        ),
        StateMachinePbtActions.registerObserver<_AtomicSupHarness>(
          name: 'supervisor_register_observer',
          weight: 2,
          targetOf: (h) => h.supervisor,
          createObserver: (_, _) => _RecordingObserver(),
          onRegistered: (h, observer) => h.observers.add(observer),
        ),
        StateMachinePbtActions.registerThrowingObserver<_AtomicSupHarness>(
          name: 'supervisor_register_throwing_observer',
          weight: 2,
          targetOf: (h) => h.supervisor,
          throwOnChange: true,
          onRegistered: (h, observer) => h.observers.add(observer),
        ),
        StateMachinePbtActions.unregisterObserver<_AtomicSupHarness>(
          name: 'supervisor_unregister_observer',
          weight: 2,
          targetOf: (h) => h.supervisor,
          guard: (h) => h.observers.isNotEmpty,
          selectObserver: (h, _) =>
              h.observers.isEmpty ? null : h.observers.removeLast(),
        ),
        SupervisorPbtActions.transitionTo<
          _AtomicSupHarness,
          _SupPhase,
          int,
          Object
        >(
          name: 'transition_strict',
          weight: 2,
          supervisorOf: (h) => h.supervisor,
          guard: (h) =>
              h.supervisor.isInitialized &&
              h.plan.targetsOf(h.supervisor.currentKey).isNotEmpty,
          targetOf: (h, ctx) {
            final choices = h.plan.targetsOf(h.supervisor.currentKey).toList();
            return choices[ctx.rng.nextInt(choices.length)];
          },
          onPending: (h, _, future) => h.pending.add(future),
          onError: (h, _, _) => h.errorCount++,
        ),
        SupervisorPbtActions.transitionTo<
          _AtomicSupHarness,
          _SupPhase,
          int,
          Object
        >(
          name: 'transition_try',
          weight: 2,
          useTry: true,
          supervisorOf: (h) => h.supervisor,
          targetOf: (_, ctx) =>
              _SupPhase.values[ctx.rng.nextInt(_SupPhase.values.length)],
          onPending: (h, _, future) => h.pending.add(future),
        ),
        SupervisorPbtActions.reboot<_AtomicSupHarness, _SupPhase, int, Object>(
          weight: 2,
          supervisorOf: (h) => h.supervisor,
          onPending: (h, future) => h.pending.add(future),
        ),
        SupervisorPbtActions.resync<_AtomicSupHarness, _SupPhase, int, Object>(
          weight: 2,
          supervisorOf: (h) => h.supervisor,
          onPending: (h, future) => h.pending.add(future),
        ),
        SupervisorPbtActions.mutateKeySource<_AtomicSupHarness, _SupPhase>(
          weight: 2,
          sourceOf: (h) => h.source,
        ),
        SupervisorPbtActions.tryMutateKeySource<_AtomicSupHarness, _SupPhase>(
          weight: 2,
          sourceOf: (h) => h.source,
          targetOf: (_, ctx) =>
              _SupPhase.values[ctx.rng.nextInt(_SupPhase.values.length)],
          onResult: (h, _, accepted) {
            if (accepted) {
              h.acceptedTransitions++;
            } else {
              h.rejectedTransitions++;
            }
          },
        ),
        SupervisorPbtActions.batchCoalesceKeySource<
          _AtomicSupHarness,
          _SupPhase
        >(
          weight: 2,
          sourceOf: (h) => h.source,
          guard: (h) => h.source.currentKey == _SupPhase.a,
          stepsOf: (_, _) => const [_SupPhase.b, _SupPhase.c],
        ),
        SupervisorPbtActions.cancelActiveChildGroup<
          _AtomicSupHarness,
          _SupPhase,
          int,
          Object
        >(
          weight: 2,
          supervisorOf: (h) => h.supervisor,
          groupOf: (h, _) => (h.supervisor.activeMachine! as _SupChild).group,
        ),
        SupervisorPbtActions.runActiveChildPlan<
          _AtomicSupHarness,
          _SupPhase,
          int,
          Object
        >(
          weight: 2,
          supervisorOf: (h) => h.supervisor,
          createCancelSource: (h, _) {
            final source = CancelSource();
            h.planSources.add(source);
            return source;
          },
          buildPlan: (_, _) => const CommandPlan<int, Object>.empty(),
          onStarted: (h, future, _) => h.pending.add(future),
        ),
        StateMachinePbtActions.cancelGroup<_AtomicSupHarness, int, Object>(
          name: 'nullable_cancel_child_group',
          weight: 2,
          machineOf: (h) =>
              h.supervisor.activeMachine as CommandStateMachine<int, Object>?,
          groupOf: (h, _) => (h.supervisor.activeMachine! as _SupChild).group,
        ),
        SupervisorPbtActions.awaitSettled<
          _AtomicSupHarness,
          _SupPhase,
          int,
          Object
        >(weight: 2, supervisorOf: (h) => h.supervisor),
        SupervisorPbtActions.disposeKeySource<_AtomicSupHarness, _SupPhase>(
          weight: 1,
          sourceOf: (h) => h.source,
        ),
        StateMachinePbtActions.dispose<_AtomicSupHarness>(
          name: 'supervisor_dispose',
          weight: 1,
          targetOf: (h) => h.supervisor,
        ),
      ];

      List<int> prefix(List<String> names) => [
        for (final name in names) actions.indexWhere((a) => a.name == name),
      ];

      final generator = TemporalGenerator<_AtomicSupHarness>(
        name: 'AtomicSupActionsTest',
        create: (_, fuzz) => _AtomicSupHarness(fuzz),
        dispose: (h) => h.dispose(),
        actions: actions,
        initialPrefixes: [
          prefix([
            'supervisor_dispatch_pre_init',
            'supervisor_init',
            'supervisor_register_observer',
            'supervisor_register_throwing_observer',
            'supervisor_dispatch_active',
            'sm_interface_dispatch_on_supervisor',
            'transition_strict',
            'transition_try',
            'supervisor_reboot',
            'try_mutate_key_signal',
            'batch_coalesce_key_signal',
            'supervisor_resync',
            'mutate_key_signal',
            'supervisor_cancel_child_group',
            'supervisor_run_active_child_plan',
            'nullable_cancel_child_group',
            'supervisor_await_settled',
            'supervisor_unregister_observer',
            'dispose_key_source',
            'supervisor_dispose',
            'supervisor_dispatch_pre_init',
          ]),
        ],
      );

      final result = await runTemporalGenerator(
        generator,
        runs: 10,
        maxSteps: 25,
        seed: 7,
        throwOnFailure: true,
      );
      expect(result.passed, isTrue);
      final stats = result.report!.actionStats;
      for (final action in actions) {
        expect(
          stats[action.name]?.executed,
          greaterThan(0),
          reason: action.name,
        );
      }
    },
  );

  test('FuzzPbtActions cover succeedOne, failOne, completeAt, completeOldest, '
      'completeNewest, completeByLabel, yieldMicrotask, elapseTime, custom '
      'flush, and armToggle', () async {
    var totalFlushes = 0;
    var totalSucceeded = 0;
    var totalFailed = 0;
    var totalElapsed = Duration.zero;
    final observedLabels = <String>[];

    final actions = <PbtAction<_FuzzHarness>>[
      StateMachinePbtActions.init<_FuzzHarness, int, Object>(
        name: 'stream_init',
        weight: 2,
        machineOf: (h) => h.streamMachine,
      ),
      StateMachinePbtActions.dispatch<_FuzzHarness, int, Object>(
        name: 'stream_dispatch',
        weight: 2,
        useCompletable: false,
        machineOf: (h) => h.streamMachine,
        buildEvent: (_, _) => const _StreamFeedEvent(),
      ),
      FuzzPbtActions.addStreamData<_FuzzHarness, int>(
        weight: 3,
        controllerOf: (h) => h.streamController,
        buildData: (h, _) => h.nextStreamValue++,
      ),
      FuzzPbtActions.addStreamError<_FuzzHarness, int>(
        weight: 2,
        controllerOf: (h) => h.streamController,
        onAfter: (h, _) => h.streamErrors++,
      ),
      FuzzPbtActions.closeStream<_FuzzHarness, int>(
        weight: 1,
        controllerOf: (h) => h.streamController,
      ),
      PbtAction<_FuzzHarness>.sync(
        'schedule_alpha',
        (h) => h.scheduleTask('alpha'),
        weight: 4,
      ),
      PbtAction<_FuzzHarness>.sync(
        'schedule_beta',
        (h) => h.scheduleTask('beta'),
        weight: 4,
      ),
      FuzzPbtActions.succeedOne<_FuzzHarness>(
        fuzzOf: (h) => h.fuzz,
        flush: (h) => h.flush(1),
      ),
      FuzzPbtActions.failOne<_FuzzHarness>(
        fuzzOf: (h) => h.fuzz,
        flush: (h) => h.flush(1),
      ),
      FuzzPbtActions.completeOne<_FuzzHarness>(
        fuzzOf: (h) => h.fuzz,
        errorProbability: 0.5,
        flush: (h) => h.flush(1),
      ),
      FuzzPbtActions.completeAt<_FuzzHarness>(
        name: 'complete_at_zero',
        fuzzOf: (h) => h.fuzz,
        selectIndex: (_, labels) => labels.isEmpty ? null : 0,
        flush: (h) => h.flush(1),
        onAfter: (h, label) => h.completedLabels.add(label),
      ),
      FuzzPbtActions.completeOldest<_FuzzHarness>(
        fuzzOf: (h) => h.fuzz,
        flush: (h) => h.flush(1),
        onAfter: (h, label) => h.completedLabels.add(label),
      ),
      FuzzPbtActions.completeNewest<_FuzzHarness>(
        fuzzOf: (h) => h.fuzz,
        asError: true,
        flush: (h) => h.flush(1),
        onAfter: (h, label) => h.completedLabels.add(label),
      ),
      FuzzPbtActions.completeByLabel<_FuzzHarness>(
        name: 'complete_beta',
        fuzzOf: (h) => h.fuzz,
        matchesLabel: (label) => label.startsWith('beta:'),
        pickRandomMatch: true,
        flush: (h) => h.flush(1),
        onAfter: (h, label) => h.completedLabels.add(label),
      ),
      FuzzPbtActions.yieldMicrotask<_FuzzHarness>(
        flush: (h) => h.flush(2),
        onAfter: (h) => h.yields++,
      ),
      FuzzPbtActions.elapseTime<_FuzzHarness>(
        durationOf: (_, ctx) => Duration(milliseconds: 25 + ctx.rng.nextInt(5)),
        elapse: (h, duration) {
          h.elapsed += duration;
        },
      ),
      FuzzPbtActions.armToggle<_FuzzHarness, bool>(
        name: 'arm_flag',
        modeOf: (_, _) => true,
        apply: (h, value) => h.armed = value,
      ),
      FuzzPbtActions.completeAllPending<_FuzzHarness>(
        fuzzOf: (h) => h.fuzz,
        errorProbability: 0.0,
        flush: (h) => h.flush(1),
      ),
    ];

    List<int> prefix(List<String> names) => [
      for (final name in names) actions.indexWhere((a) => a.name == name),
    ];

    final generator = TemporalGenerator<_FuzzHarness>(
      name: 'FuzzPbtActionsTest',
      create: (_, fuzz) => _FuzzHarness(fuzz),
      dispose: (h) async {
        await h.dispose();
        totalFlushes += h.flushes;
        totalSucceeded += h.succeeded;
        totalFailed += h.failed;
        totalElapsed += h.elapsed;
        observedLabels.addAll(h.completedLabels);
      },
      actions: actions,
      initialPrefixes: [
        prefix([
          'stream_init',
          'stream_dispatch',
          'add_stream_data',
          'add_stream_error',
          'close_stream',
          'schedule_alpha',
          'schedule_alpha',
          'schedule_alpha',
          'schedule_alpha',
          'schedule_beta',
          'schedule_beta',
          'succeed_one_fuzz',
          'fail_one_fuzz',
          'complete_one_fuzz',
          'complete_at_zero',
          'complete_oldest_fuzz',
          'complete_newest_fuzz',
          'schedule_beta',
          'complete_beta',
          'yield_microtask',
          'elapse_time',
          'arm_flag',
          'drain_fuzz',
        ]),
      ],
    );

    final result = await runTemporalGenerator(
      generator,
      runs: 10,
      maxSteps: 26,
      seed: 19,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue);
    final stats = result.report!.actionStats;
    for (final action in actions) {
      expect(stats[action.name]?.executed, greaterThan(0), reason: action.name);
    }
    expect(totalFlushes, greaterThan(0));
    expect(totalSucceeded, greaterThan(0));
    expect(totalFailed, greaterThan(0));
    expect(totalElapsed, greaterThan(Duration.zero));
    expect(observedLabels.any((l) => l.startsWith('beta:')), isTrue);
  });
}
