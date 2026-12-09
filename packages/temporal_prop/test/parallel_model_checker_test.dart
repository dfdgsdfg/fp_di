import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

TemporalModel<int> _cleanModel(String name, int limit) => TemporalModel<int>(
  name: name,
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'inc',
      guard: (s) => s < limit,
      step: (s) => s + 1,
    ),
  ],
  invariants: [TemporalProperty.invariant('withinLimit', (s) => s <= limit)],
);

TemporalModel<int> _buggyModel(String name, int bugAt) => TemporalModel<int>(
  name: name,
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'inc',
      guard: (s) => s <= bugAt,
      step: (s) => s + 1,
    ),
  ],
  invariants: [TemporalProperty.invariant('belowBug', (s) => s < bugAt)],
);

TemporalModel<int> _cleanModel0() => _cleanModel('clean_0', 5);
TemporalModel<int> _cleanModel1() => _cleanModel('clean_1', 12);
TemporalModel<int> _cleanModel2() => _cleanModel('clean_2', 20);
TemporalModel<int> _buggyModelA() => _buggyModel('buggy_A', 4);

void main() {
  group('TP-PAR Portfolio Parallel ModelChecker', () {
    test('V-T-TP-PAR-004 verifyAllParallel preserves input order and '
        'verifyUntilFailureParallel fails fast or returns null', () async {
      const checker = ModelChecker(maxStates: 5000, maxDepth: 100);
      final buildersWithBug = <TemporalModel<int> Function()>[
        _cleanModel0,
        _buggyModelA,
        _cleanModel1,
        _cleanModel2,
      ];

      final parallelResults = await checker.verifyAllParallel<int>(
        buildersWithBug,
        workers: 3,
      );
      expect(parallelResults.length, 4);
      for (var i = 0; i < buildersWithBug.length; i++) {
        final seq = checker.verify(buildersWithBug[i]());
        expect(parallelResults[i].modelName, seq.modelName);
        expect(parallelResults[i].passed, seq.passed);
        expect(parallelResults[i].violatedProperty, seq.violatedProperty);
        expect(parallelResults[i].statesExplored, seq.statesExplored);
        expect(
          parallelResults[i].counterexample.map((s) => s.state).toList(),
          seq.counterexample.map((s) => s.state).toList(),
        );
      }

      final firstFail = await checker.verifyUntilFailureParallel<int>(
        buildersWithBug,
        workers: 3,
      );
      expect(firstFail, isNotNull);
      expect(firstFail!.passed, isFalse);
      expect(firstFail.modelName, 'buggy_A');
      expect(firstFail.violatedProperty, 'belowBug');

      final allPass = await checker.verifyUntilFailureParallel<int>([
        _cleanModel0,
        _cleanModel1,
        _cleanModel2,
      ], workers: 3);
      expect(allPass, isNull);
    });
  });
}
