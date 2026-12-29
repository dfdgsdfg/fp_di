import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';

final class _WidgetSelectorFault implements Exception {
  const _WidgetSelectorFault();
}

final class _CountingPlainNotifier extends ValueNotifier<int> {
  _CountingPlainNotifier(super.value);

  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }
}

final class _WidgetTelemetry {
  int mountsChecked = 0;
  int unmountsChecked = 0;
  int sourceSwapsChecked = 0;
  int selectorSwapsChecked = 0;
  int writesChecked = 0;
  int batchWritesChecked = 0;
  int throwRecoveriesChecked = 0;
  int observerTogglesChecked = 0;

  final Map<String, int> actionCounts = <String, int>{
    'mount': 0,
    'unmount': 0,
    'swapSource': 0,
    'swapSelector': 0,
    'writeSource': 0,
    'runBatchWrite': 0,
    'armSelectorThrow': 0,
    'toggleObserver': 0,
  };

  List<String> missing() => <String>[
    if (mountsChecked == 0) 'mountsChecked',
    if (unmountsChecked == 0) 'unmountsChecked',
    if (sourceSwapsChecked == 0) 'sourceSwapsChecked',
    if (selectorSwapsChecked == 0) 'selectorSwapsChecked',
    if (writesChecked == 0) 'writesChecked',
    if (batchWritesChecked == 0) 'batchWritesChecked',
    if (throwRecoveriesChecked == 0) 'throwRecoveriesChecked',
    if (observerTogglesChecked == 0) 'observerTogglesChecked',
  ];
}

final class _WidgetObs {
  const _WidgetObs({
    required this.mounted,
    required this.renderedMatchesModel,
    required this.unmountedZeroRebuilds,
    required this.staticChildPreserved,
    required this.noSpuriousRebuild,
    required this.zeroUnexpectedErrors,
    required this.unmountedZeroListeners,
    required this.valA,
  });

  final bool mounted;
  final bool renderedMatchesModel;
  final bool unmountedZeroRebuilds;
  final bool staticChildPreserved;
  final bool noSpuriousRebuild;
  final bool zeroUnexpectedErrors;
  final bool unmountedZeroListeners;
  final int valA;
}

final TemporalSpec<_WidgetObs, void, String, void, void> _widgetSpec =
    TemporalSpec<_WidgetObs, void, String, void, void>.all([
      TemporalSpec.invariant(
        'UnmountedZeroListeners',
        when: (s) => s.hasState && !s.state!.mounted,
        holds: (s) => s.state!.unmountedZeroListeners,
      ),
      TemporalSpec.invariant(
        'DisplayedMatchesModel',
        when: (s) => s.hasState && s.state!.mounted,
        holds: (s) => s.state!.renderedMatchesModel,
      ),
      TemporalSpec.invariant(
        'NoRebuildWhenUnmounted',
        holds: (s) => s.state!.unmountedZeroRebuilds,
      ),
      TemporalSpec.invariant(
        'StaticChildPreserved',
        holds: (s) => s.state!.staticChildPreserved,
      ),
      TemporalSpec.invariant(
        'NoSpuriousEqualRebuild',
        holds: (s) => s.state!.noSpuriousRebuild,
      ),
      TemporalSpec.invariant(
        'ZeroUnexpectedFlutterErrors',
        holds: (s) => s.state!.zeroUnexpectedErrors,
      ),
    ], debugLabel: 'AtomicWidgetSelectorSpec');

final SignalTemporalSpec<int> _derivedObserverSpec =
    SignalTemporalSpec<int>.invariant(
      'derivedSumFinite',
      holds: (s) => s.state! >= -1000,
    );

final class _WidgetSelectorVm {
  _WidgetSelectorVm(
    this.tester,
    int initA,
    int initB,
    bool initCond,
    this.telemetry,
    this.unexpectedFlutterErrors,
  ) : srcA = BatchValueNotifier<int>(initA, debugLabel: 'srcA'),
      srcB = _CountingPlainNotifier(initB),
      cond = BatchValueNotifier<bool>(initCond, debugLabel: 'cond') {
    srcDerived = (srcA, srcB).zip.mapN((int a, int b) => a + b);
    srcSelective = cond.choose(onTrue: srcB, onFalse: srcA);
    sources = <ValueListenable<int>>[srcA, srcB, srcDerived, srcSelective];
    monitor = _widgetSpec.createMonitor(name: 'AtomicWidgetSelector');
    monitor.onCreate(initialState: observe());
  }

  final WidgetTester tester;
  final _WidgetTelemetry telemetry;
  final List<FlutterErrorDetails> unexpectedFlutterErrors;

  final BatchValueNotifier<int> srcA;
  final _CountingPlainNotifier srcB;
  final BatchValueNotifier<bool> cond;
  late final SignalValueListenable<int> srcDerived;
  late final ValueListenable<int> srcSelective;
  late final List<ValueListenable<int>> sources;
  late final TemporalMonitor<_WidgetObs, void, String, void, void> monitor;

  final Widget staticChild = const SizedBox(key: ValueKey<String>('static'));

  ListenableTemporalObserver<int>? observer;
  bool mounted = false;
  int sourceIdx = 0;
  int selectorMode = 0; // 0: identity, 1: half (~/ 2), 2: mod3
  bool useParityEquals = false;
  bool armThrow = false;

  int rebuilds = 0;
  int? renderedValue;
  bool staleDisplayedAfterNotifyThrow = false;
  bool staticChildPreserved = true;
  bool unmountedZeroRebuilds = true;
  bool noSpuriousRebuild = true;

  static int _selectIdentity(int v) => v;
  static int _selectHalf(int v) => v ~/ 2;
  static int _selectMod3(int v) => v % 3;
  static bool _parityEquals(int a, int b) => a.isEven == b.isEven;

  int rawSourceValue(int idx) => switch (idx) {
    0 => srcA.value,
    1 => srcB.value,
    2 => srcA.value + srcB.value,
    _ => cond.value ? srcB.value : srcA.value,
  };

  int _project(int raw) => switch (selectorMode) {
    0 => _selectIdentity(raw),
    1 => _selectHalf(raw),
    _ => _selectMod3(raw),
  };

  bool _same(int a, int b) => useParityEquals ? _parityEquals(a, b) : a == b;

  Future<void> _pumpCurrent() async {
    final target = sources[sourceIdx];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableSelector<int, int>(
          valueListenable: target,
          selector: (int v) {
            if (armThrow) {
              armThrow = false;
              throw const _WidgetSelectorFault();
            }
            return _project(v);
          },
          equals: useParityEquals ? _parityEquals : null,
          child: staticChild,
          builder: (BuildContext _, int selected, Widget? child) {
            rebuilds++;
            renderedValue = selected;
            if (!identical(child, staticChild)) {
              staticChildPreserved = false;
            }
            return Text('$selected');
          },
        ),
      ),
    );
    final err = tester.takeException();
    if (err != null) {
      expect(err, isA<_WidgetSelectorFault>());
      telemetry.throwRecoveriesChecked++;
      await tester.pumpWidget(const SizedBox.shrink());
      mounted = false;
      renderedValue = null;
      staleDisplayedAfterNotifyThrow = false;
    } else {
      staleDisplayedAfterNotifyThrow = false;
    }
  }

  Future<void> mountWidget() async {
    if (mounted) return;
    mounted = true;
    await _pumpCurrent();
    if (mounted) {
      telemetry.mountsChecked++;
    }
  }

  Future<void> unmountWidget() async {
    if (!mounted) return;
    mounted = false;
    renderedValue = null;
    staleDisplayedAfterNotifyThrow = false;
    await tester.pumpWidget(const SizedBox.shrink());
    telemetry.unmountsChecked++;
  }

  Future<void> swapSource(int nextIdx) async {
    sourceIdx = nextIdx;
    telemetry.sourceSwapsChecked++;
    if (!mounted) return;
    await _pumpCurrent();
  }

  Future<void> swapSelector(int nextMode, bool nextParityEquals) async {
    selectorMode = nextMode;
    useParityEquals = nextParityEquals;
    telemetry.selectorSwapsChecked++;
    if (!mounted) return;
    await _pumpCurrent();
  }

  Future<void> writeSource(int targetSrc, int val) async {
    final beforeMounted = mounted;
    final hadStaleDisplayed = staleDisplayedAfterNotifyThrow;
    final beforeRebuilds = rebuilds;
    final beforeSelected = mounted ? _project(rawSourceValue(sourceIdx)) : null;
    var threw = false;

    try {
      switch (targetSrc) {
        case 0:
          srcA.value = val;
        case 1:
          srcB.value = val;
        default:
          cond.value = val.isEven;
      }
      await tester.pump();
    } on _WidgetSelectorFault {
      threw = true;
    }
    final err = tester.takeException();
    if (err != null) {
      expect(err, isA<_WidgetSelectorFault>());
      threw = true;
    }
    if (threw) {
      telemetry.throwRecoveriesChecked++;
      if (mounted) {
        staleDisplayedAfterNotifyThrow = true;
      }
    } else if (mounted) {
      staleDisplayedAfterNotifyThrow = false;
    }
    telemetry.writesChecked++;

    if (!beforeMounted && rebuilds != beforeRebuilds) {
      unmountedZeroRebuilds = false;
    }
    if (beforeMounted && !threw && !hadStaleDisplayed) {
      final afterSelected = _project(rawSourceValue(sourceIdx));
      if (_same(beforeSelected!, afterSelected) && rebuilds != beforeRebuilds) {
        noSpuriousRebuild = false;
      }
    }
  }

  Future<void> runBatchWrite(int valA, int valB, bool flipCond) async {
    final beforeMounted = mounted;
    final hadStaleDisplayed = staleDisplayedAfterNotifyThrow;
    final beforeRebuilds = rebuilds;
    final beforeSelected = mounted ? _project(rawSourceValue(sourceIdx)) : null;
    int? midSelected;
    var threw = false;

    try {
      ListenableBatch.run(() {
        srcA.value = valA;
        if (flipCond) {
          cond.value = !cond.value;
        }
      });
      midSelected = beforeMounted ? _project(rawSourceValue(sourceIdx)) : null;
      srcB.value = valB;
      await tester.pump();
    } on _WidgetSelectorFault {
      threw = true;
    }
    final err = tester.takeException();
    if (err != null) {
      expect(err, isA<_WidgetSelectorFault>());
      threw = true;
    }
    if (threw) {
      telemetry.throwRecoveriesChecked++;
      if (mounted) {
        staleDisplayedAfterNotifyThrow = true;
      }
    } else if (mounted) {
      staleDisplayedAfterNotifyThrow = false;
    }
    telemetry.batchWritesChecked++;

    if (!beforeMounted && rebuilds != beforeRebuilds) {
      unmountedZeroRebuilds = false;
    }
    if (beforeMounted && !threw && !hadStaleDisplayed) {
      final afterSelected = _project(rawSourceValue(sourceIdx));
      if (_same(beforeSelected!, midSelected!) &&
          _same(midSelected, afterSelected) &&
          rebuilds != beforeRebuilds) {
        noSpuriousRebuild = false;
      }
    }
  }

  void toggleObserver() {
    final existing = observer;
    if (existing != null) {
      observer = null;
      existing.dispose();
    } else {
      observer = ListenableTemporalObserver.attach<int>(
        srcDerived,
        spec: _derivedObserverSpec,
        name: 'WidgetDerivedObs',
      );
    }
    telemetry.observerTogglesChecked++;
  }

  void recordStep(String eventName) {
    monitor.onStateChange(observe(), event: eventName);
  }

  _WidgetObs observe() {
    final exp = mounted ? _project(rawSourceValue(sourceIdx)) : null;
    final renderedOk =
        !mounted ||
        staleDisplayedAfterNotifyThrow ||
        (renderedValue != null && _same(renderedValue!, exp!));
    final zeroListeners =
        mounted ||
        observer != null ||
        (!srcA.hasListeners && srcB.listenerCount == 0 && !cond.hasListeners);
    return _WidgetObs(
      mounted: mounted,
      renderedMatchesModel: renderedOk,
      unmountedZeroRebuilds: unmountedZeroRebuilds,
      staticChildPreserved: staticChildPreserved,
      noSpuriousRebuild: noSpuriousRebuild,
      zeroUnexpectedErrors: unexpectedFlutterErrors.isEmpty,
      unmountedZeroListeners: zeroListeners,
      valA: srcA.value,
    );
  }

  Future<void> dispose() async {
    observer?.dispose();
    observer = null;
    if (mounted) {
      mounted = false;
      await tester.pumpWidget(const SizedBox.shrink());
    }
    srcA.dispose();
    srcB.dispose();
    cond.dispose();
    monitor.onDispose();
    monitor.disposeMonitor();
  }
}

void main() {
  group('Atomic ValueListenableSelector TemporalGenerator property suite', () {
    testWidgets(
      'verifies mount, source/selector swaps, batches, throw cleanup, '
      'observer cycles, and zero leaked listeners cleanly',
      (WidgetTester tester) async {
        final previousOnError = FlutterError.onError;
        final unexpectedFlutterErrors = <FlutterErrorDetails>[];
        FlutterError.onError = (FlutterErrorDetails details) {
          if (details.exception is _WidgetSelectorFault) {
            previousOnError?.call(details);
            return;
          }
          unexpectedFlutterErrors.add(details);
          previousOnError?.call(details);
        };

        try {
          // FakeAsync testWidgets uses a seeded loop over TemporalTestZone +
          // _widgetSpec monitor so pumpWidget/pump never stall on Future timers.
          final rng = Random(20261229);
          final telemetry = _WidgetTelemetry();
          const runs = 25;
          const maxSteps = 20;

          final violations = await TemporalTestZone.capture(() async {
            for (var run = 0; run < runs; run++) {
              final vm = _WidgetSelectorVm(
                tester,
                1 + rng.nextInt(10),
                1 + rng.nextInt(10),
                rng.nextBool(),
                telemetry,
                unexpectedFlutterErrors,
              );
              try {
                for (var step = 0; step < maxSteps; step++) {
                  final candidates = <(String, int)>[
                    if (!vm.mounted) ('mount', 3),
                    if (vm.mounted) ('unmount', 2),
                    ('swapSource', 3),
                    ('swapSelector', 3),
                    ('writeSource', 4),
                    ('runBatchWrite', 3),
                    ('armSelectorThrow', 2),
                    ('toggleObserver', 2),
                  ];
                  final totalWeight = candidates.fold<int>(
                    0,
                    (sum, entry) => sum + entry.$2,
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
                  telemetry.actionCounts[chosen] =
                      telemetry.actionCounts[chosen]! + 1;

                  switch (chosen) {
                    case 'mount':
                      await vm.mountWidget();
                    case 'unmount':
                      await vm.unmountWidget();
                    case 'swapSource':
                      await vm.swapSource(rng.nextInt(4));
                    case 'swapSelector':
                      await vm.swapSelector(rng.nextInt(3), rng.nextBool());
                    case 'writeSource':
                      await vm.writeSource(rng.nextInt(3), 1 + rng.nextInt(10));
                    case 'runBatchWrite':
                      await vm.runBatchWrite(
                        1 + rng.nextInt(10),
                        1 + rng.nextInt(10),
                        rng.nextBool(),
                      );
                    case 'armSelectorThrow':
                      vm.armThrow = true;
                    case 'toggleObserver':
                      vm.toggleObserver();
                  }
                  vm.recordStep(chosen);
                }
              } finally {
                await vm.dispose();
              }
            }
          });

          expect(violations, isEmpty);
          expect(unexpectedFlutterErrors, isEmpty);
          for (final entry in telemetry.actionCounts.entries) {
            expect(entry.value, greaterThan(0), reason: entry.key);
          }
          expect(telemetry.missing(), isEmpty);
        } finally {
          FlutterError.onError = previousOnError;
        }
      },
    );

    test('shrinks and replays widget selector JSON counterexamples', () async {
      final failingSpec =
          _widgetSpec +
          TemporalSpec<_WidgetObs, void, String, void, void>.invariant(
            'smallValA',
            holds: (s) => s.state!.valA < 12,
          );
      final buggyGen =
          TemporalGenerator.withInitialState<
            ({
              BatchValueNotifier<int> srcA,
              TemporalMonitor<_WidgetObs, void, String, void, void> monitor,
            }),
            int
          >(
            name: 'WidgetShrinkSmoke',
            initialState: Gen.integer(min: 1, max: 5),
            create: (init, _, _) {
              final srcA = BatchValueNotifier<int>(init);
              final monitor = failingSpec.createMonitor(name: 'WidgetShrink');
              monitor.onCreate(
                initialState: _WidgetObs(
                  mounted: false,
                  renderedMatchesModel: true,
                  unmountedZeroRebuilds: true,
                  staticChildPreserved: true,
                  noSpuriousRebuild: true,
                  zeroUnexpectedErrors: true,
                  unmountedZeroListeners: true,
                  valA: init,
                ),
              );
              return (srcA: srcA, monitor: monitor);
            },
            actions: [
              PbtAction.withInput<
                ({
                  BatchValueNotifier<int> srcA,
                  TemporalMonitor<_WidgetObs, void, String, void, void> monitor,
                }),
                int
              >(
                name: 'bumpA',
                input: Gen.integer(min: 5, max: 12),
                run: (vm, v, _) {
                  vm.srcA.value = vm.srcA.value + v;
                  vm.monitor.onStateChange(
                    _WidgetObs(
                      mounted: false,
                      renderedMatchesModel: true,
                      unmountedZeroRebuilds: true,
                      staticChildPreserved: true,
                      noSpuriousRebuild: true,
                      zeroUnexpectedErrors: true,
                      unmountedZeroListeners: true,
                      valA: vm.srcA.value,
                    ),
                    event: 'bumpA',
                  );
                },
              ),
            ],
            dispose: (vm) {
              vm.srcA.dispose();
              vm.monitor.onDispose();
              vm.monitor.disposeMonitor();
            },
          );

      final result = await runTemporalGenerator(
        buggyGen,
        runs: 25,
        maxSteps: 10,
        seed: 20261229,
        shrink: true,
      );
      expect(result.passed, isFalse);
      final record = result.counterexample!;
      expect(record.propertyName, 'smallValA');
      final restored = TemporalCounterexampleRecord.fromJson(
        jsonDecode(record.toJsonString()) as Map<String, dynamic>,
      );
      final replayed = await replayCounterexample(buggyGen, restored);
      expect(replayed?.propertyName, 'smallValA');
    });
  });
}
