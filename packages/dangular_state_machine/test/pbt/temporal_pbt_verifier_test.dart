import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

import '../support/verification.dart';

final class _SearchState {
  const _SearchState({
    required this.activeRequests,
    required this.lastQuery,
    required this.resultCount,
  });

  final int activeRequests;
  final String? lastQuery;
  final int resultCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _SearchState &&
          activeRequests == other.activeRequests &&
          lastQuery == other.lastQuery &&
          resultCount == other.resultCount;

  @override
  int get hashCode => Object.hash(activeRequests, lastQuery, resultCount);

  @override
  String toString() =>
      'SearchState(active=$activeRequests, q=$lastQuery, res=$resultCount)';
}

final class _SearchVm extends CommandStateMachine<_SearchState, String>
    with ExternalChannelMixin<String, String, _SearchState, String>
    implements
        StateMachineTemporalSpecifiable<
          _SearchState,
          dynamic,
          String,
          String,
          String
        > {
  _SearchVm(this.fuzz, {this.injectRaceBug = false})
    : super(
        initialState: const _SearchState(
          activeRequests: 0,
          lastQuery: null,
          resultCount: 0,
        ),
      ) {
    registerCapability<_SearchVm>(this);
    on(_SearchCmd(fuzz));
  }

  final AsyncFuzzController fuzz;
  final bool injectRaceBug;
  int inFlight = 0;

  @override
  TemporalSpec<_SearchState, dynamic, String, String, String>?
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'non-negative-active',
      holds: (s) => !s.hasState || s.state!.activeRequests >= 0,
    ),
    TemporalSpec.invariant(
      'single-active-restartable',
      holds: (s) => !s.hasState || s.state!.activeRequests <= 1,
    ),
    TemporalSpec.leadsTo(
      'query-settles',
      trigger: (s) => s.event != null,
      target: (s) => s.hasState && s.state!.activeRequests == 0,
      allowDispose: true,
    ),
  ]);

  @override
  void handleExternalEvent(String event) {
    emitExternalNotification('ext:$event');
  }
}

final class _PureCounterVm extends CommandStateMachine<int, String> {
  _PureCounterVm({this.injectDefect = false}) : super(initialState: 0) {
    registerCapability<_PureCounterVm>(this);
    on(_PureStepCmd(injectDefect: injectDefect));
  }

  final bool injectDefect;
}

final class _PureStepCmd extends Command<int, String> {
  _PureStepCmd({required this.injectDefect});

  final bool injectDefect;

  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) {
    final host = context.capability<_PureCounterVm>()!;
    final next = injectDefect ? context.currentState + 5 : 1;
    host.notifyMachineTransition('busy');
    context.emit(next);
    host.notifyMachineTransition('idle');
  }
}

final class _SearchCmd extends Command<_SearchState, String> {
  _SearchCmd(this.fuzz);

  final AsyncFuzzController fuzz;

  @override
  Type get eventType => String;

  @override
  CommandPolicy get policy => const CommandPolicy.restartable();

  @override
  Future<void> execute(CommandContext<_SearchState, String> context) async {
    final vm = context.capability<_SearchVm>()!;
    var settled = false;
    void release() {
      if (settled) return;
      settled = true;
      vm.inFlight--;
    }

    if (!vm.injectRaceBug) {
      context.cancelToken.addListener(release);
    }
    vm.inFlight++;
    vm.notifyMachineTransition('busy');
    context.emit(
      _SearchState(
        activeRequests: vm.inFlight,
        lastQuery: context.event,
        resultCount: context.currentState.resultCount,
      ),
    );
    try {
      await fuzz.schedule<int>(
        'search:${context.event}',
        () => 1,
        onError: () => StateError('search-failed'),
      );
      release();
      if (context.cancelToken.isCancelled) return;
      context.emit(
        _SearchState(
          activeRequests: vm.inFlight,
          lastQuery: context.event,
          resultCount: context.currentState.resultCount + 1,
        ),
      );
      vm.notifyMachineTransition('idle');
    } catch (_) {
      release();
      if (context.cancelToken.isCancelled) return;
      context.emit(
        _SearchState(
          activeRequests: vm.inFlight,
          lastQuery: context.event,
          resultCount: context.currentState.resultCount,
        ),
      );
      vm.notifyMachineTransition('failure');
    }
  }
}

enum _AbstractSearch { idle, searching }

TemporalModel<_AbstractSearch> _searchModel() => TemporalModel<_AbstractSearch>(
  name: 'SearchModel',
  initialStates: const [_AbstractSearch.idle],
  actions: [
    ModelAction.deterministic(
      name: 'query',
      step: (_) => _AbstractSearch.searching,
    ),
    ModelAction.deterministic(
      name: 'complete',
      guard: (s) => s == _AbstractSearch.searching,
      step: (_) => _AbstractSearch.idle,
    ),
  ],
  fairness: [FairnessConstraint.weakFair('complete')],
);

TemporalSnapshot<_SearchState, dynamic, String, String, String>
_projectAbstract(
  _AbstractSearch state, {
  _AbstractSearch? prevState,
  String? actionName,
}) => TemporalSnapshot<_SearchState, dynamic, String, String, String>(
  stepIndex: actionName == null ? 0 : 1,
  kind: actionName == null
      ? TemporalStepKind.create
      : TemporalStepKind.stateChange,
  label: actionName,
  prevState: prevState == null
      ? null
      : _SearchState(
          activeRequests: prevState == _AbstractSearch.searching ? 1 : 0,
          lastQuery: null,
          resultCount: 0,
        ),
  state: _SearchState(
    activeRequests: state == _AbstractSearch.searching ? 1 : 0,
    lastQuery: null,
    resultCount: 0,
  ),
  hasState: true,
  event: actionName == 'query' ? 'q' : null,
);

TemporalModelBinding<
  _SearchVm,
  _SearchState,
  dynamic,
  String,
  String,
  String,
  _AbstractSearch
>
_searchBinding() => TemporalModelBinding.fromProbes(
  model: _searchModel(),
  abstractOf: (vm) => vm.state.value.activeRequests > 0
      ? _AbstractSearch.searching
      : _AbstractSearch.idle,
  project: _projectAbstract,
  allowStuttering: true,
  eventProbes: [
    EventProbe.finite(name: 'query', values: const ['a', 'b']),
  ],
  extraActions: {
    'complete': PbtAction<_SearchVm>(
      name: 'complete',
      guard: (vm) => vm.fuzz.hasPending,
      run: (_, rng, fuzz) => fuzz.completeRandom(rng),
    ),
  },
);

void main() {
  test(
    'V-T-SM-TMP-005: verifyAll populates full VerificationReport with BFS '
    'prefixes, external probes, stress burst, and mid-flight dispose',
    () async {
      final verifier = StateMachineVerifier.withModel(
        create: (_, fuzz) => _SearchVm(fuzz),
        binding: _searchBinding(),
        eventProbes: [
          EventProbe<_SearchVm, String>.finite(
            name: 'query',
            values: const ['a', 'b'],
          ),
        ],
        externalProbes: [
          ExternalEventProbe<_SearchVm, String>.generated(
            name: 'ping',
            build: (_, ctx) => 'p${ctx.rng.nextInt(5)}',
          ),
        ],
        pbtConfig: const StateMachinePbtConfig(
          runs: 30,
          maxSteps: 12,
          seed: 42,
          policyStressBurst: true,
          includeMidFlightDispose: true,
          useBfsPrefixes: true,
          requireTriggered: ['query-settles'],
        ),
      );

      final report = await verifier.verifyAll();
      expect(report.passed, isTrue, reason: report.formatSummary());
      expect(report.modelCheck?.passed, isTrue);
      expect(report.counterexampleReplay, isNull);
      expect(report.refinement?.passed, isTrue);
      expect(report.properties.passed, isTrue);
      expect(report.vacuousProperties, isNot(contains('query-settles')));
      expect(report.actionStats['query']?.executed, greaterThan(0));
      expect(report.actionStats['ping']?.executed, greaterThan(0));
      expect(
        report.actionStats['__policyStressBurst']?.executed,
        greaterThan(0),
      );
      expect(
        report.actionStats['__midFlightDispose']?.executed,
        greaterThan(0),
      );
    },
  );

  test(
    'V-T-SM-TMP-005: policyStressBurst uncovers injected restartable race bug '
    'and shrinks trace via DDMin',
    () async {
      final verifier =
          StateMachineVerifier.pbtOnly<
            _SearchVm,
            _SearchState,
            dynamic,
            String,
            String,
            String
          >(
            create: (_, fuzz) => _SearchVm(fuzz, injectRaceBug: true),
            eventProbes: [
              EventProbe<_SearchVm, String>.finite(
                name: 'query',
                values: const ['a', 'b'],
                useCompletable: false,
              ),
            ],
            pbtConfig: const StateMachinePbtConfig(
              runs: 40,
              maxSteps: 10,
              seed: 99,
              policyStressBurst: true,
              burstSize: 3,
            ),
          );

      final result = await verifier.checkProperties();
      expect(result.passed, isFalse);
      expect(
        result.failure?.violation.propertyName,
        'single-active-restartable',
      );
      expect(
        result.failure!.minimalSteps.length,
        lessThanOrEqualTo(result.failure!.originalStepCount),
      );
    },
  );

  test(
    'V-T-SM-TMP-005: requireTriggered rejects vacuous runs and PbtActionStats '
    'tracks guardBlocked counts',
    () async {
      final verifier =
          StateMachineVerifier.pbtOnly<
            _SearchVm,
            _SearchState,
            dynamic,
            String,
            String,
            String
          >(
            create: (_, fuzz) => _SearchVm(fuzz),
            eventProbes: [
              EventProbe<_SearchVm, String>.finite(
                name: 'blockedQuery',
                values: const ['x'],
                guard: (_) => false,
              ),
            ],
            externalProbes: [
              ExternalEventProbe<_SearchVm, String>.finite(
                name: 'extOnly',
                values: const ['ping'],
              ),
            ],
            pbtConfig: const StateMachinePbtConfig(
              runs: 10,
              maxSteps: 5,
              seed: 3,
              requireTriggered: ['query-settles'],
            ),
          );

      final result = await verifier.checkProperties();
      expect(result.passed, isFalse);
      expect(result.vacuityFailure, isNotNull);
      expect(
        result.vacuityFailure!.untriggeredProperties,
        contains('query-settles'),
      );
      final stats = result.vacuityFailure!.report!.actionStats;
      expect(stats['blockedQuery']?.attempts, greaterThan(0));
      expect(
        stats['blockedQuery']?.guardBlocked,
        stats['blockedQuery']?.attempts,
      );
      expect(stats['blockedQuery']?.executed, 0);
      expect(stats['extOnly']?.executed, greaterThan(0));
    },
  );

  test(
    'external spec: works with StateMachineVerifier.pbtOnly on pure VMs',
    () async {
      TemporalSpec<int, dynamic, String, dynamic, dynamic> spec() =>
          TemporalSpec.all([
            TemporalSpec.invariant(
              'bounded-one',
              holds: (s) => s.hasState && s.state! >= 0 && s.state! <= 1,
            ),
            TemporalSpec.leadsTo(
              'settles-idle',
              trigger: (s) => s.event != null,
              target: (s) => s.status == TemporalTransitionStatus.idle,
            ),
          ]);

      final passing =
          StateMachineVerifier.pbtOnly<
            _PureCounterVm,
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(
            create: (_, _) => _PureCounterVm(),
            spec: spec,
            eventProbes: [
              EventProbe<_PureCounterVm, String>.finite(
                name: 'step',
                values: const ['go'],
              ),
            ],
            pbtConfig: const StateMachinePbtConfig(
              runs: 10,
              maxSteps: 6,
              seed: 5,
            ),
          );
      final passResult = await passing.checkProperties();
      expect(passResult.passed, isTrue, reason: '${passResult.failure}');

      final failing =
          StateMachineVerifier.pbtOnly<
            _PureCounterVm,
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(
            create: (_, _) => _PureCounterVm(injectDefect: true),
            spec: spec,
            eventProbes: [
              EventProbe<_PureCounterVm, String>.finite(
                name: 'step',
                values: const ['go'],
              ),
            ],
            pbtConfig: const StateMachinePbtConfig(
              runs: 10,
              maxSteps: 6,
              seed: 5,
            ),
          );
      final failResult = await failing.checkProperties();
      expect(failResult.passed, isFalse);
      expect(failResult.failure?.violation.propertyName, 'bounded-one');
    },
  );

  test(
    'checkProperties throws when no spec resolves unless allowMissingSpec is '
    'true, and debounced probes do not hang (SM-M8, F-11)',
    () async {
      final noSpec =
          StateMachineVerifier.pbtOnly<
            _NoSpecMachine,
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(
            create: (_, _) => _NoSpecMachine(),
            eventProbes: [
              EventProbe.finite(name: 'go', values: const ['x']),
            ],
            pbtConfig: const StateMachinePbtConfig(runs: 2, maxSteps: 2),
          );
      await expectLater(noSpec.checkProperties(), throwsStateError);

      final allowed =
          StateMachineVerifier.pbtOnly<
            _NoSpecMachine,
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(
            create: (_, _) => _NoSpecMachine(),
            eventProbes: [
              EventProbe.finite(name: 'go', values: const ['x']),
            ],
            pbtConfig: const StateMachinePbtConfig(
              runs: 2,
              maxSteps: 3,
              allowMissingSpec: true,
              checkQuiescence: false,
            ),
          );
      final allowedResult = await allowed.checkProperties().timeout(
        const Duration(seconds: 2),
      );
      expect(allowedResult.passed, isTrue);
    },
  );

  _registerNarrowInferenceTests();
  _registerCoordinationSynthesisTests();
}

final class _DebouncedCmd extends Command<int, String> {
  @override
  Type get eventType => String;
  @override
  CommandPolicy get policy =>
      const CommandPolicy.debounceSequential(Duration(milliseconds: 5));
  @override
  void execute(CommandContext<int, String> context) =>
      context.emit(context.currentState + 1);
}

final class _NoSpecMachine extends CommandStateMachine<int, String> {
  _NoSpecMachine() : super(initialState: 0) {
    on(_DebouncedCmd());
  }
}

final class _NarrowPbtCmd extends Command<int, String> {
  _NarrowPbtCmd({required this.injectDefect});
  final bool injectDefect;
  @override
  Type get eventType => String;
  @override
  void execute(CommandContext<int, String> context) {
    final host = context.capability<_NarrowPbtVm>()!;
    host.notifyMachineNotification('n:${context.event}');
    final next = injectDefect ? 5 : 1;
    context.emit(next);
  }
}

final class _NarrowPbtVm extends CommandStateMachine<int, String>
    with ExternalChannelMixin<String, String, int, String>
    implements
        StateMachineTemporalSpecifiable<int, Never, String, Never, Never> {
  _NarrowPbtVm({this.injectDefect = false}) : super(initialState: 0) {
    registerCapability<_NarrowPbtVm>(this);
    on(_NarrowPbtCmd(injectDefect: injectDefect));
  }

  final bool injectDefect;

  @override
  void handleExternalEvent(String event) =>
      emitExternalNotification('e:$event');

  @override
  StateMachineTemporalSpec<int, String> get temporalSpec =>
      StateMachineTemporalSpec.all([
        StateMachineTemporalSpecs.invariant<int, String>(
          'narrow-pbt-bounded',
          holds: (s) => !s.hasState || (s.state! >= 0 && s.state! <= 2),
        ),
        StateMachineTemporalSpecs.leadsTo<int, String>(
          'narrow-pbt-reaches-one',
          trigger: (s) => s.event != null,
          target: (s) => s.hasState && s.state! >= 1,
        ),
      ]);
}

enum _NarrowAbstract { zero, one }

void _registerNarrowInferenceTests() {
  group('Type-inference x Never-channel matrix (zero explicit type args)', () {
    test('unannotated pbtOnly passes conforming host non-vacuously and '
        'catches defective host', () async {
      // ignore: inference_failure_on_function_invocation
      final passVerifier = StateMachineVerifier.pbtOnly(
        create: (_, _) => _NarrowPbtVm(),
        eventProbes: [
          EventProbe<_NarrowPbtVm, String>.finite(
            name: 'go',
            values: const ['tick'],
          ),
        ],
        pbtConfig: const StateMachinePbtConfig(
          runs: 10,
          maxSteps: 6,
          seed: 7,
          requireTriggered: ['narrow-pbt-reaches-one'],
        ),
      );
      final passResult = await passVerifier.checkProperties();
      expect(passResult.passed, isTrue, reason: '${passResult.failure}');
      expect(
        passResult.report!.vacuousProperties,
        isNot(contains('narrow-pbt-reaches-one')),
      );

      // ignore: inference_failure_on_function_invocation
      final failVerifier = StateMachineVerifier.pbtOnly(
        create: (_, _) => _NarrowPbtVm(injectDefect: true),
        eventProbes: [
          EventProbe<_NarrowPbtVm, String>.finite(
            name: 'go',
            values: const ['tick'],
          ),
        ],
        pbtConfig: const StateMachinePbtConfig(runs: 10, maxSteps: 6, seed: 7),
      );
      final failResult = await failVerifier.checkProperties();
      expect(failResult.passed, isFalse);
      expect(failResult.failure?.violation.propertyName, 'narrow-pbt-bounded');
    });

    test(
      'withModel verifyAll works with narrow Never-channel spec host',
      () async {
        final model = TemporalModel<_NarrowAbstract>(
          name: 'NarrowAbstract',
          initialStates: const [_NarrowAbstract.zero],
          actions: [
            ModelAction.deterministic(
              name: 'go',
              step: (_) => _NarrowAbstract.one,
            ),
          ],
        );
        TemporalModelBinding<
          _NarrowPbtVm,
          int,
          Never,
          String,
          Never,
          Never,
          _NarrowAbstract
        >
        binding() => TemporalModelBinding.fromProbes(
          model: model,
          abstractOf: (vm) =>
              vm.state.value == 0 ? _NarrowAbstract.zero : _NarrowAbstract.one,
          project: (state, {prevState, actionName}) =>
              TemporalSnapshot<int, Never, String, Never, Never>(
                stepIndex: actionName == null ? 0 : 1,
                kind: actionName == null
                    ? TemporalStepKind.create
                    : TemporalStepKind.stateChange,
                label: actionName,
                state: state == _NarrowAbstract.zero ? 0 : 1,
                hasState: true,
                event: actionName == 'go' ? 'tick' : null,
              ),
          allowStuttering: true,
          eventProbes: [
            EventProbe<_NarrowPbtVm, String>.finite(
              name: 'go',
              values: const ['tick'],
            ),
          ],
        );

        final passAll = StateMachineVerifier.withModel(
          create: (_, _) => _NarrowPbtVm(),
          binding: binding(),
          eventProbes: [
            EventProbe<_NarrowPbtVm, String>.finite(
              name: 'go',
              values: const ['tick'],
            ),
          ],
          pbtConfig: const StateMachinePbtConfig(
            runs: 10,
            maxSteps: 6,
            seed: 11,
            requireTriggered: ['narrow-pbt-reaches-one'],
          ),
        );
        final passReport = await passAll.verifyAll();
        expect(passReport.passed, isTrue, reason: passReport.formatSummary());
        expect(passReport.modelCheck?.passed, isTrue);
        expect(passReport.refinement?.passed, isTrue);
        expect(passReport.properties.passed, isTrue);

        final failAll = StateMachineVerifier.withModel(
          create: (_, _) => _NarrowPbtVm(injectDefect: true),
          binding: binding(),
          eventProbes: [
            EventProbe<_NarrowPbtVm, String>.finite(
              name: 'go',
              values: const ['tick'],
            ),
          ],
          pbtConfig: const StateMachinePbtConfig(
            runs: 10,
            maxSteps: 6,
            seed: 11,
          ),
        );
        final failReport = await failAll.verifyAll();
        expect(failReport.passed, isFalse);
      },
    );
  });
}

final class _CoordSynthEvent with CompletableEventMixin {
  _CoordSynthEvent(this.id, {required this.behavior, this.token});

  final int id;
  final LaneQueueBehavior behavior;
  final CancelToken? token;
}

final class _CoordSynthReplaceEvent with CompletableEventMixin {
  _CoordSynthReplaceEvent(this.id);

  final int id;
}

final class _CoordSynthCmd extends Command<int, _CoordSynthEvent> {
  const _CoordSynthCmd(this.fuzz);

  final AsyncFuzzController fuzz;

  @override
  Type get eventType => _CoordSynthEvent;

  @override
  Future<void> execute(CommandContext<int, _CoordSynthEvent> context) async {
    final ev = context.event;
    final task = fuzz.schedule<void>(
      'synth:${ev.id}',
      () {},
      onError: () => StateError('synth-err:${ev.id}'),
    );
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

final class _CoordSynthReplaceCmd
    extends Command<int, _CoordSynthReplaceEvent> {
  const _CoordSynthReplaceCmd(this.fuzz);

  final AsyncFuzzController fuzz;

  @override
  Type get eventType => _CoordSynthReplaceEvent;

  @override
  Future<void> execute(
    CommandContext<int, _CoordSynthReplaceEvent> context,
  ) async {
    final task = fuzz.schedule<void>('synth_rep:${context.event.id}', () {});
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
      context.emit(context.currentState + 10);
    }
  }
}

final class _CoordSynthMachine extends CommandStateMachine<int, Object> {
  _CoordSynthMachine(this.fuzz, {required this.onUnstarted})
    : super(initialState: 0) {
    on(
      _CoordSynthCmd(fuzz),
      dispatch:
          DispatchPolicy.onLane(lane) + DispatchPolicy.cancelGroups([group]),
    );
    on(
      _CoordSynthReplaceCmd(fuzz),
      dispatch: DispatchPolicy(lane: lane, cancelAndAwaitGroups: {group}),
    );
  }

  final AsyncFuzzController fuzz;
  final CommandLane lane = CommandLane('synth.lane');
  final CancelGroup group = CancelGroup('synth.group');
  final void Function(Object event, UnstartedEventReason reason) onUnstarted;

  @override
  CancelToken? eventCancelToken(Object event) =>
      event is _CoordSynthEvent ? event.token : null;

  @override
  LaneQueueBehavior laneQueueBehavior(Object event) =>
      event is _CoordSynthEvent ? event.behavior : LaneQueueBehavior.enqueue;

  @override
  void onUnstartedEventSettled(Object event, UnstartedEventReason reason) =>
      onUnstarted(event, reason);
}

final class _HungEnsurePlanEvent {
  const _HungEnsurePlanEvent();
}

final class _HungEnsureMachine extends CommandStateMachine<int, Object> {
  _HungEnsureMachine() : super(initialState: 0) {
    onPlan<_HungEnsurePlanEvent>(
      (_) => const CommandPlan<int, Object>.empty().ensure(
        CommandPlan.awaitEffect<int, Object, void>((_) => hungCompleter.future),
      ),
    );
  }

  final Completer<void> hungCompleter = Completer<void>();
}

void _registerCoordinationSynthesisTests() {
  group('Automatic coordination synthesis in StateMachineVerifier', () {
    test(
      'synthesizeCoordination drives cancelGroups, runPlan, token cancel, '
      'policyStressBurst, and midFlightDispose with liveness non-vacuously',
      () async {
        var nextId = 1;
        var policyDroppedCount = 0;
        var cancelledCount = 0;

        final verifier =
            StateMachineVerifier.pbtOnly<
              _CoordSynthMachine,
              int,
              dynamic,
              Object,
              dynamic,
              dynamic
            >(
              create: (_, fuzz) => _CoordSynthMachine(
                fuzz,
                onUnstarted: (_, reason) {
                  if (reason == UnstartedEventReason.policyDropped) {
                    policyDroppedCount++;
                  } else if (reason == UnstartedEventReason.cancelled) {
                    cancelledCount++;
                  }
                },
              ),
              eventProbes: [
                EventProbe<_CoordSynthMachine, Object>.withCancel(
                  name: 'coordWork',
                  weight: 4,
                  build: (_, ctx, token) => _CoordSynthEvent(
                    nextId++,
                    behavior:
                        LaneQueueBehavior.values[ctx.rng.nextInt(
                          LaneQueueBehavior.values.length,
                        )],
                    token: token,
                  ),
                ),
                EventProbe<_CoordSynthMachine, Object>.generated(
                  name: 'coordReplace',
                  weight: 2,
                  build: (_, _) => _CoordSynthReplaceEvent(nextId++),
                ),
              ],
              pbtConfig: const StateMachinePbtConfig(
                runs: 50,
                maxSteps: 22,
                seed: 20261230,
                synthesizeCoordination: true,
                coordinationLiveness: true,
                policyStressBurst: true,
                includeMidFlightDispose: true,
                requireTriggered: ['lane_releases', 'ensure_completes'],
              ),
            );

        final result = await verifier.checkProperties();
        expect(
          result.passed,
          isTrue,
          reason: '${result.failure ?? result.vacuityFailure}',
        );
        final report = result.report!;
        expect(report.actionStats['coordWork']?.executed, greaterThan(0));
        expect(report.actionStats['__cancelGroup']?.executed, greaterThan(0));
        expect(report.actionStats['__runPlan']?.executed, greaterThan(0));
        expect(
          report.actionStats['__cancelSynthesizedToken']?.executed,
          greaterThan(0),
        );
        expect(
          report.actionStats['__policyStressBurst']?.executed,
          greaterThan(0),
        );
        expect(
          report.actionStats['__midFlightDispose']?.executed,
          greaterThan(0),
        );
        expect(report.vacuousProperties, isNot(contains('lane_releases')));
        expect(report.vacuousProperties, isNot(contains('ensure_completes')));
        expect(policyDroppedCount, greaterThan(0));
        expect(cancelledCount, greaterThan(0));
      },
    );

    test('monitorCoordination satisfies missing-spec guard without '
        'allowMissingSpec', () async {
      final verifier =
          StateMachineVerifier.pbtOnly<
            _NoSpecMachine,
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(
            create: (_, _) => _NoSpecMachine(),
            eventProbes: [
              EventProbe.finite(name: 'go', values: const ['x']),
            ],
            pbtConfig: const StateMachinePbtConfig(
              runs: 3,
              maxSteps: 4,
              seed: 13,
              monitorCoordination: true,
            ),
          );

      final result = await verifier.checkProperties().timeout(
        const Duration(seconds: 2),
      );
      expect(result.passed, isTrue, reason: '${result.failure}');
    });

    test('coordinationLiveness catches hung ensure cleanup', () async {
      final verifier =
          StateMachineVerifier.pbtOnly<
            _HungEnsureMachine,
            int,
            dynamic,
            Object,
            dynamic,
            dynamic
          >(
            create: (_, _) => _HungEnsureMachine(),
            eventProbes: [
              EventProbe.finite(
                name: 'hung',
                values: const [_HungEnsurePlanEvent()],
                useCompletable: false,
              ),
            ],
            dispose: (vm) {
              if (!vm.hungCompleter.isCompleted) {
                vm.hungCompleter.complete();
              }
              return vm.dispose();
            },
            pbtConfig: const StateMachinePbtConfig(
              runs: 5,
              maxSteps: 4,
              seed: 17,
              coordinationLiveness: true,
            ),
          );

      final result = await verifier.checkProperties().timeout(
        const Duration(seconds: 2),
      );
      expect(result.passed, isFalse);
      expect(result.failure?.violation.propertyName, 'ensure_completes');
    });
  });
}
