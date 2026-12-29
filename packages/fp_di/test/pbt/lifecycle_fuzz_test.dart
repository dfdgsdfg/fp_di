// Random lifecycle histories (V-T-VR-TEST-005).
//
// `runFuzzBehavior` runs for each seeded graph descriptor. A
// command sequence drives a tree of up to four scopes: the root, its first
// child, and as drawn a second child of the root and a child of the first
// child.
// Each `create` and `dispose` callback has a mode that the graph fixes: it
// waits on a gate that the harness owns, it settles at once, or it settles in
// a microtask. A sequence explores the order of the gate completions.
// The graph also fixes call sites: the start of a `create` or of a `dispose`
// callback, the listener of a scope, and the `errors` subscriber read their
// scope and request a disposal (`NestedCall`). One listener throws at a fixed
// call (`ListenerFailure`).
// Holds of a disposal open and close at random on the scopes (`OpenHold`,
// `CloseHold`), and `DisposeIgnoringHolds` ends the wait of a disposal. No
// scope reaches `disposing` while a hold of its subtree is open unless a call
// ignored the holds (`NoDisposalWhileHeld`), no `create` starts after a
// disposal request (`NoSetupAfterRequest`), `openHolds` lists the open holds
// (`OpenHoldsCurrent`), and a call that ignores open holds reports one
// `IgnoredHoldsException` (`IgnoredHoldsReported`). The terminal phase closes
// the open holds in opening order before it completes the gates.
// After each command, `get` of each key without a value names the failed nodes
// behind the key (`UnavailableCause`). At the start of each case,
// `Module.requiring` and `Module.withoutRequiring` of each module match a fixed
// point of the harness (`RequiringPartition`).
//
// Environment variables:
//   FP_DI_FUZZ_SEED    run seed (default 20260601)
//   FP_DI_FUZZ_CYCLES  cycles (command sequences) for each graph (default 40)
//   FP_DI_FUZZ_GRAPHS  number of graph descriptors (default 8)
//   FP_DI_FUZZ_STEPS   maximum commands in a sequence (default 40)
import 'dart:io';

import 'package:test/test.dart';

import '../support/lifecycle_fuzz_harness.dart';

/// Parses a set environment variable strictly. A value that is not an
/// integer, or that is below [min], ends the run before any case runs.
int _env(String name, int fallback, {int? min}) {
  final text = Platform.environment[name];
  if (text == null) return fallback;
  final value = int.tryParse(text.trim());
  if (value == null) {
    throw ArgumentError.value(text, name, 'is not an integer');
  }
  if (min != null && value < min) {
    throw ArgumentError.value(text, name, 'must be at least $min');
  }
  return value;
}

// ---------------------------------------------------------------------------

void main() {
  final seed = _env('FP_DI_FUZZ_SEED', 20260601);
  final cycles = _env('FP_DI_FUZZ_CYCLES', 40, min: 1);
  final graphs = _env('FP_DI_FUZZ_GRAPHS', 8, min: 1);
  final steps = _env('FP_DI_FUZZ_STEPS', 40, min: 1);
  print(
    'lifecycle fuzz: seed=$seed cycles=$cycles graphs=$graphs steps=$steps '
    '(FP_DI_FUZZ_SEED, FP_DI_FUZZ_CYCLES, FP_DI_FUZZ_GRAPHS, '
    'FP_DI_FUZZ_STEPS)',
  );

  final temporalTriggers = <String, int>{
    for (final p in fpDiLifecycleSpec.properties) p.name: 0,
  };

  tearDownAll(() {
    print('lifecycle fuzz coverage: ${FuzzStats.summary()}');
    // A run without these events checks no invariant.
    final missing = [
      if (FuzzStats.initialized == 0) 'successful root initialize',
      if (FuzzStats.acquisitions == 0) 'completed create',
      if (FuzzStats.teardowns == 0) 'checked teardown',
      if (FuzzStats.transitions == 0) 'listener call of a transition',
      ...FuzzStats.missingFloors(),
    ];
    if (missing.isNotEmpty) {
      throw StateError(
        'The run had no ${missing.join(', no ')}; it does not reach every '
        'coverage floor. ${FuzzStats.summary()}',
      );
    }
    final vacuous = [
      for (final e in temporalTriggers.entries)
        if (e.value == 0) e.key,
    ];
    if (vacuous.isNotEmpty) {
      throw StateError(
        'Temporal oracle properties were vacuous across suite: '
        '${vacuous.join(', ')}',
      );
    }
  });

  for (var g = 0; g < graphs; g++) {
    final graph = buildGraph(seed, g);
    test('seed=$seed graph=$g', () async {
      final result = await runFuzzBehavior(
        graph,
        seed: graph.propertySeed,
        cycles: cycles,
        steps: steps,
        onFalsify: (failure) {
          final out = StringBuffer()
            ..writeln('=== lifecycle fuzz failure ===')
            ..writeln('run seed: $seed (FP_DI_FUZZ_SEED=$seed)')
            ..writeln('graph index: $g')
            ..writeln(graph.describe())
            ..writeln(shapeReport(graph))
            ..writeln('Violation: ${failure.violation.reason}')
            ..writeln('Reduced command sequence:');
          for (var i = 0; i < failure.minimalSteps.length; i++) {
            out.writeln('  ${i + 1}. ${failure.minimalSteps[i].description}');
          }
          print(out);
        },
      );
      final report = result.report;
      if (report != null) {
        for (final entry in report.coverage.entries) {
          temporalTriggers[entry.key] =
              (temporalTriggers[entry.key] ?? 0) + entry.value.triggers;
        }
      }
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
