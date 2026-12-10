import 'dart:math';

import 'async_fuzz_controller.dart';
import 'gen.dart';
import 'shrink_tree.dart';

/// Splits [createSeed] into independent PRNG streams for initial-state sampling
/// and VM construction so shrinking the initial value stays uncorrelated with
/// random draws inside the VM factory.
({int initialSeed, int vmRngSeed}) splitCreateSeed(int createSeed) {
  final split = Random(createSeed);
  return (
    initialSeed: split.nextInt(0x7fffffff),
    vmRngSeed: split.nextInt(0x7fffffff),
  );
}

/// Package-internal type-erased contract for generating, replaying, and
/// shrinking a typed initial VM state alongside stateful `TemporalGenerator`
/// steps.
abstract interface class InitialStateSpec<VM> {
  /// Size budget used to sample the initial-state [Gen].
  int get initialStateSize;

  /// Instantiates [VM] deterministically from [createSeed], [size], and
  /// [shrinkPath].
  VM createInstance(
    int createSeed,
    int size,
    List<int> shrinkPath,
    AsyncFuzzController fuzz,
  );

  /// Fallback RNG-only constructor exposed as `TemporalGenerator.create`.
  VM createFromRng(Random rng, AsyncFuzzController fuzz);

  /// Returns a human-readable string describing the resolved initial value.
  String describeValue(int createSeed, int size, List<int> shrinkPath);

  /// Walks the initial-state Rose tree lazily up to [maxSteps] to minimize the
  /// initial value while preserving the target violation.
  Future<({List<int> shrinkPath, String description, bool shrank})>
  shrinkInitialState({
    required int createSeed,
    required int size,
    required List<int> currentPath,
    required Future<bool> Function(List<int> candidatePath) reproduces,
    required int maxSteps,
  });
}

/// Typed implementation of [InitialStateSpec] preserving `Init` inside the
/// private strategy while keeping `TemporalGenerator<VM>` single-generic.
final class TypedInitialStateSpec<VM, Init> implements InitialStateSpec<VM> {
  /// Generator for initial VM configuration/state values.
  final Gen<Init> initialState;

  /// VM factory receiving the generated initial state.
  final VM Function(Init initial, Random rng, AsyncFuzzController fuzz) create;

  @override
  final int initialStateSize;

  /// Creates a [TypedInitialStateSpec].
  const TypedInitialStateSpec(
    this.initialState,
    this.create,
    this.initialStateSize,
  );

  ShrinkTree<Init> _resolveTree(
    int createSeed,
    int size,
    List<int> shrinkPath,
  ) {
    var node = initialState.generate(
      Random(splitCreateSeed(createSeed).initialSeed),
      size: size,
    );
    for (final idx in shrinkPath) {
      node = node.children.elementAt(idx);
    }
    return node;
  }

  @override
  VM createInstance(
    int createSeed,
    int size,
    List<int> shrinkPath,
    AsyncFuzzController fuzz,
  ) {
    final initValue = _resolveTree(createSeed, size, shrinkPath).value;
    final vmRng = Random(splitCreateSeed(createSeed).vmRngSeed);
    return create(initValue, vmRng, fuzz);
  }

  @override
  VM createFromRng(Random rng, AsyncFuzzController fuzz) {
    final initValue = initialState.generate(rng, size: initialStateSize).value;
    return create(initValue, rng, fuzz);
  }

  @override
  String describeValue(int createSeed, int size, List<int> shrinkPath) =>
      '${_resolveTree(createSeed, size, shrinkPath).value}';

  @override
  Future<({List<int> shrinkPath, String description, bool shrank})>
  shrinkInitialState({
    required int createSeed,
    required int size,
    required List<int> currentPath,
    required Future<bool> Function(List<int> candidatePath) reproduces,
    required int maxSteps,
  }) async {
    var node = _resolveTree(createSeed, size, currentPath);
    final path = List<int>.of(currentPath);
    var stepsUsed = 0;
    while (stepsUsed < maxSteps) {
      var childIdx = 0;
      var advanced = false;
      for (final child in node.children) {
        final nextPath = List<int>.unmodifiable([...path, childIdx]);
        if (await reproduces(nextPath)) {
          node = child;
          path.add(childIdx);
          stepsUsed++;
          advanced = true;
          break;
        }
        childIdx++;
      }
      if (!advanced) break;
    }
    return (
      shrinkPath: List<int>.unmodifiable(path),
      description: '${node.value}',
      shrank: stepsUsed > 0,
    );
  }
}
