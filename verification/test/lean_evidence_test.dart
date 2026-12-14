import 'package:test/test.dart';

import '../lean_evidence.dart';

void main() {
  group('extractExpectedTheorems', () {
    test('extracts #print axioms entries in order', () {
      const source = '''
import Verification

#print axioms Verification.Temporal.pastEvaluator_sound
  #print axioms Verification.Cancel.normalize_sound
''';
      expect(extractExpectedTheorems(source), [
        'Verification.Temporal.pastEvaluator_sound',
        'Verification.Cancel.normalize_sound',
      ]);
    });
  });

  group('parseAxiomAudit', () {
    test('parses zero-axiom and standard-axiom lines', () {
      const log = '''
'Verification.Temporal.pastEvaluator_sound' does not depend on any axioms
'Verification.StateMachine.Coordination.merge_comm' depends on axioms: [propext, Classical.choice, Quot.sound]
''';
      expect(parseAxiomAudit(log), {
        'Verification.Temporal.pastEvaluator_sound': const <String>[],
        'Verification.StateMachine.Coordination.merge_comm': const <String>[
          'propext',
          'Classical.choice',
          'Quot.sound',
        ],
      });
    });

    test('parses multi-line wrapped axiom lists', () {
      const log = '''
'Verification.StateMachine.Scheduler.waitFor_acyclic' depends on axioms: [propext]
'Verification.StateMachine.Scheduler.progress_exists_unblocked' depends on axioms: [propext,
 Classical.choice,
 Quot.sound]
''';
      expect(parseAxiomAudit(log), {
        'Verification.StateMachine.Scheduler.waitFor_acyclic': const <String>[
          'propext',
        ],
        'Verification.StateMachine.Scheduler.progress_exists_unblocked':
            const <String>['propext', 'Classical.choice', 'Quot.sound'],
      });
    });
  });

  group('classifyLeanAudit', () {
    test('passes when build and audit succeed with allowed axioms', () {
      final result = classifyLeanAudit(
        buildExitCode: 0,
        buildLog: 'Build completed successfully.',
        auditExitCode: 0,
        auditLog: '''
'Verification.Temporal.pastEvaluator_sound' does not depend on any axioms
'Verification.StateMachine.Coordination.merge_comm' depends on axioms: [propext]
''',
        expectedTheorems: const [
          'Verification.Temporal.pastEvaluator_sound',
          'Verification.StateMachine.Coordination.merge_comm',
        ],
      );
      expect(result.status, 'pass');
      expect(result.problems, isEmpty);
      expect(result.disallowedAxioms, isEmpty);
      expect(result.missingTheorems, isEmpty);
    });

    test('rejects sorryAx and sorry warning', () {
      final result = classifyLeanAudit(
        buildExitCode: 0,
        buildLog: "warning: declaration uses 'sorry'",
        auditExitCode: 0,
        auditLog: "'Foo.thm' depends on axioms: [propext, sorryAx]\n",
        expectedTheorems: const ['Foo.thm'],
      );
      expect(result.status, 'failed');
      expect(result.disallowedAxioms, {
        'Foo.thm': ['sorryAx'],
      });
      expect(
        result.problems,
        contains("build log contains declaration uses 'sorry'"),
      );
    });

    test('rejects non-standard axioms such as Lean.ofReduceBool', () {
      final result = classifyLeanAudit(
        buildExitCode: 0,
        buildLog: '',
        auditExitCode: 0,
        auditLog: "'Foo.thm' depends on axioms: [propext, Lean.ofReduceBool]\n",
        expectedTheorems: const ['Foo.thm'],
      );
      expect(result.status, 'failed');
      expect(result.disallowedAxioms['Foo.thm'], ['Lean.ofReduceBool']);
    });

    test('rejects missing expected theorems and non-zero build exit', () {
      final result = classifyLeanAudit(
        buildExitCode: 1,
        buildLog: 'error: type mismatch',
        auditExitCode: 1,
        auditLog: '',
        expectedTheorems: const ['Foo.thm'],
      );
      expect(result.status, 'failed');
      expect(result.missingTheorems, ['Foo.thm']);
      expect(result.problems, contains('lake build exited with code 1'));
    });
  });

  group('leanReportProblems', () {
    Map<String, Object?> completePassReport() => {
      'runId': '20261214T000000Z',
      'status': 'pass',
      'toolchain': 'leanprover/lean4:v4.36.0',
      'leanVersion': 'Lean (version 4.36.0)',
      'sourceHashes': {'verification/lean/lakefile.toml': 'abc'},
      'theorems': {'Foo.thm': <String>[]},
      'axioms': <String>['propext'],
      'problems': <String>[],
    };

    test('accepts complete pass report', () {
      expect(leanReportProblems(completePassReport()), isEmpty);
    });

    test('flags missing fields, disallowed axioms, and contradictory pass', () {
      final missing = completePassReport()..remove('sourceHashes');
      expect(
        leanReportProblems(missing),
        contains('missing field: sourceHashes'),
      );

      final badAxiom = completePassReport()..['axioms'] = ['sorryAx'];
      expect(
        leanReportProblems(badAxiom),
        contains('disallowed axioms in report: sorryAx'),
      );

      final badStatus = completePassReport()..['problems'] = ['boom'];
      expect(
        leanReportProblems(badStatus),
        contains('status is pass while problems is non-empty'),
      );
    });
  });
}
