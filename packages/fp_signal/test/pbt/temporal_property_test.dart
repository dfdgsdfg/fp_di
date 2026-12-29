import 'dart:async';
import 'dart:convert';

import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

enum _AsyncPhase { idle, pending, settled, failed }

typedef _InitState = (int, bool, int?);
typedef _HostRecord = ({int? selectedId, int noise});

final class _DeepSignalHarness {
  _DeepSignalHarness({
    required this.a,
    required this.b,
    required this.pair,
    required this.pairObserver,
    required this.useRight,
    required this.leftVal,
    required this.rightVal,
    required this.chosen,
    required this.selectiveSpec,
    required this.selectiveObserver,
    required this.host,
    required this.hostProjectedObserver,
    required this.liftedMonitor,
    required this.phase,
    required this.phaseObserver,
  });

  final MutableSignal<int> a;
  final MutableSignal<int> b;
  final Signal<(int, int)> pair;
  final SignalTemporalObserver<(int, int)> pairObserver;

  final MutableSignal<bool> useRight;
  final MutableSignal<int?> leftVal;
  final MutableSignal<int?> rightVal;
  final Signal<int?> chosen;
  final SignalTemporalSpec<int?> selectiveSpec;
  SignalTemporalObserver<int?>? selectiveObserver;

  final MutableSignal<_HostRecord> host;
  final SignalTemporalObserver<_HostRecord> hostProjectedObserver;
  final TemporalMonitor<_HostRecord, String, String, Never, Never>
  liftedMonitor;

  final MutableSignal<_AsyncPhase> phase;
  final SignalTemporalObserver<_AsyncPhase> phaseObserver;
  SignalTemporalObserver<_AsyncPhase>? eventuallyObserver;

  bool disposed = false;

  void syncLifted(_HostRecord record) {
    liftedMonitor.onStateChange(record, event: 'write', label: 'hostUpdate');
  }
}

SignalTemporalSpec<int?> _buildSelectiveSpec() =>
    SignalTemporalSpecs.all<int?>([
      SignalTemporalSpecs.invariant<int?>(
        'nonNegativeOrNull',
        holds: (v) => v == null || v >= 0,
      ),
      SignalTemporalSpecs.never<int?>(
        'neverNegative',
        (v) => v != null && v < 0,
      ),
      SignalTemporalSpecs.transition<int?>(
        'nullableActiveTransition',
        (prev, next, _) => next == null || next >= 0,
      ),
      SignalTemporalSpecs.always<int?>(
        'onceNonNullTracked',
        (t) => t
            .prop((s) => s.hasState && s.state != null)
            .implies(
              t
                  .once((s) => s.hasState && s.state != null)
                  .and(
                    t
                        .prop((s) => s.stepIndex == 0)
                        .or(t.previously((s) => s.hasState)),
                  ),
            ),
      ),
    ]);

SignalTemporalSpec<_HostRecord> _buildProjectedSpec(String name) =>
    SignalTemporalSpecs.transition<int?>(
      name,
      (prev, next, _) => next == null || next >= 0,
    ).projectState<_HostRecord>((r) => r.selectedId);

TemporalSpec<_HostRecord, String, String, Never, Never> _buildLifted5ChSpec() =>
    SignalTemporalSpecs.transition<int?>(
      'liftedSelectedTransition',
      (prev, next, _) => next == null || next >= 0,
    ).liftTo<_HostRecord, String, String, Never, Never>(
      (r) => r.selectedId,
      debugLabel: 'LiftedHost5Ch',
    );

SignalTemporalSpec<_AsyncPhase> _buildPhaseSpec() =>
    SignalTemporalSpecs.all<_AsyncPhase>([
      SignalTemporalSpecs.leadsTo<_AsyncPhase>(
        'pendingResolves',
        trigger: (p) => p == _AsyncPhase.pending,
        target: (p) => p == _AsyncPhase.settled || p == _AsyncPhase.failed,
        withinSteps: 6,
        allowDispose: false,
      ),
      SignalTemporalSpecs.always<_AsyncPhase>(
        'resolvedWasPending',
        (t) => t
            .prop(
              (s) =>
                  s.hasState &&
                  (s.state == _AsyncPhase.settled ||
                      s.state == _AsyncPhase.failed),
            )
            .implies(
              t.once((s) => s.hasState && s.state == _AsyncPhase.pending),
            ),
      ),
    ]);

TemporalGenerator<_DeepSignalHarness> _buildDeepSignalGenerator() {
  final initGen = Gen.combine3(
    Gen.integer(min: 0, max: 10),
    Gen.boolean(),
    Gen.integer(min: 0, max: 20).nullable(),
  );
  final nullableValueGen = Gen.integer(min: 0, max: 20).nullable();
  final intStepGen = Gen.integer(min: 0, max: 30);

  return TemporalGenerator.withInitialState<_DeepSignalHarness, _InitState>(
    name: 'DeepSignalTemporalPbt',
    initialState: initGen,
    create: (init, _, _) {
      final (initNum, initUseRight, initSelected) = init;
      final a = MutableSignal<int>(initNum);
      final b = MutableSignal<int>(initNum);
      final pair = (a, b).zip;
      final pairObserver = SignalTemporalObserver.attach<(int, int)>(
        pair,
        spec: SignalTemporalSpecs.invariant<(int, int)>(
          'pairAligned',
          holds: (p) => p.$1 == p.$2,
        ),
        name: 'PairMonitor',
      );

      final useRight = MutableSignal<bool>(initUseRight);
      final leftVal = MutableSignal<int?>(initSelected);
      final rightVal = MutableSignal<int?>(initSelected);
      final chosen = useRight.choose(onTrue: rightVal, onFalse: leftVal);
      final selectiveSpec = _buildSelectiveSpec();
      final selectiveObserver = SignalTemporalObserver.attach<int?>(
        chosen,
        spec: selectiveSpec,
        name: 'SelectiveBranch',
      );

      final initialHost = (selectedId: initSelected, noise: 0);
      final host = MutableSignal<_HostRecord>(initialHost);
      final hostProjectedObserver = SignalTemporalObserver.attach<_HostRecord>(
        host,
        spec: _buildProjectedSpec('projectedSelectedTransition'),
        name: 'ProjectedHost',
      );
      final liftedMonitor = _buildLifted5ChSpec().createMonitor(
        name: 'LiftedHost5Ch',
      )..onCreate(initialState: initialHost, hasInitialState: true);

      final phase = MutableSignal<_AsyncPhase>(_AsyncPhase.idle);
      final phaseObserver = SignalTemporalObserver.attach<_AsyncPhase>(
        phase,
        spec: _buildPhaseSpec(),
        name: 'AsyncPhase',
      );

      return _DeepSignalHarness(
        a: a,
        b: b,
        pair: pair,
        pairObserver: pairObserver,
        useRight: useRight,
        leftVal: leftVal,
        rightVal: rightVal,
        chosen: chosen,
        selectiveSpec: selectiveSpec,
        selectiveObserver: selectiveObserver,
        host: host,
        hostProjectedObserver: hostProjectedObserver,
        liftedMonitor: liftedMonitor,
        phase: phase,
        phaseObserver: phaseObserver,
      );
    },
    actions: [
      PbtAction.withInput<_DeepSignalHarness, int>(
        name: 'batchSyncPair',
        weight: 3,
        input: intStepGen,
        run: (vm, next, ctx) {
          ctx.classify('batch_sync_pair');
          SignalBatch.run(() {
            vm.a.value = next + 99;
            vm.b.value = next - 77;
            vm.a.value = next;
            vm.b.value = next;
          });
        },
      ),
      PbtAction.guided(
        name: 'batchRevertNoop',
        weight: 2,
        run: (vm, ctx) {
          ctx.classify('batch_revert_noop');
          final prevA = vm.a.value;
          final prevB = vm.b.value;
          final beforeLen = vm.pairObserver.monitor.trace.length;
          SignalBatch.run(() {
            vm.a.value = prevA + 5;
            vm.b.value = prevB + 12;
            vm.a.value = prevA;
            vm.b.value = prevB;
          });
          expect(vm.pairObserver.monitor.trace.length, beforeLen);
        },
      ),
      PbtAction.guided(
        name: 'toggleSelectiveBranch',
        weight: 3,
        run: (vm, ctx) {
          final nextUseRight = !vm.useRight.value;
          ctx.tag('selective.branch', nextUseRight ? 'right' : 'left');
          vm.useRight.value = nextUseRight;
          if (vm.selectiveObserver != null) {
            expect(vm.rightVal.hasListeners, nextUseRight);
            expect(vm.leftVal.hasListeners, !nextUseRight);
          }
        },
      ),
      PbtAction.withInput<_DeepSignalHarness, int?>(
        name: 'writeInactiveBranch',
        weight: 2,
        input: nullableValueGen,
        run: (vm, next, ctx) {
          ctx.classify('inactive_branch_write');
          final obs = vm.selectiveObserver;
          final beforeLen = obs?.monitor.trace.length;
          final inactive = vm.useRight.value ? vm.leftVal : vm.rightVal;
          inactive.value = next;
          if (obs != null) {
            expect(obs.monitor.trace.length, beforeLen);
          }
        },
      ),
      PbtAction.withInput<_DeepSignalHarness, int?>(
        name: 'writeActiveAndHostSelected',
        weight: 4,
        input: nullableValueGen,
        run: (vm, next, ctx) {
          ctx.tag('active.nullable', next == null ? 'null' : 'nonNull');
          final active = vm.useRight.value ? vm.rightVal : vm.leftVal;
          active.value = next;
          final updated = (selectedId: next, noise: vm.host.value.noise);
          vm.host.value = updated;
          vm.syncLifted(updated);
        },
      ),
      PbtAction.guided(
        name: 'writeHostNoiseOnly',
        weight: 3,
        run: (vm, ctx) {
          ctx.classify('host_noise_stutter');
          final projCov = vm
              .hostProjectedObserver
              .monitor
              .coverage['projectedSelectedTransition']!;
          final liftedCov =
              vm.liftedMonitor.coverage['liftedSelectedTransition']!;
          final beforeProj = projCov.evaluations;
          final beforeLifted = liftedCov.evaluations;

          final updated = (
            selectedId: vm.host.value.selectedId,
            noise: vm.host.value.noise + 1,
          );
          vm.host.value = updated;
          vm.syncLifted(updated);

          expect(projCov.evaluations, beforeProj);
          expect(liftedCov.evaluations, beforeLifted);
        },
      ),
      PbtAction.guided(
        name: 'toggleSelectiveObserver',
        weight: 2,
        run: (vm, ctx) {
          final current = vm.selectiveObserver;
          if (current != null) {
            ctx.classify('selective_detach');
            current.dispose();
            vm.selectiveObserver = null;
            expect(vm.leftVal.hasListeners, isFalse);
            expect(vm.rightVal.hasListeners, isFalse);
            final prevLeft = vm.leftVal.value;
            final prevRight = vm.rightVal.value;
            vm.leftVal.value = prevLeft == null ? 1 : null;
            vm.rightVal.value = prevRight == null ? 2 : null;
          } else {
            ctx.classify('selective_reattach');
            final attached = SignalTemporalObserver.attach<int?>(
              vm.chosen,
              spec: vm.selectiveSpec,
              name: 'SelectiveBranch',
            );
            vm.selectiveObserver = attached;
            final active = vm.useRight.value ? vm.rightVal : vm.leftVal;
            final next = active.value == null ? 3 : null;
            active.value = next;
            expect(vm.rightVal.hasListeners, vm.useRight.value);
            expect(vm.leftVal.hasListeners, !vm.useRight.value);
          }
        },
      ),
      PbtAction.guided(
        name: 'startAsyncPhase',
        weight: 3,
        guard: (vm) => vm.phase.value != _AsyncPhase.pending,
        run: (vm, ctx) {
          ctx.classify('async_start');
          vm.eventuallyObserver ??= SignalTemporalObserver.attach<_AsyncPhase>(
            vm.phase,
            spec: SignalTemporalSpecs.eventually<_AsyncPhase>(
              'asyncSettledEventually',
              (p) => p == _AsyncPhase.settled || p == _AsyncPhase.failed,
              allowDispose: false,
            ),
            name: 'AsyncEventually',
          );
          vm.phase.value = _AsyncPhase.pending;
          unawaited(
            ctx.fuzz
                .schedule<int>(
                  'loadSignal',
                  () => 1,
                  onError: () => StateError('transient'),
                )
                .then((_) {
                  if (vm.disposed) return;
                  SignalBatch.run(() {
                    vm.phase.value = _AsyncPhase.settled;
                  });
                })
                .catchError((Object _) {
                  if (vm.disposed) return;
                  SignalBatch.run(() {
                    vm.phase.value = _AsyncPhase.failed;
                  });
                }),
          );
        },
      ),
      PbtAction.withInput<_DeepSignalHarness, int>(
        name: 'attachInsideBatch',
        weight: 2,
        input: intStepGen,
        run: (vm, next, ctx) {
          final commit = ctx.rng.nextBool();
          ctx.tag('attachInsideBatch', commit ? 'commit' : 'revert');
          final prevA = vm.a.value;
          final prevB = vm.b.value;
          final tempSpec = SignalTemporalSpecs.invariant<(int, int)>(
            'tempPairAligned',
            holds: (p) => p.$1 == p.$2,
          );
          late final SignalTemporalObserver<(int, int)> tempObs;
          SignalBatch.run(() {
            vm.a.value = next;
            vm.b.value = next;
            tempObs = SignalTemporalObserver.attach<(int, int)>(
              vm.pair,
              spec: tempSpec,
              name: 'TempBatchPair',
            );
            if (!commit) {
              vm.a.value = prevA;
              vm.b.value = prevB;
            }
          });
          expect(vm.pair.value, commit ? (next, next) : (prevA, prevB));
          tempObs.dispose();
        },
      ),
    ],
    dispose: (vm) {
      vm.disposed = true;
      vm.a.dispose();
      vm.b.dispose();
      vm.useRight.dispose();
      vm.leftVal.dispose();
      vm.rightVal.dispose();
      vm.host.dispose();
      vm.phase.dispose();

      vm.pairObserver.recordDispose();
      vm.pairObserver.dispose();
      vm.pairObserver.dispose();
      vm.pairObserver.recordDispose();

      vm.selectiveObserver?.recordDispose();
      vm.selectiveObserver?.dispose();

      vm.hostProjectedObserver.recordDispose();
      vm.hostProjectedObserver.dispose();

      vm.liftedMonitor.onDispose();
      vm.liftedMonitor.disposeMonitor();

      vm.phaseObserver.recordDispose();
      vm.phaseObserver.dispose();
      vm.eventuallyObserver?.recordDispose();
      vm.eventuallyObserver?.dispose();

      expect(vm.a.hasListeners, isFalse);
      expect(vm.b.hasListeners, isFalse);
      expect(vm.useRight.hasListeners, isFalse);
      expect(vm.leftVal.hasListeners, isFalse);
      expect(vm.rightVal.hasListeners, isFalse);
      expect(vm.host.hasListeners, isFalse);
      expect(vm.phase.hasListeners, isFalse);
    },
    requireTriggered: const [
      'pairAligned',
      'nonNegativeOrNull',
      'neverNegative',
      'nullableActiveTransition',
      'onceNonNullTracked',
      'projectedSelectedTransition',
      'liftedSelectedTransition',
      'pendingResolves',
      'resolvedWasPending',
      'asyncSettledEventually',
      'tempPairAligned',
    ],
  );
}

final class _BuggyPairHarness {
  _BuggyPairHarness(this.armed, this.a, this.b, this.observer);

  final bool armed;
  final MutableSignal<int> a;
  final MutableSignal<int> b;
  final SignalTemporalObserver<(int, int)> observer;
}

TemporalGenerator<_BuggyPairHarness> _buildBuggyShrinkGenerator() =>
    TemporalGenerator.withInitialState<_BuggyPairHarness, (bool, int)>(
      name: 'BuggyBatchPairShrink',
      initialState: Gen.combine2(Gen.boolean(), Gen.integer(min: 0, max: 5)),
      create: (init, _, _) {
        final (armed, initial) = init;
        final a = MutableSignal<int>(initial);
        final b = MutableSignal<int>(initial);
        final pair = (a, b).zip;
        final obs = SignalTemporalObserver.attach<(int, int)>(
          pair,
          spec: SignalTemporalSpecs.invariant<(int, int)>(
            'pairAligned',
            holds: (p) => p.$1 == p.$2,
          ),
          name: 'BuggyPair',
        );
        return _BuggyPairHarness(armed, a, b, obs);
      },
      actions: [
        PbtAction.withInput<_BuggyPairHarness, int>(
          name: 'bumpPair',
          input: Gen.integer(min: 1, max: 6),
          inputSize: 64,
          run: (vm, delta, _) {
            SignalBatch.run(() {
              vm.a.value = vm.a.value + delta;
              if (!vm.armed || delta < 3) {
                vm.b.value = vm.b.value + delta;
              }
            });
          },
        ),
        PbtAction.sync('noop', (vm) {
          vm.a.value = vm.a.value;
        }),
      ],
      dispose: (vm) {
        vm.a.dispose();
        vm.b.dispose();
        vm.observer.dispose();
      },
    );

(String, int)? _evalSpecVerdict(SignalTemporalSpec<int?> spec, List<int?> seq) {
  final monitor = spec.createMonitor(name: 'LawEval');
  try {
    if (seq.isEmpty) {
      monitor.onCreate(initialState: null, hasInitialState: true);
    } else {
      monitor.onCreate(initialState: seq.first, hasInitialState: true);
      for (var i = 1; i < seq.length; i++) {
        monitor.onStateChange(seq[i]);
      }
    }
    monitor.onDispose();
    monitor.checkQuiescence();
    return null;
  } on TemporalViolation catch (v) {
    return (v.propertyName, v.stepIndex);
  } finally {
    monitor.disposeMonitor();
  }
}

(String, int)? _evalHostVerdict(
  SignalTemporalSpec<({int? child, int unrelated})> spec,
  List<({int? child, int unrelated})> seq,
) {
  final monitor = spec.createMonitor(name: 'HostLawEval');
  try {
    if (seq.isEmpty) {
      monitor.onCreate(
        initialState: (child: null, unrelated: 0),
        hasInitialState: true,
      );
    } else {
      monitor.onCreate(initialState: seq.first, hasInitialState: true);
      for (var i = 1; i < seq.length; i++) {
        monitor.onStateChange(seq[i]);
      }
    }
    monitor.onDispose();
    monitor.checkQuiescence();
    return null;
  } on TemporalViolation catch (v) {
    return (v.propertyName, v.stepIndex);
  } finally {
    monitor.disposeMonitor();
  }
}

void main() {
  group('V-T-SG-TMP-003 deep stateful PBT & property verification', () {
    test('deep stateful PBT over batches, Selective, nullable projection, '
        'and async liveness', () async {
      final gen = _buildDeepSignalGenerator();
      final result = await runTemporalGenerator(
        gen,
        runs: 60,
        maxSteps: 25,
        seed: 20261214,
        throwOnFailure: true,
      );
      expect(result.passed, isTrue);
      final report = result.report!;
      expect(report.vacuousProperties, isEmpty);
      for (final entry in report.actionStats.entries) {
        expect(entry.value.executed, greaterThan(0), reason: entry.key);
      }
    });

    test(
      'joint initial-state + input + sequence shrinking and JSON corpus replay',
      () async {
        final buggyGen = _buildBuggyShrinkGenerator();
        final result = await runTemporalGenerator(
          buggyGen,
          runs: 60,
          maxSteps: 15,
          seed: 20261214,
          shrink: true,
        );
        expect(result.passed, isFalse);
        final record = result.counterexample!;
        expect(record.propertyName, 'pairAligned');
        expect(record.steps.length, lessThanOrEqualTo(3));

        final decoded =
            jsonDecode(record.toJsonString()) as Map<String, dynamic>;
        final restored = TemporalCounterexampleRecord.fromJson(decoded);
        final replayed = await replayCounterexample(buggyGen, restored);
        expect(replayed?.propertyName, 'pairAligned');
      },
    );

    test('stateless forAll algebraic laws for SignalTemporalSpecs', () {
      final s1 = SignalTemporalSpecs.invariant<int?>(
        'p1',
        holds: (v) => v == null || v >= -5,
      );
      final s2 = SignalTemporalSpecs.transition<int?>(
        'p2',
        (prev, next, _) => prev == null || next == null || next - prev <= 15,
      );
      final s3 = SignalTemporalSpecs.never<int?>('p3', (v) => v == 19);
      final empty = SignalTemporalSpecs.empty<int?>();

      final seqGen = Gen.list(
        Gen.integer(min: -10, max: 20).nullable(),
        maxLength: 12,
      );

      forAll(
        seqGen,
        (seq) {
          expect(_evalSpecVerdict(empty + s1, seq), _evalSpecVerdict(s1, seq));
          expect(_evalSpecVerdict(s1 + empty, seq), _evalSpecVerdict(s1, seq));
          expect(
            _evalSpecVerdict((s1 + s2) + s3, seq),
            _evalSpecVerdict(s1 + (s2 + s3), seq),
          );

          final combined = s1 + s2 + s3;
          final dropped = combined.without({'p2'});
          expect(
            _evalSpecVerdict(dropped, seq),
            _evalSpecVerdict(s1 + s3, seq),
          );

          final tightenedS1 = SignalTemporalSpecs.invariant<int?>(
            'p1',
            holds: (v) => v == null || v >= 0,
          );
          expect(
            _evalSpecVerdict(combined.overriddenBy(tightenedS1), seq),
            _evalSpecVerdict(tightenedS1 + s2 + s3, seq),
          );
        },
        runs: 100,
        seed: 20261214,
      );

      final hostSeqGen = Gen.list(
        Gen.combine2(
          Gen.integer(min: -10, max: 20).nullable(),
          Gen.integer(min: 0, max: 5),
        ).map((pair) => (child: pair.$1, unrelated: pair.$2)),
        maxLength: 12,
      );

      int? doubleNullable(int? x) => x == null ? null : x * 2;
      int? readChild(({int? child, int unrelated}) r) => r.child;
      final base = s1 + s2;

      forAll(
        hostSeqGen,
        (hostSeq) {
          final lhs = base.projectState(doubleNullable).projectState(readChild);
          final rhs = base.projectState<({int? child, int unrelated})>(
            (r) => doubleNullable(readChild(r)),
          );
          expect(
            _evalHostVerdict(lhs, hostSeq),
            _evalHostVerdict(rhs, hostSeq),
          );
        },
        runs: 100,
        seed: 20261214,
      );
    });
  });
}
