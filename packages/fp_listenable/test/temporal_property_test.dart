import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';

enum _Phase { idle, pending, settled, failed }

typedef _DeepInit = (int, bool, int?);
typedef _SelectorState = ({int selected, int unrelated, bool useAlt});

final class _TrackedValueNotifier<T> extends ValueNotifier<T> {
  _TrackedValueNotifier(super.value);

  bool get isListened => hasListeners;
}

final class _DeepListenableHarness {
  _DeepListenableHarness({
    required this.a,
    required this.b,
    required this.sum,
    required this.sumObserver,
    required this.plain,
    required this.plainObserver,
    required this.useRight,
    required this.left,
    required this.right,
    required this.chosen,
    required this.selectiveSpec,
    required this.selectiveObserver,
    required this.phase,
    required this.phaseObserver,
  });

  final BatchValueNotifier<int> a;
  final BatchValueNotifier<int> b;
  final ValueListenable<int> sum;
  final ListenableTemporalObserver<int> sumObserver;

  final _TrackedValueNotifier<int?> plain;
  final ListenableTemporalObserver<int?> plainObserver;

  final BatchValueNotifier<bool> useRight;
  final BatchValueNotifier<int> left;
  final BatchValueNotifier<int> right;
  final ValueListenable<int> chosen;
  final SignalTemporalSpec<int> selectiveSpec;
  ListenableTemporalObserver<int>? selectiveObserver;

  final BatchValueNotifier<_Phase> phase;
  final ListenableTemporalObserver<_Phase> phaseObserver;

  bool disposed = false;
}

SignalTemporalSpec<int> _buildSelectiveIntSpec() =>
    SignalTemporalSpecs.all<int>([
      SignalTemporalSpecs.invariant<int>(
        'selectiveNonNeg',
        holds: (v) => v >= 0,
      ),
      SignalTemporalSpecs.transition<int>(
        'selectiveBoundedStep',
        (prev, next, _) => next >= 0,
      ),
    ]);

SignalTemporalSpec<_Phase> _buildPhaseSpec() =>
    SignalTemporalSpecs.all<_Phase>([
      SignalTemporalSpecs.leadsTo<_Phase>(
        'pendingResolves',
        trigger: (p) => p == _Phase.pending,
        target: (p) => p == _Phase.settled || p == _Phase.failed,
        withinSteps: 6,
        allowDispose: false,
      ),
      SignalTemporalSpecs.always<_Phase>(
        'resolvedWasPending',
        (t) => t
            .prop(
              (s) =>
                  s.hasState &&
                  (s.state == _Phase.settled || s.state == _Phase.failed),
            )
            .implies(t.once((s) => s.hasState && s.state == _Phase.pending)),
      ),
    ]);

TemporalGenerator<_DeepListenableHarness> _buildDeepListenableGenerator() {
  final initGen = Gen.combine3(
    Gen.integer(min: 0, max: 10),
    Gen.boolean(),
    Gen.integer(min: 0, max: 20).nullable(),
  );
  final nonNegGen = Gen.integer(min: 0, max: 25);
  final nullableGen = Gen.integer(min: 0, max: 20).nullable();

  return TemporalGenerator.withInitialState<_DeepListenableHarness, _DeepInit>(
    name: 'DeepListenableTemporalPbt',
    initialState: initGen,
    create: (init, _, _) {
      final (initNum, initUseRight, initPlain) = init;
      final a = BatchValueNotifier<int>(initNum);
      final b = BatchValueNotifier<int>(initNum);
      final sum = (a, b).zip.mapN((x, y) => x + y);
      final sumObserver = ListenableTemporalObserver.attach<int>(
        sum,
        spec: SignalTemporalSpecs.invariant<int>(
          'evenSum',
          holds: (v) => v.isEven,
        ),
        name: 'EvenSumMonitor',
      );

      final plain = _TrackedValueNotifier<int?>(initPlain);
      final plainObserver = ListenableTemporalObserver.attach<int?>(
        plain,
        spec: SignalTemporalSpecs.all<int?>([
          SignalTemporalSpecs.invariant<int?>(
            'plainNonNegOrNull',
            holds: (v) => v == null || v >= 0,
          ),
          SignalTemporalSpecs.transition<int?>(
            'plainNullableTransition',
            (prev, next, _) => next == null || next >= 0,
          ),
        ]),
        name: 'PlainNotifierMonitor',
      );

      final useRight = BatchValueNotifier<bool>(initUseRight);
      final left = BatchValueNotifier<int>(initNum);
      final right = BatchValueNotifier<int>(initNum);
      final chosen = useRight.choose(onTrue: right, onFalse: left);
      final selectiveSpec = _buildSelectiveIntSpec();
      final selectiveObserver = ListenableTemporalObserver.attach<int>(
        chosen,
        spec: selectiveSpec,
        name: 'ListenableSelectiveMonitor',
      );

      final phase = BatchValueNotifier<_Phase>(_Phase.idle);
      final phaseObserver = ListenableTemporalObserver.attach<_Phase>(
        phase,
        spec: _buildPhaseSpec(),
        name: 'ListenablePhaseMonitor',
      );

      return _DeepListenableHarness(
        a: a,
        b: b,
        sum: sum,
        sumObserver: sumObserver,
        plain: plain,
        plainObserver: plainObserver,
        useRight: useRight,
        left: left,
        right: right,
        chosen: chosen,
        selectiveSpec: selectiveSpec,
        selectiveObserver: selectiveObserver,
        phase: phase,
        phaseObserver: phaseObserver,
      );
    },
    actions: [
      PbtAction.withInput<_DeepListenableHarness, int>(
        name: 'batchWriteEqual',
        weight: 3,
        input: nonNegGen,
        run: (vm, next, ctx) {
          ctx.classify('listenable_batch_equal');
          ListenableBatch.run(() {
            vm.a.value = next + 1;
            vm.b.value = next + 2;
            vm.a.value = next;
            vm.b.value = next;
          });
        },
      ),
      PbtAction.withInput<_DeepListenableHarness, int?>(
        name: 'writePlainNullable',
        weight: 3,
        input: nullableGen,
        run: (vm, next, ctx) {
          ctx.tag('plain.nullable', next == null ? 'null' : 'nonNull');
          vm.plain.value = next;
        },
      ),
      PbtAction.guided(
        name: 'toggleSelectiveBranch',
        weight: 3,
        run: (vm, ctx) {
          final nextUseRight = !vm.useRight.value;
          ctx.tag('listenable.branch', nextUseRight ? 'right' : 'left');
          vm.useRight.value = nextUseRight;
          if (vm.selectiveObserver != null) {
            expect(vm.right.hasListeners, nextUseRight);
            expect(vm.left.hasListeners, !nextUseRight);
          }
        },
      ),
      PbtAction.withInput<_DeepListenableHarness, int>(
        name: 'writeInactiveBranch',
        weight: 2,
        input: nonNegGen,
        run: (vm, next, ctx) {
          ctx.classify('listenable_inactive_write');
          final obs = vm.selectiveObserver;
          final beforeLen = obs?.monitor.trace.length;
          final inactive = vm.useRight.value ? vm.left : vm.right;
          inactive.value = next;
          if (obs != null) {
            expect(obs.monitor.trace.length, beforeLen);
          }
        },
      ),
      PbtAction.withInput<_DeepListenableHarness, int>(
        name: 'writeActiveBranch',
        weight: 3,
        input: nonNegGen,
        run: (vm, next, ctx) {
          ctx.classify('listenable_active_write');
          final active = vm.useRight.value ? vm.right : vm.left;
          active.value = next;
        },
      ),
      PbtAction.guided(
        name: 'toggleSelectiveObserver',
        weight: 2,
        run: (vm, ctx) {
          final obs = vm.selectiveObserver;
          if (obs != null) {
            ctx.classify('listenable_selective_detach');
            obs.dispose();
            vm.selectiveObserver = null;
            expect(vm.left.hasListeners, isFalse);
            expect(vm.right.hasListeners, isFalse);
          } else {
            ctx.classify('listenable_selective_reattach');
            final attached = ListenableTemporalObserver.attach<int>(
              vm.chosen,
              spec: vm.selectiveSpec,
              name: 'ListenableSelectiveMonitor',
            );
            vm.selectiveObserver = attached;
            final active = vm.useRight.value ? vm.right : vm.left;
            active.value = active.value + 1;
            expect(vm.right.hasListeners, vm.useRight.value);
            expect(vm.left.hasListeners, !vm.useRight.value);
          }
        },
      ),
      PbtAction.guided(
        name: 'startAsyncPhase',
        weight: 3,
        guard: (vm) => vm.phase.value != _Phase.pending,
        run: (vm, ctx) {
          ctx.classify('listenable_async_start');
          vm.phase.value = _Phase.pending;
          unawaited(
            ctx.fuzz
                .schedule<int>(
                  'loadListenable',
                  () => 1,
                  onError: () => StateError('transient'),
                )
                .then((_) {
                  if (vm.disposed) return;
                  ListenableBatch.run(() {
                    vm.phase.value = _Phase.settled;
                  });
                })
                .catchError((Object _) {
                  if (vm.disposed) return;
                  ListenableBatch.run(() {
                    vm.phase.value = _Phase.failed;
                  });
                }),
          );
        },
      ),
    ],
    dispose: (vm) {
      vm.disposed = true;
      vm.a.dispose();
      vm.b.dispose();
      vm.plain.dispose();
      vm.useRight.dispose();
      vm.left.dispose();
      vm.right.dispose();
      vm.phase.dispose();

      vm.sumObserver.recordDispose();
      vm.sumObserver.dispose();
      vm.plainObserver.recordDispose();
      vm.plainObserver.dispose();
      vm.selectiveObserver?.recordDispose();
      vm.selectiveObserver?.dispose();
      vm.phaseObserver.recordDispose();
      vm.phaseObserver.dispose();

      expect(vm.a.hasListeners, isFalse);
      expect(vm.b.hasListeners, isFalse);
      expect(vm.plain.isListened, isFalse);
      expect(vm.useRight.hasListeners, isFalse);
      expect(vm.left.hasListeners, isFalse);
      expect(vm.right.hasListeners, isFalse);
      expect(vm.phase.hasListeners, isFalse);
    },
    requireTriggered: const [
      'evenSum',
      'plainNonNegOrNull',
      'plainNullableTransition',
      'selectiveNonNeg',
      'selectiveBoundedStep',
      'pendingResolves',
      'resolvedWasPending',
    ],
  );
}

final class _BuggyListenableHarness {
  _BuggyListenableHarness(this.a, this.b, this.observer);

  final BatchValueNotifier<int> a;
  final BatchValueNotifier<int> b;
  final ListenableTemporalObserver<int> observer;
}

TemporalGenerator<_BuggyListenableHarness> _buildBuggyListenableShrinkGen() =>
    TemporalGenerator<_BuggyListenableHarness>(
      name: 'BuggyListenableShrink',
      create: (_, _) {
        final a = BatchValueNotifier<int>(1);
        final b = BatchValueNotifier<int>(1);
        final sum = (a, b).zip.mapN((x, y) => x + y);
        final obs = ListenableTemporalObserver.attach<int>(
          sum,
          spec: SignalTemporalSpecs.invariant<int>(
            'evenSum',
            holds: (v) => v.isEven,
          ),
          name: 'BuggySum',
        );
        return _BuggyListenableHarness(a, b, obs);
      },
      actions: [
        PbtAction.withInput<_BuggyListenableHarness, int>(
          name: 'stepPair',
          input: Gen.integer(min: 1, max: 9),
          inputSize: 64,
          run: (vm, delta, _) {
            ListenableBatch.run(() {
              vm.a.value = vm.a.value + delta;
              if (delta < 4) {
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

void main() {
  group('V-T-SG-TMP-004 deep stateful & widget temporal property tests', () {
    test('deep stateful PBT over BatchValueNotifier, plain ValueNotifier, '
        'and Selective with zero FlutterError', () async {
      final previousOnError = FlutterError.onError;
      final flutterErrors = <FlutterErrorDetails>[];
      FlutterError.onError = flutterErrors.add;
      try {
        final gen = _buildDeepListenableGenerator();
        final result = await runTemporalGenerator(
          gen,
          runs: 50,
          maxSteps: 20,
          seed: 20261214,
          throwOnFailure: true,
        );
        expect(result.passed, isTrue);
        final report = result.report!;
        expect(report.vacuousProperties, isEmpty);
        for (final entry in report.actionStats.entries) {
          expect(entry.value.executed, greaterThan(0), reason: entry.key);
        }
        expect(flutterErrors, isEmpty);
      } finally {
        FlutterError.onError = previousOnError;
      }
    });

    testWidgets('randomized widget-tree temporal property test with '
        'ValueListenableSelector', (WidgetTester tester) async {
      final masterRng = Random(20261214);
      for (var trial = 0; trial < 15; trial++) {
        final state = BatchValueNotifier<_SelectorState>((
          selected: 0,
          unrelated: 0,
          useAlt: false,
        ));
        final primary = BatchValueNotifier<int>(0);
        final alt = BatchValueNotifier<int>(10);
        final phase = BatchValueNotifier<_Phase>(_Phase.idle);
        final selectedOrAlt = state
            .map((s) => s.useAlt)
            .choose(onTrue: alt, onFalse: primary);
        var rebuilds = 0;

        final violations = await TemporalTestZone.capture(() async {
          final stateObs = ListenableTemporalObserver.attach<_SelectorState>(
            state.readOnly,
            spec: SignalTemporalSpecs.invariant<int>(
              'selectedNonNegative',
              holds: (v) => v >= 0,
            ).projectState<_SelectorState>((s) => s.selected),
            name: 'WidgetState_$trial',
          );
          final branchObs = ListenableTemporalObserver.attach<int>(
            selectedOrAlt,
            spec: SignalTemporalSpecs.invariant<int>(
              'branchNonNegative',
              holds: (v) => v >= 0,
            ),
            name: 'WidgetBranch_$trial',
          );
          final phaseObs = ListenableTemporalObserver.attach<_Phase>(
            phase.readOnly,
            spec: SignalTemporalSpecs.leadsTo<_Phase>(
              'widgetPendingResolves',
              trigger: (p) => p == _Phase.pending,
              target: (p) => p == _Phase.settled,
              withinSteps: 3,
              allowDispose: false,
            ),
            name: 'WidgetPhase_$trial',
          );

          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: ValueListenableSelector<_SelectorState, int>(
                valueListenable: state.readOnly,
                selector: (s) => s.selected,
                builder: (_, value, _) {
                  rebuilds++;
                  return Text('$value');
                },
              ),
            ),
          );
          expect(rebuilds, 1);

          for (var step = 0; step < 12; step++) {
            final op = masterRng.nextInt(4);
            if (op == 0) {
              final nextVal = masterRng.nextInt(20);
              ListenableBatch.run(() {
                state.value = (
                  selected: nextVal,
                  unrelated: state.value.unrelated,
                  useAlt: state.value.useAlt,
                );
                primary.value = nextVal;
                alt.value = nextVal + 10;
              });
              await tester.pump();
              expect(find.text('${state.value.selected}'), findsOneWidget);
            } else if (op == 1) {
              final beforeRebuilds = rebuilds;
              state.value = (
                selected: state.value.selected,
                unrelated: state.value.unrelated + 1,
                useAlt: state.value.useAlt,
              );
              await tester.pump();
              expect(rebuilds, beforeRebuilds);
            } else if (op == 2) {
              state.value = (
                selected: state.value.selected,
                unrelated: state.value.unrelated,
                useAlt: !state.value.useAlt,
              );
              await tester.pump();
            } else {
              phase.value = _Phase.pending;
              phase.value = _Phase.settled;
            }
          }

          stateObs.checkQuiescence();
          branchObs.checkQuiescence();
          phaseObs.checkQuiescence();
          stateObs.recordDispose();
          branchObs.recordDispose();
          phaseObs.recordDispose();
          stateObs.dispose();
          branchObs.dispose();
          phaseObs.dispose();
        });

        expect(violations, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(state.hasListeners, isFalse);
        expect(primary.hasListeners, isFalse);
        expect(alt.hasListeners, isFalse);
        expect(phase.hasListeners, isFalse);
        state.dispose();
        primary.dispose();
        alt.dispose();
        phase.dispose();
      }
    });

    test('counterexample shrinking & deterministic replay over '
        'ListenableTemporalObserver', () async {
      final previousOnError = FlutterError.onError;
      final flutterErrors = <FlutterErrorDetails>[];
      FlutterError.onError = flutterErrors.add;
      try {
        final gen = _buildBuggyListenableShrinkGen();
        final result = await runTemporalGenerator(
          gen,
          runs: 60,
          maxSteps: 15,
          seed: 20261214,
          shrink: true,
        );
        expect(result.passed, isFalse);
        final record = result.counterexample!;
        expect(record.propertyName, 'evenSum');
        expect(record.steps.length, lessThanOrEqualTo(3));

        final decoded =
            jsonDecode(record.toJsonString()) as Map<String, dynamic>;
        final restored = TemporalCounterexampleRecord.fromJson(decoded);
        final replayed = await replayCounterexample(gen, restored);
        expect(replayed?.propertyName, 'evenSum');
        expect(flutterErrors, isEmpty);
      } finally {
        FlutterError.onError = previousOnError;
      }
    });
  });
}
