// Pure evidence rules of the Lean 4 formal verification runner.
//
// `check_lean.dart` runs `lake build` and `lake env lean Verification/Audit.lean`
// and writes `report.json`; this library parses Lean's `#print axioms` output
// and enforces zero-`sorry`, standard-axiom, and complete-evidence invariants.
// See specs/verification/formal/spec.md (R-UC-VR-FORM-004, V-T-VR-FORM-005).

/// Standard Lean 4 axioms permitted for kernel-checked proofs.
const allowedLeanAxioms = <String>{'propext', 'Classical.choice', 'Quot.sound'};

/// Structured classification of one Lean build + axiom-audit run.
final class LeanAuditClassification {
  /// Creates a [LeanAuditClassification].
  const LeanAuditClassification({
    required this.status,
    required this.theorems,
    required this.disallowedAxioms,
    required this.missingTheorems,
    required this.problems,
  });

  /// `'pass'`, `'failed'`, or `'incomplete'`.
  final String status;

  /// Audited theorems mapped to their reported axioms.
  final Map<String, List<String>> theorems;

  /// Disallowed axioms encountered per theorem.
  final Map<String, List<String>> disallowedAxioms;

  /// Expected theorems absent from `#print axioms` output.
  final List<String> missingTheorems;

  /// Human-readable failures or incompleteness causes.
  final List<String> problems;
}

final RegExp _dependsOnAxioms = RegExp(
  r"^'([^']+)' depends on axioms: \[([^\]]*)\]\s*$",
);
final RegExp _noAxioms = RegExp(
  r"^'([^']+)' does not depend on any axioms\s*$",
);

/// Extracts theorem names from `#print axioms <TheoremName>` directives.
List<String> extractExpectedTheorems(String auditSource) {
  final pattern = RegExp(r'^\s*#print\s+axioms\s+([A-Za-z0-9_.]+)\b');
  final result = <String>[];
  for (final rawLine in auditSource.split('\n')) {
    final match = pattern.firstMatch(rawLine);
    if (match != null) {
      result.add(match.group(1)!);
    }
  }
  return result;
}

/// Parses Lean `#print axioms` output lines into `theorem -> axioms` lists.
Map<String, List<String>> parseAxiomAudit(String output) {
  final parsed = <String, List<String>>{};
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final noAx = _noAxioms.firstMatch(line);
    if (noAx != null) {
      parsed[noAx.group(1)!] = const <String>[];
      continue;
    }
    final dep = _dependsOnAxioms.firstMatch(line);
    if (dep != null) {
      final rawAxioms = dep.group(2)!;
      final axioms = rawAxioms
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
      parsed[dep.group(1)!] = axioms;
    }
  }
  return parsed;
}

/// Classifies a Lean build and axiom-audit run against [expectedTheorems].
LeanAuditClassification classifyLeanAudit({
  required int? buildExitCode,
  required String buildLog,
  required int? auditExitCode,
  required String auditLog,
  required List<String> expectedTheorems,
}) {
  final problems = <String>[];
  if (buildExitCode == null) {
    problems.add('lake build timed out');
  } else if (buildExitCode != 0) {
    problems.add('lake build exited with code $buildExitCode');
  }
  if (buildLog.contains("declaration uses 'sorry'")) {
    problems.add("build log contains declaration uses 'sorry'");
  }
  if (auditExitCode == null) {
    problems.add('axiom audit timed out');
  } else if (auditExitCode != 0) {
    problems.add('axiom audit exited with code $auditExitCode');
  }
  if (auditLog.contains("declaration uses 'sorry'")) {
    problems.add("audit log contains declaration uses 'sorry'");
  }

  final parsed = parseAxiomAudit(auditLog);
  final disallowed = <String, List<String>>{};
  final missing = <String>[];

  for (final theorem in expectedTheorems) {
    final axioms = parsed[theorem];
    if (axioms == null) {
      missing.add(theorem);
      continue;
    }
    final bad = axioms
        .where((axiom) => !allowedLeanAxioms.contains(axiom))
        .toList(growable: false);
    if (bad.isNotEmpty) {
      disallowed[theorem] = bad;
      problems.add('$theorem uses disallowed axioms: ${bad.join(', ')}');
    }
  }
  if (missing.isNotEmpty) {
    problems.add('missing audited theorems: ${missing.join(', ')}');
  }
  if (expectedTheorems.isEmpty) {
    problems.add('no expected theorems declared');
  }

  final status = problems.isEmpty
      ? 'pass'
      : (buildExitCode == null || auditExitCode == null)
      ? 'incomplete'
      : 'failed';

  return LeanAuditClassification(
    status: status,
    theorems: parsed,
    disallowedAxioms: disallowed,
    missingTheorems: missing,
    problems: problems,
  );
}

/// Returns completeness/integrity problems for a Lean verification [report].
List<String> leanReportProblems(Map<String, Object?> report) {
  final problems = <String>[];
  const requiredFields = <String>[
    'runId',
    'status',
    'toolchain',
    'leanVersion',
    'sourceHashes',
    'theorems',
    'axioms',
    'problems',
  ];
  for (final field in requiredFields) {
    if (!report.containsKey(field) || report[field] == null) {
      problems.add('missing field: $field');
    }
  }
  if (problems.isNotEmpty) return problems;

  final status = report['status'];
  final hashes = report['sourceHashes'];
  final theorems = report['theorems'];
  final axioms = report['axioms'];
  final reportProblemList = report['problems'];

  if (hashes is! Map || hashes.isEmpty) {
    problems.add('sourceHashes must be a non-empty map');
  }
  if (theorems is! Map || theorems.isEmpty) {
    problems.add('theorems must be a non-empty map');
  }
  if (axioms is! List) {
    problems.add('axioms must be a list');
  } else {
    final badAxioms = axioms.where(
      (axiom) => !allowedLeanAxioms.contains(axiom),
    );
    if (badAxioms.isNotEmpty) {
      problems.add('disallowed axioms in report: ${badAxioms.join(', ')}');
    }
  }
  if (reportProblemList is! List) {
    problems.add('problems must be a list');
  }
  if (status == 'pass') {
    if (reportProblemList is List && reportProblemList.isNotEmpty) {
      problems.add('status is pass while problems is non-empty');
    }
  } else if (status != 'failed' && status != 'incomplete') {
    problems.add('unexpected status: $status');
  }
  return problems;
}
