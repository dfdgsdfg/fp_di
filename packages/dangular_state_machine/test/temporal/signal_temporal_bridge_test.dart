import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:test/test.dart';

final class _CounterState {
  const _CounterState(this.count, {this.blocked = false});
  final int count;
  final bool blocked;
}

final class _SignalHost implements SignalTemporalSpecifiable<_CounterState> {
  @override
  SignalTemporalSpec<_CounterState> get temporalSpec =>
      SignalTemporalSpecs.invariant<_CounterState>(
        'non-negative-host',
        holds: (s) => s.count >= 0,
      );
}

final class _SetCount extends Command<_CounterState, int> {
  @override
  Type get eventType => int;

  @override
  void execute(CommandContext<_CounterState, int> context) {
    context.emit(_CounterState(context.event, blocked: context.event < 0));
  }
}

final class _CounterMachine extends CommandStateMachine<_CounterState, int> {
  _CounterMachine() : super(initialState: const _CounterState(0)) {
    on(_SetCount());
  }
}

final _doubledSelector = StateSelector<_CounterState?, int>(
  (s) => s.map((v) => (v?.count ?? 0) * 2),
);

void main() {
  setUp(() => TemporalRegistry.enabled = true);
  tearDown(() => TemporalRegistry.enabled = false);

  test('V-T-SM-TMP-007: StateMachineTemporalSpecs lifts SignalTemporalSpec and '
      'SignalTemporalSpecifiable hosts cleanly', () async {
    final signalSpec = SignalTemporalSpecs.invariant<int>(
      'positive',
      holds: (v) => v >= 0,
    );
    final lifted = signalSpec.toStateMachineSpec<int>();
    final liftedHost = signalSpec
        .toHostStateMachineSpec<String, int, Never, Never>();
    final selectorSpec =
        StateMachineTemporalSpecs.fromSelector<
          _CounterState,
          int,
          Never,
          int,
          Never,
          Never
        >(
          (s) => s.count * 2,
          SignalTemporalSpecs.invariant<int>(
            'even-non-neg',
            holds: (v) => v >= 0,
          ),
        );
    final hostSpec =
        StateMachineTemporalSpecs.fromSignalHost<
          _CounterState,
          Never,
          int,
          Never,
          Never
        >(_SignalHost())!;

    final violations = await TemporalTestZone.capture(() async {
      final m1 = _CounterMachine();
      StateMachineTemporalObserver.attach<
        _CounterState,
        Never,
        int,
        Never,
        Never
      >(
        m1,
        spec: StateMachineTemporalSpec<_CounterState, int>.all([
          selectorSpec,
          hostSpec,
        ]),
      );
      await m1.init();
      await m1.addCompletable(3);
      await m1.addCompletable(-1);
      await m1.dispose();

      final m2 = _CounterMachine();
      final obsLifted =
          StateMachineTemporalObserver.attach<
            _CounterState,
            Never,
            int,
            Never,
            Never
          >(m2, spec: lifted.contramapState<_CounterState>((s) => s.count));
      expect(obsLifted.monitor.properties, hasLength(1));
      obsLifted.dispose();

      final obsHost =
          StateMachineTemporalObserver.attach<
            _CounterState,
            String,
            int,
            Never,
            Never
          >(m2, spec: liftedHost.contramapState<_CounterState>((s) => s.count));
      expect(obsHost.monitor.properties, hasLength(1));
      obsHost.dispose();
      await m2.dispose();
    });

    expect(
      violations.where((v) => v.propertyName == 'even-non-neg'),
      isNotEmpty,
    );
    expect(
      violations.where((v) => v.propertyName == 'non-negative-host'),
      isNotEmpty,
    );
  });

  test('V-T-SM-TMP-007: attachStateSignal and attachSelectorSignal observe '
      'machine state.signal and selectBy timelines', () async {
    final violations = await TemporalTestZone.capture(() async {
      final machine = _CounterMachine();
      final stateObs =
          StateMachineTemporalObserver.attachStateSignal<_CounterState>(
            machine,
            spec: SignalTemporalSpecs.invariant<_CounterState?>(
              'state-signal-ok',
              holds: (v) => v == null || !v.blocked,
            ),
          );
      final selectorObs =
          StateMachineTemporalObserver.attachSelectorSignal<_CounterState, int>(
            machine,
            _doubledSelector,
            spec: SignalTemporalSpecs.invariant<int>(
              'selector-signal-ok',
              holds: (v) => v >= 0,
            ),
          );

      await machine.init();
      await machine.addCompletable(4);
      expect(
        selectorObs.monitor.trace.map((s) => s.state).whereType<int>(),
        containsAll([0, 8]),
      );
      await machine.addCompletable(-2);

      stateObs.dispose();
      selectorObs.dispose();
      await machine.dispose();
    });

    expect(
      violations.where((v) => v.propertyName == 'state-signal-ok'),
      isNotEmpty,
    );
    expect(
      violations.where((v) => v.propertyName == 'selector-signal-ok'),
      isNotEmpty,
    );
  });
}
