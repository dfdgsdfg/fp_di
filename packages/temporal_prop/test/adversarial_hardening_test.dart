import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

typedef _Snap = TemporalSnapshot<int, String, String, String, String>;
typedef _PbtSnap = TemporalSnapshot<int, void, String, void, void>;

final class _DisposalHost
    with TemporalHostMixin<int, String, String, String, String> {
  @override
  TemporalSpec<int, String, String, String, String> get temporalSpec =>
      TemporalSpec(
        properties: [
          TemporalProperty.eventually('open', prop<_Snap>((s) => false)),
        ],
      );
}

final class _CleanupMonitor implements ManagedTemporalMonitor {
  bool disposed = false;

  @override
  String get name => 'cleanup spy';

  @override
  Map<String, TemporalPropertyCoverage> get coverage => const {};

  @override
  void checkQuiescence() {}

  @override
  void disposeMonitor() {
    disposed = true;
  }
}

TemporalMonitor<int, void, String, void, void> _sharedMonitor(String name) =>
    TemporalMonitor<int, void, String, void, void>(
      name: name,
      properties: [
        TemporalProperty.always(
          'shared',
          prop<_PbtSnap>((s) => s.state != -1),
          when: prop<_PbtSnap>((s) => s.state != 0),
        ),
      ],
    );

void main() {
  group('Runtime monitor & zone hardening', () {
    for (final leads in [false, true]) {
      for (final elapsed in [1, 2]) {
        test('withinSteps checks expiration before late target resolution '
            '(leads=$leads elapsed=$elapsed)', () async {
          final violations = await TemporalTestZone.capture(() {
            final target = prop<_Snap>((s) => s.event == 'ready');
            final m = TemporalMonitor<int, String, String, String, String>(
              name: 'bounds',
              properties: [
                if (leads)
                  TemporalProperty.leadsTo(
                    'p',
                    prop<_Snap>((s) => true),
                    target,
                    withinSteps: 1,
                  )
                else
                  TemporalProperty.eventually('p', target, withinSteps: 1),
              ],
            );
            m.onCreate(initialState: 0);
            if (elapsed == 2) m.onEvent('tick');
            m.onEvent('ready');
          });
          expect(violations, hasLength(elapsed == 1 ? 0 : 1));
        });
      }
    }

    test(
      'transition past-time history advances on non-transition steps',
      () async {
        final violations = await TemporalTestZone.capture(() {
          TemporalMonitor<int, String, String, String, String>(
              name: 'history',
              properties: [
                TemporalProperty.transition(
                  'seen',
                  once(prop<_Snap>((s) => s.event == 'e')),
                ),
              ],
            )
            ..onCreate(initialState: 0)
            ..onEvent('e')
            ..onStateChange(1);
        });
        expect(violations, isEmpty);
      },
    );

    test(
      'weak disposal (allowDispose=true) cancels before step bound',
      () async {
        final violations = await TemporalTestZone.capture(() {
          TemporalMonitor<int, String, String, String, String>(
              name: 'weak',
              properties: [
                TemporalProperty.eventually(
                  'p',
                  prop<_Snap>((s) => false),
                  withinSteps: 0,
                  allowDispose: true,
                ),
              ],
            )
            ..onCreate()
            ..onDispose();
        });
        expect(violations, isEmpty);
      },
    );

    for (final safety in [false, true]) {
      test(
        'throwing onDispose cancels all remaining timers (safety=$safety)',
        () {
          final timers = <Timer>[];
          runZoned(
            () {
              final m = TemporalMonitor<int, String, String, String, String>(
                name: 'cleanup',
                properties: [
                  if (safety)
                    TemporalProperty.always(
                      'safe',
                      prop<_Snap>((s) => !s.disposed),
                    ),
                  for (final name in ['first', 'second'])
                    TemporalProperty.eventually(
                      name,
                      prop<_Snap>((s) => false),
                      within: const Duration(days: 1),
                    ),
                ],
              )..onCreate();
              expect(timers.where((t) => t.isActive), hasLength(2));
              try {
                expect(m.onDispose, throwsA(isA<TemporalViolation>()));
                expect(timers.every((t) => !t.isActive), isTrue);
              } finally {
                m.disposeMonitor();
              }
            },
            zoneSpecification: ZoneSpecification(
              createTimer: (self, parent, zone, duration, callback) {
                final timer = parent.createTimer(zone, duration, callback);
                timers.add(timer);
                return timer;
              },
            ),
          );
        },
      );
    }

    test('disposeTemporalMonitor detaches host even when onDispose throws', () {
      final host = _DisposalHost()..initTemporalMonitor();
      try {
        expect(host.disposeTemporalMonitor, throwsA(isA<TemporalViolation>()));
        expect(
          TemporalRegistry.monitorOf<int, String, String, String, String>(host),
          isNull,
        );
      } finally {
        TemporalRegistry.detach(host);
      }
    });

    test('runManaged session retains owning zone for quiescence and cleans '
        'timers on throw', () async {
      final managed = await TemporalTestZone.runManaged<void>(() {
        TemporalMonitor<int, String, String, String, String>(
          name: 'quiescence',
          properties: [
            TemporalProperty.eventually('open', prop<_Snap>((s) => false)),
          ],
        ).onCreate();
      });
      managed.session.checkAllQuiescence();
      expect(managed.session.violations, hasLength(1));
      managed.session.disposeAllMonitors();

      final timers = <Timer>[];
      await runZoned(
        () async {
          await expectLater(
            TemporalTestZone.runManaged<void>(() {
              TemporalMonitor<int, String, String, String, String>(
                name: 'boom',
                properties: [
                  TemporalProperty.eventually(
                    'open',
                    prop<_Snap>((s) => false),
                    within: const Duration(days: 1),
                  ),
                ],
              ).onCreate();
              throw StateError('body');
            }),
            throwsStateError,
          );
          expect(timers.every((t) => !t.isActive), isTrue);
          expect(TemporalTestZone.current, isNull);
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            timers.add(timer);
            return timer;
          },
        ),
      );
    });
  });

  group('ModelChecker & stdlib hardening', () {
    test('truncated exploration frontiers do not fabricate deadlocks', () {
      final model = TemporalModel<int>(
        name: 'chain',
        initialStates: const [0],
        actions: [
          ModelAction.deterministic(
            name: 'progress',
            guard: (s) => s < 2,
            step: (s) => s + 1,
          ),
        ],
        fairness: [FairnessConstraint.weakFair('progress')],
        liveness: [
          TemporalProperty.eventually('done', prop<int>((s) => s == 2)),
        ],
      );
      for (final checker in const [
        ModelChecker(maxDepth: 1),
        ModelChecker(maxStates: 2),
      ]) {
        final result = checker.verify(model);
        expect(result.truncated, isTrue);
        expect(result.passed, isTrue);
      }
    });

    test('fair cycle witness includes weak-fairness disabling state', () {
      final model = TemporalModel<int>(
        name: 'disabling',
        initialStates: const [0],
        actions: [
          ModelAction.deterministic(name: 'idle', step: (s) => s),
          ModelAction.deterministic(
            name: 'toggle',
            guard: (s) => s < 2,
            step: (s) => 1 - s,
          ),
          ModelAction.deterministic(
            name: 'finish',
            guard: (s) => s == 0,
            step: (_) => 2,
          ),
        ],
        fairness: [
          FairnessConstraint.weakFair('finish'),
          FairnessConstraint.strongFair('toggle'),
        ],
        liveness: [
          TemporalProperty.eventually('done', prop<int>((s) => s == 2)),
        ],
      );
      final result = const ModelChecker().verify(model);
      expect(result.passed, isFalse);
      final loop = result.counterexample
          .skip(result.lassoLoopStartIndex!)
          .toList();
      expect(loop.first.state, loop.last.state);
      // Must visit state 1 (where `finish` is disabled) and take `toggle`.
      expect(loop.any((s) => s.state == 1), isTrue);
      expect(loop.skip(1).any((s) => s.actionName == 'toggle'), isTrue);
    });

    test('ModelChecker rejects unsupported runtime-only liveness bounds', () {
      for (final property in [
        TemporalProperty.eventually(
          'p',
          prop<int>((s) => true),
          withinSteps: 0,
        ),
        TemporalProperty.eventually(
          'p',
          prop<int>((s) => true),
          within: const Duration(seconds: 1),
        ),
        TemporalProperty.leadsTo(
          'p',
          prop<int>((s) => true),
          prop<int>((s) => true),
          allowDispose: true,
        ),
      ]) {
        expect(
          () => const ModelChecker().verify(
            TemporalModel<int>(
              name: 'bounds',
              initialStates: const [0],
              actions: const [],
              liveness: [property],
            ),
          ),
          throwsArgumentError,
        );
      }
    });

    test('ComposedSystem rejects duplicate module names', () {
      expect(
        () => ComposedSystem.compose(
          name: 'dup',
          modules: [FlutterWidgetModel(), FlutterWidgetModel()],
        ),
        throwsArgumentError,
      );
    });

    test(
      'nullable widget paramKey can be cleared via copyWith(paramKey: null)',
      () {
        const snapshot = WidgetLifecycleSnapshot(paramKey: 'A');
        const state = FlutterWidgetState(paramKey: 'A');
        expect(snapshot.copyWith().paramKey, 'A');
        expect(snapshot.copyWith(paramKey: null).paramKey, isNull);
        expect(state.copyWith().paramKey, 'A');
        expect(state.copyWith(paramKey: null).paramKey, isNull);
      },
    );

    test('MediationProfile.fifo enforces strict head-of-queue order', () {
      final model = MediationChannelModel(profile: MediationProfile.fifo);
      final playAction = model.actions.firstWhere(
        (a) => a.name == 'processPlay',
      );
      final deactAction = model.actions.firstWhere(
        (a) => a.name == 'processDeactivate',
      );

      final deactFirst = model
          .initialStates()
          .single
          .sendRequest(
            const MediationRequest(kind: 'deactivate', generation: 1),
          )
          .sendRequest(const MediationRequest(kind: 'play', generation: 2));
      expect(deactAction.isEnabled(deactFirst), isTrue);
      expect(playAction.isEnabled(deactFirst), isFalse);

      final playFirst = model
          .initialStates()
          .single
          .sendRequest(const MediationRequest(kind: 'play', generation: 1))
          .sendRequest(
            const MediationRequest(kind: 'deactivate', generation: 2),
          );
      expect(playAction.isEnabled(playFirst), isTrue);
      expect(deactAction.isEnabled(playFirst), isFalse);

      final withReplies = model
          .initialStates()
          .single
          .enqueueReply(const MediationReply(kind: 'activated', generation: 1))
          .enqueueReply(const MediationReply(kind: 'activated', generation: 2));
      expect(() => withReplies.consumeReply(1), throwsArgumentError);
      expect(withReplies.consumeReply(0).pendingReplies, hasLength(1));
    });
  });

  group('PBT, AsyncFuzzController & replay hardening', () {
    test(
      'concurrent discovery schedule reproduces identically on replay',
      () async {
        final gen =
            TemporalGenerator<
              ({bool ready, TemporalMonitor<int, void, String, void, void> mon})
            >(
              name: 'timer-race',
              interleaving: AsyncInterleavingMode.concurrent,
              create: (_, _) {
                final m = TemporalMonitor<int, void, String, void, void>(
                  name: 'race',
                  properties: [
                    TemporalProperty.always(
                      'race',
                      prop<_PbtSnap>((s) => s.state != -1),
                    ),
                  ],
                )..onCreate(initialState: 0);
                return (ready: false, mon: m);
              },
              actions: [
                PbtAction.sync('start', (vm) {
                  Timer.run(() {
                    Timer.run(() {
                      vm.mon.onEvent('settled');
                    });
                  });
                }),
                PbtAction.sync('check', (vm) {
                  final settled = vm.mon.trace.any((s) => s.event == 'settled');
                  if (!settled) {
                    vm.mon.onStateChange(-1);
                  }
                }),
              ],
            );

        final res = await runTemporalGenerator(
          gen,
          runs: 20,
          maxSteps: 4,
          seed: 3,
        );
        expect(res.passed, isFalse);
        final replayed = await replayCounterexample(gen, res.counterexample!);
        expect(replayed, isNotNull);
        expect(replayed!.propertyName, 'race');
      },
    );

    test('dispose runs on failing, shrinking, and throwing runs', () async {
      var disposeCalls = 0;
      final spy = _CleanupMonitor();
      await expectLater(
        temporalPropertyTest<Object>(
          create: (_, _) {
            TemporalTestZone.current!.registerMonitor(spy);
            return Object();
          },
          actions: [PbtAction.sync('boom', (_) => throw StateError('action'))],
          dispose: (_) {
            disposeCalls++;
            throw StateError('dispose');
          },
          runs: 1,
          maxSteps: 1,
        ),
        throwsStateError,
      );
      expect(disposeCalls, 1);
      expect(spy.disposed, isTrue);

      var failDisposeCalls = 0;
      final failGen =
          TemporalGenerator<TemporalMonitor<int, void, String, void, void>>(
            name: 'fail-dispose',
            create: (_, _) => _sharedMonitor('m')..onCreate(initialState: 1),
            actions: [PbtAction.sync('fail', (m) => m.onStateChange(-1))],
            dispose: (_) => failDisposeCalls++,
          );
      final failRes = await runTemporalGenerator(failGen, runs: 1, maxSteps: 2);
      expect(failRes.passed, isFalse);
      expect(failDisposeCalls, greaterThan(0));
    });

    test('awaiting pending AsyncFuzzController op fails fast instead of '
        'deadlocking', () async {
      var disposed = false;
      await expectLater(
        temporalPropertyTest<AsyncFuzzController>(
          create: (_, fuzz) => fuzz,
          actions: [
            PbtAction<AsyncFuzzController>(
              name: 'badAwait',
              run: (fuzz, _, _) => fuzz.schedule<void>('job', () {}),
            ),
          ],
          dispose: (_) => disposed = true,
          runs: 1,
          maxSteps: 1,
        ),
        throwsStateError,
      );
      expect(disposed, isTrue);
    });

    test('AsyncFuzzController settles factory errors and rejects incomplete '
        'drainAll', () async {
      final fuzz = AsyncFuzzController();
      final okFuture = fuzz.schedule<int>(
        's',
        () => throw StateError('okBoom'),
      );
      final errFuture = fuzz.schedule<int>(
        'e',
        () => 1,
        onError: () => throw StateError('errBoom'),
      );
      final okExpect = expectLater(okFuture, throwsStateError);
      final errExpect = expectLater(errFuture, throwsStateError);
      await fuzz.completeAt(0);
      await fuzz.completeAt(0, asError: true);
      await okExpect;
      await errExpect;

      for (var i = 0; i < 5; i++) {
        unawaited(fuzz.schedule<int>('p$i', () => i));
      }
      await expectLater(fuzz.drainAll(maxIterations: 2), throwsStateError);
      expect(fuzz.pendingCount, 3);
      await fuzz.drainAll();
    });

    test(
      'same-named properties preserve per-monitor vacuity and shrink target',
      () async {
        Future<TemporalPropertyTestReport> run(List<String> required) =>
            temporalPropertyTest<
              List<TemporalMonitor<int, void, String, void, void>>
            >(
              create: (_, _) => [
                _sharedMonitor('parent')..onCreate(initialState: 1),
                _sharedMonitor('child')..onCreate(initialState: 0),
              ],
              actions: [PbtAction.sync('noop', (_) {})],
              runs: 1,
              maxSteps: 1,
              requireTriggered: required,
            );

        await expectLater(
          run(['shared']),
          throwsA(isA<TemporalVacuityFailure>()),
        );
        await expectLater(
          run(['child.shared']),
          throwsA(isA<TemporalVacuityFailure>()),
        );
        expect((await run(['parent.shared'])).runsCompleted, 1);

        final gen =
            TemporalGenerator<
              List<TemporalMonitor<int, void, String, void, void>>
            >(
              name: 'two-monitors',
              create: (_, _) => [
                _sharedMonitor('original')..onCreate(initialState: 1),
                _sharedMonitor('other')..onCreate(initialState: 1),
              ],
              actions: [
                PbtAction.sync(
                  'failOriginal',
                  (vms) => vms[0].onStateChange(-1),
                ),
                PbtAction.sync('failOther', (vms) => vms[1].onStateChange(-1)),
              ],
            );
        final orig = await runTemporalGenerator(
          gen,
          runs: 1,
          maxSteps: 8,
          seed: 17,
          shrink: false,
        );
        final shrunk = await runTemporalGenerator(
          gen,
          runs: 1,
          maxSteps: 8,
          seed: 17,
        );
        expect(
          shrunk.failure!.violation.monitorName,
          orig.failure!.violation.monitorName,
        );
      },
    );
  });

  group('3-way adversarial review fixes (Astra, Fable, Neon)', () {
    test(
      'Astra M1: initialStates respect ModelChecker maxStates and truncated',
      () {
        final model = TemporalModel<int>(
          name: 'many-initials',
          initialStates: const [0, 1, 2, 3],
          actions: const [],
        );
        final r = const ModelChecker(maxStates: 2).verify(model);
        expect(r.statesExplored, 2);
        expect(r.truncated, isTrue);
        expect(r.passed, isTrue);

        // Duplicate initial states do not falsely trigger truncation.
        final dup = TemporalModel<int>(
          name: 'dup-initials',
          initialStates: const [0, 0, 1, 1],
          actions: const [],
        );
        final rDup = const ModelChecker(maxStates: 2).verify(dup);
        expect(rDup.statesExplored, 2);
        expect(rDup.truncated, isFalse);
      },
    );

    test(
      'Astra M2: reattaching via TemporalRegistry disposes old monitor timers',
      () async {
        final owner = Object();
        final violations = await TemporalTestZone.capture(() async {
          TemporalRegistry.attach<int, String, String, String, String>(
            owner,
            build: () => TemporalMonitor<int, String, String, String, String>(
              name: 'old',
              properties: [
                TemporalProperty.eventually(
                  'deadline',
                  prop<_Snap>((s) => false),
                  within: const Duration(milliseconds: 5),
                ),
              ],
            )..onCreate(),
          );
          TemporalRegistry.attach<int, String, String, String, String>(
            owner,
            build: () => TemporalMonitor<int, String, String, String, String>(
              name: 'new',
              properties: const [],
            ),
          );
          TemporalRegistry.detach(owner);
          await Future<void>.delayed(const Duration(milliseconds: 25));
        });
        expect(violations, isEmpty);
      },
    );

    test('Neon F4: strong onDispose does not emit duplicate violations on '
        'withinSteps', () async {
      final leadsViolations = await TemporalTestZone.capture(() {
        final m = TemporalMonitor<int, String, String, String, String>(
          name: 'strong-dup',
          properties: [
            TemporalProperty.leadsTo(
              'busy',
              prop<_Snap>((s) => s.status.isBusy),
              prop<_Snap>((s) => s.status.isIdle),
              withinSteps: 1,
              allowDispose: false,
            ),
          ],
        );
        m
          ..onCreate(initialState: 0)
          ..onTransitionStatus(TemporalTransitionStatus.busy)
          ..onEvent('noop')
          ..onDispose();
      });
      expect(leadsViolations, hasLength(1));
      expect(leadsViolations.single.reason, contains('withinSteps=1'));

      final eventuallyViolations = await TemporalTestZone.capture(() {
        final m = TemporalMonitor<int, String, String, String, String>(
          name: 'eventually-dup',
          properties: [
            TemporalProperty.eventually(
              'done',
              prop<_Snap>((s) => false),
              withinSteps: 1,
              allowDispose: false,
            ),
          ],
        );
        m
          ..onCreate(initialState: 0)
          ..onEvent('noop1')
          ..onEvent('noop2')
          ..onDispose();
      });
      expect(eventuallyViolations, hasLength(1));
      expect(eventuallyViolations.single.reason, contains('withinSteps=1'));
    });

    test('Neon F5: ModelChecker enforces TLA+ <<A>>_s state-changing WF on '
        'self-loops', () {
      final model = TemporalModel<String>(
        name: 'RetrySelfLoop',
        initialStates: const ['busy'],
        actions: [
          ModelAction<String>(
            name: 'Retry',
            guard: (s) => s == 'busy',
            step: (_) => const ['busy', 'idle'],
          ),
        ],
        fairness: [FairnessConstraint.weakFair('Retry')],
        liveness: [
          TemporalProperty.eventually(
            'ReachesIdle',
            prop<String>((s) => s == 'idle'),
          ),
        ],
      );
      final r = const ModelChecker().verify(model);
      expect(r.passed, isTrue, reason: r.formatReport());
    });

    test(
      'Neon F7: iterative Tarjan SCC handles 20,000-state deep cycle without '
      'StackOverflow',
      () {
        const n = 20000;
        final model = TemporalModel<int>(
          name: 'deep-chain-$n',
          initialStates: const [0],
          actions: [
            ModelAction<int>.deterministic(
              name: 'next',
              step: (s) => (s + 1) % n,
            ),
          ],
          fairness: [FairnessConstraint.weakFair('next')],
          liveness: [
            TemporalProperty.eventually(
              'neverReached',
              prop<int>((s) => s == -1),
            ),
          ],
        );
        final r = const ModelChecker(
          maxStates: n + 1,
          maxDepth: n + 1,
        ).verify(model);
        expect(r.passed, isFalse);
        expect(r.truncated, isFalse);
        expect(r.statesExplored, n);
      },
    );

    test(
      'Fable H1: lifted propositional Always checks transient event/notification channels',
      () {
        final spec = TemporalSpec<int, void, String, void, String>.build((s) {
          s.invariant(
            'noPlay',
            when: (snap) => snap.externalNotification == 'PLAY',
            holds: (_) => false,
          );
        });
        final base = TemporalModel<int>(
          name: 'emit-model',
          initialStates: const [0],
          actions: [
            ModelAction<int>.deterministic(
              name: 'emit',
              guard: (s) => s == 0,
              step: (_) => 1,
            ),
          ],
        );
        final lifted = base.withSpec(
          spec,
          project: (state, {prevState, actionName}) =>
              TemporalSnapshot<int, void, String, void, String>(
                stepIndex: 0,
                kind: actionName == null
                    ? TemporalStepKind.create
                    : TemporalStepKind.externalNotification,
                state: state,
                hasState: true,
                externalNotification: actionName == 'emit' ? 'PLAY' : null,
              ),
        );
        final r = const ModelChecker().verify(lifted);
        expect(r.passed, isFalse);
        expect(r.violatedProperty, 'noPlay');
      },
    );

    test('Fable H2 & M1: ordinary async actions pass with pending fuzz op and '
        'shrink catches candidate errors', () async {
      final gen =
          TemporalGenerator<TemporalMonitor<int, void, String, void, void>>(
            name: 'async-safe',
            interleaving: AsyncInterleavingMode.concurrent,
            create: (_, _) => TemporalMonitor<int, void, String, void, void>(
              name: 'm',
              properties: [
                TemporalProperty.always(
                  'ok',
                  prop<_PbtSnap>((s) => s.state != -1),
                ),
              ],
            )..onCreate(initialState: 0),
            actions: [
              PbtAction.guided(
                name: 'load',
                run: (m, ctx) {
                  unawaited(ctx.fuzz.schedule<void>('job', () {}));
                },
              ),
              PbtAction<TemporalMonitor<int, void, String, void, void>>(
                name: 'tap',
                run: (m, _, _) async {
                  await Future<void>.value();
                  m.onEvent('tap');
                },
              ),
            ],
          );
      final res = await runTemporalGenerator(
        gen,
        runs: 10,
        maxSteps: 6,
        seed: 1,
      );
      expect(res.passed, isTrue);

      // Shrink candidate throwing StateError must not hide
      // TemporalPropertyFailure. `initialPrefixes: [[0]]` ensures baseline
      // always runs `load` first; DDMin then tests deleting `load`, causing
      // `tap` to throw on shrink only.
      var loaded = false;
      var shrinkCrashObserved = false;
      final shrinkGen =
          TemporalGenerator<TemporalMonitor<int, void, String, void, void>>(
            name: 'shrink-error-safe',
            interleaving: AsyncInterleavingMode.sequential,
            initialPrefixes: const [
              [0],
            ],
            create: (_, _) {
              loaded = false;
              return TemporalMonitor<int, void, String, void, void>(
                name: 'm',
                properties: [
                  TemporalProperty.always(
                    'noBug',
                    prop<_PbtSnap>((s) => s.state != -1),
                  ),
                ],
              )..onCreate(initialState: 0);
            },
            actions: [
              PbtAction.sync('load', (_) => loaded = true),
              PbtAction.sync('tap', (m) {
                if (!loaded) {
                  shrinkCrashObserved = true;
                  throw StateError('shrink-only crash');
                }
                m.onStateChange(-1);
              }),
            ],
          );
      final shrinkRes = await runTemporalGenerator(
        shrinkGen,
        runs: 20,
        maxSteps: 6,
        seed: 7,
      );
      expect(shrinkRes.passed, isFalse);
      expect(shrinkRes.failure, isNotNull);
      expect(shrinkRes.failure!.violation.propertyName, 'noBug');
      expect(shrinkCrashObserved, isTrue);
    });

    test(
      'Fable M2 & M8: runRefinementCheck rejects empty bindings and awaiting '
      'fuzz ops',
      () async {
        final model = TemporalModel<int>(
          name: 'inc',
          initialStates: const [0],
          actions: [
            ModelAction<int>.deterministic(
              name: 'inc',
              guard: (s) => s < 2,
              step: (s) => s + 1,
            ),
          ],
        );
        await expectLater(
          runRefinementCheck<int, int>(
            TemporalRefinement<int, int>(
              model: model,
              create: (_, _) => 0,
              abstractOf: (v) => v,
              actions: const {},
            ),
          ),
          throwsArgumentError,
        );

        await expectLater(
          runRefinementCheck<int, int>(
            TemporalRefinement<int, int>(
              model: model,
              create: (_, _) => 0,
              abstractOf: (v) => v,
              actions: {
                'inc': PbtAction<int>(
                  name: 'inc',
                  run: (_, _, fuzz) => fuzz.schedule<void>('inc', () {}),
                ),
              },
            ),
            runs: 1,
            maxSteps: 1,
          ),
          throwsStateError,
        );
      },
    );

    test('Fable M3: replayModelCounterexample prioritizes divergence and '
        'matches violatedProperty', () async {
      final model = TemporalModel<int>(
        name: 'below2',
        initialStates: const [0],
        actions: [
          ModelAction<int>.deterministic(
            name: 'inc',
            guard: (s) => s < 3,
            step: (s) => s + 1,
          ),
        ],
        invariants: [TemporalProperty.invariant('below2', (s) => s < 2)],
      );
      final cx = const ModelChecker().verify(model);
      expect(cx.passed, isFalse);

      // Diverges to 5 on step 1 and violates unrelated `below5`.
      final divergedRes =
          await replayModelCounterexample<
            ({int v, TemporalMonitor<int, void, String, void, void> m}),
            int
          >(
            TemporalRefinement(
              model: model,
              create: (_, _) {
                final m = TemporalMonitor<int, void, String, void, void>(
                  name: 'vm',
                  properties: [
                    TemporalProperty.always(
                      'below5',
                      prop<_PbtSnap>((s) => (s.state ?? 0) < 5),
                    ),
                  ],
                )..onCreate(initialState: 0);
                return (v: 0, m: m);
              },
              abstractOf: (vm) => vm.m.trace.last.state ?? 0,
              actions: {
                'inc': PbtAction.sync('inc', (vm) => vm.m.onStateChange(5)),
              },
            ),
            cx,
          );
      expect(divergedRes.outcome, ReplayOutcome.diverged);
      expect(divergedRes.divergedStepIndex, 1);

      // Matches model states [0, 1, 2], but only violates unrelated
      // `neverOne` -> notReproduced.
      final unrelatedRes =
          await replayModelCounterexample<
            TemporalMonitor<int, void, String, void, void>,
            int
          >(
            TemporalRefinement(
              model: model,
              create: (_, _) => TemporalMonitor<int, void, String, void, void>(
                name: 'vm',
                properties: [
                  TemporalProperty.always(
                    'neverOne',
                    prop<_PbtSnap>((s) => s.state != 1),
                  ),
                ],
              )..onCreate(initialState: 0),
              abstractOf: (m) => m.trace.last.state ?? 0,
              actions: {
                'inc': PbtAction.sync(
                  'inc',
                  (m) => m.onStateChange((m.trace.last.state ?? 0) + 1),
                ),
              },
            ),
            cx,
          );
      expect(unrelatedRes.outcome, ReplayOutcome.notReproduced);
    });

    test('Fable M5: unhandled async error from detached action yields '
        'replayable failure', () async {
      final gen = TemporalGenerator<int>(
        name: 'unhandled-detached',
        asyncErrorProbability: 1.0,
        create: (_, _) => 0,
        actions: [
          PbtAction.guided(
            name: 'load',
            run: (_, ctx) {
              unawaited(
                ctx.fuzz.schedule<void>(
                  'job',
                  () {},
                  onError: () => StateError('boom'),
                ),
              );
            },
          ),
        ],
      );
      final res = await runTemporalGenerator(
        gen,
        runs: 5,
        maxSteps: 3,
        seed: 1,
      );
      expect(res.passed, isFalse);
      expect(res.failure, isNotNull);
      expect(res.failure!.violation.propertyName, 'unhandledAsyncError');
    });

    test('Fable M6: drainAll drains >64 non-respawning fan-out ops cleanly in '
        'one round', () async {
      final fuzz = AsyncFuzzController();
      var done = 0;
      for (var i = 0; i < 80; i++) {
        unawaited(fuzz.schedule<int>('op$i', () => i).then((_) => done++));
      }
      await fuzz.drainAll();
      expect(done, 80);
      expect(fuzz.hasPending, isFalse);
    });

    test('Fable M7 & L2: vacuous JSON retains telemetry, diff rejects vacuous, '
        'and dotted names match exactly', () async {
      final gen =
          TemporalGenerator<TemporalMonitor<int, void, String, void, void>>(
            name: 'vac-telemetry',
            requireTriggered: const ['ready'],
            create: (_, _) => TemporalMonitor<int, void, String, void, void>(
              name: 'm',
              properties: [
                TemporalProperty.always(
                  'ready',
                  prop<_PbtSnap>((_) => true),
                  when: prop<_PbtSnap>((s) => s.state == 1),
                ),
                TemporalProperty.always(
                  'x.ready',
                  prop<_PbtSnap>((_) => true),
                  when: prop<_PbtSnap>((s) => s.state == 99),
                ),
              ],
            )..onCreate(initialState: 1),
            actions: [PbtAction.sync('noop', (_) {})],
          );
      // L2: `ready` triggers; dotted `x.ready` must not falsely fail `ready`.
      final ok = await runTemporalGenerator(gen, runs: 1, maxSteps: 1, seed: 1);
      expect(ok.passed, isTrue);

      // M7: vacuous run JSON still carries temporalCoverage + actionStats,
      // and TemporalPbtDiff.improved is false when status == 'vacuous'.
      final vac = await runTemporalGenerator(
        gen.copyWith(requireTriggered: const ['x.ready']),
        runs: 1,
        maxSteps: 1,
        seed: 1,
      );
      expect(vac.passed, isFalse);
      final vacJson = vac.toJson();
      expect(vacJson, contains('temporalCoverage'));
      expect(vacJson, contains('actionStats'));
      final diff = TemporalPbtDiff.compare(
        {
          'status': 'passed',
          'codeCoverage': {'lineHitRate': 0.5},
        },
        {
          ...vacJson,
          'codeCoverage': {'lineHitRate': 0.8},
        },
      );
      expect(diff.improved, isFalse);
    });
  });
}
