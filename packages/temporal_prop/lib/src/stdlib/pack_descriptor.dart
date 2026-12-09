/// Ownership tier for a temporal module or pack.
enum TemporalModuleTier {
  /// Zero-dependency Dart runtime fundamentals and generic protocols.
  coreStdlib,

  /// External `@types`-style model pack targeting an SDK or library.
  externalPack,

  /// First-party verification module bundled with a workspace engine.
  firstPartyBundled,
}

/// Metadata describing one reusable `TemporalModule` within a pack.
final class TemporalModuleDescriptor {
  /// Module name registered in `ComposedSystem`.
  final String moduleName;

  /// Name of the immutable state type `S` modeled by this module.
  final String stateTypeName;

  /// Abstraction profile enum values supported by this module.
  final List<String> profiles;

  /// Names of built-in `AlwaysProperty` invariants enforced by this module.
  final List<String> invariantNames;

  /// Names of built-in liveness properties enforced by this module.
  final List<String> livenessNames;

  /// Creates an immutable [TemporalModuleDescriptor].
  const TemporalModuleDescriptor({
    required this.moduleName,
    required this.stateTypeName,
    this.profiles = const [],
    this.invariantNames = const [],
    this.livenessNames = const [],
  });
}

/// Self-describing metadata for a pack of composable temporal modules.
final class TemporalPackDescriptor {
  /// Package or pack identifier (for example `'temporal_prop'`).
  final String id;

  /// Target package or runtime modeled by this pack (for example
  /// `'dart:async'`).
  final String targetPackage;

  /// Version constraint of [targetPackage] modeled by this pack.
  final String targetVersionConstraint;

  /// Ownership tier of this pack.
  final TemporalModuleTier tier;

  /// Modules supplied by this pack.
  final List<TemporalModuleDescriptor> modules;

  /// Creates an immutable [TemporalPackDescriptor].
  const TemporalPackDescriptor({
    required this.id,
    required this.targetPackage,
    required this.targetVersionConstraint,
    required this.tier,
    required this.modules,
  });
}

/// Descriptor for the built-in Tier 1 stdlib modules in `temporal_prop`.
const TemporalPackDescriptor temporalPropStdlibPack = TemporalPackDescriptor(
  id: 'temporal_prop.stdlib',
  targetPackage: 'dart:async',
  targetVersionConstraint: '>=3.10.0 <4.0.0',
  tier: TemporalModuleTier.coreStdlib,
  modules: [
    TemporalModuleDescriptor(
      moduleName: 'async',
      stateTypeName: 'DartAsyncState',
      profiles: ['awaitOnly', 'eventLoop'],
      invariantNames: ['boundedMicrotaskQueue'],
      livenessNames: ['microtaskQueueDrains'],
    ),
    TemporalModuleDescriptor(
      moduleName: 'stream',
      stateTypeName: 'StreamResourceState',
      profiles: ['lifecycleOnly', 'bufferedPause'],
      invariantNames: [
        'noAddAfterClose',
        'boundedPauseBuffer',
        'noSubscriptionLeakOnDispose',
      ],
      livenessNames: ['bufferedEventsDrainOnResume'],
    ),
    TemporalModuleDescriptor(
      moduleName: 'mediation',
      stateTypeName: 'MediationChannelState',
      profiles: ['fifo', 'reorderedAndStale'],
    ),
  ],
);
