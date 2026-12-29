import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

import 'dangular_sm_hunt_generator.dart';

/// CLI entrypoint executed by `agents/scripts/temporal_hunt.dart`.
///
/// Flags:
///   `--profile shallow|guided` (default: guided)
///   `--seed <int>` (default: 2026)
///   `--runs <int>` (optional override)
Future<void> main(List<String> args) async {
  var profile = 'guided';
  var seed = 2026;
  int? runs;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--profile' when i + 1 < args.length:
        profile = args[++i];
      case '--seed' when i + 1 < args.length:
        seed = int.parse(args[++i]);
      case '--runs' when i + 1 < args.length:
        runs = int.parse(args[++i]);
    }
  }

  final generator = switch (profile) {
    'shallow' => buildShallowDangularSmGenerator(),
    'guided' => buildGuidedDangularSmGenerator(),
    _ => throw ArgumentError('Unknown profile: $profile'),
  };

  final result = await runTemporalGenerator(
    generator,
    seed: seed,
    runs: runs,
    maxSteps: profile == 'shallow' ? 10 : 14,
    throwOnFailure: false,
  );
  stdout.writeln(result.toJsonString());
}
