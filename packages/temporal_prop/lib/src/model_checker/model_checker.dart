import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:temporal_prop_core/formula.dart';
import 'package:temporal_prop_core/runtime.dart';

import '../pbt/artifact_bundle.dart';
import '../pbt/artifact_writer.dart';
import 'model_scenarios.dart';
import 'model_spec.dart';

/// Single step in a model-checker counterexample trace.
final class ModelTraceStep<S> {
  /// Zero-based index of this step in the trace.
  final int index;

  /// Name of the action that led to [state], or `null` for an initial state.
  final String? actionName;

  /// State reached at this step.
  final S state;

  /// Creates a trace step at [index] for [actionName] and [state].
  const ModelTraceStep({
    required this.index,
    required this.actionName,
    required this.state,
  });

  @override
  String toString() {
    final act = actionName == null ? '<Init>' : actionName!;
    return '#${index.toString().padLeft(2)} [$act] $state';
  }
}

/// Result produced by [ModelChecker.verify].
final class ModelCheckResult<S> {
  /// Name of the verified [TemporalModel].
  final String modelName;

  /// Whether all checked properties passed.
  final bool passed;

  /// Whether exploration stopped early due to [ModelChecker.maxStates] or
  /// [ModelChecker.maxDepth].
  final bool truncated;

  /// Whether [TemporalModel.stateConstraint] or
  /// [TemporalModel.actionConstraint] pruned any initial state or edge.
  final bool constrained;

  /// Number of distinct states explored.
  final int statesExplored;

  /// Number of transitions explored.
  final int transitionsExplored;

  /// Maximum BFS depth reached during exploration.
  final int maxDepthReached;

  /// Name of the violated property, or `null` when [passed] is `true`.
  final String? violatedProperty;

  /// Kind of the violated property (for example `'Invariant'` or `'Deadlock'`).
  final String? violationKind;

  /// Human-readable explanation of the violation, if any.
  final String? reason;

  /// Trace leading to (and, for liveness, cycling through) the violation.
  final List<ModelTraceStep<S>> counterexample;

  /// Non-null when a liveness counterexample ends in a repeating cycle
  /// (lasso): index in [counterexample] where the cycle loops back.
  final int? lassoLoopStartIndex;

  /// Shortest BFS traces recorded for reachable [ModelWitness] entries.
  final Map<String, List<ModelTraceStep<S>>> witnesses;

  /// Creates a model-checking result.
  const ModelCheckResult({
    required this.modelName,
    required this.passed,
    required this.truncated,
    this.constrained = false,
    required this.statesExplored,
    required this.transitionsExplored,
    required this.maxDepthReached,
    this.violatedProperty,
    this.violationKind,
    this.reason,
    this.counterexample = const [],
    this.lassoLoopStartIndex,
    this.witnesses = const {},
  });

  /// Formats a human-readable summary and counterexample trace.
  String formatReport() {
    final buf = StringBuffer();
    if (passed) {
      final flags = [
        if (truncated) 'TRUNCATED',
        if (constrained) 'CONSTRAINED',
      ].join(', ');
      final suffix = flags.isEmpty ? '' : ', $flags';
      buf.writeln(
        '[ModelCheck] PASSED :: $modelName '
        '(states=$statesExplored, transitions=$transitionsExplored, '
        'maxDepth=$maxDepthReached$suffix)',
      );
      if (witnesses.isNotEmpty) {
        buf.writeln(
          '  Witnesses (${witnesses.length}): ${witnesses.keys.join(', ')}',
        );
      }
      return buf.toString();
    }

    buf
      ..writeln(
        '[ModelCheck] VIOLATED :: $modelName :: '
        '$violatedProperty ($violationKind)',
      )
      ..writeln('  Reason: $reason')
      ..writeln(
        '  Explored: states=$statesExplored, transitions=$transitionsExplored, '
        'maxDepth=$maxDepthReached',
      )
      ..writeln('  Counterexample (${counterexample.length} states):');

    for (var i = 0; i < counterexample.length; i++) {
      final loopTag = lassoLoopStartIndex == i ? '  <-- LOOP START' : '';
      buf.writeln('    ${counterexample[i]}$loopTag');
    }
    if (lassoLoopStartIndex != null) {
      buf.writeln('    ... loops back to #$lassoLoopStartIndex');
    }
    return buf.toString();
  }

  /// Serializes this model-check result to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'modelName': modelName,
    'status': passed ? 'passed' : 'failed',
    'passed': passed,
    'truncated': truncated,
    'constrained': constrained,
    'statesExplored': statesExplored,
    'transitionsExplored': transitionsExplored,
    'maxDepthReached': maxDepthReached,
    if (violatedProperty != null) 'violatedProperty': violatedProperty,
    if (violationKind != null) 'violationKind': violationKind,
    if (reason != null) 'reason': reason,
    if (lassoLoopStartIndex != null) 'lassoLoopStartIndex': lassoLoopStartIndex,
    'witnesses': <String, int>{
      for (final entry in witnesses.entries) entry.key: entry.value.length,
    },
    if (!passed && counterexample.isNotEmpty)
      'counterexample': <String, Object?>{
        'violatedProperty': violatedProperty,
        'violationKind': violationKind,
        'reason': reason,
        if (lassoLoopStartIndex != null)
          'lassoLoopStartIndex': lassoLoopStartIndex,
        'steps': [
          for (final step in counterexample)
            <String, Object?>{
              'index': step.index,
              'actionName': step.actionName,
              'state': '${step.state}',
            },
        ],
      },
  };

  /// Formats [toJson] as indented JSON.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Builds a standard [TemporalArtifactBundle] (`manifest.json`,
  /// `report.json`, `report.md`, `scenarios.csv`, and `counterexample.json` on
  /// violations) from this result.
  TemporalArtifactBundle toArtifactBundle({
    DateTime? startedAt,
    DateTime? completedAt,
    Map<String, Object?>? provenance,
    Map<String, String> sourceHashes = const {},
  }) => TemporalArtifactBundle.fromReportJson(
    toJson(),
    name: modelName,
    startedAt: startedAt,
    completedAt: completedAt,
    provenance: provenance ?? collectDefaultTemporalProvenance(),
    sourceHashes: sourceHashes,
  );

  @override
  String toString() => formatReport();
}

/// Pure Dart explicit-state model checker with:
/// - Shortest-counterexample BFS for safety invariants and transition rules
/// - Tarjan SCC + Emerson-Lei Weak/Strong Fairness pruning for liveness
///   (`LeadsTo`, `Eventually`) with explicit Lasso counterexample extraction.
final class ModelChecker {
  /// Maximum number of distinct states to explore before truncating.
  final int maxStates;

  /// Maximum BFS depth to explore before truncating.
  final int maxDepth;

  /// Creates a [ModelChecker] bounded by [maxStates] and [maxDepth].
  const ModelChecker({this.maxStates = 50000, this.maxDepth = 100});

  void _validateModelControls<S>(
    TemporalModel<S> model, {
    required bool checkLiveness,
  }) {
    if (model.canonicalize != null && model.stateView != null) {
      throw ArgumentError(
        'TemporalModel cannot specify both canonicalize and stateView',
      );
    }
    if (!checkLiveness) return;
    if (model.canonicalize != null && model.liveness.isNotEmpty) {
      throw ArgumentError(
        'canonicalize (symmetry reduction) is only sound for safety, '
        'witnesses, and deadlock checks; remove liveness properties or omit '
        'canonicalize',
      );
    }
    for (final property in model.liveness) {
      final unsupported = switch (property) {
        LeadsToProperty<S>() =>
          property.withinSteps != null ||
              property.within != null ||
              property.allowDispose,
        EventuallyProperty<S>() =>
          property.withinSteps != null ||
              property.within != null ||
              property.allowDispose,
        AlwaysProperty<S>() || TransitionProperty<S>() => true,
      };
      if (unsupported) {
        throw ArgumentError(
          'ModelChecker supports only unbounded strong liveness: '
          '${property.name}',
        );
      }
    }
  }

  @pragma('vm:prefer-inline')
  Object? _dedupKeyFor<S>(TemporalModel<S> model, S state) {
    if (model.canonicalize != null) return model.canonicalize!(state);
    if (model.stateView != null) return model.stateView!(state);
    return state;
  }

  /// Explores [model] exhaustively (within [maxStates] and [maxDepth]) and
  /// checks its invariants, path invariants, transitions, and liveness.
  ///
  /// When [TemporalModel.invariants] use past-time operators or
  /// [TemporalModel.pathInvariants] is non-empty, the checker explores the
  /// finite product of `S` and the [PastStateKey] history bits. It evaluates
  /// these invariants on every explored edge. Counterexample traces always
  /// contain plain `S` states. Without such invariants, exploration is
  /// unchanged and has no extra state-space cost.
  ///
  /// When [artifactDir] is provided on IO platforms, synchronously writes the
  /// standard artifact bundle (`manifest.json`, `report.json`, `report.md`,
  /// `scenarios.csv`, and `counterexample.json` on violations).
  ModelCheckResult<S> verify<S>(
    TemporalModel<S> model, {
    String? artifactDir,
    Map<String, String> sourceHashes = const {},
  }) {
    final startedAt = artifactDir != null ? DateTime.now().toUtc() : null;
    if (artifactDir != null) {
      writeTemporalArtifactManifestSync(
        TemporalArtifactManifest.running(
          name: model.name,
          startedAt: startedAt,
          provenance: collectDefaultTemporalProvenance(),
          sourceHashes: sourceHashes,
        ),
        directoryPath: artifactDir,
      );
    }
    try {
      _validateModelControls(model, checkLiveness: true);

      Object? viewOf(S state) => _dedupKeyFor(model, state);

      final bank = _HistoryBank.tryCreate<S>(model);
      final ModelCheckResult<S> result;
      if (bank == null) {
        result = _explore<S>(
          model: model,
          statelessInvariants: model.invariants,
          initial: (state) =>
              (dedupKey: viewOf(state), historyKey: null, failure: null),
          advance: (from, fromState, actionName, next) =>
              (dedupKey: viewOf(next), historyKey: null, failure: null),
        );
      } else {
        result = _explore<S>(
          model: model,
          statelessInvariants: bank.statelessInvariants,
          initial: (state) {
            final failure = bank.start(state);
            final history = bank.capture();
            return (
              dedupKey: _ProductNode<Object?>(viewOf(state), history),
              historyKey: history,
              failure: failure,
            );
          },
          advance: (from, fromState, actionName, next) {
            final failure = bank.advance(from!, fromState, actionName, next);
            final history = bank.capture();
            return (
              dedupKey: _ProductNode<Object?>(viewOf(next), history),
              historyKey: history,
              failure: failure,
            );
          },
        );
      }

      if (artifactDir != null) {
        writeTemporalArtifactBundleSync(
          result.toArtifactBundle(
            startedAt: startedAt,
            sourceHashes: sourceHashes,
          ),
          directoryPath: artifactDir,
        );
      }
      return result;
    } on Object catch (error) {
      if (artifactDir != null) {
        writeTemporalArtifactManifestSync(
          TemporalArtifactManifest(
            name: model.name,
            status: 'failed',
            startedAt: startedAt!,
            completedAt: DateTime.now().toUtc(),
            provenance: <String, Object?>{
              ...collectDefaultTemporalProvenance(),
              'error': '$error',
            },
            sourceHashes: sourceHashes,
            files: const <String>['manifest.json'],
          ),
          directoryPath: artifactDir,
        );
      }
      rethrow;
    }
  }

  /// Checks a Pass / Negative-control / Witness verification matrix
  /// sequentially, evaluating every [ModelScenario] against its expectation.
  ///
  /// When [artifactDir] is provided on IO platforms, writes a `running`
  /// `manifest.json` before starting and finalizes the standard artifact bundle
  /// (`manifest.json`, `report.json`, `report.md`, and `scenarios.csv`) before
  /// returning.
  ModelSuiteReport<S> verifySuite<S>(
    String suiteName,
    List<ModelScenario<S>> scenarios, {
    String? artifactDir,
    Map<String, String> sourceHashes = const {},
  }) {
    final startedAt = artifactDir != null ? DateTime.now().toUtc() : null;
    if (artifactDir != null) {
      writeTemporalArtifactManifestSync(
        TemporalArtifactManifest.running(
          name: suiteName,
          startedAt: startedAt,
          provenance: collectDefaultTemporalProvenance(),
          sourceHashes: sourceHashes,
        ),
        directoryPath: artifactDir,
      );
    }
    try {
      final outcomes = <ModelScenarioOutcome<S>>[];
      for (final scenario in scenarios) {
        final checker = ModelChecker(
          maxStates: scenario.maxStates ?? maxStates,
          maxDepth: scenario.maxDepth ?? maxDepth,
        );
        final result = checker.verify<S>(scenario.buildModel());
        outcomes.add(
          evaluateModelExpectation<S>(
            scenarioName: scenario.name,
            expectation: scenario.expectation,
            result: result,
          ),
        );
      }
      final report = ModelSuiteReport<S>(
        suiteName: suiteName,
        outcomes: outcomes,
      );
      if (artifactDir != null) {
        writeTemporalArtifactBundleSync(
          report.toArtifactBundle(
            startedAt: startedAt,
            sourceHashes: sourceHashes,
          ),
          directoryPath: artifactDir,
        );
      }
      return report;
    } on Object catch (error) {
      if (artifactDir != null) {
        writeTemporalArtifactManifestSync(
          TemporalArtifactManifest(
            name: suiteName,
            status: 'failed',
            startedAt: startedAt!,
            completedAt: DateTime.now().toUtc(),
            provenance: <String, Object?>{
              ...collectDefaultTemporalProvenance(),
              'error': '$error',
            },
            sourceHashes: sourceHashes,
            files: const <String>['manifest.json'],
          ),
          directoryPath: artifactDir,
        );
      }
      rethrow;
    }
  }

  /// Returns deterministic shortest BFS action-name prefixes that reach
  /// distinct discovered states matching [target].
  ///
  /// When [target] is `null`, every non-initial discovered state is a target.
  /// An initial state that matches a non-null [target] yields the empty
  /// prefix. Prefixes are ordered by BFS discovery (shortest first) and the
  /// result holds at most [maxPrefixes] entries. Exploration respects
  /// [maxStates], [maxDepth], and any model constraints or views.
  List<List<String>> extractShortestPrefixes<S>(
    TemporalModel<S> model, {
    bool Function(S state)? target,
    int maxPrefixes = 32,
  }) {
    _validateModelControls(model, checkLiveness: false);
    if (maxPrefixes <= 0) return const [];
    final stateToId = <Object?, int>{};
    final idToState = <S>[];
    final depthOf = <int>[];
    final parentOf = <int?>[];
    final parentActionOf = <String?>[];
    final queue = Queue<int>();
    final result = <List<String>>[];

    Object? keyOf(S s) => _dedupKeyFor(model, s);

    List<String> prefixOf(int id) {
      final rev = <String>[];
      int? cur = id;
      while (cur != null && parentOf[cur] != null) {
        rev.add(parentActionOf[cur]!);
        cur = parentOf[cur];
      }
      return List<String>.unmodifiable(rev.reversed);
    }

    bool register(
      Object? key,
      S state,
      int depth,
      int? parent,
      String? action,
    ) {
      final id = idToState.length;
      stateToId[key] = id;
      idToState.add(state);
      depthOf.add(depth);
      parentOf.add(parent);
      parentActionOf.add(action);
      queue.add(id);
      final isTarget = target == null ? parent != null : target(state);
      if (isTarget) result.add(prefixOf(id));
      return result.length >= maxPrefixes;
    }

    for (final init in model.initialStates) {
      if (model.stateConstraint != null && !model.stateConstraint!(init)) {
        continue;
      }
      final key = keyOf(init);
      if (stateToId.containsKey(key)) continue;
      if (idToState.length >= maxStates) break;
      if (register(key, init, 0, null, null)) {
        return List<List<String>>.unmodifiable(result);
      }
    }

    while (queue.isNotEmpty) {
      final u = queue.removeFirst();
      final state = idToState[u];
      final depth = depthOf[u];
      if (depth >= maxDepth) continue;
      for (final action in model.actions) {
        if (!action.isEnabled(state)) continue;
        for (final next in action.step(state)) {
          if (model.actionConstraint != null &&
              !model.actionConstraint!(
                ModelStepContext<S>(
                  prevState: state,
                  state: next,
                  actionName: action.name,
                ),
              )) {
            continue;
          }
          if (model.stateConstraint != null && !model.stateConstraint!(next)) {
            continue;
          }
          final key = keyOf(next);
          if (stateToId.containsKey(key)) continue;
          if (idToState.length >= maxStates) continue;
          if (register(key, next, depth + 1, u, action.name)) {
            return List<List<String>>.unmodifiable(result);
          }
        }
      }
    }
    return List<List<String>>.unmodifiable(result);
  }

  ModelCheckResult<S> _explore<S>({
    required TemporalModel<S> model,
    required List<AlwaysProperty<S>> statelessInvariants,
    required ({
      Object? dedupKey,
      PastStateKey? historyKey,
      TemporalProperty<Object?>? failure,
    })
    Function(S state)
    initial,
    required ({
      Object? dedupKey,
      PastStateKey? historyKey,
      TemporalProperty<Object?>? failure,
    })
    Function(PastStateKey? from, S fromState, String actionName, S next)
    advance,
  }) {
    final stateToId = <Object?, int>{};
    final idToHistory = <PastStateKey?>[];
    final idToState = <S>[];
    final depthOf = <int>[];
    final parentOf = <int?>[];
    final parentActionOf = <String?>[];
    final edges = <List<_Edge>>[];
    final enabledActionsOf = <Set<String>>[];
    final initialIds = <int>[];
    final expanded = <int>{};
    final visitedForExpansion = <int>{};
    final witnessTraces = <String, List<ModelTraceStep<S>>>{};

    final queue = Queue<int>();
    var transitionsExplored = 0;
    var maxDepthReached = 0;
    var truncated = false;
    var constrained = false;

    final actionConstraint = model.actionConstraint;
    final stateConstraint = model.stateConstraint;
    final hasActionConstraint = actionConstraint != null;
    final hasStateConstraint = stateConstraint != null;
    final transitions = model.transitions;
    final hasTransitions = transitions.isNotEmpty;
    final unconstrained = !hasActionConstraint && !hasStateConstraint;

    @pragma('vm:never-inline')
    int registerState(
      Object? key,
      PastStateKey? historyKey,
      S state,
      int depth,
      int? parent,
      String? action,
    ) {
      final id = idToState.length;
      stateToId[key] = id;
      idToHistory.add(historyKey);
      idToState.add(state);
      depthOf.add(depth);
      parentOf.add(parent);
      parentActionOf.add(action);
      edges.add(<_Edge>[]);
      enabledActionsOf.add(<String>{});
      return id;
    }

    @pragma('vm:never-inline')
    List<ModelTraceStep<S>> reconstructPath(int targetId) {
      final revIds = <int>[];
      int? cur = targetId;
      while (cur != null) {
        revIds.add(cur);
        cur = parentOf[cur];
      }
      final ids = revIds.reversed.toList(growable: false);
      return [
        for (var i = 0; i < ids.length; i++)
          ModelTraceStep<S>(
            index: i,
            actionName: i == 0 ? null : parentActionOf[ids[i]],
            state: idToState[ids[i]],
          ),
      ];
    }

    @pragma('vm:never-inline')
    void recordWitnessesWithTrace(
      S state,
      List<ModelTraceStep<S>> Function() buildTrace,
    ) {
      List<ModelTraceStep<S>>? cached;
      for (final witness in model.witnesses) {
        if (witnessTraces.containsKey(witness.name)) continue;
        if (witness.predicate(state)) {
          cached ??= List<ModelTraceStep<S>>.unmodifiable(buildTrace());
          witnessTraces[witness.name] = cached;
        }
      }
    }

    final hasWitnesses = model.witnesses.isNotEmpty;

    @pragma('vm:prefer-inline')
    void recordWitnesses(S state, int id) {
      if (!hasWitnesses) return;
      recordWitnessesWithTrace(state, () => reconstructPath(id));
    }

    Map<String, List<ModelTraceStep<S>>> snapshotWitnesses() =>
        witnessTraces.isEmpty
        ? const {}
        : Map<String, List<ModelTraceStep<S>>>.unmodifiable(witnessTraces);

    @pragma('vm:never-inline')
    ModelCheckResult<S> buildEdgeViolation({
      required int fromId,
      required int nextDepth,
      required String actionName,
      required S next,
      required String violatedProperty,
      required String violationKind,
      required String reason,
    }) {
      final prefix = reconstructPath(fromId).toList(growable: true)
        ..add(
          ModelTraceStep<S>(
            index: nextDepth,
            actionName: actionName,
            state: next,
          ),
        );
      final unmodifiablePrefix = List<ModelTraceStep<S>>.unmodifiable(prefix);
      if (hasWitnesses) {
        recordWitnessesWithTrace(next, () => unmodifiablePrefix);
      }
      return ModelCheckResult<S>(
        modelName: model.name,
        passed: false,
        truncated: truncated,
        constrained: constrained,
        statesExplored: idToState.length,
        transitionsExplored: transitionsExplored,
        maxDepthReached: max(maxDepthReached, nextDepth),
        violatedProperty: violatedProperty,
        violationKind: violationKind,
        reason: reason,
        counterexample: unmodifiablePrefix,
        witnesses: snapshotWitnesses(),
      );
    }

    // 1. Seed initial states and check invariants on them.
    for (final init in model.initialStates) {
      if (hasStateConstraint && !stateConstraint(init)) {
        constrained = true;
        continue;
      }
      final start = initial(init);
      if (stateToId.containsKey(start.dedupKey)) continue;
      if (idToState.length >= maxStates) {
        truncated = true;
        break;
      }
      final id = registerState(
        start.dedupKey,
        start.historyKey,
        init,
        0,
        null,
        null,
      );
      initialIds.add(id);
      queue.add(id);
      recordWitnesses(init, id);

      final invFailure =
          _checkInvariants(statelessInvariants, init) ?? start.failure;
      if (invFailure != null) {
        return ModelCheckResult<S>(
          modelName: model.name,
          passed: false,
          truncated: false,
          constrained: constrained,
          statesExplored: idToState.length,
          transitionsExplored: transitionsExplored,
          maxDepthReached: 0,
          violatedProperty: invFailure.name,
          violationKind: 'Invariant',
          reason: 'Initial state violates ${invFailure.describe()}',
          counterexample: reconstructPath(id),
          witnesses: snapshotWitnesses(),
        );
      }
    }

    // 2. BFS exploration + Safety checks.
    while (queue.isNotEmpty) {
      final u = queue.removeFirst();
      final history = idToHistory[u];
      final state = idToState[u];
      final depth = depthOf[u];
      if (depth > maxDepthReached) maxDepthReached = depth;

      if (depth >= maxDepth) {
        truncated = true;
        continue;
      }
      visitedForExpansion.add(u);

      var hasRawSuccessor = false;
      var complete = true;
      for (final action in model.actions) {
        if (!action.isEnabled(state)) continue;

        final Iterable<S> successorsToProcess;
        if (unconstrained) {
          successorsToProcess = action.step(state);
        } else {
          final rawSuccessors = action.step(state).toList(growable: false);
          if (rawSuccessors.isEmpty) continue;
          hasRawSuccessor = true;

          final admissible = <S>[];
          var fairnessEnabled = false;
          for (final next in rawSuccessors) {
            if (hasActionConstraint) {
              final stepCtx = ModelStepContext<S>(
                prevState: state,
                state: next,
                actionName: action.name,
              );
              if (!actionConstraint(stepCtx)) {
                constrained = true;
                complete = false;
                continue;
              }
            }
            // TLA+ <<A>>_s fairness: an action is fairness-enabled at [state]
            // when an action-constraint-admissible successor changes state,
            // even if stateConstraint or maxStates later prunes it.
            if (next != state) {
              fairnessEnabled = true;
            }
            if (hasStateConstraint && !stateConstraint(next)) {
              constrained = true;
              complete = false;
              continue;
            }
            admissible.add(next);
          }
          if (fairnessEnabled) {
            enabledActionsOf[u].add(action.name);
          }
          if (admissible.isEmpty) continue;
          successorsToProcess = admissible;
        }

        var fairnessAdded = false;
        for (final next in successorsToProcess) {
          if (unconstrained) {
            hasRawSuccessor = true;
            if (!fairnessAdded && next != state) {
              fairnessAdded = true;
              enabledActionsOf[u].add(action.name);
            }
          }
          transitionsExplored++;

          // Check transition properties on edge (state, action, next).
          if (hasTransitions) {
            final stepCtx = ModelStepContext<S>(
              prevState: state,
              state: next,
              actionName: action.name,
            );
            final transFailure = _checkTransitions(transitions, stepCtx);
            if (transFailure != null) {
              return buildEdgeViolation(
                fromId: u,
                nextDepth: depth + 1,
                actionName: action.name,
                next: next,
                violatedProperty: transFailure.name,
                violationKind: 'Transition',
                reason:
                    'Action "${action.name}" violated '
                    '${transFailure.describe()}',
              );
            }
          }

          final stepped = advance(history, state, action.name, next);
          final pathFailure = stepped.failure;
          if (pathFailure != null) {
            return buildEdgeViolation(
              fromId: u,
              nextDepth: depth + 1,
              actionName: action.name,
              next: next,
              violatedProperty: pathFailure.name,
              violationKind: 'Invariant',
              reason:
                  'Action "${action.name}" reached a state that violates '
                  '${pathFailure.describe()}',
            );
          }

          var v = stateToId[stepped.dedupKey];
          if (v == null) {
            if (idToState.length >= maxStates) {
              truncated = true;
              complete = false;
              continue;
            }
            v = registerState(
              stepped.dedupKey,
              stepped.historyKey,
              next,
              depth + 1,
              u,
              action.name,
            );
            queue.add(v);
            recordWitnesses(next, v);

            final invFailure = _checkInvariants(statelessInvariants, next);
            if (invFailure != null) {
              return ModelCheckResult<S>(
                modelName: model.name,
                passed: false,
                truncated: truncated,
                constrained: constrained,
                statesExplored: idToState.length,
                transitionsExplored: transitionsExplored,
                maxDepthReached: max(maxDepthReached, depth + 1),
                violatedProperty: invFailure.name,
                violationKind: 'Invariant',
                reason: 'State violates ${invFailure.describe()}',
                counterexample: reconstructPath(v),
                witnesses: snapshotWitnesses(),
              );
            }
          }

          edges[u].add(_Edge(action.name, v, changesState: next != state));
        }
      }

      if (model.checkDeadlock &&
          !hasRawSuccessor &&
          !(model.isTerminalState?.call(state) ?? false)) {
        return ModelCheckResult<S>(
          modelName: model.name,
          passed: false,
          truncated: truncated,
          constrained: constrained,
          statesExplored: idToState.length,
          transitionsExplored: transitionsExplored,
          maxDepthReached: maxDepthReached,
          violatedProperty: 'Deadlock',
          violationKind: 'Deadlock',
          reason:
              'Deadlock: no enabled action produced a successor from $state',
          counterexample: reconstructPath(u),
          witnesses: snapshotWitnesses(),
        );
      }

      if (complete) expanded.add(u);
    }

    final finalWitnesses = snapshotWitnesses();

    // 3. Liveness checking (Tarjan SCC + WF/SF Fairness) on full explored graph.
    for (final prop in model.liveness) {
      final livenessResult = _checkLivenessProperty<S>(
        model: model,
        property: prop,
        initialIds: initialIds,
        idToState: idToState,
        edges: edges,
        enabledActionsOf: enabledActionsOf,
        expanded: expanded,
        visitedForExpansion: visitedForExpansion,
        reconstructPath: reconstructPath,
        transitionsExplored: transitionsExplored,
        maxDepthReached: maxDepthReached,
        truncated: truncated,
        constrained: constrained,
        witnesses: finalWitnesses,
      );
      if (livenessResult != null) {
        return livenessResult;
      }
    }

    return ModelCheckResult<S>(
      modelName: model.name,
      passed: true,
      truncated: truncated,
      constrained: constrained,
      statesExplored: idToState.length,
      transitionsExplored: transitionsExplored,
      maxDepthReached: maxDepthReached,
      witnesses: finalWitnesses,
    );
  }

  @pragma('vm:prefer-inline')
  AlwaysProperty<S>? _checkInvariants<S>(
    List<AlwaysProperty<S>> invariants,
    S state,
  ) {
    for (final inv in invariants) {
      final guardHolds =
          inv.when == null || evaluateStateExpr(inv.when!, state);
      if (guardHolds && !evaluateStateExpr(inv.expr, state)) {
        return inv;
      }
    }
    return null;
  }

  @pragma('vm:prefer-inline')
  TransitionProperty<ModelStepContext<S>>? _checkTransitions<S>(
    List<TransitionProperty<ModelStepContext<S>>> transitions,
    ModelStepContext<S> ctx,
  ) {
    for (final trans in transitions) {
      if (!evaluateStateExpr(trans.expr, ctx)) {
        return trans;
      }
    }
    return null;
  }

  ModelCheckResult<S>? _checkLivenessProperty<S>({
    required TemporalModel<S> model,
    required TemporalProperty<S> property,
    required List<int> initialIds,
    required List<S> idToState,
    required List<List<_Edge>> edges,
    required List<Set<String>> enabledActionsOf,
    required Set<int> expanded,
    required Set<int> visitedForExpansion,
    required List<ModelTraceStep<S>> Function(int) reconstructPath,
    required int transitionsExplored,
    required int maxDepthReached,
    required bool truncated,
    required bool constrained,
    required Map<String, List<ModelTraceStep<S>>> witnesses,
  }) {
    final TemporalExpr<S> targetExpr;
    final Set<int> triggerIds;

    switch (property) {
      case LeadsToProperty<S>(:final trigger, :final target):
        targetExpr = target;
        triggerIds = <int>{
          for (var i = 0; i < idToState.length; i++)
            if (evaluateStateExpr(trigger, idToState[i]) &&
                !evaluateStateExpr(target, idToState[i]))
              i,
        };
      case EventuallyProperty<S>(:final target, when: final guard):
        targetExpr = target;
        if (guard == null) {
          triggerIds = <int>{
            for (final id in initialIds)
              if (!evaluateStateExpr(target, idToState[id])) id,
          };
        } else {
          final prefixVisited = <int>{};
          final prefixQueue = Queue<int>();
          triggerIds = <int>{};
          for (final id in initialIds) {
            if (prefixVisited.add(id)) {
              prefixQueue.add(id);
            }
          }
          while (prefixQueue.isNotEmpty) {
            final u = prefixQueue.removeFirst();
            if (evaluateStateExpr(guard, idToState[u])) {
              if (!evaluateStateExpr(target, idToState[u])) {
                triggerIds.add(u);
              }
              continue;
            }
            for (final e in edges[u]) {
              if (prefixVisited.add(e.to)) {
                prefixQueue.add(e.to);
              }
            }
          }
        }
      case AlwaysProperty<S>() || TransitionProperty<S>():
        return null;
    }

    if (triggerIds.isEmpty) return null;

    // Collect subgraph of `!target` states reachable from triggerIds.
    final badNodes = <int>{};
    final badParent = <int, int?>{};
    final badParentAction = <int, String?>{};
    final bfs = Queue<int>();

    for (final t in triggerIds) {
      if (badNodes.add(t)) {
        badParent[t] = null;
        badParentAction[t] = null;
        bfs.add(t);
      }
    }

    while (bfs.isNotEmpty) {
      final u = bfs.removeFirst();
      for (final edge in edges[u]) {
        if (!evaluateStateExpr(targetExpr, idToState[edge.to])) {
          if (badNodes.add(edge.to)) {
            badParent[edge.to] = u;
            badParentAction[edge.to] = edge.actionName;
            bfs.add(edge.to);
          }
        }
      }
    }

    // 3a. Check stuttering states: in TLA+/Quint, a `¬target` state can stutter
    // forever if it is a deadlock OR if no fair action (WF/SF) is enabled there.
    // Unexpanded frontier nodes are skipped so truncation never fabricates
    // deadlock or disabled-fairness counterexamples.
    for (final node in badNodes) {
      if (!expanded.contains(node)) continue;
      final hasFairEnabledAction = model.fairness.any(
        (f) => enabledActionsOf[node].any(f.matchesAction),
      );
      if (edges[node].isEmpty || !hasFairEnabledAction) {
        final trace = _buildTraceToBadNode(
          targetBadNode: node,
          badParent: badParent,
          badParentAction: badParentAction,
          idToState: idToState,
          reconstructPath: reconstructPath,
        );
        final reasonDetail = edges[node].isEmpty
            ? 'Terminal/deadlock state reached without satisfying '
                  '${targetExpr.describe()}'
            : 'Stuttering state reached with no fair action enabled to force '
                  'progress toward ${targetExpr.describe()}';
        return ModelCheckResult<S>(
          modelName: model.name,
          passed: false,
          truncated: truncated,
          constrained: constrained,
          statesExplored: idToState.length,
          transitionsExplored: transitionsExplored,
          maxDepthReached: maxDepthReached,
          violatedProperty: property.name,
          violationKind: property.kindLabel,
          reason: reasonDetail,
          counterexample: trace,
          lassoLoopStartIndex: trace.length - 1,
          witnesses: witnesses,
        );
      }
    }

    // 3b. Search for a Fair Cycle (SCC) inside explored badNodes.
    final fairScc = _findFairScc(
      nodes: badNodes.intersection(visitedForExpansion),
      edges: edges,
      enabledActionsOf: enabledActionsOf,
      fairness: model.fairness,
    );

    if (fairScc == null) return null;

    // Build explicit Lasso counterexample:
    // Init -> ... -> trigger -> ... -> cycleEntry -> ... -> cycleEntry.
    // Pick the entry node in `fairScc` closest to `triggerIds` (BFS order).
    final entry = badNodes.firstWhere(fairScc.contains);
    final prefix = _buildTraceToBadNode(
      targetBadNode: entry,
      badParent: badParent,
      badParentAction: badParentAction,
      idToState: idToState,
      reconstructPath: reconstructPath,
    );
    final loopStart = prefix.length - 1;
    final cycleSteps = _extractFairCycle(
      entry: entry,
      scc: fairScc,
      edges: edges,
      enabledActionsOf: enabledActionsOf,
      fairness: model.fairness,
      idToState: idToState,
      startIndex: prefix.length,
    );

    return ModelCheckResult<S>(
      modelName: model.name,
      passed: false,
      truncated: truncated,
      constrained: constrained,
      statesExplored: idToState.length,
      transitionsExplored: transitionsExplored,
      maxDepthReached: maxDepthReached,
      violatedProperty: property.name,
      violationKind: property.kindLabel,
      reason:
          'Found fair cycle violating ${property.describe()} '
          '(never satisfies ${targetExpr.describe()})',
      counterexample: [...prefix, ...cycleSteps],
      lassoLoopStartIndex: loopStart,
      witnesses: witnesses,
    );
  }

  List<ModelTraceStep<S>> _buildTraceToBadNode<S>({
    required int targetBadNode,
    required Map<int, int?> badParent,
    required Map<int, String?> badParentAction,
    required List<S> idToState,
    required List<ModelTraceStep<S>> Function(int) reconstructPath,
  }) {
    final suffixIds = <int>[];
    final suffixActions = <String?>[];
    int? cur = targetBadNode;
    while (cur != null) {
      suffixIds.add(cur);
      suffixActions.add(badParentAction[cur]);
      cur = badParent[cur];
    }
    final orderedIds = suffixIds.reversed.toList(growable: false);
    final orderedActions = suffixActions.reversed.toList(growable: false);

    final triggerNode = orderedIds.first;
    final trace = reconstructPath(triggerNode);
    for (var i = 1; i < orderedIds.length; i++) {
      trace.add(
        ModelTraceStep<S>(
          index: trace.length,
          actionName: orderedActions[i],
          state: idToState[orderedIds[i]],
        ),
      );
    }
    return trace;
  }

  /// Iterative Emerson-Lei fair SCC search using iterative Tarjan's algorithm
  /// with TLA+ `<<A>>_s` state-changing fairness semantics.
  Set<int>? _findFairScc({
    required Set<int> nodes,
    required List<List<_Edge>> edges,
    required List<Set<String>> enabledActionsOf,
    required List<FairnessConstraint> fairness,
  }) {
    final worklist = Queue<Set<int>>()
      ..addAll(_tarjanNonTrivialSccs(nodes, edges));

    while (worklist.isNotEmpty) {
      final scc = worklist.removeFirst();

      // Collect action names taken along state-changing internal edges of this
      // SCC (TLA+ <<A>>_s excludes stuttering self-loops where state is equal).
      final takenActions = <String>{};
      for (final u in scc) {
        for (final e in edges[u]) {
          if (scc.contains(e.to) && e.changesState) {
            takenActions.add(e.actionName);
          }
        }
      }

      var violatedWeak = false;
      final nodesToRemoveForStrong = <int>{};

      for (final f in fairness) {
        final actionTakenInScc = takenActions.any(f.matchesAction);
        if (actionTakenInScc) continue;

        if (f.kind == FairnessKind.weak) {
          // WF(A): violated if A is enabled in EVERY state of this SCC.
          final enabledEverywhere = scc.every(
            (u) => enabledActionsOf[u].any(f.matchesAction),
          );
          if (enabledEverywhere) {
            violatedWeak = true;
            break;
          }
        } else {
          // SF(A): violated if A is enabled in AT LEAST ONE state of this SCC.
          for (final u in scc) {
            if (enabledActionsOf[u].any(f.matchesAction)) {
              nodesToRemoveForStrong.add(u);
            }
          }
        }
      }

      if (violatedWeak) {
        // No sub-cycle inside this SCC can escape WF violation because A is
        // enabled in every state of the SCC and never taken.
        continue;
      }

      if (nodesToRemoveForStrong.isNotEmpty) {
        final reduced = scc.difference(nodesToRemoveForStrong);
        if (reduced.isNotEmpty) {
          worklist.addAll(_tarjanNonTrivialSccs(reduced, edges));
        }
        continue;
      }

      // All WF and SF constraints are satisfied by this SCC!
      return scc;
    }

    return null;
  }

  /// Iterative Tarjan's SCC algorithm restricted to [allowedNodes], returning
  /// only non-trivial SCCs (size > 1 or containing a self-loop).
  ///
  /// Uses an explicit DFS call stack to avoid Dart call-stack overflow on deep
  /// state graphs (e.g. 50,000+ states).
  List<Set<int>> _tarjanNonTrivialSccs(
    Set<int> allowedNodes,
    List<List<_Edge>> edges,
  ) {
    var nextIndex = 0;
    final indexMap = <int, int>{};
    final lowlink = <int, int>{};
    final onStack = <int>{};
    final tarjanStack = <int>[];
    final result = <Set<int>>[];

    for (final start in allowedNodes) {
      if (indexMap.containsKey(start)) continue;

      final callStack = <_TarjanFrame>[_TarjanFrame(start, 0)];
      indexMap[start] = nextIndex;
      lowlink[start] = nextIndex;
      nextIndex++;
      tarjanStack.add(start);
      onStack.add(start);

      while (callStack.isNotEmpty) {
        final frame = callStack.last;
        final v = frame.node;
        final adj = edges[v];

        if (frame.edgeIndex < adj.length) {
          final w = adj[frame.edgeIndex].to;
          frame.edgeIndex++;
          if (!allowedNodes.contains(w)) continue;
          if (!indexMap.containsKey(w)) {
            indexMap[w] = nextIndex;
            lowlink[w] = nextIndex;
            nextIndex++;
            tarjanStack.add(w);
            onStack.add(w);
            callStack.add(_TarjanFrame(w, 0));
          } else if (onStack.contains(w)) {
            lowlink[v] = min(lowlink[v]!, indexMap[w]!);
          }
        } else {
          callStack.removeLast();
          if (callStack.isNotEmpty) {
            final parent = callStack.last.node;
            lowlink[parent] = min(lowlink[parent]!, lowlink[v]!);
          }
          if (lowlink[v] == indexMap[v]) {
            final scc = <int>{};
            while (true) {
              final w = tarjanStack.removeLast();
              onStack.remove(w);
              scc.add(w);
              if (w == v) break;
            }
            if (scc.length > 1 || edges[v].any((e) => e.to == v)) {
              result.add(scc);
            }
          }
        }
      }
    }
    return result;
  }

  /// Constructs a closed cycle inside [scc] starting and ending at [entry]
  /// that explicitly witnesses every constraint in [fairness].
  List<ModelTraceStep<S>> _extractFairCycle<S>({
    required int entry,
    required Set<int> scc,
    required List<List<_Edge>> edges,
    required List<Set<String>> enabledActionsOf,
    required List<FairnessConstraint> fairness,
    required List<S> idToState,
    required int startIndex,
  }) {
    final steps = <ModelTraceStep<S>>[];
    final cycleNodes = <int>{entry};
    final cycleActions = <String>{};
    var cur = entry;

    void appendStep(_Edge edge) {
      final toState = idToState[edge.to];
      steps.add(
        ModelTraceStep<S>(
          index: startIndex + steps.length,
          actionName: edge.actionName,
          state: toState,
        ),
      );
      cur = edge.to;
      cycleNodes.add(cur);
      if (edge.changesState) {
        cycleActions.add(edge.actionName);
      }
    }

    List<_Edge>? shortestPathTo(int from, bool Function(int node) isGoal) {
      if (isGoal(from)) return const [];
      final prevNode = <int, int>{};
      final prevEdge = <int, _Edge>{};
      final visited = <int>{from};
      final q = Queue<int>()..add(from);
      int? found;
      while (q.isNotEmpty) {
        final u = q.removeFirst();
        for (final e in edges[u]) {
          if (!scc.contains(e.to)) continue;
          if (visited.add(e.to)) {
            prevNode[e.to] = u;
            prevEdge[e.to] = e;
            if (isGoal(e.to)) {
              found = e.to;
              break;
            }
            q.add(e.to);
          }
        }
        if (found != null) break;
      }
      if (found == null) return null;
      final rev = <_Edge>[];
      var node = found;
      while (node != from) {
        rev.add(prevEdge[node]!);
        node = prevNode[node]!;
      }
      return rev.reversed.toList(growable: false);
    }

    for (final f in fairness) {
      if (cycleActions.any(f.matchesAction)) continue;

      if (f.kind == FairnessKind.weak &&
          cycleNodes.any((u) => !enabledActionsOf[u].any(f.matchesAction))) {
        continue;
      }
      if (f.kind == FairnessKind.strong &&
          !scc.any((u) => enabledActionsOf[u].any(f.matchesAction))) {
        continue;
      }

      // Prefer traversing a matching state-changing internal edge inside [scc].
      final pathToActionSource = shortestPathTo(
        cur,
        (u) => edges[u].any(
          (e) =>
              scc.contains(e.to) &&
              e.changesState &&
              f.matchesAction(e.actionName),
        ),
      );
      if (pathToActionSource != null) {
        for (final e in pathToActionSource) {
          appendStep(e);
        }
        final witnessEdge = edges[cur].firstWhere(
          (e) =>
              scc.contains(e.to) &&
              e.changesState &&
              f.matchesAction(e.actionName),
        );
        appendStep(witnessEdge);
        continue;
      }

      // Otherwise, for WF(A), _findFairScc guarantees a state in [scc] where
      // A is disabled; visit it so A is not continuously enabled on the cycle.
      if (f.kind == FairnessKind.weak) {
        final pathToDisabled = shortestPathTo(
          cur,
          (u) => !enabledActionsOf[u].any(f.matchesAction),
        );
        if (pathToDisabled != null) {
          for (final e in pathToDisabled) {
            appendStep(e);
          }
        }
      }
    }

    // Ensure at least one step and close the cycle back to [entry].
    if (steps.isEmpty) {
      final selfLoops = edges[entry].where((e) => e.to == entry);
      if (selfLoops.isNotEmpty) {
        appendStep(selfLoops.first);
        return steps;
      }
      final firstEdge = edges[entry].firstWhere((e) => scc.contains(e.to));
      appendStep(firstEdge);
    }

    if (cur != entry) {
      final backPath = shortestPathTo(cur, (u) => u == entry)!;
      for (final e in backPath) {
        appendStep(e);
      }
    }

    return steps;
  }
}

/// Product node pairing a model state with its past-time history bits.
final class _ProductNode<S> {
  final S state;
  final PastStateKey key;

  const _ProductNode(this.state, this.key);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ProductNode<S> && other.state == state && other.key == key;

  @override
  int get hashCode => Object.hash(state, key);
}

/// Compiled [AlwaysProperty] mirroring the runtime monitor's evaluation order
/// (`when` always steps; `expr` steps when the guard holds or when `expr` has
/// past-time operators).
final class _HistoryEntry<Ctx> {
  final AlwaysProperty<Ctx> property;
  final PastEvaluator<Ctx> exprEval;
  final PastEvaluator<Ctx>? whenEval;
  final bool exprHasPast;

  _HistoryEntry(this.property)
    : exprEval = PastEvaluator.compile(property.expr),
      whenEval = property.when == null
          ? null
          : PastEvaluator.compile(property.when!),
      exprHasPast = property.expr.hasPastOperators;

  /// Advances one step and returns `true` when the property holds.
  bool step(Ctx ctx) {
    final guardHolds = whenEval?.step(ctx) ?? true;
    if (!guardHolds) {
      if (exprHasPast) exprEval.observe(ctx);
      return true;
    }
    return exprEval.step(ctx);
  }

  void reset() {
    exprEval.reset();
    whenEval?.reset();
  }

  Iterable<PastEvaluator<Ctx>> get evaluators => [
    if (whenEval != null) whenEval!,
    exprEval,
  ];
}

/// Past-time and path invariants of one model, evaluated along explored
/// edges with restorable history bits.
final class _HistoryBank<S> {
  final List<AlwaysProperty<S>> statelessInvariants;
  final List<_HistoryEntry<S>> stateEntries;
  final List<_HistoryEntry<ModelPathContext<S>>> pathEntries;
  final List<PastEvaluator<Object?>> _evaluators;

  _HistoryBank._(this.statelessInvariants, this.stateEntries, this.pathEntries)
    : _evaluators = [
        for (final e in stateEntries) ...e.evaluators,
        for (final e in pathEntries) ...e.evaluators,
      ];

  static _HistoryBank<S>? tryCreate<S>(TemporalModel<S> model) {
    bool hasPast(AlwaysProperty<S> p) =>
        p.expr.hasPastOperators || (p.when?.hasPastOperators ?? false);
    final pastInvariants = [
      for (final p in model.invariants)
        if (hasPast(p)) p,
    ];
    if (pastInvariants.isEmpty && model.pathInvariants.isEmpty) return null;
    return _HistoryBank<S>._(
      [
        for (final p in model.invariants)
          if (!hasPast(p)) p,
      ],
      [for (final p in pastInvariants) _HistoryEntry<S>(p)],
      [
        for (final p in model.pathInvariants)
          _HistoryEntry<ModelPathContext<S>>(p),
      ],
    );
  }

  PastStateKey capture() => PastEvaluator.captureAll<Object?>(_evaluators);

  TemporalProperty<Object?>? start(S state) {
    for (final e in stateEntries) {
      e.reset();
    }
    for (final e in pathEntries) {
      e.reset();
    }
    return _step(ModelPathContext<S>(state: state));
  }

  TemporalProperty<Object?>? advance(
    PastStateKey from,
    S prevState,
    String actionName,
    S state,
  ) {
    PastEvaluator.restoreAll<Object?>(_evaluators, from);
    return _step(
      ModelPathContext<S>(
        state: state,
        prevState: prevState,
        actionName: actionName,
      ),
    );
  }

  TemporalProperty<Object?>? _step(ModelPathContext<S> ctx) {
    for (final e in stateEntries) {
      if (!e.step(ctx.state)) return e.property;
    }
    for (final e in pathEntries) {
      if (!e.step(ctx)) return e.property;
    }
    return null;
  }
}

final class _Edge {
  final String actionName;
  final int to;
  final bool changesState;

  const _Edge(this.actionName, this.to, {required this.changesState});
}

final class _TarjanFrame {
  final int node;
  int edgeIndex;

  _TarjanFrame(this.node, this.edgeIndex);
}
