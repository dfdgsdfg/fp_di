import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

void main() {
  group(
    'Pure Dart Explicit-State Model Checker (BFS + Tarjan SCC + WF/SF)',
    () {
      test('finds shortest safety counterexample via BFS', () {
        final model = TemporalModel<int>(
          name: 'BoundedCounter',
          initialStates: const [0],
          actions: [
            ModelAction.deterministic(
              name: 'inc',
              guard: (s) => s < 5,
              step: (s) => s + 1,
            ),
            ModelAction.deterministic(
              name: 'jump',
              guard: (s) => s == 1,
              step: (_) => 4,
            ),
          ],
          invariants: [TemporalProperty.invariant('lessThan4', (s) => s < 4)],
        );

        final result = const ModelChecker().verify(model);
        expect(result.passed, isFalse);
        expect(result.violatedProperty, 'lessThan4');
        // Shortest path is 0 --inc--> 1 --jump--> 4 (3 states), not 0..4.
        expect(result.counterexample.map((e) => e.state).toList(), [0, 1, 4]);
      });

      test(
        'liveness fails without fairness (stuttering) and passes with WF',
        () {
          TemporalModel<String> buildModel({required bool withFairness}) =>
              TemporalModel<String>(
                name: 'RequestLifecycle',
                initialStates: const ['idle'],
                actions: [
                  ModelAction.deterministic(
                    name: 'submit',
                    guard: (s) => s == 'idle',
                    step: (_) => 'busy',
                  ),
                  ModelAction.deterministic(
                    name: 'finish',
                    guard: (s) => s == 'busy',
                    step: (_) => 'idle',
                  ),
                ],
                fairness: withFairness
                    ? [FairnessConstraint.weakFair('finish')]
                    : const [],
                liveness: [
                  TemporalProperty.leadsTo(
                    'busyResolves',
                    prop<String>((s) => s == 'busy', label: 'busy'),
                    prop<String>((s) => s == 'idle', label: 'idle'),
                  ),
                ],
              );

          final withoutFair = const ModelChecker().verify(
            buildModel(withFairness: false),
          );
          expect(withoutFair.passed, isFalse);
          expect(withoutFair.violatedProperty, 'busyResolves');

          final withFair = const ModelChecker().verify(
            buildModel(withFairness: true),
          );
          expect(withFair.passed, isTrue);
        },
      );

      test('distinguishes Weak Fairness (WF) from Strong Fairness (SF)', () {
        // Classic TLA+ distinction:
        // State oscillates ready <-> paused; `complete` is only enabled in
        // `ready`. Along ready -> paused -> ready, `complete` is NOT
        // continuously enabled (disabled in `paused`), so WF(complete) still
        // allows starvation! SF(complete) forbids starvation because `complete`
        // is enabled infinitely often.
        TemporalModel<String> buildOscillator(
          List<FairnessConstraint> fairness,
        ) => TemporalModel<String>(
          name: 'StrongVsWeakFairness',
          initialStates: const ['ready'],
          actions: [
            ModelAction.deterministic(
              name: 'pause',
              guard: (s) => s == 'ready',
              step: (_) => 'paused',
            ),
            ModelAction.deterministic(
              name: 'resume',
              guard: (s) => s == 'paused',
              step: (_) => 'ready',
            ),
            ModelAction.deterministic(
              name: 'complete',
              guard: (s) => s == 'ready',
              step: (_) => 'done',
            ),
          ],
          fairness: fairness,
          liveness: [
            TemporalProperty.eventually(
              'reachesDone',
              prop<String>((s) => s == 'done', label: 'done'),
            ),
          ],
        );

        final weakResult = const ModelChecker().verify(
          buildOscillator([
            FairnessConstraint.weakFair('complete'),
            FairnessConstraint.weakFair('pause'),
            FairnessConstraint.weakFair('resume'),
          ]),
        );
        expect(weakResult.passed, isFalse);
        expect(weakResult.lassoLoopStartIndex, isNotNull);

        final strongResult = const ModelChecker().verify(
          buildOscillator([
            FairnessConstraint.strongFair('complete'),
            FairnessConstraint.weakFair('pause'),
            FairnessConstraint.weakFair('resume'),
          ]),
        );
        expect(strongResult.passed, isTrue);
      });
    },
  );

  group('Built-in Composable Stdlib Models (DartAsync + FlutterWidget)', () {
    test(
      'DartAsyncModel(eventLoop) enforces microtask priority & draining',
      () {
        final asyncMod = DartAsyncModel(profile: AsyncProfile.eventLoop);
        final system = ComposedSystem.compose(
          name: 'EventLoopCheck',
          modules: [asyncMod],
          syncActions: [
            ModelAction<ComposedState>.deterministic(
              name: 'enqueueBurst',
              guard: (cs) {
                final a = cs.stateOf<DartAsyncState>('async');
                return a.nextTaskId == 1 && a.microtaskQueue.isEmpty;
              },
              step: (cs) {
                final a = cs.stateOf<DartAsyncState>('async');
                final next = a
                    .spawnTask('boot')
                    .state
                    .enqueueMicrotask('m1')
                    .enqueueMicrotask('m2')
                    .enqueueEvent('e1');
                return cs.withModule('async', next);
              },
            ),
          ],
          transitions: [
            TemporalProperty.transition(
              'noEventWhileMicrotaskPending',
              prop<ModelStepContext<ComposedState>>((ctx) {
                if (ctx.actionName != 'async.drainEvent') return true;
                return ctx.prevState
                    .stateOf<DartAsyncState>('async')
                    .microtaskQueue
                    .isEmpty;
              }, label: 'drainEvent => microtaskQueue.isEmpty'),
            ),
          ],
        );

        final result = const ModelChecker().verify(system);
        expect(result.passed, isTrue);
        expect(result.statesExplored, greaterThan(3));
      },
    );

    test(
      'FlutterWidgetModel catches synchronous VM emit during build phase',
      () {
        final widgetMod = FlutterWidgetModel(
          profile: WidgetProfile.frameAndApp,
        );

        final buggySystem = ComposedSystem.compose(
          name: 'SyncEmitInBuildBug',
          modules: [widgetMod],
          syncActions: [
            // Bug: VM emits synchronously while widget is in `building` phase.
            ModelAction<ComposedState>.deterministic(
              name: 'vm.syncNotify',
              guard: (cs) => cs.stateOf<FlutterWidgetState>('widget').isMounted,
              step: (cs) {
                final w = cs.stateOf<FlutterWidgetState>('widget');
                return cs.withModule(
                  'widget',
                  w.recordVmUiEmit(isSynchronous: true),
                );
              },
            ),
          ],
        );

        final result = const ModelChecker().verify(buggySystem);
        expect(result.passed, isFalse);
        expect(result.violatedProperty, 'widget.noSyncEmitDuringBuild');
      },
    );

    test('FlutterWidgetModel catches VM update after dispose', () {
      final widgetMod = FlutterWidgetModel(profile: WidgetProfile.mountDispose);
      final asyncMod = DartAsyncModel(profile: AsyncProfile.awaitOnly);

      TemporalModel<ComposedState> buildSystem({required bool checkMounted}) =>
          ComposedSystem.compose(
            name: 'DisposeRace',
            modules: [widgetMod, asyncMod],
            syncActions: [
              ModelAction<ComposedState>.deterministic(
                name: 'vm.startFetch',
                guard: (cs) {
                  final w = cs.stateOf<FlutterWidgetState>('widget');
                  final a = cs.stateOf<DartAsyncState>('async');
                  return w.isMounted && a.nextTaskId == 1;
                },
                step: (cs) {
                  final a = cs.stateOf<DartAsyncState>('async');
                  return cs.withModule('async', a.spawnTask('fetch').state);
                },
              ),
              ModelAction<ComposedState>.deterministic(
                name: 'vm.onFetchComplete',
                guard: (cs) =>
                    cs.stateOf<DartAsyncState>('async').pendingTasks.isNotEmpty,
                step: (cs) {
                  final w = cs.stateOf<FlutterWidgetState>('widget');
                  final a = cs.stateOf<DartAsyncState>('async');
                  final task = a.pendingTasks.first;
                  final nextAsync = a.removeTask(task.id);
                  final nextWidget = (checkMounted && w.isDisposed)
                      ? w
                      : w.recordVmUiEmit();
                  return cs.withModules({
                    'async': nextAsync,
                    'widget': nextWidget,
                  });
                },
              ),
            ],
          );

      // Without mounted check -> catches updateAfterDispose!
      final buggy = const ModelChecker().verify(
        buildSystem(checkMounted: false),
      );
      expect(buggy.passed, isFalse);
      expect(buggy.violatedProperty, 'widget.noUpdateAfterDispose');

      // With mounted check -> passes!
      final fixed = const ModelChecker().verify(
        buildSystem(checkMounted: true),
      );
      expect(fixed.passed, isTrue);
    });
  });
}
