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
typedef _SelectorState = ({
  int selected,
  int altSelected,
  int unrelated,
  bool useAlt,
});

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
      final previousOnError = FlutterError.onError;
      final flutterErrors = <FlutterErrorDetails>[];
      FlutterError.onError = flutterErrors.add;
      try {
        // Avoid runTemporalGenerator inside FakeAsync testWidgets: async
        // PbtActions enter awaitBoundedPbtAction ->
        // Future.delayed(Duration.zero), which deadlocks without tester.pump().
        final rng = Random(20261214);
        const runs = 15;
        const maxSteps = 20;
        final actionCounts = <String, int>{
          'mountOrSwapSelector': 0,
          'unmountWidget': 0,
          'batchWriteSelected': 0,
          'writeUnrelatedNoise': 0,
          'toggleBranch': 0,
          'startPending': 0,
          'settlePending': 0,
          'swapSelectorThrow': 0,
        };
        final multiStateTraces = <String, int>{
          'stateA': 0,
          'stateB': 0,
          'branch': 0,
          'phase': 0,
        };

        final violations = await TemporalTestZone.capture(() async {
          for (var run = 0; run < runs; run++) {
            final vm = _createWidgetSelectorHarness(tester);
            try {
              for (var step = 0; step < maxSteps; step++) {
                final candidates = <(String, int)>[
                  ('mountOrSwapSelector', 3),
                  if (vm.mounted) ('unmountWidget', 2),
                  ('batchWriteSelected', 4),
                  ('writeUnrelatedNoise', 3),
                  ('toggleBranch', 2),
                  if (vm.mounted) ('swapSelectorThrow', 1),
                  if (vm.phase.value != _Phase.pending) ('startPending', 2),
                  if (vm.phase.value == _Phase.pending) ('settlePending', 3),
                ];
                final totalWeight = candidates.fold<int>(
                  0,
                  (sum, e) => sum + e.$2,
                );
                var pick = rng.nextInt(totalWeight);
                late String chosen;
                for (final (name, weight) in candidates) {
                  pick -= weight;
                  if (pick < 0) {
                    chosen = name;
                    break;
                  }
                }
                actionCounts[chosen] = actionCounts[chosen]! + 1;

                switch (chosen) {
                  case 'mountOrSwapSelector':
                    if (vm.mounted) {
                      vm.useSourceB = !vm.useSourceB;
                      if (!vm.useSourceB) {
                        vm.useAltSelector = !vm.useAltSelector;
                        vm.useParityEquals = !vm.useParityEquals;
                      }
                    }
                    await vm.pumpSelectorWidget();
                    expect(
                      find.text('${vm.expectedDisplayed()}'),
                      findsOneWidget,
                    );
                  case 'unmountWidget':
                    await vm.unmountWidget();
                    final beforeRebuilds = vm.rebuilds;
                    final s = vm.activeState.value;
                    vm.activeState.value = (
                      selected: s.selected + 1,
                      altSelected: s.altSelected + 1,
                      unrelated: s.unrelated,
                      useAlt: s.useAlt,
                    );
                    await vm.tester.pump();
                    expect(vm.rebuilds, beforeRebuilds);
                  case 'batchWriteSelected':
                    final nextVal = rng.nextInt(21);
                    final prevRendered = vm.renderedValue;
                    final beforeRebuilds = vm.rebuilds;
                    final active = vm.activeState.value;
                    ListenableBatch.run(() {
                      vm.activeState.value = (
                        selected: nextVal,
                        altSelected: nextVal + 10,
                        unrelated: active.unrelated,
                        useAlt: active.useAlt,
                      );
                      vm.primary.value = nextVal;
                      vm.alt.value = nextVal + 10;
                    });
                    await vm.tester.pump();
                    if (vm.mounted) {
                      final nextDisplayed = vm.expectedDisplayed();
                      final same =
                          prevRendered != null &&
                          (vm.useParityEquals
                              ? prevRendered.isEven == nextDisplayed.isEven
                              : prevRendered == nextDisplayed);
                      if (same) {
                        expect(vm.rebuilds, beforeRebuilds);
                      } else {
                        expect(vm.rebuilds, beforeRebuilds + 1);
                        expect(find.text('$nextDisplayed'), findsOneWidget);
                      }
                    }
                  case 'writeUnrelatedNoise':
                    final before = vm.rebuilds;
                    final s = vm.activeState.value;
                    vm.activeState.value = (
                      selected: s.selected,
                      altSelected: s.altSelected,
                      unrelated: s.unrelated + 1,
                      useAlt: s.useAlt,
                    );
                    await vm.tester.pump();
                    expect(vm.rebuilds, before);
                  case 'toggleBranch':
                    final s = vm.stateA.value;
                    vm.stateA.value = (
                      selected: s.selected,
                      altSelected: s.altSelected,
                      unrelated: s.unrelated,
                      useAlt: !s.useAlt,
                    );
                    await vm.tester.pump();
                  case 'startPending':
                    vm.phase.value = _Phase.pending;
                  case 'settlePending':
                    vm.phase.value = _Phase.settled;
                  case 'swapSelectorThrow':
                    final beforeRebuilds = vm.rebuilds;
                    final errBefore = flutterErrors.length;
                    await vm.pumpThrowingSwap();
                    expect(flutterErrors.length, errBefore + 1);
                    expect(
                      flutterErrors.removeLast().exception,
                      isA<StateError>(),
                    );
                    await vm.unmountWidget();
                    final curA = vm.stateA.value;
                    final curB = vm.stateB.value;
                    vm.stateA.value = (
                      selected: curA.selected + 1,
                      altSelected: curA.altSelected,
                      unrelated: curA.unrelated,
                      useAlt: curA.useAlt,
                    );
                    vm.stateB.value = (
                      selected: curB.selected + 1,
                      altSelected: curB.altSelected,
                      unrelated: curB.unrelated,
                      useAlt: curB.useAlt,
                    );
                    await vm.tester.pump();
                    expect(vm.rebuilds, beforeRebuilds);
                }
              }
            } finally {
              if (vm.phase.value == _Phase.pending) {
                vm.phase.value = _Phase.settled;
              }
              await vm.unmountWidget();

              if (vm.stateObsA.monitor.trace.length > 1) {
                multiStateTraces['stateA'] = multiStateTraces['stateA']! + 1;
              }
              if (vm.stateObsB.monitor.trace.length > 1) {
                multiStateTraces['stateB'] = multiStateTraces['stateB']! + 1;
              }
              if (vm.branchObs.monitor.trace.length > 1) {
                multiStateTraces['branch'] = multiStateTraces['branch']! + 1;
              }
              if (vm.phaseObs.monitor.trace.length > 1) {
                multiStateTraces['phase'] = multiStateTraces['phase']! + 1;
              }

              vm.stateObsA.checkQuiescence();
              vm.stateObsB.checkQuiescence();
              vm.branchObs.checkQuiescence();
              vm.phaseObs.checkQuiescence();

              vm.stateObsA.recordDispose();
              vm.stateObsB.recordDispose();
              vm.branchObs.recordDispose();
              vm.phaseObs.recordDispose();
              vm.stateObsA.dispose();
              vm.stateObsB.dispose();
              vm.branchObs.dispose();
              vm.phaseObs.dispose();

              expect(vm.stateA.hasListeners, isFalse);
              expect(vm.stateB.hasListeners, isFalse);
              expect(vm.primary.hasListeners, isFalse);
              expect(vm.alt.hasListeners, isFalse);
              expect(vm.phase.hasListeners, isFalse);

              vm.stateA.dispose();
              vm.stateB.dispose();
              vm.primary.dispose();
              vm.alt.dispose();
              vm.phase.dispose();
            }
          }
        });

        expect(violations, isEmpty);
        expect(flutterErrors, isEmpty);
        for (final entry in actionCounts.entries) {
          expect(entry.value, greaterThan(0), reason: entry.key);
        }
        for (final entry in multiStateTraces.entries) {
          expect(entry.value, greaterThan(0), reason: 'trace ${entry.key}');
        }
      } finally {
        FlutterError.onError = previousOnError;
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

final class _WidgetSelectorHarness {
  _WidgetSelectorHarness({
    required this.tester,
    required this.stateA,
    required this.stateB,
    required this.primary,
    required this.alt,
    required this.selectedOrAlt,
    required this.phase,
    required this.stateObsA,
    required this.stateObsB,
    required this.branchObs,
    required this.phaseObs,
  });

  final WidgetTester tester;
  final BatchValueNotifier<_SelectorState> stateA;
  final BatchValueNotifier<_SelectorState> stateB;
  final BatchValueNotifier<int> primary;
  final BatchValueNotifier<int> alt;
  final ValueListenable<int> selectedOrAlt;
  final BatchValueNotifier<_Phase> phase;
  final ListenableTemporalObserver<_SelectorState> stateObsA;
  final ListenableTemporalObserver<_SelectorState> stateObsB;
  final ListenableTemporalObserver<int> branchObs;
  final ListenableTemporalObserver<_Phase> phaseObs;

  bool mounted = false;
  bool useSourceB = false;
  bool useAltSelector = false;
  bool useParityEquals = false;
  int rebuilds = 0;
  int? renderedValue;

  BatchValueNotifier<_SelectorState> get activeState =>
      useSourceB ? stateB : stateA;

  int expectedDisplayed() {
    final s = activeState.value;
    return useAltSelector ? s.altSelected : s.selected;
  }

  static int _selectPrimary(_SelectorState s) => s.selected;
  static int _selectAlt(_SelectorState s) => s.altSelected;
  static bool _parityEquals(int a, int b) => a.isEven == b.isEven;

  Future<void> pumpSelectorWidget() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableSelector<_SelectorState, int>(
          valueListenable: activeState.readOnly,
          selector: useAltSelector ? _selectAlt : _selectPrimary,
          equals: useParityEquals ? _parityEquals : null,
          builder: (_, int value, _) {
            rebuilds++;
            renderedValue = value;
            return Text('$value');
          },
        ),
      ),
    );
    mounted = true;
  }

  Future<void> pumpThrowingSwap() async {
    final nextSource = (useSourceB ? stateA : stateB).readOnly;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableSelector<_SelectorState, int>(
          valueListenable: nextSource,
          selector: (_) => throw StateError('pbt selector swap throw'),
          builder: (_, int value, _) => Text('$value'),
        ),
      ),
    );
    mounted = false;
    renderedValue = null;
  }

  Future<void> unmountWidget() async {
    await tester.pumpWidget(const SizedBox.shrink());
    mounted = false;
    renderedValue = null;
  }
}

_WidgetSelectorHarness _createWidgetSelectorHarness(WidgetTester tester) {
  final stateA = BatchValueNotifier<_SelectorState>((
    selected: 0,
    altSelected: 10,
    unrelated: 0,
    useAlt: false,
  ));
  final stateB = BatchValueNotifier<_SelectorState>((
    selected: 2,
    altSelected: 12,
    unrelated: 0,
    useAlt: false,
  ));
  final primary = BatchValueNotifier<int>(0);
  final alt = BatchValueNotifier<int>(10);
  final phase = BatchValueNotifier<_Phase>(_Phase.idle);
  final selectedOrAlt = stateA
      .map((s) => s.useAlt)
      .choose(onTrue: alt, onFalse: primary);

  final stateObsA = ListenableTemporalObserver.attach<_SelectorState>(
    stateA.readOnly,
    spec: SignalTemporalSpecs.invariant<int>(
      'selectedANonNegative',
      holds: (v) => v >= 0,
    ).projectState<_SelectorState>((s) => s.selected),
    name: 'WidgetStateA',
  );
  final stateObsB = ListenableTemporalObserver.attach<_SelectorState>(
    stateB.readOnly,
    spec: SignalTemporalSpecs.invariant<int>(
      'selectedBNonNegative',
      holds: (v) => v >= 0,
    ).projectState<_SelectorState>((s) => s.selected),
    name: 'WidgetStateB',
  );
  final branchObs = ListenableTemporalObserver.attach<int>(
    selectedOrAlt,
    spec: SignalTemporalSpecs.invariant<int>(
      'branchNonNegative',
      holds: (v) => v >= 0,
    ),
    name: 'WidgetBranch',
  );
  final phaseObs = ListenableTemporalObserver.attach<_Phase>(
    phase.readOnly,
    spec: SignalTemporalSpecs.leadsTo<_Phase>(
      'widgetPendingResolves',
      trigger: (p) => p == _Phase.pending,
      target: (p) => p == _Phase.settled,
      allowDispose: false,
    ),
    name: 'WidgetPhase',
  );

  return _WidgetSelectorHarness(
    tester: tester,
    stateA: stateA,
    stateB: stateB,
    primary: primary,
    alt: alt,
    selectedOrAlt: selectedOrAlt,
    phase: phase,
    stateObsA: stateObsA,
    stateObsB: stateObsB,
    branchObs: branchObs,
    phaseObs: phaseObs,
  );
}
