import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Top-level model builders for V-T-TP-SCN-004 parallel suite tests
// ---------------------------------------------------------------------------

TemporalModel<String> _conformingModel() => TemporalModel<String>(
  name: 'ConformingLifecycle',
  initialStates: const ['idle'],
  actions: [
    ModelAction.deterministic(
      name: 'start',
      guard: (s) => s == 'idle',
      step: (_) => 'busy',
    ),
    ModelAction.deterministic(
      name: 'finish',
      guard: (s) => s == 'busy',
      step: (_) => 'done',
    ),
  ],
  checkDeadlock: true,
  isTerminalState: (s) => s == 'done',
  invariants: [
    TemporalProperty.invariant(
      'validPhase',
      (s) => s == 'idle' || s == 'busy' || s == 'done',
    ),
  ],
  witnesses: [
    ModelWitness<String>(name: 'reachedDone', predicate: (s) => s == 'done'),
  ],
);

TemporalModel<String> _invariantBugModel() => TemporalModel<String>(
  name: 'InvariantBug',
  initialStates: const ['idle'],
  actions: [
    ModelAction.deterministic(
      name: 'corrupt',
      guard: (s) => s == 'idle',
      step: (_) => 'corrupted',
    ),
  ],
  invariants: [
    TemporalProperty.invariant('neverCorrupted', (s) => s != 'corrupted'),
  ],
);

TemporalModel<String> _transitionBugModel() => TemporalModel<String>(
  name: 'TransitionBug',
  initialStates: const ['idle'],
  actions: [
    ModelAction.deterministic(
      name: 'illegalJump',
      guard: (s) => s == 'idle',
      step: (_) => 'done',
    ),
  ],
  transitions: [
    TemporalProperty.transition(
      'mustPassThroughBusy',
      prop<ModelStepContext<String>>(
        (ctx) => !(ctx.prevState == 'idle' && ctx.state == 'done'),
        label: 'noIdleToDone',
      ),
    ),
  ],
);

TemporalModel<String> _livenessBugModel() => TemporalModel<String>(
  name: 'LivenessStallBug',
  initialStates: const ['idle'],
  actions: [
    ModelAction.deterministic(
      name: 'start',
      guard: (s) => s == 'idle',
      step: (_) => 'busy',
    ),
    ModelAction.deterministic(
      name: 'spin',
      guard: (s) => s == 'busy',
      step: (_) => 'busy',
    ),
  ],
  liveness: [
    TemporalProperty.leadsTo(
      'busyResolves',
      prop<String>((s) => s == 'busy', label: 'busy'),
      prop<String>((s) => s == 'done', label: 'done'),
    ),
  ],
);

TemporalModel<String> _deadlockBugModel() => TemporalModel<String>(
  name: 'DeadlockBug',
  initialStates: const ['idle'],
  actions: [
    ModelAction.deterministic(
      name: 'wedged',
      guard: (s) => s == 'idle',
      step: (_) => 'stuck',
    ),
  ],
  checkDeadlock: true,
);

TemporalModel<int> _deepChainModel() => TemporalModel<int>(
  name: 'DeepChain',
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'inc',
      guard: (s) => s < 10,
      step: (s) => s + 1,
    ),
  ],
);

void main() {
  group('TP-SCN TLA+-Parity Controls & Scenario Matrix', () {
    test(
      'V-T-TP-SCN-001 checkDeadlock catches stuck states with shortest trace, '
      'respects isTerminalState, and ignores constrained frontiers',
      () {
        final deadlocking = TemporalModel<String>(
          name: 'StuckProtocol',
          initialStates: const ['init'],
          actions: [
            ModelAction.deterministic(
              name: 'advance',
              guard: (s) => s == 'init',
              step: (_) => 'wedged',
            ),
            ModelAction.deterministic(
              name: 'shortcutToDone',
              guard: (s) => s == 'init',
              step: (_) => 'done',
            ),
          ],
          checkDeadlock: true,
          isTerminalState: (s) => s == 'done',
        );

        final res = const ModelChecker().verify(deadlocking);
        expect(res.passed, isFalse);
        expect(res.violationKind, 'Deadlock');
        expect(res.violatedProperty, 'Deadlock');
        expect(res.counterexample.map((e) => e.state).toList(), [
          'init',
          'wedged',
        ]);

        // Without the wedged branch, `done` is an explicit terminal state.
        final clean = deadlocking.copyWith(actions: [deadlocking.actions.last]);
        expect(const ModelChecker().verify(clean).passed, isTrue);

        // When stateConstraint prunes the only outgoing successor at `n == 2`,
        // checkDeadlock MUST NOT falsely report a deadlock.
        final boundedCounter = TemporalModel<int>(
          name: 'BoundedByConstraint',
          initialStates: const [0],
          actions: [
            ModelAction.deterministic(
              name: 'inc',
              guard: (s) => s < 5,
              step: (s) => s + 1,
            ),
          ],
          checkDeadlock: true,
          stateConstraint: (s) => s <= 2,
        );
        final boundedRes = const ModelChecker().verify(boundedCounter);
        expect(boundedRes.passed, isTrue);
        expect(boundedRes.constrained, isTrue);
        expect(boundedRes.statesExplored, 3);
      },
    );

    test('V-T-TP-SCN-002 stateConstraint, actionConstraint, stateView, and '
        'canonicalize work and reject unsound configurations', () {
      // 1. actionConstraint + stateConstraint pruning + liveness safety
      final livenessBounded = TemporalModel<String>(
        name: 'ConstrainedLiveness',
        initialStates: const ['idle'],
        actions: [
          ModelAction.deterministic(
            name: 'start',
            guard: (s) => s == 'idle',
            step: (_) => 'busy',
          ),
          ModelAction.deterministic(
            name: 'finish',
            guard: (s) => s == 'busy',
            step: (_) => 'done',
          ),
        ],
        stateConstraint: (s) => s != 'done',
        liveness: [
          TemporalProperty.leadsTo(
            'busyFinishes',
            prop<String>((s) => s == 'busy', label: 'busy'),
            prop<String>((s) => s == 'done', label: 'done'),
          ),
        ],
      );
      final boundedLiveRes = const ModelChecker().verify(livenessBounded);
      expect(boundedLiveRes.passed, isTrue);
      expect(boundedLiveRes.constrained, isTrue);

      // actionConstraint blocks direct transitions into forbidden mode.
      final actionPruned = TemporalModel<int>(
        name: 'ActionPruned',
        initialStates: const [0],
        actions: [
          ModelAction.deterministic(
            name: 'jumpBad',
            guard: (s) => s == 0,
            step: (_) => 99,
          ),
          ModelAction.deterministic(
            name: 'stepOk',
            guard: (s) => s == 0,
            step: (_) => 1,
          ),
        ],
        actionConstraint: (step) => step.actionName != 'jumpBad',
        invariants: [TemporalProperty.invariant('safe', (s) => s < 50)],
      );
      final prunedRes = const ModelChecker().verify(actionPruned);
      expect(prunedRes.passed, isTrue);
      expect(prunedRes.constrained, isTrue);
      expect(prunedRes.statesExplored, 2);

      // 2. stateView deduplicates auxiliary fields while keeping past-time
      // invariants and concrete traces accurate.
      final viewed = TemporalModel<({String phase, int aux})>(
        name: 'ViewModel',
        initialStates: const [(phase: 'init', aux: 0)],
        actions: [
          ModelAction.deterministic(
            name: 'tickAux',
            guard: (s) => s.aux < 20,
            step: (s) => (phase: 'init', aux: s.aux + 1),
          ),
          ModelAction.deterministic(
            name: 'finish',
            guard: (s) => s.phase == 'init',
            step: (s) => (phase: 'done', aux: s.aux + 1),
          ),
        ],
        stateView: (s) => s.phase,
        invariants: [
          TemporalProperty.always(
            'doneNeedsInitOnce',
            prop<({String phase, int aux})>(
              (s) => s.phase != 'done',
              label: 'notDone',
            ).or(
              once(
                prop<({String phase, int aux})>(
                  (s) => s.phase == 'init',
                  label: 'wasInit',
                ),
              ),
            ),
          ),
        ],
        witnesses: [
          ModelWitness(name: 'done', predicate: (s) => s.phase == 'done'),
        ],
      );
      final viewedRes = const ModelChecker().verify(viewed);
      expect(viewedRes.passed, isTrue);
      expect(viewedRes.statesExplored, 2);
      expect(viewedRes.witnesses['done']!.last.state.phase, 'done');

      // 3. canonicalize collapses permutation states for safety checks.
      TemporalModel<(int, int, int)> makeSymModel({required bool canonical}) =>
          TemporalModel<(int, int, int)>(
            name: 'SymTokens',
            initialStates: const [(1, 2, 3), (3, 1, 2)],
            actions: [
              ModelAction.deterministic(
                name: 'rotL',
                step: (s) => (s.$2, s.$3, s.$1),
              ),
              ModelAction.deterministic(
                name: 'swap12',
                step: (s) => (s.$2, s.$1, s.$3),
              ),
            ],
            canonicalize: canonical
                ? (s) {
                    final sorted = [s.$1, s.$2, s.$3]..sort();
                    return (sorted[0], sorted[1], sorted[2]);
                  }
                : null,
            invariants: [
              TemporalProperty.invariant(
                'sumIsSix',
                (s) => s.$1 + s.$2 + s.$3 == 6,
              ),
            ],
          );

      final rawSym = const ModelChecker().verify(
        makeSymModel(canonical: false),
      );
      final redSym = const ModelChecker().verify(makeSymModel(canonical: true));
      expect(rawSym.passed, isTrue);
      expect(redSym.passed, isTrue);
      expect(rawSym.statesExplored, 6);
      expect(redSym.statesExplored, 1);

      // 4. Reject canonicalize + liveness and canonicalize + stateView.
      expect(
        () => const ModelChecker().verify(
          TemporalModel<int>(
            name: 'InvalidSymLiveness',
            initialStates: const [0],
            actions: const [],
            canonicalize: (s) => s,
            liveness: [
              TemporalProperty.eventually('done', prop((s) => s == 1)),
            ],
          ),
        ),
        throwsArgumentError,
      );
      expect(
        () => const ModelChecker().verify(
          TemporalModel<int>(
            name: 'InvalidSymView',
            initialStates: const [0],
            actions: const [],
            canonicalize: (s) => s,
            stateView: (s) => s,
          ),
        ),
        throwsArgumentError,
      );
    });

    test('V-T-TP-SCN-003 ModelWitness captures shortest BFS trace across '
        'depth-0, shortcut paths, and pathInvariants', () {
      final model = TemporalModel<int>(
        name: 'WitnessGraph',
        initialStates: const [0],
        actions: [
          ModelAction.deterministic(
            name: 'step',
            guard: (s) => s < 4,
            step: (s) => s + 1,
          ),
          ModelAction.deterministic(
            name: 'shortcut',
            guard: (s) => s == 1,
            step: (_) => 4,
          ),
        ],
        pathInvariants: [
          AlwaysProperty<ModelPathContext<int>>(
            'monotonic',
            prop<ModelPathContext<int>>(
              (ctx) => ctx.isInitial || ctx.state >= ctx.prevState!,
              label: 'nonDecreasing',
            ),
          ),
        ],
        witnesses: [
          ModelWitness<int>(name: 'atZero', predicate: (s) => s == 0),
          ModelWitness<int>(name: 'atFour', predicate: (s) => s == 4),
          ModelWitness<int>(name: 'unreachable', predicate: (s) => s == 99),
        ],
      );

      final res = const ModelChecker().verify(model);
      expect(res.passed, isTrue);
      expect(res.witnesses['atZero']!.map((e) => e.state).toList(), [0]);
      // Shortest path 0 --step--> 1 --shortcut--> 4 (3 states, not 0..4).
      expect(res.witnesses['atFour']!.map((e) => e.state).toList(), [0, 1, 4]);
      expect(res.witnesses.containsKey('unreachable'), isFalse);
    });

    test(
      'V-T-TP-SCN-004 verifySuite & verifySuiteParallel run Pass, Negative, '
      'Deadlock, and Witness matrices with truncation checks and JSON reports',
      () async {
        const checker = ModelChecker(maxStates: 500, maxDepth: 25);
        final scenarios = <ModelScenario<String>>[
          ModelScenario.pass(
            name: 'conforming_pass',
            buildModel: _conformingModel,
            requireWitnesses: const ['reachedDone'],
          ),
          ModelScenario.negative(
            name: 'neg_invariant',
            buildModel: _invariantBugModel,
            expectation: ModelExpectation.violatesInvariant('neverCorrupted'),
          ),
          ModelScenario.negative(
            name: 'neg_transition',
            buildModel: _transitionBugModel,
            expectation: ModelExpectation.violatesTransition(
              'mustPassThroughBusy',
            ),
          ),
          ModelScenario.negative(
            name: 'neg_liveness_lasso',
            buildModel: _livenessBugModel,
            expectation: ModelExpectation.violatesLiveness('busyResolves'),
          ),
          ModelScenario.negative(
            name: 'neg_deadlock',
            buildModel: _deadlockBugModel,
            expectation: const ModelExpectation.violatesDeadlock(),
          ),
          ModelScenario.witness(
            name: 'witness_done',
            buildModel: _conformingModel,
            witnessName: 'reachedDone',
          ),
        ];

        final seqSuite = checker.verifySuite<String>(
          'ProtocolMatrix',
          scenarios,
        );
        seqSuite.assertAllMatched();
        expect(seqSuite.allMatched, isTrue);
        expect(seqSuite.outcomes.length, 6);
        expect(seqSuite.totalStatesExplored, greaterThan(0));
        expect(seqSuite.toJson()['allMatched'], isTrue);
        expect(
          seqSuite.toJsonString(),
          contains('"suiteName": "ProtocolMatrix"'),
        );

        final parSuite = await checker.verifySuiteParallel<String>(
          'ProtocolMatrix',
          scenarios,
          workers: 3,
        );
        parSuite.assertAllMatched();
        expect(parSuite.toJson(), equals(seqSuite.toJson()));

        // Truncated pass MUST fail by default (allowTruncated: false).
        final truncatedSuite = checker.verifySuite<int>('TruncatedFail', [
          ModelScenario.pass(
            name: 'truncated_deep_chain',
            buildModel: _deepChainModel,
            maxDepth: 3,
          ),
          ModelScenario.witness(
            name: 'missing_witness',
            buildModel: _deepChainModel,
            witnessName: 'neverSeen',
          ),
        ]);
        expect(truncatedSuite.allMatched, isFalse);
        expect(truncatedSuite.failures.length, 2);
        expect(
          () => truncatedSuite.assertAllMatched(),
          throwsA(isA<ModelSuiteFailure>()),
        );
      },
    );
  });
}
