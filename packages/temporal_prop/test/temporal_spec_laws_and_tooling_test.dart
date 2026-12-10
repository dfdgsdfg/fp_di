import 'dart:convert';

import 'package:temporal_prop/packs.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop/tooling.dart';
import 'package:test/test.dart';

typedef _Spec = TemporalSpec<int, String, String, void, void>;

void main() {
  group('TemporalSpec algebraic laws (fp_di-style first-class values)', () {
    final specA = _Spec.invariant(
      'nonNegative',
      holds: (x) => !x.hasState || x.state! >= 0,
      debugLabel: 'A',
    );

    final specB = _Spec.transition(
      'monotonic',
      (prev, next, _) => next >= prev,
      debugLabel: 'B',
    );

    final specC = _Spec.leadsTo(
      'busyResolves',
      trigger: (x) => x.status.isBusy,
      target: (x) => x.status.isIdle,
      debugLabel: 'C',
    );

    test('identity: empty + A == A and A + empty == A', () {
      const empty = _Spec.empty();
      expect((empty + specA).propertyNames, specA.propertyNames);
      expect((specA + empty).propertyNames, specA.propertyNames);
    });

    test('associativity: (A + B) + C == A + (B + C)', () {
      final left = (specA + specB) + specC;
      final right = specA + (specB + specC);
      expect(
        left.properties.map((p) => p.name).toList(),
        right.properties.map((p) => p.name).toList(),
      );
    });

    test('rejects duplicate property names early on +', () {
      expect(() => specA + specA, throwsArgumentError);
    });

    test('without removes properties while preserving order', () {
      final combined = specA + specB + specC;
      final edited = combined.without({'monotonic'});
      expect(edited.properties.map((p) => p.name).toList(), [
        'nonNegative',
        'busyResolves',
      ]);
    });

    test(
      'overriddenBy replaces existing property in-place and rejects unknown',
      () {
        final combined = specA + specB + specC;
        final strongerA = _Spec.invariant(
          'nonNegative',
          holds: (x) => !x.hasState || x.state! >= 1,
        );

        final replaced = combined.overriddenBy(strongerA);
        expect(replaced.properties.map((p) => p.name).toList(), [
          'nonNegative',
          'monotonic',
          'busyResolves',
        ]);

        final unknownOverride = _Spec.invariant('typoName', holds: (_) => true);
        expect(
          () => combined.overriddenBy(unknownOverride),
          throwsArgumentError,
        );
      },
    );

    test(
      'atomic constructors + matches TemporalSpec.all and enforces verdicts',
      () {
        final combinedAll = _Spec.all([
          _Spec.invariant('nonNeg', holds: (x) => !x.hasState || x.state! >= 0),
          _Spec.never('hit99', (x) => x.state == 99),
          _Spec.transition('mono', (prev, next, _) => next >= prev),
          _Spec.always(
            'startedBeforeDone',
            (t) => t
                .prop((x) => x.notification == 'done')
                .implies(t.once((x) => x.event == 'start')),
          ),
          _Spec.leadsTo(
            'settles',
            trigger: (x) => x.status.isBusy,
            target: (x) => x.status.isIdle,
            withinSteps: 3,
          ),
          _Spec.eventually(
            'reachesPositive',
            (x) => (x.state ?? 0) > 0,
            allowDispose: true,
          ),
        ], debugLabel: 'AllSpecs');

        final propCustom =
            TemporalProperty.invariant<
              TemporalSnapshot<int, String, String, void, void>
            >('customNonNull', (x) => !x.hasState || x.state != -1);

        final algebraic =
            _Spec.invariant(
              'nonNeg',
              holds: (x) => !x.hasState || x.state! >= 0,
            ) +
            _Spec.never('hit99', (x) => x.state == 99) +
            _Spec.transition('mono', (prev, next, _) => next >= prev) +
            _Spec.always(
              'startedBeforeDone',
              (t) => t
                  .prop((x) => x.notification == 'done')
                  .implies(t.once((x) => x.event == 'start')),
            ) +
            _Spec.leadsTo(
              'settles',
              trigger: (x) => x.status.isBusy,
              target: (x) => x.status.isIdle,
              withinSteps: 3,
            ) +
            _Spec.eventually(
              'reachesPositive',
              (x) => (x.state ?? 0) > 0,
              allowDispose: true,
            );

        expect(
          algebraic.properties.map((p) => (p.name, p.describe())).toList(),
          combinedAll.properties.map((p) => (p.name, p.describe())).toList(),
        );

        final withProperty = algebraic + _Spec.property(propCustom);
        expect(withProperty.propertyNames, contains('customNonNull'));

        final mon = withProperty.createMonitor(name: 'AtomicCheck');
        mon.onCreate(initialState: 0);
        mon.onEvent('start');
        mon.onTransitionStatus(TemporalTransitionStatus.busy);
        mon.onStateChange(1);
        mon.onNotification('done');
        mon.onTransitionStatus(TemporalTransitionStatus.idle);
        mon.onDispose();

        expect(
          () => (algebraic.createMonitor()..onCreate(initialState: -1)),
          throwsA(
            isA<TemporalViolation>().having(
              (v) => v.propertyName,
              'propertyName',
              'nonNeg',
            ),
          ),
        );
      },
    );
  });

  group('TemporalSpec prefixed laws', () {
    final specA = _Spec.invariant(
      'nonNegative',
      holds: (x) => !x.hasState || x.state! >= 0,
      debugLabel: 'A',
    );
    final specB = _Spec.transition(
      'monotonic',
      (prev, next, _) => next >= prev,
      debugLabel: 'B',
    );

    test('identity: prefixed("") preserves names and debugLabel', () {
      final same = specA.prefixed('');
      expect(same.propertyNames, specA.propertyNames);
      expect(same.debugLabel, 'A');
    });

    test('composition: prefixed(b).prefixed(a) == prefixed(a + b)', () {
      final chained = specA.prefixed('b.').prefixed('a.');
      final single = specA.prefixed('a.b.');
      expect(
        chained.properties.map((p) => p.name).toList(),
        single.properties.map((p) => p.name).toList(),
      );
      expect(chained.debugLabel, single.debugLabel);
    });

    test('distributes over + and disambiguates duplicated sub-specs', () {
      final left = (specA + specB).prefixed('p.');
      final right = specA.prefixed('p.') + specB.prefixed('p.');
      expect(
        left.properties.map((p) => p.name).toList(),
        right.properties.map((p) => p.name).toList(),
      );

      final dual = specA.prefixed('left.') + specA.prefixed('right.');
      expect(dual.propertyNames, {'left.nonNegative', 'right.nonNegative'});
    });
  });

  group('TemporalSpec when / whenExpr scoping semantics and laws', () {
    test(
      'guards safety invariants, short-circuits false, and catches true',
      () {
        var holdsCalled = 0;
        final scoped = _Spec.invariant(
          'positiveWhenActive',
          holds: (s) {
            holdsCalled++;
            return (s.state ?? 0) > 0;
          },
        ).when((s) => s.event == 'active', label: 'isActive');

        final mon = scoped.createMonitor(name: 'WhenSafety');
        mon.onCreate(initialState: 0);
        expect(holdsCalled, 0);
        expect(mon.coverage['positiveWhenActive']!.triggers, 0);

        expect(
          () => mon.onStateChange(0, event: 'active'),
          throwsA(
            isA<TemporalViolation>().having(
              (v) => v.propertyName,
              'propertyName',
              'positiveWhenActive',
            ),
          ),
        );
        expect(holdsCalled, 1);
        expect(mon.coverage['positiveWhenActive']!.triggers, 1);
      },
    );

    test('guards transitions and supports chained when composition', () {
      final doubleGuarded =
          _Spec.transition('nonDecreasing', (prev, next, _) => next >= prev)
              .when((s) => s.event != 'reset', label: 'notReset')
              .when((s) => s.widget?.isMounted ?? false, label: 'mounted');

      expect(
        doubleGuarded.properties.single.describe(),
        'transition(((mounted && notReset) => nonDecreasing))',
      );

      final mon = doubleGuarded.createMonitor(name: 'WhenTransition');
      mon.onCreate(
        initialState: 10,
        widget: const WidgetLifecycleSnapshot(
          renderPhase: WidgetRenderPhase.unmounted,
        ),
      );
      // Unmounted: guard is false, decrement allowed.
      mon.onStateChange(5, event: 'tick');
      // Mounted with reset event: notReset guard is false, decrement allowed.
      mon.onWidgetLifecycle(
        const WidgetLifecycleSnapshot(renderPhase: WidgetRenderPhase.idle),
      );
      mon.onStateChange(2, event: 'reset');
      // Mounted without reset: both guards hold, decrement fails.
      expect(
        () => mon.onStateChange(1, event: 'tick'),
        throwsA(
          isA<TemporalViolation>().having(
            (v) => v.propertyName,
            'propertyName',
            'nonDecreasing',
          ),
        ),
      );
    });

    test('guards leadsTo and keeps eventually one-shot with when', () {
      final combined =
          (_Spec.leadsTo(
                    'busySettles',
                    trigger: (s) => s.status.isBusy,
                    target: (s) => s.status.isIdle,
                  ) +
                  _Spec.eventually('reachedDone', (s) => s.state == 1))
              .when((s) => s.widget?.isMounted ?? false, label: 'mounted');

      // When guard is false at quiescence, neither liveness obligation opened.
      final unmounted = combined.createMonitor(name: 'UnmountedLiveness');
      unmounted.onCreate(
        initialState: 0,
        widget: const WidgetLifecycleSnapshot(
          renderPhase: WidgetRenderPhase.unmounted,
        ),
      );
      unmounted.onTransitionStatus(TemporalTransitionStatus.busy);
      unmounted.checkQuiescence();

      // When guard becomes true, eventually opens once and fires if unreached.
      final mounted = combined.createMonitor(name: 'MountedEventually');
      mounted.onCreate(
        initialState: 0,
        widget: const WidgetLifecycleSnapshot(
          renderPhase: WidgetRenderPhase.idle,
        ),
      );
      expect(
        mounted.checkQuiescence,
        throwsA(
          isA<TemporalViolation>().having(
            (v) => v.propertyName,
            'propertyName',
            'reachedDone',
          ),
        ),
      );

      // Once reached, re-entering mounted does NOT re-open one-shot eventually.
      final oneShot = _Spec.eventually('reachedDone', (s) => s.state == 1)
          .when((s) => s.widget?.isMounted ?? false)
          .createMonitor(name: 'OneShot');
      oneShot.onCreate(
        initialState: 0,
        widget: const WidgetLifecycleSnapshot(
          renderPhase: WidgetRenderPhase.idle,
        ),
      );
      oneShot.onStateChange(1);
      oneShot.onWidgetLifecycle(
        const WidgetLifecycleSnapshot(renderPhase: WidgetRenderPhase.unmounted),
      );
      oneShot.onWidgetLifecycle(
        const WidgetLifecycleSnapshot(renderPhase: WidgetRenderPhase.idle),
      );
      oneShot.onStateChange(0);
      oneShot.checkQuiescence();
      expect(oneShot.coverage['reachedDone']!.triggers, 1);
      expect(oneShot.coverage['reachedDone']!.resolutions, 1);

      // .when((_) => true) acts as left identity for one-shot eventually.
      final trueGuarded = _Spec.eventually(
        'reachedDone',
        (s) => s.state == 1,
      ).when((_) => true).createMonitor(name: 'TrueGuarded');
      trueGuarded.onCreate(initialState: 0);
      trueGuarded.onStateChange(1);
      trueGuarded.onStateChange(0);
      trueGuarded.checkQuiescence();
      expect(trueGuarded.coverage['reachedDone']!.triggers, 1);
      expect(trueGuarded.coverage['reachedDone']!.resolutions, 1);
    });

    test('distributes over +, preserves empty, and supports past whenExpr', () {
      const empty = _Spec.empty();
      expect(empty.when((_) => true).isEmpty, isTrue);

      final specA = _Spec.invariant(
        'a',
        holds: (s) => !s.hasState || s.state! >= 0,
      );
      final specB = _Spec.transition('b', (prev, next, _) => next >= prev);
      final distLeft = (specA + specB).when((s) => s.hasState);
      final distRight =
          specA.when((s) => s.hasState) + specB.when((s) => s.hasState);
      expect(
        distLeft.properties.map((p) => (p.name, p.describe())).toList(),
        distRight.properties.map((p) => (p.name, p.describe())).toList(),
      );

      final pastScoped = _Spec.invariant(
        'positiveAfterStart',
        holds: (s) => (s.state ?? 0) > 0,
      ).whenExpr(once(prop((s) => s.event == 'start', label: 'started')));

      final mon = pastScoped.createMonitor(name: 'PastGuard');
      mon.onCreate(initialState: 0);
      mon.onStateChange(1, event: 'start');
      mon.onStateChange(2);
      expect(
        () => mon.onStateChange(0),
        throwsA(
          isA<TemporalViolation>().having(
            (v) => v.propertyName,
            'propertyName',
            'positiveAfterStart',
          ),
        ),
      );
    });
  });

  group('TemporalSpec contravariant functor laws', () {
    final counterSpec =
        _Spec.invariant(
          'nonNegative',
          holds: (s) => !s.hasState || s.state! >= 0,
        ) +
        _Spec.transition('monotonic', (prev, next, _) => next >= prev) +
        _Spec.always(
          'onceStarted',
          (t) => t
              .prop((s) => s.notification == 'done')
              .implies(t.once((s) => s.event == 'start')),
        ) +
        _Spec.leadsTo(
          'busyResolves',
          trigger: (s) => s.status.isBusy,
          target: (s) => s.status.isIdle,
        );

    test('identity: contramapSnapshot(id) matches original behavior', () {
      final lifted = counterSpec
          .contramapSnapshot<int, String, String, void, void>((s) => s);
      expect(
        lifted.properties.map((p) => (p.name, p.describe())).toList(),
        counterSpec.properties.map((p) => (p.name, p.describe())).toList(),
      );
    });

    test(
      'composition Law: contramapState(f).contramapState(g) matches f(g)',
      () {
        int extractMid(({({int count}) inner}) m) => m.inner.count;
        ({({int count}) inner}) extractOuter(
          ({({({int count}) inner}) mid}) o,
        ) => o.mid;

        final viaTwoSteps = counterSpec
            .contramapState<({({int count}) inner})>(extractMid)
            .contramapState<({({({int count}) inner}) mid})>(extractOuter);
        final viaOneStep = counterSpec
            .contramapState<({({({int count}) inner}) mid})>(
              (o) => extractMid(extractOuter(o)),
            );

        expect(
          viaTwoSteps.properties.map((p) => (p.name, p.describe())).toList(),
          viaOneStep.properties.map((p) => (p.name, p.describe())).toList(),
        );

        final mon = viaTwoSteps.createMonitor(name: 'CompLaw');
        mon.onCreate(initialState: (mid: (inner: (count: 1))));
        mon.onEvent('start');
        mon.onStateChange((mid: (inner: (count: 2))));
        mon.onNotification('done');
        expect(
          () => mon.onStateChange((mid: (inner: (count: 0)))),
          throwsA(
            isA<TemporalViolation>().having(
              (v) => v.propertyName,
              'propertyName',
              'monotonic',
            ),
          ),
        );
      },
    );

    test(
      'distributes over + and isolates duplicated substate specs with prefix',
      () {
        final pairSpec =
            counterSpec
                .contramapState<({int left, int right})>((p) => p.left)
                .prefixed('left.') +
            counterSpec
                .contramapState<({int left, int right})>((p) => p.right)
                .prefixed('right.');

        final mon = pairSpec.createMonitor(name: 'PairMonitor');
        mon.onCreate(initialState: (left: 1, right: 1));
        mon.onStateChange((left: 2, right: 3));
        expect(
          () => mon.onStateChange((left: 2, right: -1)),
          throwsA(
            isA<TemporalViolation>().having(
              (v) => v.propertyName,
              'propertyName',
              'right.nonNegative',
            ),
          ),
        );
      },
    );

    test(
      'contramapState/Event/Notification preserve other channels and zero-arg contramap lifts void specs',
      () {
        final stateAndEvent =
            TemporalSpec<int, String, String, void, void>.always(
              'stateIncreaseNeedsEvent',
              (t) => t
                  .prop((s) => s.event == 'inc' && s.notification == 'ok')
                  .implies(t.literal(true)),
            ).contramapState<({int value})>((p) => p.value);

        final alsoMappedEvent = stateAndEvent.contramapEvent<({String name})>(
          (e) => e.name,
        );
        final alsoMappedNotif = alsoMappedEvent
            .contramapNotification<({String tag})>((n) => n.tag);

        final widgetReadySpec =
            TemporalSpec<void, void, void, void, void>.invariant(
              'mountedOrInit',
              holds: (s) => s.widget == null || s.widget!.isMounted,
            );
        final liftedWidget = widgetReadySpec
            .contramap<
              ({int value}),
              ({String tag}),
              ({String name}),
              void,
              void
            >();

        final combined = alsoMappedNotif + liftedWidget;
        final mon = combined.createMonitor(name: 'ChannelPreservation');
        mon.onCreate(
          initialState: (value: 0),
          widget: const WidgetLifecycleSnapshot(
            renderPhase: WidgetRenderPhase.idle,
          ),
        );
        mon.onEvent((name: 'inc'));
        mon.onNotification((tag: 'ok'));

        expect(
          () => mon.onWidgetLifecycle(
            const WidgetLifecycleSnapshot(
              renderPhase: WidgetRenderPhase.disposed,
            ),
          ),
          throwsA(
            isA<TemporalViolation>().having(
              (v) => v.propertyName,
              'propertyName',
              'mountedOrInit',
            ),
          ),
        );
      },
    );

    test(
      'nullable sub-state projection never throws TypeError when absent',
      () {
        final subSpec =
            _Spec.invariant(
              'subNonNeg',
              holds: (s) => !s.hasState || s.state! >= 0,
            ) +
            _Spec.transition('subMono', (prev, next, _) => next >= prev);

        final optParentSpec = subSpec.contramapState<int?>(
          (maybeInt) => maybeInt,
        );

        final mon = optParentSpec.createMonitor(name: 'OptionalSub');
        mon.onCreate(initialState: null);
        // Optional substate transitions null -> 5 -> null -> 3: absent checks
        // hold vacuously without casting null as int.
        mon.onStateChange(5);
        mon.onStateChange(null);
        mon.onStateChange(3);
        // Negative substate still caught when present.
        expect(
          () => mon.onStateChange(-1),
          throwsA(
            isA<TemporalViolation>().having(
              (v) => v.propertyName,
              'propertyName',
              'subNonNeg',
            ),
          ),
        );
      },
    );
  });

  group('Algebraic TemporalSpec bridge and tooling integration', () {
    test(
      'ModelChecker verifies contramap + prefixed + when specs end-to-end',
      () {
        final reusableCounter =
            _Spec.invariant(
              'nonNegative',
              holds: (s) => !s.hasState || s.state! >= 0,
            ) +
            _Spec.leadsTo(
              'busySettles',
              trigger: (s) => s.status.isBusy,
              target: (s) => s.status.isIdle,
            );

        final appSpec = reusableCounter
            .contramapState<({bool active, int count, bool busy})>(
              (m) => m.count,
            )
            .prefixed('counter.')
            .when((s) => s.state?.active ?? false, label: 'active');

        TemporalSnapshot<
          ({bool active, int count, bool busy}),
          String,
          String,
          void,
          void
        >
        projectModel(
          ({bool active, int count, bool busy}) s, {
          ({bool active, int count, bool busy})? prevState,
          String? actionName,
        }) => TemporalSnapshot(
          stepIndex: prevState == null ? 0 : 1,
          kind: prevState == null
              ? TemporalStepKind.create
              : TemporalStepKind.transition,
          prevState: prevState,
          state: s,
          hasState: true,
          event: actionName,
          status: s.busy
              ? TemporalTransitionStatus.busy
              : TemporalTransitionStatus.idle,
        );

        final passingModel =
            TemporalModel<({bool active, int count, bool busy})>(
              name: 'PassingApp',
              initialStates: const [(active: false, count: -1, busy: false)],
              actions: [
                ModelAction.deterministic(
                  name: 'Activate',
                  guard: (s) => !s.active,
                  step: (s) => (active: true, count: 0, busy: true),
                ),
                ModelAction.deterministic(
                  name: 'Settle',
                  guard: (s) => s.busy,
                  step: (s) =>
                      (active: s.active, count: s.count + 1, busy: false),
                ),
              ],
              fairness: [FairnessConstraint.weakFair('Settle')],
            ).withSpec(appSpec, project: projectModel);

        final passRes = const ModelChecker().verify(passingModel);
        expect(passRes.passed, isTrue, reason: passRes.formatReport());

        final failingModel =
            TemporalModel<({bool active, int count, bool busy})>(
              name: 'FailingApp',
              initialStates: const [(active: true, count: 0, busy: false)],
              actions: [
                ModelAction.deterministic(
                  name: 'Corrupt',
                  guard: (s) => s.count >= 0,
                  step: (_) => (active: true, count: -2, busy: false),
                ),
              ],
            ).withSpec(appSpec, project: projectModel);

        final failRes = const ModelChecker().verify(failingModel);
        expect(failRes.passed, isFalse);
        expect(failRes.violatedProperty, 'counter.nonNegative');
      },
    );

    test('tooling exports composed, prefixed, and guarded specs cleanly', () {
      final spec =
          (_Spec.invariant(
                    'nonNeg',
                    holds: (s) => !s.hasState || s.state! >= 0,
                  ) +
                  _Spec.eventually('done', (s) => s.state == 10))
              .contramapState<({int count})>((s) => s.count, debugLabel: 'Sub')
              .prefixed('sub.')
              .when((s) => s.hasState, label: 'hasState');

      final summary = inspectTemporalSpec(spec);
      expect(summary['label'], 'sub.Sub');
      expect(summary['propertyCount'], 2);

      final mermaid = temporalSpecToMermaid(spec);
      expect(mermaid, contains('sub.nonNeg'));
      expect(mermaid, contains('sub.done'));
      expect(mermaid, contains('hasState'));
    });
  });

  group('package:temporal_prop/tooling.dart inspection without running VM', () {
    test('exports TemporalSpec to JSON and Mermaid', () {
      final spec = _Spec.all([
        _Spec.invariant(
          'nonNegative',
          holds: (x) => !x.hasState || x.state! >= 0,
        ),
        _Spec.leadsTo(
          'busyResolves',
          trigger: (x) => x.status.isBusy,
          target: (x) => x.status.isIdle,
          allowDispose: true,
        ),
      ], debugLabel: 'CounterSpec');

      final jsonStr = temporalSpecToJson(spec);
      final parsed = jsonDecode(jsonStr) as Map<String, dynamic>;
      expect(parsed['label'], 'CounterSpec');
      expect(parsed['propertyCount'], 2);

      final mermaid = temporalSpecToMermaid(spec);
      expect(mermaid, contains('flowchart TD'));
      expect(mermaid, contains('CounterSpec'));
      expect(mermaid, contains('busyResolves'));
    });

    test(
      'exports TemporalModel reachable graph to Mermaid stateDiagram-v2',
      () {
        final model = TemporalModel<String>(
          name: 'SimpleToggle',
          initialStates: const ['off'],
          actions: [
            ModelAction.deterministic(
              name: 'turnOn',
              guard: (s) => s == 'off',
              step: (_) => 'on',
            ),
            ModelAction.deterministic(
              name: 'turnOff',
              guard: (s) => s == 'on',
              step: (_) => 'off',
            ),
          ],
        );

        final diagram = temporalModelToMermaid(model);
        expect(diagram, contains('stateDiagram-v2'));
        expect(diagram, contains('[*] --> S0'));
        expect(diagram, contains('turnOn'));
        expect(diagram, contains('turnOff'));
      },
    );

    test(
      'exports TemporalPackDescriptor metadata to JSON and Mermaid catalog',
      () {
        const packs = [
          temporalPropStdlibPack,
          temporalPropNetworkPack,
          temporalPropMediaPack,
        ];

        final inspected = inspectTemporalPack(temporalPropStdlibPack);
        expect(inspected['id'], 'temporal_prop.stdlib');
        expect(inspected['tier'], 'coreStdlib');

        final decoded =
            jsonDecode(temporalPackToJson(temporalPropNetworkPack))
                as Map<String, Object?>;
        expect(decoded['id'], 'temporal_prop.network');
        expect(decoded['targetPackage'], 'http_cache_protocol');
        final modules = decoded['modules']! as List<Object?>;
        expect(modules, hasLength(1));

        final catalogMermaid = temporalPacksToMermaid(packs);
        expect(catalogMermaid, contains('flowchart LR'));
        expect(catalogMermaid, contains('temporal_prop.stdlib (coreStdlib)'));
        expect(
          catalogMermaid,
          contains('temporal_prop.network (externalPack)'),
        );
        expect(catalogMermaid, contains('temporal_prop.media (externalPack)'));
        expect(catalogMermaid, contains('stream'));
      },
    );
  });
}
