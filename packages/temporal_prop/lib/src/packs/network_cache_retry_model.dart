import '../formula/temporal_expr.dart';
import '../formula/temporal_property.dart';
import '../model_checker/model_spec.dart';
import '../stdlib/composed_system.dart';
import '../stdlib/pack_descriptor.dart';

/// Abstraction profile for [NetworkCacheRetryModel].
enum NetworkProfile {
  /// Single-flight FIFO completions without response reordering.
  singleFlight,

  /// Out-of-order network responses, offline drops, and optimistic writes.
  reorderedRetry,
}

/// Abstract connectivity state modeled by [NetworkCacheRetryModel].
enum ConnectivityPhase {
  /// Network requests can reach the server.
  online,

  /// Device is offline and requests cannot succeed.
  offline,
}

/// Abstract cache freshness state modeled by [NetworkCacheRetryModel].
enum CacheFreshness {
  /// No cached payload is stored.
  empty,

  /// Cached payload matches the latest applied server response.
  fresh,

  /// Cached payload is stale pending revalidation.
  stale,

  /// Cached payload was explicitly invalidated.
  invalidated,
}

/// Immutable state of a network request, cache, and optimistic mutation flow.
final class NetworkCacheRetryState {
  static const Object _unchanged = Object();

  /// Current device connectivity state.
  final ConnectivityPhase connectivity;

  /// Current cache freshness state.
  final CacheFreshness cache;

  /// Latest monotonically increasing request generation issued so far.
  final int currentGeneration;

  /// Generations of requests currently in flight.
  final List<int> inFlightGenerations;

  /// Generation currently committed in the visible cache/UI state.
  final int appliedVersion;

  /// Generation of a pending optimistic write awaiting server confirmation.
  final int? pendingOptimisticGeneration;

  /// Version committed immediately before [pendingOptimisticGeneration] began.
  final int? preOptimisticVersion;

  /// Safety latch tripped if an older generation overwrites a newer version.
  final bool staleGenerationOverwrite;

  /// Safety latch tripped if an optimistic rollback reverts a newer commit.
  final bool corruptedOptimisticRollback;

  /// Creates an immutable [NetworkCacheRetryState].
  NetworkCacheRetryState({
    this.connectivity = ConnectivityPhase.online,
    this.cache = CacheFreshness.empty,
    this.currentGeneration = 0,
    List<int> inFlightGenerations = const [],
    this.appliedVersion = 0,
    this.pendingOptimisticGeneration,
    this.preOptimisticVersion,
    this.staleGenerationOverwrite = false,
    this.corruptedOptimisticRollback = false,
  }) : inFlightGenerations = List<int>.unmodifiable(inFlightGenerations);

  /// Returns a copy of this state with the given fields replaced.
  NetworkCacheRetryState copyWith({
    ConnectivityPhase? connectivity,
    CacheFreshness? cache,
    int? currentGeneration,
    List<int>? inFlightGenerations,
    int? appliedVersion,
    Object? pendingOptimisticGeneration = _unchanged,
    Object? preOptimisticVersion = _unchanged,
    bool? staleGenerationOverwrite,
    bool? corruptedOptimisticRollback,
  }) => NetworkCacheRetryState(
    connectivity: connectivity ?? this.connectivity,
    cache: cache ?? this.cache,
    currentGeneration: currentGeneration ?? this.currentGeneration,
    inFlightGenerations: inFlightGenerations ?? this.inFlightGenerations,
    appliedVersion: appliedVersion ?? this.appliedVersion,
    pendingOptimisticGeneration:
        identical(pendingOptimisticGeneration, _unchanged)
        ? this.pendingOptimisticGeneration
        : pendingOptimisticGeneration as int?,
    preOptimisticVersion: identical(preOptimisticVersion, _unchanged)
        ? this.preOptimisticVersion
        : preOptimisticVersion as int?,
    staleGenerationOverwrite:
        staleGenerationOverwrite ?? this.staleGenerationOverwrite,
    corruptedOptimisticRollback:
        corruptedOptimisticRollback ?? this.corruptedOptimisticRollback,
  );

  /// Applies a response for [generation] removed from [inFlightGenerations].
  ///
  /// When [guardGeneration] is `false`, stale responses latch
  /// [staleGenerationOverwrite] if a newer generation was already applied.
  NetworkCacheRetryState applyReply(
    int generation, {
    bool guardGeneration = true,
  }) {
    final remaining = <int>[
      for (final g in inFlightGenerations)
        if (g != generation) g,
    ];
    final isStale = generation < appliedVersion;
    final clearsOptimistic = pendingOptimisticGeneration == generation;
    if (isStale && guardGeneration) {
      return copyWith(
        inFlightGenerations: remaining,
        pendingOptimisticGeneration: clearsOptimistic
            ? null
            : pendingOptimisticGeneration,
        preOptimisticVersion: clearsOptimistic ? null : preOptimisticVersion,
      );
    }
    return copyWith(
      inFlightGenerations: remaining,
      cache: CacheFreshness.fresh,
      appliedVersion: generation,
      pendingOptimisticGeneration: clearsOptimistic
          ? null
          : pendingOptimisticGeneration,
      preOptimisticVersion: clearsOptimistic ? null : preOptimisticVersion,
      staleGenerationOverwrite: staleGenerationOverwrite || isStale,
    );
  }

  /// Resolves a failed request for [generation], optionally rolling back an
  /// optimistic mutation when [guardRollback] is respected.
  NetworkCacheRetryState failReply(
    int generation, {
    bool guardRollback = true,
  }) {
    final remaining = <int>[
      for (final g in inFlightGenerations)
        if (g != generation) g,
    ];
    if (pendingOptimisticGeneration != generation) {
      return copyWith(inFlightGenerations: remaining);
    }
    final corrupted = appliedVersion != generation;
    if (corrupted && guardRollback) {
      return copyWith(
        inFlightGenerations: remaining,
        pendingOptimisticGeneration: null,
        preOptimisticVersion: null,
      );
    }
    return copyWith(
      inFlightGenerations: remaining,
      appliedVersion: preOptimisticVersion ?? appliedVersion,
      pendingOptimisticGeneration: null,
      preOptimisticVersion: null,
      corruptedOptimisticRollback: corruptedOptimisticRollback || corrupted,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NetworkCacheRetryState &&
          connectivity == other.connectivity &&
          cache == other.cache &&
          currentGeneration == other.currentGeneration &&
          _intListEquals(inFlightGenerations, other.inFlightGenerations) &&
          appliedVersion == other.appliedVersion &&
          pendingOptimisticGeneration == other.pendingOptimisticGeneration &&
          preOptimisticVersion == other.preOptimisticVersion &&
          staleGenerationOverwrite == other.staleGenerationOverwrite &&
          corruptedOptimisticRollback == other.corruptedOptimisticRollback;

  @override
  int get hashCode => Object.hash(
    connectivity,
    cache,
    currentGeneration,
    Object.hashAll(inFlightGenerations),
    appliedVersion,
    pendingOptimisticGeneration,
    preOptimisticVersion,
    staleGenerationOverwrite,
    corruptedOptimisticRollback,
  );

  @override
  String toString() {
    final opt = pendingOptimisticGeneration;
    return 'Network(${connectivity.name}, cache=${cache.name}, '
        'gen=$currentGeneration, inFlight=$inFlightGenerations, '
        'applied=$appliedVersion'
        '${opt != null ? ', opt=$opt' : ''}'
        '${staleGenerationOverwrite ? ', STALE_OVERWRITE!' : ''}'
        '${corruptedOptimisticRollback ? ', CORRUPT_ROLLBACK!' : ''})';
  }
}

/// Tier 2 pure-Dart reference protocol pack modeling network response
/// reordering, cache invalidation, and optimistic mutation rollback.
final class NetworkCacheRetryModel
    extends TemporalModule<NetworkCacheRetryState> {
  @override
  final String name;

  /// Abstraction profile controlling response reordering and optimistic writes.
  final NetworkProfile profile;

  /// Maximum monotonic request generations explored by the finite model.
  final int maxGeneration;

  /// Maximum concurrent in-flight requests allowed by the model.
  final int maxInFlight;

  /// Creates a [NetworkCacheRetryModel].
  NetworkCacheRetryModel({
    this.name = 'network',
    this.profile = NetworkProfile.singleFlight,
    this.maxGeneration = 2,
    this.maxInFlight = 2,
  }) : assert(maxGeneration >= 1),
       assert(maxInFlight >= 1);

  @override
  Iterable<NetworkCacheRetryState> initialStates() => [
    NetworkCacheRetryState(),
  ];

  @override
  List<ModelAction<NetworkCacheRetryState>> get actions => [
    ModelAction<NetworkCacheRetryState>.deterministic(
      name: 'fetch',
      guard: (s) =>
          s.connectivity == ConnectivityPhase.online &&
          s.currentGeneration < maxGeneration &&
          s.inFlightGenerations.length < maxInFlight &&
          (profile == NetworkProfile.reorderedRetry ||
              s.inFlightGenerations.isEmpty),
      step: (s) {
        final nextGen = s.currentGeneration + 1;
        return s.copyWith(
          currentGeneration: nextGen,
          inFlightGenerations: [...s.inFlightGenerations, nextGen],
        );
      },
    ),
    if (profile == NetworkProfile.reorderedRetry)
      ModelAction<NetworkCacheRetryState>.deterministic(
        name: 'optimisticWrite',
        guard: (s) =>
            s.connectivity == ConnectivityPhase.online &&
            s.currentGeneration < maxGeneration &&
            s.inFlightGenerations.length < maxInFlight &&
            s.pendingOptimisticGeneration == null,
        step: (s) {
          final nextGen = s.currentGeneration + 1;
          return s.copyWith(
            currentGeneration: nextGen,
            inFlightGenerations: [...s.inFlightGenerations, nextGen],
            appliedVersion: nextGen,
            pendingOptimisticGeneration: nextGen,
            preOptimisticVersion: s.appliedVersion,
            cache: CacheFreshness.stale,
          );
        },
      ),
    ModelAction.nondet<NetworkCacheRetryState, int>(
      name: 'replySuccess',
      guard: (s) =>
          s.connectivity == ConnectivityPhase.online &&
          s.inFlightGenerations.isNotEmpty,
      choices: (s) => profile == NetworkProfile.singleFlight
          ? [s.inFlightGenerations.first]
          : s.inFlightGenerations,
      step: (s, gen) => s.applyReply(gen, guardGeneration: true),
    ),
    ModelAction.nondet<NetworkCacheRetryState, int>(
      name: 'replyError',
      guard: (s) => s.inFlightGenerations.isNotEmpty,
      choices: (s) => profile == NetworkProfile.singleFlight
          ? [s.inFlightGenerations.first]
          : s.inFlightGenerations,
      step: (s, gen) => s.failReply(gen, guardRollback: true),
    ),
    ModelAction<NetworkCacheRetryState>.deterministic(
      name: 'goOffline',
      guard: (s) => s.connectivity == ConnectivityPhase.online,
      step: (s) => s.copyWith(connectivity: ConnectivityPhase.offline),
    ),
    ModelAction<NetworkCacheRetryState>.deterministic(
      name: 'goOnline',
      guard: (s) => s.connectivity == ConnectivityPhase.offline,
      step: (s) => s.copyWith(connectivity: ConnectivityPhase.online),
    ),
    ModelAction<NetworkCacheRetryState>.deterministic(
      name: 'invalidateCache',
      guard: (s) =>
          s.cache != CacheFreshness.empty &&
          s.cache != CacheFreshness.invalidated,
      step: (s) => s.copyWith(cache: CacheFreshness.invalidated),
    ),
  ];

  @override
  List<FairnessConstraint> get fairness => [
    FairnessConstraint.weakFair('replySuccess'),
    FairnessConstraint.weakFair('replyError'),
  ];

  @override
  List<AlwaysProperty<NetworkCacheRetryState>> get invariants => [
    TemporalProperty.always(
      'noStaleGenerationOverwrite',
      prop<NetworkCacheRetryState>(
        (s) => !s.staleGenerationOverwrite,
        label: '!staleGenerationOverwrite',
      ),
    ),
    TemporalProperty.always(
      'noCorruptedOptimisticRollback',
      prop<NetworkCacheRetryState>(
        (s) => !s.corruptedOptimisticRollback,
        label: '!corruptedOptimisticRollback',
      ),
    ),
  ];

  @override
  List<TemporalProperty<NetworkCacheRetryState>> get liveness => [
    TemporalProperty.leadsTo(
      'inFlightRequestsSettle',
      prop<NetworkCacheRetryState>(
        (s) => s.inFlightGenerations.isNotEmpty,
        label: 'inFlightGenerations.isNotEmpty',
      ),
      prop<NetworkCacheRetryState>(
        (s) => s.inFlightGenerations.isEmpty,
        label: 'inFlightGenerations.isEmpty',
      ),
    ),
  ];
}

/// Pack descriptor for [NetworkCacheRetryModel].
const TemporalPackDescriptor temporalPropNetworkPack = TemporalPackDescriptor(
  id: 'temporal_prop.network',
  targetPackage: 'http_cache_protocol',
  targetVersionConstraint: '>=1.0.0 <2.0.0',
  tier: TemporalModuleTier.externalPack,
  modules: [
    TemporalModuleDescriptor(
      moduleName: 'network',
      stateTypeName: 'NetworkCacheRetryState',
      profiles: ['singleFlight', 'reorderedRetry'],
      invariantNames: [
        'noStaleGenerationOverwrite',
        'noCorruptedOptimisticRollback',
      ],
      livenessNames: ['inFlightRequestsSettle'],
    ),
  ],
);

bool _intListEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
