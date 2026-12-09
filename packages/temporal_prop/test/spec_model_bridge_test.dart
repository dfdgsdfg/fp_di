// V-T-VR-BR-001 .. V-T-VR-BR-005: spec-to-model bridge, refinement
// conformance, trace validation, counterexample replay, and model-guided PBT.
import 'dart:math';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Fixture: alarm device (abstract model state == concrete observation)
// ---------------------------------------------------------------------------

final class DeviceState {
  final bool powered;
  final bool armed;
  final bool alarm;

  const DeviceState({
    this.powered = false,
    this.armed = false,
    this.alarm = false,
  });

  DeviceState copyWith({bool? powered, bool? armed, bool? alarm}) =>
      DeviceState(
        powered: powered ?? this.powered,
        armed: armed ?? this.armed,
        alarm: alarm ?? this.alarm,
      );

  @override
  bool operator ==(Object other) =>
      other is DeviceState &&
      other.powered == powered &&
      other.armed == armed &&
      other.alarm == alarm;

  @override
  int get hashCode => Object.hash(powered, armed, alarm);

  @override
  String toString() =>
      'Device(${powered ? 'P' : 'p'}${armed ? 'A' : 'a'}${alarm ? '!' : '-'})';
}

typedef DeviceSnap = TemporalSnapshot<DeviceState, Never, String, Never, Never>;
typedef DeviceSpec = TemporalSpec<DeviceState, Never, String, Never, Never>;

const _off = DeviceState();
const _on = DeviceState(powered: true);
const _armed = DeviceState(powered: true, armed: true);
const _alarm = DeviceState(powered: true, armed: true, alarm: true);

/// Projects a model state onto the snapshot a `TemporalMonitor` records for
/// `onCreate(initialState)` / `onStateChange(next, event: actionName)`.
DeviceSnap projectDevice(
  DeviceState state, {
  DeviceState? prevState,
  String? actionName,
}) => DeviceSnap(
  stepIndex: 0,
  kind: prevState == null
      ? TemporalStepKind.create
      : TemporalStepKind.transition,
  prevState: prevState,
  state: state,
  hasState: true,
  event: actionName,
);

final DeviceSpec deviceSpec = DeviceSpec.build((spec) {
  spec.invariant(
    'alarmImpliesArmed',
    when: (s) => s.state!.alarm,
    holds: (s) => s.state!.armed,
    whenLabel: 'alarm',
    label: 'armed',
  );
  spec.transition(
    'disarmClearsAlarm',
    (prev, next, s) => s.event != 'disarm' || !next.alarm,
    label: "event == 'disarm' => !alarm'",
  );
  spec.always(
    'armedRequiresPowerOnce',
    (t) => t
        .prop((s) => s.state!.armed, label: 'armed')
        .implies(t.once((s) => s.event == 'powerOn', label: 'event=powerOn')),
  );
  spec.always(
    'historicallyArmedImpliesPowered',
    (t) => t.historicallyExpr(
      t
          .prop((s) => s.state!.armed, label: 'armed')
          .implies(t.prop((s) => s.state!.powered, label: 'powered')),
    ),
  );
  spec.always(
    'alarmPreviouslyArmed',
    (t) => t
        .prop((s) => s.state!.alarm, label: 'alarm')
        .implies(t.previously((s) => s.state!.armed, label: 'armed')),
  );
  spec.always(
    'alarmSinceTrip',
    (t) => t
        .prop((s) => s.state!.alarm, label: 'alarm')
        .implies(
          t.since(
            t.prop((s) => s.state!.armed, label: 'armed'),
            t.prop((s) => s.event == 'trip', label: 'event=trip'),
          ),
        ),
  );
  spec.leadsTo(
    'alarmEventuallyCleared',
    trigger: (s) => s.state!.alarm,
    target: (s) => !s.state!.alarm,
    triggerLabel: 'alarm',
    targetLabel: '!alarm',
  );
}, debugLabel: 'DeviceSpec');

DeviceSpec only(String name) => deviceSpec.where((p) => p.name == name);

TemporalModel<DeviceState> deviceModel({
  bool armWithoutPower = false,
  bool powerOffWhileArmed = false,
  bool tripWithoutArm = false,
  bool disarmKeepsAlarm = false,
  bool resetKeepsAlarm = false,
  List<FairnessConstraint>? fairness,
  List<AlwaysProperty<DeviceState>> invariants = const [],
  List<TemporalProperty<DeviceState>> liveness = const [],
}) => TemporalModel<DeviceState>(
  name: 'Device',
  initialStates: const [_off],
  actions: [
    ModelAction<DeviceState>.deterministic(
      name: 'powerOn',
      guard: (s) => !s.powered,
      step: (s) => s.copyWith(powered: true),
    ),
    ModelAction<DeviceState>.deterministic(
      name: 'powerOff',
      guard: (s) => s.powered && (powerOffWhileArmed || !s.armed),
      step: (s) => s.copyWith(powered: false),
    ),
    ModelAction<DeviceState>.deterministic(
      name: 'arm',
      guard: (s) => (armWithoutPower || s.powered) && !s.armed,
      step: (s) => s.copyWith(armed: true),
    ),
    ModelAction<DeviceState>.deterministic(
      name: 'disarm',
      guard: (s) => s.armed,
      step: (s) =>
          s.copyWith(armed: false, alarm: disarmKeepsAlarm ? s.alarm : false),
    ),
    ModelAction<DeviceState>.deterministic(
      name: 'trip',
      guard: (s) => (tripWithoutArm || s.armed) && !s.alarm,
      step: (s) => s.copyWith(alarm: true),
    ),
    ModelAction<DeviceState>.deterministic(
      name: 'reset',
      guard: (s) => s.alarm,
      step: (s) => s.copyWith(alarm: resetKeepsAlarm),
    ),
  ],
  fairness: fairness ?? [FairnessConstraint.weakFair('reset')],
  invariants: invariants,
  liveness: liveness,
);

/// Replays an abstract trace through a fresh runtime monitor of [spec].
Future<List<TemporalViolation>> monitorTrace(
  DeviceSpec spec,
  List<ModelTraceStep<DeviceState>> trace,
) => TemporalTestZone.capture(() {
  final monitor = spec.createMonitor(name: 'replay');
  monitor.onCreate(initialState: trace.first.state);
  for (final step in trace.skip(1)) {
    monitor.onStateChange(step.state, event: step.actionName);
  }
});

/// Finds the shortest action path (up to [depth]) on which the runtime
/// monitor of [spec] reports a safety violation.
Future<({int length, String property})?> bruteForceShortestViolation(
  TemporalModel<DeviceState> model,
  DeviceSpec spec,
  int depth,
) async {
  var frontier = <List<ModelTraceStep<DeviceState>>>[
    for (final s in model.initialStates)
      [ModelTraceStep<DeviceState>(index: 0, actionName: null, state: s)],
  ];
  for (var d = 0; d <= depth; d++) {
    for (final path in frontier) {
      final v = await monitorTrace(spec, path);
      if (v.isNotEmpty) return (length: d, property: v.first.propertyName);
    }
    frontier = [
      for (final path in frontier)
        for (final a in model.actions)
          if (a.isEnabled(path.last.state))
            for (final next in a.step(path.last.state))
              [
                ...path,
                ModelTraceStep<DeviceState>(
                  index: path.length,
                  actionName: a.name,
                  state: next,
                ),
              ],
    ];
  }
  return null;
}

// ---------------------------------------------------------------------------
// Fixture: concrete device ViewModel
// ---------------------------------------------------------------------------

final class DeviceVM
    with TemporalHostMixin<DeviceState, Never, String, Never, Never> {
  final DeviceSpec? spec;
  final bool startPowered;
  final bool armTrips;
  final bool powerOffWhileArmed;
  final bool disarmKeepsAlarm;
  final bool resetKeepsAlarm;
  final bool disarmTransientAlarm;
  final bool powerOnArms;

  DeviceState _state;

  DeviceVM({
    this.spec,
    this.startPowered = false,
    this.armTrips = false,
    this.powerOffWhileArmed = false,
    this.disarmKeepsAlarm = false,
    this.resetKeepsAlarm = false,
    this.disarmTransientAlarm = false,
    this.powerOnArms = false,
  }) : _state = DeviceState(powered: startPowered) {
    if (spec != null) initTemporalMonitor(initialState: _state);
  }

  @override
  DeviceSpec get temporalSpec => spec!;

  DeviceState get state => _state;

  void _emit(DeviceState next, String event) {
    _state = next;
    recordTemporal((m) => m.onStateChange(next, event: event));
  }

  void powerOn() {
    if (_state.powered) return;
    _emit(_state.copyWith(powered: true, armed: powerOnArms), 'powerOn');
  }

  void powerOff() => _emit(_state.copyWith(powered: false), 'powerOff');

  void arm() => _emit(
    _state.copyWith(armed: true, alarm: armTrips || _state.alarm),
    'arm',
  );

  void disarm() {
    if (disarmTransientAlarm && _state.alarm) {
      _state = _state.copyWith(armed: false);
      final transient = _state;
      recordTemporal((m) => m.onStateChange(transient));
    }
    _emit(
      _state.copyWith(armed: false, alarm: disarmKeepsAlarm && _state.alarm),
      'disarm',
    );
  }

  void trip() => _emit(_state.copyWith(alarm: true), 'trip');

  void reset() => _emit(_state.copyWith(alarm: resetKeepsAlarm), 'reset');

  void dispose() => disposeTemporalMonitor();
}

Map<String, PbtAction<DeviceVM>> deviceActions({
  bool unguardedPowerOn = false,
  bool lenientPowerOff = false,
}) => {
  'powerOn': PbtAction<DeviceVM>.sync(
    'powerOn',
    (vm) => vm.powerOn(),
    guard: unguardedPowerOn ? null : (vm) => !vm.state.powered,
  ),
  'powerOff': PbtAction<DeviceVM>.sync(
    'powerOff',
    (vm) => vm.powerOff(),
    guard: (vm) => vm.state.powered && (lenientPowerOff || !vm.state.armed),
  ),
  'arm': PbtAction<DeviceVM>.sync(
    'arm',
    (vm) => vm.arm(),
    guard: (vm) => vm.state.powered && !vm.state.armed,
  ),
  'disarm': PbtAction<DeviceVM>.sync(
    'disarm',
    (vm) => vm.disarm(),
    guard: (vm) => vm.state.armed,
  ),
  'trip': PbtAction<DeviceVM>.sync(
    'trip',
    (vm) => vm.trip(),
    guard: (vm) => vm.state.armed && !vm.state.alarm,
  ),
  'reset': PbtAction<DeviceVM>.sync(
    'reset',
    (vm) => vm.reset(),
    guard: (vm) => vm.state.alarm,
  ),
};

TemporalRefinement<DeviceVM, DeviceState> deviceRefinement(
  DeviceVM Function() create, {
  TemporalModel<DeviceState>? model,
  Map<String, PbtAction<DeviceVM>>? actions,
}) => TemporalRefinement<DeviceVM, DeviceState>(
  model: model ?? deviceModel(),
  create: (_, _) => create(),
  abstractOf: (vm) => vm.state,
  actions: actions ?? deviceActions(),
  dispose: (vm) => vm.dispose(),
);

ModelTraceStep<DeviceState> st(int i, String? action, DeviceState s) =>
    ModelTraceStep<DeviceState>(index: i, actionName: action, state: s);

// ---------------------------------------------------------------------------
// Fixture: 5-digit vault (deep guarded stage)
// ---------------------------------------------------------------------------

const _vaultCode = [3, 1, 4, 1, 0];
const _vaultButtons = 5;

final class VaultState {
  final int stage;
  final bool drained;

  const VaultState(this.stage, {this.drained = false});

  @override
  bool operator ==(Object other) =>
      other is VaultState && other.stage == stage && other.drained == drained;

  @override
  int get hashCode => Object.hash(stage, drained);

  @override
  String toString() => 'Vault(stage=$stage${drained ? ', drained' : ''})';
}

final class VaultObs {
  final int stage;
  final int balance;

  const VaultObs(this.stage, this.balance);

  @override
  String toString() => 'VaultObs(stage=$stage, balance=$balance)';
}

typedef VaultSpec = TemporalSpec<VaultObs, Never, String, Never, Never>;

final VaultSpec vaultSpec = VaultSpec.build((spec) {
  spec.invariant(
    'withdrawKeepsBalanceNonNegative',
    when: (s) => s.event == 'withdraw',
    holds: (s) => s.state!.balance >= 0,
    whenLabel: 'event=withdraw',
    label: 'balance >= 0',
  );
});

final TemporalModel<VaultState> vaultModel = TemporalModel<VaultState>(
  name: 'Vault',
  initialStates: const [VaultState(0)],
  actions: [
    for (var d = 0; d < _vaultButtons; d++)
      ModelAction<VaultState>.deterministic(
        name: 'press$d',
        guard: (s) => s.stage < _vaultCode.length,
        step: (s) => VaultState(
          d == _vaultCode[s.stage] ? s.stage + 1 : 0,
          drained: s.drained,
        ),
      ),
    ModelAction<VaultState>.deterministic(
      name: 'withdraw',
      guard: (s) => s.stage == _vaultCode.length && !s.drained,
      step: (s) => const VaultState(0, drained: true),
    ),
  ],
);

final class VaultVM
    with TemporalHostMixin<VaultObs, Never, String, Never, Never> {
  final bool overdraw;
  int stage = 0;
  int balance = 100;
  bool drained = false;

  VaultVM({this.overdraw = false}) {
    initTemporalMonitor(initialState: VaultObs(stage, balance));
  }

  @override
  VaultSpec get temporalSpec => vaultSpec;

  void press(int digit) {
    if (stage >= _vaultCode.length) return;
    stage = digit == _vaultCode[stage] ? stage + 1 : 0;
    recordTemporal((m) => m.onStateChange(VaultObs(stage, balance)));
  }

  void withdraw() {
    if (stage != _vaultCode.length || drained) return;
    balance -= overdraw ? 150 : 100;
    drained = true;
    stage = 0;
    recordTemporal(
      (m) => m.onStateChange(VaultObs(stage, balance), event: 'withdraw'),
    );
  }

  void dispose() => disposeTemporalMonitor();
}

TemporalRefinement<VaultVM, VaultState> vaultRefinement({
  bool overdraw = false,
}) => TemporalRefinement<VaultVM, VaultState>(
  model: vaultModel,
  create: (_, _) => VaultVM(overdraw: overdraw),
  abstractOf: (vm) => VaultState(vm.stage, drained: vm.drained),
  // Concrete actions carry no guards: toGenerator adds the model guards.
  actions: {
    for (var d = 0; d < _vaultButtons; d++)
      'press$d': PbtAction<VaultVM>.sync('press$d', (vm) => vm.press(d)),
    'withdraw': PbtAction<VaultVM>.sync('withdraw', (vm) => vm.withdraw()),
  },
  dispose: (vm) => vm.dispose(),
  interleaving: AsyncInterleavingMode.sequential,
);

void main() {
  group('PastEvaluator state snapshot (PastStateKey)', () {
    TemporalExpr<int> atom(int bit) =>
        prop<int>((x) => (x >> bit) & 1 == 1, label: 'b$bit');

    final formula = since(atom(0), atom(1))
        .and(once(atom(2)))
        .or(previously(historically(atom(3))))
        .implies(atom(0).not().or(previously(atom(1))));

    test('restore reproduces the exact future verdict sequence', () {
      final rng = Random(7);
      for (var trial = 0; trial < 200; trial++) {
        final eval = PastEvaluator.compile(formula);
        final prefix = [
          for (var i = 0; i < rng.nextInt(8); i++) rng.nextInt(16),
        ];
        final suffix = [
          for (var i = 0; i < 1 + rng.nextInt(8); i++) rng.nextInt(16),
        ];
        for (final x in prefix) {
          eval.step(x);
        }
        final key = eval.captureState();
        final first = [for (final x in suffix) eval.step(x)];
        eval.restoreState(key);
        final second = [for (final x in suffix) eval.step(x)];
        expect(second, first);

        final fresh = PastEvaluator.compile(formula)..restoreState(key);
        expect([for (final x in suffix) fresh.step(x)], first);
        expect(fresh.captureState(), isNot(same(key)));
      }
    });

    test('keys are value-equal and exclude step-local telemetry', () {
      final a = PastEvaluator.compile(formula);
      final b = PastEvaluator.compile(formula);
      for (final x in [3, 1, 12, 0]) {
        a.step(x);
        b.step(x);
      }
      expect(a.captureState(), b.captureState());
      expect(a.captureState().hashCode, b.captureState().hashCode);
      expect(
        a.stateBitCount,
        5,
      ); // since, once, previously, historically, previously
      expect(a.captureState().bitCount, 5);
    });

    test(
      'propositional evaluators hold zero bits; wrong sizes are rejected',
      () {
        final eval = PastEvaluator.compile(
          atom(0).and(atom(1)).implies(atom(2)),
        );
        expect(eval.stateBitCount, 0);
        expect(eval.captureState(), PastStateKey.empty);
        expect(
          () => PastEvaluator.compile(
            once(atom(0)),
          ).restoreState(PastStateKey.empty),
          throwsArgumentError,
        );
      },
    );

    test('keys support more than 64 past-time nodes', () {
      var expr = atom(0);
      for (var i = 0; i < 100; i++) {
        expr = previously(expr);
      }
      final eval = PastEvaluator.compile(expr);
      expect(eval.stateBitCount, 100);
      for (var i = 0; i < 100; i++) {
        eval.step(i.isEven ? 1 : 0);
      }
      final key = eval.captureState();
      expect(key.bitCount, 100);
      expect(PastStateKey.fromBits(key.toBits()), key);
      final copy = PastEvaluator.compile(expr)..restoreState(key);
      final outputs = [for (var i = 0; i < 120; i++) eval.step(0)];
      expect([for (var i = 0; i < 120; i++) copy.step(0)], outputs);
      // The 100th-previous input (step 0, even => 1) surfaces after 100 steps.
      expect(outputs.contains(true), isTrue);
    });
  });

  group(
    'V-T-VR-BR-001 TemporalModel.withSpec projection + past-time product',
    () {
      const checker = ModelChecker();

      test(
        'conforming model passes the full spec; result keeps state type M',
        () {
          final lifted = deviceModel().withSpec(
            deviceSpec,
            project: projectDevice,
          );
          expect(lifted, isA<TemporalModel<DeviceState>>());
          expect(lifted.invariants, isEmpty);
          expect(lifted.pathInvariants.map((p) => p.name), [
            'alarmImpliesArmed',
            'armedRequiresPowerOnce',
            'historicallyArmedImpliesPowered',
            'alarmPreviouslyArmed',
            'alarmSinceTrip',
          ]);
          expect(lifted.transitions.map((p) => p.name), ['disarmClearsAlarm']);
          expect(lifted.liveness.map((p) => p.name), [
            'alarmEventuallyCleared',
          ]);

          final ModelCheckResult<DeviceState> result = checker.verify(lifted);
          expect(result.passed, isTrue, reason: result.formatReport());
          expect(result.truncated, isFalse);

          final viaChecker = checker.verifyWithSpec(
            deviceModel(),
            deviceSpec,
            project: projectDevice,
          );
          expect(viaChecker.passed, isTrue);
          expect(viaChecker.statesExplored, result.statesExplored);
        },
      );

      test('stateless specs lift with zero state-space overhead', () {
        final base = checker.verify(deviceModel());
        final stateless = deviceSpec.where(
          (p) =>
              p.name == 'alarmImpliesArmed' ||
              p.name == 'disarmClearsAlarm' ||
              p.name == 'alarmEventuallyCleared',
        );
        final lifted = deviceModel().withSpec(
          stateless,
          project: projectDevice,
        );
        expect(lifted.pathInvariants.map((p) => p.name), ['alarmImpliesArmed']);
        final result = checker.verify(lifted);
        expect(result.passed, isTrue);
        expect(result.statesExplored, base.statesExplored);
        expect(result.transitionsExplored, base.transitionsExplored);
      });

      final defects =
          <String, ({TemporalModel<DeviceState> model, int length})>{
            'alarmImpliesArmed': (
              model: deviceModel(disarmKeepsAlarm: true),
              length: 4,
            ),
            'disarmClearsAlarm': (
              model: deviceModel(disarmKeepsAlarm: true),
              length: 4,
            ),
            'armedRequiresPowerOnce': (
              model: deviceModel(armWithoutPower: true),
              length: 1,
            ),
            'historicallyArmedImpliesPowered': (
              model: deviceModel(powerOffWhileArmed: true),
              length: 3,
            ),
            'alarmPreviouslyArmed': (
              model: deviceModel(tripWithoutArm: true),
              length: 1,
            ),
            'alarmSinceTrip': (
              model: deviceModel(disarmKeepsAlarm: true),
              length: 4,
            ),
          };

      for (final entry in defects.entries) {
        final name = entry.key;
        test('defective model fails "$name" with a shortest trace matching the '
            'runtime monitor', () async {
          final spec = only(name);
          final model = entry.value.model;
          final result = checker.verify(
            model.withSpec(spec, project: projectDevice),
          );

          expect(result.passed, isFalse);
          expect(result.violatedProperty, name);
          expect(result.counterexample.length - 1, entry.value.length);
          expect(result.counterexample.first.state, _off);

          // The runtime monitor (PastEvaluator) flags the same property exactly
          // at the last step of the model counterexample, and not before.
          final violations = await monitorTrace(spec, result.counterexample);
          expect(violations, isNotEmpty);
          expect(violations.first.propertyName, name);
          expect(violations.first.stepIndex, result.counterexample.length - 1);
          final shorter = await monitorTrace(
            spec,
            result.counterexample.sublist(0, result.counterexample.length - 1),
          );
          expect(shorter, isEmpty);

          // No shorter path violates the spec in the runtime monitor.
          final brute = await bruteForceShortestViolation(
            model,
            spec,
            entry.value.length,
          );
          expect(brute, isNotNull);
          expect(brute!.length, entry.value.length);
          expect(brute.property, name);

          // The same model passes once the defective property is removed.
          expect(
            checker
                .verify(
                  model.withSpec(
                    DeviceSpec(properties: const []),
                    project: projectDevice,
                  ),
                )
                .passed,
            isTrue,
          );
        });
      }

      test(
        'conforming model agrees with the runtime monitor on every path up to '
        'depth 6',
        () async {
          final safety = deviceSpec.where((p) => p.kindLabel != 'LeadsTo');
          expect(
            await bruteForceShortestViolation(deviceModel(), safety, 6),
            isNull,
          );
          expect(
            checker
                .verify(deviceModel().withSpec(safety, project: projectDevice))
                .passed,
            isTrue,
          );
        },
      );

      test('liveness lifts with fairness: defective reset yields a lasso', () {
        final result = checker.verify(
          deviceModel(
            resetKeepsAlarm: true,
          ).withSpec(only('alarmEventuallyCleared'), project: projectDevice),
        );
        expect(result.passed, isFalse);
        expect(result.violatedProperty, 'alarmEventuallyCleared');
        expect(result.violationKind, 'LeadsTo');
        expect(result.lassoLoopStartIndex, isNotNull);
        expect(result.counterexample.last.state, _alarm);
      });

      test(
        'liveness lassos and past-time guards work in product mode',
        () async {
          final defective = deviceModel(resetKeepsAlarm: true);
          final lifted = defective.withSpec(deviceSpec, project: projectDevice);
          expect(lifted.pathInvariants, isNotEmpty);
          final result = checker.verify(lifted);
          expect(result.passed, isFalse);
          expect(result.violatedProperty, 'alarmEventuallyCleared');
          expect(result.lassoLoopStartIndex, isNotNull);
          expect(result.counterexample.last.state, _alarm);
          expect(
            validateTrace(defective, result.counterexample).isValid,
            isTrue,
          );
          // The safety part of the same spec holds on every lasso prefix.
          final safety = deviceSpec.where((p) => p.kindLabel != 'LeadsTo');
          expect(await monitorTrace(safety, result.counterexample), isEmpty);

          // An invariant whose `when` guard is past-time.
          final guarded = DeviceSpec(
            properties: [
              TemporalProperty.always<DeviceSnap>(
                'onceTrippedStaysPowered',
                prop<DeviceSnap>((s) => s.state!.powered, label: 'powered'),
                when: once(
                  prop<DeviceSnap>((s) => s.event == 'trip', label: 'trip'),
                ),
              ),
            ],
          );
          final guardedResult = checker.verify(
            deviceModel().withSpec(guarded, project: projectDevice),
          );
          expect(guardedResult.passed, isFalse);
          expect(guardedResult.violatedProperty, 'onceTrippedStaysPowered');
          expect(guardedResult.counterexample.map((s) => s.actionName), [
            null,
            'powerOn',
            'arm',
            'trip',
            'disarm',
            'powerOff',
          ]);
          final monitored = await monitorTrace(
            guarded,
            guardedResult.counterexample,
          );
          expect(monitored.single.propertyName, 'onceTrippedStaysPowered');
          expect(monitored.single.stepIndex, 5);
        },
      );

      test('past-time verdicts are checked on every edge, not only on newly '
          'discovered product states', () {
        // 0 -a-> 1 -c-> 3 and 0 -b-> 2 -d-> 3. Both edges into 3 produce the
        // same history bits, but only the edge from 2 violates.
        final model = TemporalModel<int>(
          name: 'Converging',
          initialStates: const [0],
          actions: [
            ModelAction<int>.deterministic(
              name: 'a',
              guard: (s) => s == 0,
              step: (_) => 1,
            ),
            ModelAction<int>.deterministic(
              name: 'b',
              guard: (s) => s == 0,
              step: (_) => 2,
            ),
            ModelAction<int>.deterministic(
              name: 'c',
              guard: (s) => s == 1,
              step: (_) => 3,
            ),
            ModelAction<int>.deterministic(
              name: 'd',
              guard: (s) => s == 2,
              step: (_) => 3,
            ),
          ],
          invariants: [
            TemporalProperty.always<int>(
              'threeRequiresPreviouslyOne',
              prop<int>(
                (s) => s == 3,
                label: 'is3',
              ).implies(previously(prop<int>((s) => s == 1, label: 'is1'))),
            ),
          ],
        );
        final result = checker.verify(model);
        expect(result.passed, isFalse);
        expect(result.violatedProperty, 'threeRequiresPreviouslyOne');
        expect(result.counterexample.map((s) => s.actionName), [
          null,
          'b',
          'd',
        ]);
        expect(result.counterexample.map((s) => s.state), [0, 2, 3]);
      });

      test('path invariants see prevState and actionName', () {
        final model = deviceModel().copyWith(
          pathInvariants: [
            TemporalProperty.always<ModelPathContext<DeviceState>>(
              'noTripRightAfterArm',
              prop<ModelPathContext<DeviceState>>(
                (c) => c.actionName == 'trip',
                label: 'trip',
              ).implies(
                previously(
                  prop<ModelPathContext<DeviceState>>(
                    (c) => c.actionName == 'arm',
                    label: 'arm',
                  ),
                ).not(),
              ),
            ),
          ],
        );
        final result = checker.verify(model);
        expect(result.passed, isFalse);
        expect(result.counterexample.map((s) => s.actionName), [
          null,
          'powerOn',
          'arm',
          'trip',
        ]);
      });

      test(
        'rejects duplicate property names and unsupported past-time kinds',
        () {
          final model = deviceModel(
            invariants: [
              TemporalProperty.invariant<DeviceState>(
                'alarmImpliesArmed',
                (s) => !s.alarm || s.armed,
              ),
            ],
          );
          expect(
            () => model.withSpec(deviceSpec, project: projectDevice),
            throwsArgumentError,
          );
          // A second lift of the same spec also collides with the first.
          final liftedOnce = deviceModel().withSpec(
            deviceSpec,
            project: projectDevice,
          );
          expect(
            () => liftedOnce.withSpec(
              only('alarmSinceTrip'),
              project: projectDevice,
            ),
            throwsArgumentError,
          );
          expect(
            () => liftedOnce.withSpec(
              only('alarmImpliesArmed'),
              project: projectDevice,
            ),
            throwsArgumentError,
          );

          final pastTransition = DeviceSpec(
            properties: [
              TemporalProperty.transition<DeviceSnap>(
                'pastTransition',
                once(prop<DeviceSnap>((s) => s.event == 'arm', label: 'arm')),
              ),
            ],
          );
          expect(
            () =>
                deviceModel().withSpec(pastTransition, project: projectDevice),
            throwsUnsupportedError,
          );
        },
      );
    },
  );

  group('V-T-VR-BR-002 runRefinementCheck conformance + DDMin', () {
    test('conforming VM passes with guard agreement', () async {
      final result = await runRefinementCheck(
        deviceRefinement(() => DeviceVM(spec: deviceSpec)),
        runs: 60,
        maxSteps: 15,
        seed: 11,
        checkGuards: true,
      );
      expect(result.passed, isTrue, reason: result.formatReport());
      expect(result.runsCompleted, 60);
      expect(result.actionStats['reset']!.executed, greaterThan(0));
    });

    test('initial-state defect reports allowed initial states', () async {
      final result = await runRefinementCheck(
        deviceRefinement(() => DeviceVM(startPowered: true)),
        runs: 5,
        seed: 1,
      );
      expect(result.passed, isFalse);
      final f = result.failure!;
      expect(f.kind, RefinementFailureKind.initialState);
      expect(f.prevM, isNull);
      expect(f.actualNextM, _on);
      expect(f.allowedNextStates, [_off]);
      expect(f.minimalSteps, isEmpty);
    });

    test('transition-target defect is shrunk to [powerOn, arm]', () async {
      final result = await runRefinementCheck(
        deviceRefinement(() => DeviceVM(armTrips: true)),
        runs: 50,
        maxSteps: 20,
        seed: 3,
      );
      expect(result.passed, isFalse);
      final f = result.failure!;
      expect(f.kind, RefinementFailureKind.illegalTransition);
      expect(f.actionName, 'arm');
      expect(f.prevState, _on);
      expect(f.actualNextState, _alarm);
      expect(f.allowedNextStates, [_armed]);
      expect(f.minimalActionNames, ['powerOn', 'arm']);
      expect(f.originalStepCount, greaterThanOrEqualTo(2));
    });

    test('guard disagreement fails with checkGuards; drifted step fails '
        'without it', () async {
      final refinement = deviceRefinement(
        () => DeviceVM(),
        actions: deviceActions(lenientPowerOff: true),
      );
      final guarded = await runRefinementCheck(
        refinement,
        runs: 50,
        maxSteps: 20,
        seed: 5,
        checkGuards: true,
      );
      expect(guarded.passed, isFalse);
      final g = guarded.failure!;
      expect(g.kind, RefinementFailureKind.guardMismatch);
      expect(g.actionName, 'powerOff');
      expect(g.prevState, _armed);
      expect(g.allowedNextStates, isEmpty);
      expect(g.minimalActionNames, ['powerOn', 'arm']);

      final unguarded = await runRefinementCheck(
        refinement,
        runs: 50,
        maxSteps: 20,
        seed: 5,
      );
      expect(unguarded.passed, isFalse);
      final u = unguarded.failure!;
      expect(u.kind, RefinementFailureKind.illegalTransition);
      expect(u.actionName, 'powerOff');
      expect(u.allowedNextStates, isEmpty);
      expect(u.minimalActionNames, ['powerOn', 'arm', 'powerOff']);
    });

    test('attached TemporalMonitor violations fail and shrink', () async {
      final result = await runRefinementCheck(
        deviceRefinement(
          () => DeviceVM(spec: deviceSpec, disarmTransientAlarm: true),
        ),
        runs: 80,
        maxSteps: 20,
        seed: 9,
      );
      expect(result.passed, isFalse);
      final f = result.failure!;
      expect(f.kind, RefinementFailureKind.temporalViolation);
      expect(f.temporalViolation!.propertyName, 'alarmImpliesArmed');
      expect(f.actionName, 'disarm');
      expect(f.minimalActionNames, ['powerOn', 'arm', 'trip', 'disarm']);
    });

    test('stuttering concrete no-ops pass only with allowStuttering', () async {
      final refinement = deviceRefinement(
        () => DeviceVM(),
        actions: deviceActions(unguardedPowerOn: true),
      );
      final strict = await runRefinementCheck(
        refinement,
        runs: 40,
        maxSteps: 12,
        seed: 2,
      );
      expect(strict.passed, isFalse);
      expect(strict.failure!.kind, RefinementFailureKind.illegalTransition);
      expect(strict.failure!.actionName, 'powerOn');
      expect(strict.failure!.minimalActionNames, ['powerOn', 'powerOn']);

      final lenient = await runRefinementCheck(
        refinement,
        runs: 40,
        maxSteps: 12,
        seed: 2,
        allowStuttering: true,
      );
      expect(lenient.passed, isTrue, reason: lenient.formatReport());
    });

    test('unknown action bindings are rejected', () {
      final refinement = deviceRefinement(
        () => DeviceVM(),
        actions: {
          ...deviceActions(),
          'explode': PbtAction<DeviceVM>.sync('explode', (_) {}),
        },
      );
      expect(() => runRefinementCheck(refinement), throwsArgumentError);
    });
  });

  group('V-T-VR-BR-003 validateTrace', () {
    final model = deviceModel();

    test('valid traces pass', () {
      final r = validateTrace(model, [
        st(0, null, _off),
        st(1, 'powerOn', _on),
        st(2, 'arm', _armed),
        st(3, 'trip', _alarm),
        st(4, 'reset', _armed),
        st(5, 'disarm', _on),
      ]);
      expect(r.isValid, isTrue);
      expect(r.firstInvalidIndex, isNull);
    });

    test('stuttering steps pass only with allowStuttering', () {
      final trace = [
        st(0, null, _off),
        st(1, 'powerOn', _on),
        st(2, null, _on),
        st(3, 'arm', _armed),
        st(4, 'arm', _armed),
        st(5, 'internalRefresh', _armed),
      ];
      final strict = validateTrace(model, trace);
      expect(strict.isValid, isFalse);
      expect(strict.firstInvalidIndex, 2);
      expect(strict.reason, contains('allowStuttering is false'));

      final lenient = validateTrace(model, trace, allowStuttering: true);
      expect(lenient.isValid, isTrue);
      expect(lenient.stutterSteps, 3);
    });

    test('invalid traces pinpoint the first invalid step', () {
      final badInit = validateTrace(model, [st(0, null, _on)]);
      expect(badInit.isValid, isFalse);
      expect(badInit.firstInvalidIndex, 0);
      expect(badInit.allowedNextStates, [_off]);

      final unknown = validateTrace(model, [
        st(0, null, _off),
        st(1, 'powerOn', _on),
        st(2, 'teleport', _alarm),
      ]);
      expect(unknown.firstInvalidIndex, 2);
      expect(unknown.reason, contains('Unknown model action'));

      final disabled = validateTrace(model, [
        st(0, null, _off),
        st(1, 'powerOn', _on),
        st(2, 'trip', const DeviceState(powered: true, alarm: true)),
      ]);
      expect(disabled.firstInvalidIndex, 2);
      expect(disabled.reason, contains('not enabled'));
      expect(disabled.allowedNextStates, isEmpty);

      final illegal = validateTrace(model, [
        st(0, null, _off),
        st(1, 'powerOn', _on),
        st(2, 'arm', _alarm),
        st(3, 'reset', _armed),
      ]);
      expect(illegal.firstInvalidIndex, 2);
      expect(illegal.allowedNextStates, [_armed]);

      final empty = validateTrace(model, const <ModelTraceStep<DeviceState>>[]);
      expect(empty.isValid, isFalse);
      expect(empty.firstInvalidIndex, 0);
    });

    test('model-checker counterexamples validate against their own model', () {
      final defective = deviceModel(disarmKeepsAlarm: true);
      final result = const ModelChecker().verify(
        defective.withSpec(only('alarmImpliesArmed'), project: projectDevice),
      );
      expect(validateTrace(defective, result.counterexample).isValid, isTrue);
      final r = validateTrace(model, result.counterexample);
      expect(r.isValid, isFalse);
      expect(r.firstInvalidIndex, 4);
      expect(r.allowedNextStates, [_on]);
    });
  });

  group('V-T-VR-BR-004 replayModelCounterexample', () {
    const checker = ModelChecker();
    final safetyCx = checker.verify(
      deviceModel(
        disarmKeepsAlarm: true,
      ).withSpec(only('alarmImpliesArmed'), project: projectDevice),
    );
    final livenessCx = checker.verify(
      deviceModel(
        disarmKeepsAlarm: true,
        fairness: [
          FairnessConstraint.weakFair('disarm'),
          FairnessConstraint.weakFair('arm'),
          FairnessConstraint.weakFair('powerOn'),
        ],
      ).withSpec(only('alarmEventuallyCleared'), project: projectDevice),
    );

    test('safety prefix: confirmed / diverged / notReproduced', () async {
      expect(safetyCx.counterexample.length, 5);
      final buggy = await replayModelCounterexample(
        deviceRefinement(
          () => DeviceVM(spec: deviceSpec, disarmKeepsAlarm: true),
        ),
        safetyCx,
      );
      expect(buggy.outcome, ReplayOutcome.confirmed);
      expect(buggy.violation!.propertyName, 'alarmImpliesArmed');
      expect(buggy.violationStepIndex, 4);

      final fixed = await replayModelCounterexample(
        deviceRefinement(() => DeviceVM(spec: deviceSpec)),
        safetyCx,
      );
      expect(fixed.outcome, ReplayOutcome.diverged);
      expect(fixed.divergedStepIndex, 4);
      expect(
        fixed.expectedState,
        const DeviceState(powered: true, alarm: true),
      );
      expect(fixed.actualState, _on);

      final early = await replayModelCounterexample(
        deviceRefinement(() => DeviceVM(spec: deviceSpec, powerOnArms: true)),
        safetyCx,
      );
      expect(early.outcome, ReplayOutcome.diverged);
      expect(early.divergedStepIndex, 1);

      final unmonitored = deviceRefinement(
        () => DeviceVM(disarmKeepsAlarm: true),
      );
      final silent = await replayModelCounterexample(unmonitored, safetyCx);
      expect(silent.outcome, ReplayOutcome.notReproduced);
      expect(silent.matchedSteps, 5);
      final abstractHit = await replayModelCounterexample(
        unmonitored,
        safetyCx,
        confirmOnAbstractMatch: true,
      );
      expect(abstractHit.outcome, ReplayOutcome.confirmed);
    });

    test(
      'spurious model invariant is notReproduced on a conforming VM',
      () async {
        final spurious = checker.verify(
          deviceModel(
            invariants: [
              TemporalProperty.invariant<DeviceState>(
                'alarmNeverRaised',
                (s) => !s.alarm,
              ),
            ],
          ),
        );
        final r = await replayModelCounterexample(
          deviceRefinement(() => DeviceVM(spec: deviceSpec)),
          spurious,
        );
        expect(r.outcome, ReplayOutcome.notReproduced);
        expect(r.modelProperty, 'alarmNeverRaised');
      },
    );

    test(
      'liveness lasso: unrolled cycle confirmed / diverged / notReproduced',
      () async {
        final loop = livenessCx.lassoLoopStartIndex!;
        final cycle = livenessCx.counterexample.length - loop - 1;
        expect(cycle, greaterThan(0));

        final livenessSpec = only('alarmEventuallyCleared');
        final buggy = await replayModelCounterexample(
          deviceRefinement(
            () => DeviceVM(spec: livenessSpec, disarmKeepsAlarm: true),
          ),
          livenessCx,
          lassoUnrolls: 3,
        );
        expect(buggy.outcome, ReplayOutcome.confirmed);
        expect(buggy.violation!.propertyName, 'alarmEventuallyCleared');
        expect(buggy.replayedTrace.length, loop + 1 + 3 * cycle);

        final fixed = await replayModelCounterexample(
          deviceRefinement(() => DeviceVM(spec: livenessSpec)),
          livenessCx,
        );
        expect(fixed.outcome, ReplayOutcome.diverged);
        expect(fixed.divergedStepIndex, loop + 1);
        expect(fixed.divergedCounterexampleIndex, loop + 1);

        final silent = await replayModelCounterexample(
          deviceRefinement(() => DeviceVM(disarmKeepsAlarm: true)),
          livenessCx,
        );
        expect(silent.outcome, ReplayOutcome.notReproduced);
      },
    );

    test('stuttering lasso with an empty cycle checks quiescence', () async {
      final eventuallySpec = DeviceSpec.build((spec) {
        spec.eventually('eventuallyPowered', (s) => s.state!.powered);
      });
      final cx = checker.verify(
        deviceModel(
          fairness: const [],
        ).withSpec(eventuallySpec, project: projectDevice),
      );
      expect(cx.passed, isFalse);
      expect(cx.lassoLoopStartIndex, cx.counterexample.length - 1);

      final r = await replayModelCounterexample(
        deviceRefinement(() => DeviceVM(spec: eventuallySpec)),
        cx,
      );
      expect(r.outcome, ReplayOutcome.confirmed);
      expect(r.violation!.propertyName, 'eventuallyPowered');
    });

    test('rejects passing results, unbound actions, and bad unroll counts', () {
      final passing = checker.verify(deviceModel());
      final refinement = deviceRefinement(() => DeviceVM());
      expect(
        () => replayModelCounterexample(refinement, passing),
        throwsArgumentError,
      );
      final partial = deviceRefinement(
        () => DeviceVM(),
        actions: Map.of(deviceActions())..remove('disarm'),
      );
      expect(
        () => replayModelCounterexample(partial, safetyCx),
        throwsArgumentError,
      );
      expect(
        () =>
            replayModelCounterexample(refinement, livenessCx, lassoUnrolls: 0),
        throwsArgumentError,
      );
      expect(
        () => replayModelCounterexample(
          refinement,
          ModelCheckResult<DeviceState>(
            modelName: 'x',
            passed: false,
            truncated: false,
            statesExplored: 0,
            transitionsExplored: 0,
            maxDepthReached: 0,
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('V-T-VR-BR-005 toGenerator + BFS-prefix seeding', () {
    const checker = ModelChecker();
    bool unlocked(VaultState s) => s.stage == _vaultCode.length && !s.drained;
    const deepPrefix = ['press3', 'press1', 'press4', 'press1', 'press0'];

    test('extractShortestPrefixes is deterministic and shortest', () {
      expect(checker.extractShortestPrefixes(vaultModel, target: unlocked), [
        deepPrefix,
      ]);
      expect(checker.extractShortestPrefixes(vaultModel, maxPrefixes: 2), [
        ['press3'],
        ['press3', 'press1'],
      ]);
      expect(
        checker.extractShortestPrefixes(
          vaultModel,
          target: (s) => s.stage == 0 && !s.drained,
        ),
        [<String>[]],
      );
      expect(
        checker.extractShortestPrefixes(
          vaultModel,
          target: (s) => s.stage == 9,
        ),
        isEmpty,
      );
      expect(
        checker.extractShortestPrefixes(vaultModel, maxPrefixes: 0),
        isEmpty,
      );
      expect(
        const ModelChecker(
          maxDepth: 3,
        ).extractShortestPrefixes(vaultModel, target: unlocked),
        isEmpty,
      );
    });

    test('random walks leave the deep-stage property vacuous', () async {
      final generator = vaultRefinement().toGenerator(
        defaultRuns: 30,
        defaultMaxSteps: 12,
        requireTriggered: const ['withdrawKeepsBalanceNonNegative'],
      );
      expect(generator.initialPrefixes, isEmpty);
      final res = await runTemporalGenerator(generator, seed: 2026);
      expect(res.passed, isFalse);
      expect(res.vacuityFailure, isNotNull);

      final buggyRandom = await runTemporalGenerator(
        vaultRefinement(
          overdraw: true,
        ).toGenerator(defaultRuns: 30, defaultMaxSteps: 12),
        seed: 2026,
      );
      expect(buggyRandom.passed, isTrue, reason: 'random walk found the bug');
    });

    test(
      'BFS prefixes reach the deep stage non-vacuously with model guards',
      () async {
        final generator = vaultRefinement().toGenerator(
          useBfsPrefixes: true,
          prefixTarget: unlocked,
          defaultRuns: 30,
          defaultMaxSteps: 12,
          requireTriggered: const ['withdrawKeepsBalanceNonNegative'],
        );
        expect(generator.initialPrefixes, [
          [3, 1, 4, 1, 0],
        ]);
        final res = await runTemporalGenerator(generator, seed: 2026);
        expect(res.passed, isTrue, reason: res.toJsonString());
        final report = res.report!;
        expect(
          report.coverage['withdrawKeepsBalanceNonNegative']!.triggers,
          greaterThan(0),
        );
        expect(report.actionStats['withdraw']!.executed, greaterThan(0));
        // Model guards block button presses at the unlocked stage although
        // the concrete actions carry no guards.
        expect(report.actionStats['press0']!.guardBlocked, greaterThan(0));
      },
    );

    test(
      'BFS prefixes discover and shrink the seeded deep-stage defect',
      () async {
        final generator = vaultRefinement(overdraw: true).toGenerator(
          useBfsPrefixes: true,
          prefixTarget: unlocked,
          defaultRuns: 30,
          defaultMaxSteps: 12,
        );
        final res = await runTemporalGenerator(generator, seed: 2026);
        expect(res.passed, isFalse);
        expect(
          res.failure!.violation.propertyName,
          'withdrawKeepsBalanceNonNegative',
        );
        expect(
          [for (final s in res.failure!.minimalSteps) s.description],
          [...deepPrefix, 'withdraw'],
        );

        final record = TemporalCounterexampleRecord.fromJsonString(
          res.counterexample!.toJsonString(),
        );
        final repro = await replayCounterexample(generator, record);
        expect(repro, isNotNull);
        expect(repro!.propertyName, 'withdrawKeepsBalanceNonNegative');
      },
    );

    test(
      'unreachable prefix targets fall back to initial-state runs',
      () async {
        final generator = vaultRefinement().toGenerator(
          useBfsPrefixes: true,
          prefixTarget: (s) => s.stage == 9,
          defaultRuns: 5,
          defaultMaxSteps: 6,
        );
        expect(generator.initialPrefixes, isEmpty);
        final res = await runTemporalGenerator(generator, seed: 1);
        expect(res.passed, isTrue);
      },
    );

    test('generator wraps device actions with model guards', () async {
      // The concrete powerOff guard is too lenient; the model guard keeps the
      // generator from powering off an armed device.
      final safety = deviceSpec.where((p) => p.kindLabel != 'LeadsTo');
      final generator = deviceRefinement(
        () => DeviceVM(spec: safety),
        actions: deviceActions(lenientPowerOff: true),
      ).toGenerator(defaultRuns: 40, defaultMaxSteps: 15);
      final res = await runTemporalGenerator(generator, seed: 4);
      expect(res.passed, isTrue, reason: res.toJsonString());
      expect(res.report!.actionStats['powerOff']!.executed, greaterThan(0));

      final raw = TemporalGenerator<DeviceVM>(
        name: 'unguarded',
        create: generator.create,
        actions: deviceActions(lenientPowerOff: true).values.toList(),
        dispose: generator.dispose,
        defaultRuns: 40,
        defaultMaxSteps: 15,
      );
      final rawRes = await runTemporalGenerator(raw, seed: 4);
      expect(rawRes.passed, isFalse);
      expect(
        rawRes.failure!.violation.propertyName,
        'historicallyArmedImpliesPowered',
      );
    });
  });
}
