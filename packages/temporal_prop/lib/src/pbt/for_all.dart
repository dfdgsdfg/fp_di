import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'gen.dart';

/// Execution context passed to [forAllGuided] properties for Ephyra-style
/// distribution observability (`classify` and `tag`).
final class ForAllContext {
  final void Function(String label) _onClassify;
  final void Function(String category, String value) _onTag;

  /// Creates a [ForAllContext] forwarding hits to [onClassify] and [onTag].
  const ForAllContext({
    required void Function(String label) onClassify,
    required void Function(String category, String value) onTag,
  }) : _onClassify = onClassify,
       _onTag = onTag;

  /// Records a QuickCheck/Ephyra-style classification hit.
  void classify(String label) => _onClassify(label);

  /// Records a categorical distribution observation.
  void tag(String category, String value) => _onTag(category, value);
}

/// Summary report returned when [forAll], [forAllAsync], or [forAllGuided]
/// passes all trials.
final class PropertyCheckReport {
  /// Master seed used for the property run.
  final int seed;

  /// Total number of trials executed.
  final int runsCompleted;

  /// Counts of classification labels recorded via [ForAllContext.classify].
  final Map<String, int> classifications;

  /// Categorical tag histograms recorded via [ForAllContext.tag].
  final Map<String, Map<String, int>> tags;

  /// Creates a [PropertyCheckReport].
  const PropertyCheckReport({
    required this.seed,
    required this.runsCompleted,
    this.classifications = const {},
    this.tags = const {},
  });

  /// Serializes this report to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'seed': seed,
    'runsCompleted': runsCompleted,
    'classifications': classifications,
    'tags': tags,
  };

  /// Returns a pretty-printed JSON representation of this report.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human-readable summary of the passing property run.
  String formatSummary() {
    final buf = StringBuffer()
      ..writeln('[ForAll] PASSED: $runsCompleted runs (seed=$seed)');
    if (classifications.isNotEmpty) {
      buf.writeln('  Classifications: $classifications');
    }
    if (tags.isNotEmpty) {
      buf.writeln('  Tags: $tags');
    }
    return buf.toString();
  }
}

/// Raised when a stateless property check ([forAll], [forAllAsync],
/// [forAllGuided]) fails, including the shrunk counterexample and seed.
final class StatelessPropertyFailure<T> extends AssertionError {
  /// Master seed of the failing property run.
  final int seed;

  /// Zero-based index of the failing trial.
  final int runIndex;

  /// Original sampled value that first triggered the failure.
  final T originalValue;

  /// Minimal failing value discovered during Rose-tree shrinking.
  final T shrunkValue;

  /// Number of shrink moves performed from [originalValue] to [shrunkValue].
  final int shrinkSteps;

  /// Underlying error or assertion raised by the property body.
  final Object cause;

  /// Stack trace from the failing evaluation on [shrunkValue].
  final StackTrace causeStackTrace;

  /// Creates a [StatelessPropertyFailure].
  StatelessPropertyFailure({
    required this.seed,
    required this.runIndex,
    required this.originalValue,
    required this.shrunkValue,
    required this.shrinkSteps,
    required this.cause,
    required this.causeStackTrace,
  }) : super(
         '[StatelessPropertyFailure] seed=$seed, run=#$runIndex '
         '(shrinkSteps=$shrinkSteps)\n'
         '  Original: $originalValue\n'
         '  Shrunk:   $shrunkValue\n'
         '  Cause:    $cause',
       );
}

/// Raised when one or more labels listed in `requireClassified` recorded zero
/// hits across all runs of [forAllGuided].
final class PropertyVacuityFailure extends AssertionError {
  /// Master seed of the property run.
  final int seed;

  /// Required classification labels that never fired.
  final List<String> missingLabels;

  /// Full report from the vacuous run.
  final PropertyCheckReport report;

  /// Creates a [PropertyVacuityFailure].
  PropertyVacuityFailure({
    required this.seed,
    required this.missingLabels,
    required this.report,
  }) : super(
         '[PropertyVacuityFailure] seed=$seed\n'
         '  Required classifications were never hit: '
         '${missingLabels.join(', ')}',
       );
}

/// Runs synchronous stateless property [property] over [runs] samples of [gen].
///
/// Throws [StatelessPropertyFailure] on failure with greedy Rose-tree
/// shrinking bounded by [maxShrinkSteps].
PropertyCheckReport forAll<T>(
  Gen<T> gen,
  void Function(T value) property, {
  int runs = 100,
  int? seed,
  int maxSize = 64,
  bool shrink = true,
  int maxShrinkSteps = 200,
}) {
  assert(runs > 0, 'runs must be positive');
  assert(maxSize >= 0, 'maxSize must be non-negative');
  assert(maxShrinkSteps >= 0, 'maxShrinkSteps must be non-negative');

  final effectiveSeed =
      seed ?? DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  final masterRng = Random(effectiveSeed);

  for (var runIndex = 0; runIndex < runs; runIndex++) {
    final trialSeed = masterRng.nextInt(0x7fffffff);
    final size = _trialSize(runIndex, runs, maxSize);
    final rootTree = gen.generate(Random(trialSeed), size: size);

    final initialError = _trySync(property, rootTree.value);
    if (initialError == null) continue;

    var currentTree = rootTree;
    var lastFailure = initialError;
    var steps = 0;
    if (shrink) {
      while (steps < maxShrinkSteps) {
        var foundSmaller = false;
        for (final child in currentTree.children) {
          final childFailure = _trySync(property, child.value);
          if (childFailure != null) {
            currentTree = child;
            lastFailure = childFailure;
            steps++;
            foundSmaller = true;
            break;
          }
        }
        if (!foundSmaller) break;
      }
    }

    throw StatelessPropertyFailure<T>(
      seed: effectiveSeed,
      runIndex: runIndex,
      originalValue: rootTree.value,
      shrunkValue: currentTree.value,
      shrinkSteps: steps,
      cause: lastFailure.$1,
      causeStackTrace: lastFailure.$2,
    );
  }

  return PropertyCheckReport(seed: effectiveSeed, runsCompleted: runs);
}

/// Runs asynchronous stateless property [property] over [runs] samples of
/// [gen].
Future<PropertyCheckReport> forAllAsync<T>(
  Gen<T> gen,
  FutureOr<void> Function(T value) property, {
  int runs = 100,
  int? seed,
  int maxSize = 64,
  bool shrink = true,
  int maxShrinkSteps = 200,
}) => forAllGuided<T>(
  gen,
  (value, _) => property(value),
  runs: runs,
  seed: seed,
  maxSize: maxSize,
  shrink: shrink,
  maxShrinkSteps: maxShrinkSteps,
);

/// Runs guided synchronous or asynchronous property [property] over [runs]
/// samples of [gen], collecting `classify`/`tag` histograms and enforcing
/// [requireClassified] vacuity checks.
Future<PropertyCheckReport> forAllGuided<T>(
  Gen<T> gen,
  FutureOr<void> Function(T value, ForAllContext ctx) property, {
  int runs = 100,
  int? seed,
  int maxSize = 64,
  bool shrink = true,
  int maxShrinkSteps = 200,
  List<String> requireClassified = const [],
}) async {
  assert(runs > 0, 'runs must be positive');
  assert(maxSize >= 0, 'maxSize must be non-negative');
  assert(maxShrinkSteps >= 0, 'maxShrinkSteps must be non-negative');

  final effectiveSeed =
      seed ?? DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  final masterRng = Random(effectiveSeed);
  final classifications = <String, int>{};
  final tags = <String, Map<String, int>>{};

  final ctx = ForAllContext(
    onClassify: (label) {
      classifications[label] = (classifications[label] ?? 0) + 1;
    },
    onTag: (category, value) {
      final bucket = tags.putIfAbsent(category, () => <String, int>{});
      bucket[value] = (bucket[value] ?? 0) + 1;
    },
  );
  final noopCtx = ForAllContext(onClassify: (_) {}, onTag: (_, _) {});

  for (var runIndex = 0; runIndex < runs; runIndex++) {
    final trialSeed = masterRng.nextInt(0x7fffffff);
    final size = _trialSize(runIndex, runs, maxSize);
    final rootTree = gen.generate(Random(trialSeed), size: size);

    final initialError = await _tryAsync(property, rootTree.value, ctx);
    if (initialError == null) continue;

    var currentTree = rootTree;
    var lastFailure = initialError;
    var steps = 0;
    if (shrink) {
      while (steps < maxShrinkSteps) {
        var foundSmaller = false;
        for (final child in currentTree.children) {
          final childFailure = await _tryAsync(property, child.value, noopCtx);
          if (childFailure != null) {
            currentTree = child;
            lastFailure = childFailure;
            steps++;
            foundSmaller = true;
            break;
          }
        }
        if (!foundSmaller) break;
      }
    }

    throw StatelessPropertyFailure<T>(
      seed: effectiveSeed,
      runIndex: runIndex,
      originalValue: rootTree.value,
      shrunkValue: currentTree.value,
      shrinkSteps: steps,
      cause: lastFailure.$1,
      causeStackTrace: lastFailure.$2,
    );
  }

  final report = PropertyCheckReport(
    seed: effectiveSeed,
    runsCompleted: runs,
    classifications: Map<String, int>.unmodifiable(classifications),
    tags: Map<String, Map<String, int>>.unmodifiable({
      for (final entry in tags.entries)
        entry.key: Map<String, int>.unmodifiable(entry.value),
    }),
  );

  if (requireClassified.isNotEmpty) {
    final missing = [
      for (final label in requireClassified)
        if ((classifications[label] ?? 0) == 0) label,
    ];
    if (missing.isNotEmpty) {
      throw PropertyVacuityFailure(
        seed: effectiveSeed,
        missingLabels: missing,
        report: report,
      );
    }
  }

  return report;
}

int _trialSize(int runIndex, int runs, int maxSize) {
  if (runs <= 1 || maxSize <= 0) return maxSize;
  if (runIndex == 0) return 0;
  return ((runIndex * maxSize) ~/ max(1, runs - 1)).clamp(1, maxSize);
}

(Object, StackTrace)? _trySync<T>(void Function(T value) property, T value) {
  try {
    property(value);
    return null;
  } catch (err, st) {
    return (err, st);
  }
}

Future<(Object, StackTrace)?> _tryAsync<T>(
  FutureOr<void> Function(T value, ForAllContext ctx) property,
  T value,
  ForAllContext ctx,
) async {
  try {
    await property(value, ctx);
    return null;
  } catch (err, st) {
    return (err, st);
  }
}

/// Package-internal shard result returned by [runForAllShard].
sealed class ForAllShardOutcome {
  /// Creates a shard outcome.
  const ForAllShardOutcome();
}

/// Passing shard counters returned by [runForAllShard].
final class ForAllShardPass extends ForAllShardOutcome {
  /// Number of trials executed by this shard.
  final int runsCompleted;

  /// Classification hit counts observed in this shard.
  final Map<String, int> classifications;

  /// Tag histograms observed in this shard.
  final Map<String, Map<String, int>> tags;

  /// Creates a passing shard outcome.
  const ForAllShardPass({
    required this.runsCompleted,
    required this.classifications,
    required this.tags,
  });
}

/// Failing trial locator returned by [runForAllShard] for local replay.
final class ForAllShardFailure extends ForAllShardOutcome {
  /// Zero-based global trial index that failed.
  final int runIndex;

  /// Per-trial seed passed to `Gen.generate`.
  final int trialSeed;

  /// Size budget used for this failing trial.
  final int size;

  /// Creates a failing shard outcome.
  const ForAllShardFailure({
    required this.runIndex,
    required this.trialSeed,
    required this.size,
  });
}

/// Executes a contiguous shard `[startRunIndex, endRunIndex)` of stateless
/// trials using exact global seed progression without local shrinking.
Future<ForAllShardOutcome> runForAllShard<T>({
  required Gen<T> gen,
  required FutureOr<void> Function(T value, ForAllContext ctx) property,
  required int effectiveSeed,
  required int totalRuns,
  required int startRunIndex,
  required int endRunIndex,
  required int maxSize,
}) async {
  final masterRng = Random(effectiveSeed);
  for (var i = 0; i < startRunIndex; i++) {
    masterRng.nextInt(0x7fffffff);
  }

  final classifications = <String, int>{};
  final tags = <String, Map<String, int>>{};
  final ctx = ForAllContext(
    onClassify: (label) {
      classifications[label] = (classifications[label] ?? 0) + 1;
    },
    onTag: (category, value) {
      final bucket = tags.putIfAbsent(category, () => <String, int>{});
      bucket[value] = (bucket[value] ?? 0) + 1;
    },
  );

  for (var runIndex = startRunIndex; runIndex < endRunIndex; runIndex++) {
    final trialSeed = masterRng.nextInt(0x7fffffff);
    final size = _trialSize(runIndex, totalRuns, maxSize);
    final rootTree = gen.generate(Random(trialSeed), size: size);
    final initialError = await _tryAsync(property, rootTree.value, ctx);
    if (initialError != null) {
      return ForAllShardFailure(
        runIndex: runIndex,
        trialSeed: trialSeed,
        size: size,
      );
    }
  }

  return ForAllShardPass(
    runsCompleted: endRunIndex - startRunIndex,
    classifications: classifications,
    tags: tags,
  );
}

/// Replays and greedily shrinks a single failing stateless trial on the calling
/// isolate so non-sendable values or errors never cross `SendPort`.
Future<Never> replayForAllFailure<T>({
  required Gen<T> gen,
  required FutureOr<void> Function(T value, ForAllContext ctx) property,
  required int effectiveSeed,
  required int runIndex,
  required int trialSeed,
  required int size,
  required bool shrink,
  required int maxShrinkSteps,
}) async {
  final noopCtx = ForAllContext(onClassify: (_) {}, onTag: (_, _) {});
  final rootTree = gen.generate(Random(trialSeed), size: size);
  final initialError = await _tryAsync(property, rootTree.value, noopCtx);
  if (initialError == null) {
    throw StateError(
      'Failed to replay stateless failure at run #$runIndex '
      '(seed=$effectiveSeed, trialSeed=$trialSeed)',
    );
  }

  var currentTree = rootTree;
  var lastFailure = initialError;
  var steps = 0;
  if (shrink) {
    while (steps < maxShrinkSteps) {
      var foundSmaller = false;
      for (final child in currentTree.children) {
        final childFailure = await _tryAsync(property, child.value, noopCtx);
        if (childFailure != null) {
          currentTree = child;
          lastFailure = childFailure;
          steps++;
          foundSmaller = true;
          break;
        }
      }
      if (!foundSmaller) break;
    }
  }

  throw StatelessPropertyFailure<T>(
    seed: effectiveSeed,
    runIndex: runIndex,
    originalValue: rootTree.value,
    shrunkValue: currentTree.value,
    shrinkSteps: steps,
    cause: lastFailure.$1,
    causeStackTrace: lastFailure.$2,
  );
}
