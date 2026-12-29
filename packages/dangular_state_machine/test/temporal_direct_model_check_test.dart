import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/verification.dart';
import 'package:test/test.dart';

sealed class _CounterEvent {
  const _CounterEvent();
}

final class _Inc extends _CounterEvent {
  const _Inc();
  @override
  String toString() => 'inc';
}

final class _Reset extends _CounterEvent {
  const _Reset();
  @override
  String toString() => 'reset';
}

final class _FiniteCounterVm extends CommandStateMachine<int, _CounterEvent>
    implements
        StateMachineTemporalSpecifiable<
          int,
          dynamic,
          _CounterEvent,
          dynamic,
          dynamic
        > {
  _FiniteCounterVm({required this.specFactory}) : super(initialState: 0) {
    registerCapability<_FiniteCounterVm>(this);
    on(_IncCmd());
    on(_ResetCmd());
  }

  final TemporalSpec<int, dynamic, _CounterEvent, dynamic, dynamic> Function()
  specFactory;

  @override
  TemporalSpec<int, dynamic, _CounterEvent, dynamic, dynamic>?
  get temporalSpec => specFactory();
}

final class _IncCmd extends Command<int, _CounterEvent> {
  @override
  Type get eventType => _Inc;

  @override
  void execute(CommandContext<int, _CounterEvent> context) {
    if (context.currentState < 3) {
      final host = context.capability<_FiniteCounterVm>();
      host?.notifyMachineTransition('busy');
      context.emit(context.currentState + 1);
      host?.notifyMachineTransition('idle');
    }
  }
}

final class _ResetCmd extends Command<int, _CounterEvent> {
  @override
  Type get eventType => _Reset;

  @override
  void execute(CommandContext<int, _CounterEvent> context) {
    final host = context.capability<_FiniteCounterVm>();
    context.emit(0);
    host?.notifyMachineNotification('reset');
  }
}

final class _AsyncMachine extends CommandStateMachine<int, String>
    implements
        StateMachineTemporalSpecifiable<
          int,
          dynamic,
          String,
          dynamic,
          dynamic
        > {
  _AsyncMachine() : super(initialState: 0) {
    on(_AsyncCmd());
  }

  @override
  TemporalSpec<int, dynamic, String, dynamic, dynamic>? get temporalSpec =>
      const TemporalSpec.empty();
}

final class _AsyncCmd extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  Future<void> execute(CommandContext<int, String> context) async {
    await Future<void>.delayed(Duration.zero);
    context.emit(context.currentState + 1);
  }
}

final class _TimerMachine extends CommandStateMachine<int, String>
    implements
        StateMachineTemporalSpecifiable<
          int,
          dynamic,
          String,
          dynamic,
          dynamic
        > {
  _TimerMachine() : super(initialState: 0) {
    on(_TimerCmd());
  }

  @override
  TemporalSpec<int, dynamic, String, dynamic, dynamic>? get temporalSpec =>
      const TemporalSpec.empty();
}

final class _TimerCmd extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) {
    Timer(const Duration(milliseconds: 1), () {});
  }
}

final class _UnboundedMachine extends CommandStateMachine<int, String>
    implements
        StateMachineTemporalSpecifiable<
          int,
          dynamic,
          String,
          dynamic,
          dynamic
        > {
  _UnboundedMachine() : super(initialState: 0) {
    on(_UnboundedInc());
  }

  @override
  TemporalSpec<int, dynamic, String, dynamic, dynamic>? get temporalSpec =>
      const TemporalSpec.empty();
}

final class _UnboundedInc extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) =>
      context.emit(context.currentState + 1);
}

final class _PureCounterVm extends CommandStateMachine<int, _CounterEvent> {
  _PureCounterVm() : super(initialState: 0) {
    on(_IncCmd());
    on(_ResetCmd());
  }
}

final class _HiddenStateVm extends CommandStateMachine<int, String> {
  _HiddenStateVm() : super(initialState: 0) {
    on(_HiddenStepCmd(this));
  }

  int _visits = 0;
}

final class _HiddenStepCmd extends Command<int, String> {
  _HiddenStepCmd(this.vm);
  final _HiddenStateVm vm;

  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) {
    vm._visits++;
    if (vm._visits == 3) {
      context.emit(9);
    } else if (context.currentState == 0) {
      context.emit(1);
    } else {
      context.emit(0);
    }
  }
}

void main() {
  test('V-T-SM-TMP-003: conforming finite sync ViewModel passes exhaustive '
      'BFS and fairness-aware liveness check', () {
    final verifier =
        StateMachineVerifier.direct<
          _FiniteCounterVm,
          int,
          dynamic,
          _CounterEvent,
          dynamic,
          dynamic
        >(
          config: DirectFiniteModelConfig(
            create: () => _FiniteCounterVm(
              specFactory: () => TemporalSpec.all([
                TemporalSpec.invariant(
                  'bounded',
                  holds: (s) => s.hasState && s.state! >= 0 && s.state! <= 3,
                ),
                TemporalSpec.transition(
                  'step-or-reset',
                  (prev, next, _) => next == prev + 1 || next == 0,
                ),
                TemporalSpec.leadsTo(
                  'can-reset',
                  trigger: (s) => s.state == 3,
                  target: (s) => s.state == 0,
                ),
              ]),
            ),
            probes: [
              EventProbe.finite(
                name: 'dispatch',
                values: const [_Inc(), _Reset()],
              ),
            ],
            fairness: [FairnessConstraint.weakFair('dispatch(reset)')],
          ),
        );

    final result = verifier.checkModel();
    expect(result.passed, isTrue, reason: result.formatReport());
    expect(result.statesExplored, greaterThanOrEqualTo(4));
  });

  test('V-T-SM-TMP-003: defective invariant and liveness properties report '
      'exact violatedProperty counterexamples', () {
    final safetyVerifier =
        StateMachineVerifier.direct<
          _FiniteCounterVm,
          int,
          dynamic,
          _CounterEvent,
          dynamic,
          dynamic
        >(
          config: DirectFiniteModelConfig(
            create: () => _FiniteCounterVm(
              specFactory: () => TemporalSpec.invariant(
                'below-three',
                holds: (s) => !s.hasState || s.state! < 3,
              ),
            ),
            probes: [
              EventProbe.finite(
                name: 'dispatch',
                values: const [_Inc(), _Reset()],
              ),
            ],
          ),
        );
    final safetyResult = safetyVerifier.checkModel();
    expect(safetyResult.passed, isFalse);
    expect(safetyResult.violatedProperty, 'below-three');
    expect(safetyResult.counterexample.last.state.state, 3);

    // Without reset probe, state 3 cannot return to 0.
    final livenessVerifier =
        StateMachineVerifier.direct<
          _FiniteCounterVm,
          int,
          dynamic,
          _CounterEvent,
          dynamic,
          dynamic
        >(
          config: DirectFiniteModelConfig(
            create: () => _FiniteCounterVm(
              specFactory: () => TemporalSpec.leadsTo(
                'must-reset',
                trigger: (s) => s.state == 3,
                target: (s) => s.state == 0,
              ),
            ),
            probes: [
              EventProbe.finite(name: 'inc', values: const [_Inc()]),
            ],
          ),
        );
    final livenessResult = livenessVerifier.checkModel();
    expect(livenessResult.passed, isFalse);
    expect(livenessResult.violatedProperty, 'must-reset');
    expect(livenessResult.lassoLoopStartIndex, isNotNull);
  });

  test(
    'V-T-SM-TMP-003: async commands, timers, and unbounded state blowup fail '
    'fast with Track B diagnostics',
    () {
      final asyncVerifier =
          StateMachineVerifier.direct<
            _AsyncMachine,
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(
            config: DirectFiniteModelConfig(
              create: _AsyncMachine.new,
              probes: [
                EventProbe.finite(name: 'go', values: const ['go']),
              ],
            ),
          );
      expect(
        asyncVerifier.checkModel,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('TemporalModelBinding'),
          ),
        ),
      );

      final timerVerifier =
          StateMachineVerifier.direct<
            _TimerMachine,
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(
            config: DirectFiniteModelConfig(
              create: _TimerMachine.new,
              probes: [
                EventProbe.finite(name: 'tick', values: const ['t']),
              ],
            ),
          );
      expect(
        timerVerifier.checkModel,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('TemporalModelBinding'),
          ),
        ),
      );

      final unboundedVerifier =
          StateMachineVerifier.direct<
            _UnboundedMachine,
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(
            config: DirectFiniteModelConfig(
              create: _UnboundedMachine.new,
              probes: [
                EventProbe.finite(name: 'inc', values: const ['+']),
              ],
              checker: const ModelChecker(maxStates: 8),
            ),
          );
      expect(
        unboundedVerifier.checkModel,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('maxStates=8'),
          ),
        ),
      );
    },
  );

  test('external spec: lets pure VMs without temporalSpec pass checkModel, '
      'verifyAll, and override machine specs', () async {
    TemporalSpec<int, dynamic, _CounterEvent, dynamic, dynamic> pureSpec() =>
        TemporalSpec.all([
          TemporalSpec.invariant(
            'bounded',
            holds: (s) => s.hasState && s.state! >= 0 && s.state! <= 3,
          ),
          TemporalSpec.leadsTo(
            'can-reset',
            trigger: (s) => s.state == 3,
            target: (s) => s.state == 0,
            allowDispose: true,
          ),
        ]);

    final configVerifier =
        StateMachineVerifier.direct<
          _PureCounterVm,
          int,
          dynamic,
          _CounterEvent,
          dynamic,
          dynamic
        >(
          config: DirectFiniteModelConfig(
            create: _PureCounterVm.new,
            spec: pureSpec,
            probes: [
              EventProbe.finite(
                name: 'dispatch',
                values: const [_Inc(), _Reset()],
              ),
            ],
            fairness: [FairnessConstraint.weakFair('dispatch(reset)')],
          ),
          pbtConfig: const StateMachinePbtConfig(
            runs: 10,
            maxSteps: 10,
            seed: 11,
            checkQuiescence: false,
          ),
        );
    final report = await configVerifier.verifyAll();
    expect(report.passed, isTrue, reason: report.formatSummary());

    final failingVerifier =
        StateMachineVerifier.direct<
          _PureCounterVm,
          int,
          dynamic,
          _CounterEvent,
          dynamic,
          dynamic
        >(
          config: DirectFiniteModelConfig(
            create: _PureCounterVm.new,
            spec: pureSpec,
            probes: [
              EventProbe.finite(
                name: 'dispatch',
                values: const [_Inc(), _Reset()],
              ),
            ],
          ),
          spec: () => TemporalSpec.invariant(
            'strict-cap',
            holds: (s) => s.hasState && s.state! < 3,
          ),
        );
    final failed = failingVerifier.checkModel();
    expect(failed.passed, isFalse);
    expect(failed.violatedProperty, 'strict-cap');

    final machineOverridden =
        StateMachineVerifier.direct<
          _FiniteCounterVm,
          int,
          dynamic,
          _CounterEvent,
          dynamic,
          dynamic
        >(
          config: DirectFiniteModelConfig(
            create: () => _FiniteCounterVm(specFactory: pureSpec),
            probes: [
              EventProbe.finite(
                name: 'dispatch',
                values: const [_Inc(), _Reset()],
              ),
            ],
          ),
          spec: () => TemporalSpec.invariant(
            'override-strict-cap',
            holds: (s) => s.hasState && s.state! < 3,
          ),
        );
    final overriddenResult = machineOverridden.checkModel();
    expect(overriddenResult.passed, isFalse);
    expect(overriddenResult.violatedProperty, 'override-strict-cap');
  });

  test('Track A unifies onto 0-stutter TemporalModelBinding for replay, '
      'hidden-state refinement rejection, and BFS-seeded PBT', () async {
    final config =
        DirectFiniteModelConfig<
          _FiniteCounterVm,
          int,
          dynamic,
          _CounterEvent,
          dynamic,
          dynamic
        >(
          create: () => _FiniteCounterVm(
            specFactory: () => TemporalSpec.invariant(
              'below-three',
              holds: (s) => !s.hasState || s.state! < 3,
            ),
          ),
          probes: [
            EventProbe.finite(
              name: 'dispatch',
              values: const [_Inc(), _Reset()],
            ),
          ],
        );

    final binding = config.toModelBinding();
    expect(binding.allowStuttering, isFalse);
    expect(
      binding.actions.keys,
      containsAll(['dispatch(inc)', 'dispatch(reset)']),
    );

    // Failing Track A model check supports Track B replayCounterexample.
    final failingVerifier = StateMachineVerifier.direct(config: config);
    final modelResult = failingVerifier.checkModel();
    expect(modelResult.passed, isFalse);
    final replay = await failingVerifier.replayCounterexample(modelResult);
    expect(replay.outcome, ReplayOutcome.confirmed);
    expect(replay.violation?.propertyName, 'below-three');

    // Passing Track A verifier supports BFS-prefixed PBT cleanly.
    final bfsVerifier = StateMachineVerifier.direct(
      config:
          DirectFiniteModelConfig<
            _PureCounterVm,
            int,
            dynamic,
            _CounterEvent,
            dynamic,
            dynamic
          >(
            create: _PureCounterVm.new,
            spec: () => TemporalSpec.leadsTo(
              'can-reset',
              trigger: (s) => s.state == 3,
              target: (s) => s.state == 0,
              allowDispose: true,
            ),
            probes: [
              EventProbe.finite(
                name: 'dispatch',
                values: const [_Inc(), _Reset()],
              ),
            ],
            fairness: [FairnessConstraint.weakFair('dispatch(reset)')],
          ),
      pbtConfig: const StateMachinePbtConfig(
        runs: 15,
        maxSteps: 10,
        seed: 31,
        useBfsPrefixes: true,
        requireTriggered: ['can-reset'],
        checkQuiescence: false,
      ),
    );
    final bfsReport = await bfsVerifier.verifyAll();
    expect(bfsReport.passed, isTrue, reason: bfsReport.formatSummary());

    // Hidden-state quotient violation passes shallow BFS but fails
    // checkRefinement() / verifyAll().
    final hiddenVerifier =
        StateMachineVerifier.direct<
          _HiddenStateVm,
          int,
          dynamic,
          String,
          dynamic,
          dynamic
        >(
          config: DirectFiniteModelConfig(
            create: _HiddenStateVm.new,
            spec: () => TemporalSpec.invariant(
              'shallow-zero-one',
              holds: (s) => s.state == 0 || s.state == 1,
            ),
            probes: [
              EventProbe.finite(name: 'step', values: const ['tick']),
            ],
          ),
          pbtConfig: const StateMachinePbtConfig(
            runs: 10,
            maxSteps: 6,
            seed: 5,
            checkQuiescence: false,
          ),
        );
    expect(hiddenVerifier.checkModel().passed, isTrue);
    final refinement = await hiddenVerifier.checkRefinement();
    expect(refinement.passed, isFalse);
    expect(refinement.failure?.kind, RefinementFailureKind.illegalTransition);
  });

  test(
    'Track A rejects scheduleMicrotask inside synchronous command (F-11)',
    () {
      final verifier =
          StateMachineVerifier.direct<
            _MicrotaskMachine,
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(
            config: DirectFiniteModelConfig(
              create: _MicrotaskMachine.new,
              spec: () => TemporalSpec.invariant('ok', holds: (_) => true),
              probes: [
                EventProbe.finite(name: 'go', values: const ['tick']),
              ],
            ),
          );
      expect(verifier.checkModel, throwsStateError);
    },
  );

  test(
    'Track A checkModel handles inferred Never-channel specs and '
    'ExternalChannelMixin with ExtN=Never without TypeError (F-01, F-09)',
    () {
      final verifier = StateMachineVerifier.direct(
        config:
            DirectFiniteModelConfig<
              _NarrowSpecMachine,
              int,
              dynamic,
              String,
              dynamic,
              dynamic
            >(
              create: _NarrowSpecMachine.new,
              probes: [
                EventProbe.finite(name: 'inc', values: const ['inc']),
              ],
            ),
      );
      final result = verifier.checkModel();
      expect(result.passed, isTrue);

      final extVerifier =
          StateMachineVerifier.direct<
            _ExtMixinNeverMachine,
            int,
            Never,
            String,
            Never,
            Never
          >(
            config: DirectFiniteModelConfig(
              create: _ExtMixinNeverMachine.new,
              probes: [
                EventProbe.finite(name: 'inc', values: const ['inc']),
              ],
            ),
          );
      expect(extVerifier.checkModel().passed, isTrue);
    },
  );

  group('Type-inference x Never-channel matrix (zero explicit type args)', () {
    test('unannotated direct checkModel passes conforming narrow and '
        'ExternalChannelMixin hosts and catches defective narrow host', () {
      final passNarrow = StateMachineVerifier.direct(
        // ignore: inference_failure_on_instance_creation
        config: DirectFiniteModelConfig(
          create: _NarrowSpecMachine.new,
          probes: [
            EventProbe<_NarrowSpecMachine, String>.finite(
              name: 'inc',
              values: const ['inc'],
            ),
          ],
        ),
      );
      expect(passNarrow.checkModel().passed, isTrue);

      final passExt = StateMachineVerifier.direct(
        // ignore: inference_failure_on_instance_creation
        config: DirectFiniteModelConfig(
          create: _ExtMixinEmitNeverMachine.new,
          probes: [
            EventProbe<_ExtMixinEmitNeverMachine, String>.finite(
              name: 'inc',
              values: const ['inc'],
            ),
          ],
        ),
      );
      expect(passExt.checkModel().passed, isTrue);

      final failNarrow = StateMachineVerifier.direct(
        // ignore: inference_failure_on_instance_creation
        config: DirectFiniteModelConfig(
          create: _DefectiveNarrowSpecMachine.new,
          probes: [
            EventProbe<_DefectiveNarrowSpecMachine, String>.finite(
              name: 'inc',
              values: const ['inc'],
            ),
          ],
        ),
      );
      final failResult = failNarrow.checkModel();
      expect(failResult.passed, isFalse);
      expect(failResult.violatedProperty, 'bounded');
    });
  });
}

final class _ExtMixinEmitCmd extends Command<int, String> {
  @override
  Type get eventType => String;
  @override
  void execute(CommandContext<int, String> context) {
    final host = context.capability<_ExtMixinEmitNeverMachine>()!;
    host.notifyMachineNotification('n:${context.currentState}');
    host.onExternalEvent(context.currentState);
    if (context.currentState < 2) {
      context.emit(context.currentState + 1);
    }
  }
}

final class _ExtMixinEmitNeverMachine extends CommandStateMachine<int, String>
    with ExternalChannelMixin<int, String, int, String>
    implements
        StateMachineTemporalSpecifiable<int, Never, String, Never, Never> {
  _ExtMixinEmitNeverMachine() : super(initialState: 0) {
    registerCapability<_ExtMixinEmitNeverMachine>(this);
    on(_ExtMixinEmitCmd());
  }

  @override
  void handleExternalEvent(int event) => emitExternalNotification('$event');

  @override
  StateMachineTemporalSpec<int, String> get temporalSpec =>
      StateMachineTemporalSpecs.invariant<int, String>(
        'ext-emit-bounded',
        holds: (s) => !s.hasState || (s.state! >= 0 && s.state! <= 2),
      );
}

final class _DefectiveIncCmd extends Command<int, String> {
  @override
  Type get eventType => String;
  @override
  void execute(CommandContext<int, String> context) {
    if (context.currentState < 3) {
      context.emit(context.currentState + 1);
    }
  }
}

final class _DefectiveNarrowSpecMachine extends CommandStateMachine<int, String>
    implements
        StateMachineTemporalSpecifiable<int, Never, String, Never, Never> {
  _DefectiveNarrowSpecMachine() : super(initialState: 0) {
    on(_DefectiveIncCmd());
  }

  @override
  StateMachineTemporalSpec<int, String> get temporalSpec =>
      StateMachineTemporalSpecs.invariant<int, String>(
        'bounded',
        holds: (s) => !s.hasState || (s.state! >= 0 && s.state! <= 2),
      );
}

final class _SimpleIncCmd extends Command<int, String> {
  @override
  Type get eventType => String;
  @override
  void execute(CommandContext<int, String> context) {
    if (context.currentState < 2) {
      context.emit(context.currentState + 1);
    }
  }
}

final class _NarrowSpecMachine extends CommandStateMachine<int, String>
    implements
        StateMachineTemporalSpecifiable<int, Never, String, Never, Never> {
  _NarrowSpecMachine() : super(initialState: 0) {
    on(_SimpleIncCmd());
  }

  @override
  StateMachineTemporalSpec<int, String> get temporalSpec =>
      StateMachineTemporalSpecs.invariant<int, String>(
        'bounded',
        holds: (s) => !s.hasState || (s.state! >= 0 && s.state! <= 2),
      );
}

final class _ExtMixinNeverMachine extends CommandStateMachine<int, String>
    with ExternalChannelMixin<int, String, int, String>
    implements
        StateMachineTemporalSpecifiable<int, Never, String, Never, Never> {
  _ExtMixinNeverMachine() : super(initialState: 0) {
    on(_SimpleIncCmd());
  }

  @override
  void handleExternalEvent(int event) => emitExternalNotification('$event');

  @override
  StateMachineTemporalSpec<int, String> get temporalSpec =>
      StateMachineTemporalSpecs.invariant<int, String>(
        'ext-bounded',
        holds: (s) => !s.hasState || (s.state! >= 0 && s.state! <= 2),
      );
}

final class _MicrotaskCmd extends Command<int, String> {
  @override
  Type get eventType => String;
  @override
  void execute(CommandContext<int, String> context) {
    scheduleMicrotask(() => context.emit(99));
  }
}

final class _MicrotaskMachine extends CommandStateMachine<int, String> {
  _MicrotaskMachine() : super(initialState: 0) {
    on(_MicrotaskCmd());
  }
}
