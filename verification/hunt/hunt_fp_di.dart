import 'dart:io';

import 'package:fp_di/src/runtime/runtime_faults.dart';
import 'package:temporal_prop/temporal_prop.dart';

import 'fp_di_hunt_generator.dart';

/// CLI entrypoint executed by `agents/scripts/temporal_hunt.dart`.
///
/// Flags:
///   `--profile shallow|guided` (default: guided)
///   `--defect none|queueWithHolds` (default: none)
///   `--seed <int>` (default: 2026)
///   `--runs <int>` (optional override)
Future<void> main(List<String> args) async {
  var profile = 'guided';
  var defectName = 'none';
  var seed = 2026;
  int? runs;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--profile' when i + 1 < args.length:
        profile = args[++i];
      case '--defect' when i + 1 < args.length:
        defectName = args[++i];
      case '--seed' when i + 1 < args.length:
        seed = int.parse(args[++i]);
      case '--runs' when i + 1 < args.length:
        runs = int.parse(args[++i]);
    }
  }

  final defect = switch (defectName) {
    'none' => RuntimeDefect.none,
    'queueWithHolds' => RuntimeDefect.queueWithHolds,
    _ => throw ArgumentError('Unknown defect: $defectName'),
  };

  final generator = switch (profile) {
    'shallow' => buildShallowFpDiGenerator(defect: defect),
    'guided' => buildGuidedFpDiGenerator(defect: defect),
    _ => throw ArgumentError('Unknown profile: $profile'),
  };

  try {
    final result = await runTemporalGenerator(
      generator,
      seed: seed,
      runs: runs,
      throwOnFailure: false,
    );
    stdout.writeln(result.toJsonString());
  } finally {
    RuntimeFaults.reset();
  }
}
