import 'dart:io';

import 'package:membership_episode_example/membership_episode_generator.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// CLI target executed by `agents/scripts/temporal_hunt.dart`.
///
/// Flags:
///   `--profile shallow|guided` (default: guided)
///   `--bug none|purchase|hop`  (default: none)
///   `--seed <int>`             (default: 20261203)
///   `--runs <int>`             (optional override)
Future<void> main(List<String> args) async {
  var profile = 'guided';
  var bug = 'none';
  var seed = 20261203;
  int? runs;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--profile' when i + 1 < args.length:
        profile = args[++i];
      case '--bug' when i + 1 < args.length:
        bug = args[++i];
      case '--seed' when i + 1 < args.length:
        seed = int.parse(args[++i]);
      case '--runs' when i + 1 < args.length:
        runs = int.parse(args[++i]);
    }
  }

  final bugPurchase = bug == 'purchase';
  final bugHop = bug == 'hop';

  final generator = switch (profile) {
    'shallow' => buildShallowEpisodeGenerator(
      bugMissingTryFinallyOnPurchase: bugPurchase,
      bugSkipGenerationGuardOnHop: bugHop,
    ),
    'guided' => buildGuidedEpisodeGenerator(
      bugMissingTryFinallyOnPurchase: bugPurchase,
      bugSkipGenerationGuardOnHop: bugHop,
    ),
    _ => throw ArgumentError('Unknown profile: $profile'),
  };

  final result = await runTemporalGenerator(
    generator,
    seed: seed,
    runs: runs,
    throwOnFailure: false,
  );

  stdout.writeln(result.toJsonString());
}
