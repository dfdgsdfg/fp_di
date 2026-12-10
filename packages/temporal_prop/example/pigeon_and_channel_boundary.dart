import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';

typedef _ChannelClientState = ({
  int latestGeneration,
  String? activeTrack,
  int? activeGeneration,
});
typedef _ChannelSpec =
    TemporalSpec<_ChannelClientState, void, String, void, void>;

final _ChannelSpec _channelSpec = TemporalSpec.all([
  _ChannelSpec.invariant(
    'ActiveMatchesLatestGeneration',
    holds: (s) =>
        s.state!.activeGeneration == null ||
        s.state!.activeGeneration == s.state!.latestGeneration,
  ),
]);

typedef _BoundaryClientState = ({int latestGen, int? activeGen});

final class _ClientModule extends TemporalModule<_BoundaryClientState> {
  @override
  String get name => 'client';

  @override
  Iterable<_BoundaryClientState> initialStates() => const [
    (latestGen: 0, activeGen: null),
  ];

  @override
  List<ModelAction<_BoundaryClientState>> get actions => const [];
}

TemporalModel<ComposedState> _buildBoundaryModel({
  required bool checkGeneration,
}) {
  return ComposedSystem.compose(
    name: checkGeneration ? 'SafePigeonBoundary' : 'BuggyStaleCallbackBoundary',
    modules: [
      MediationChannelModel(
        name: 'channel',
        profile: MediationProfile.reorderedAndStale,
        maxPendingReplies: 3,
      ),
      _ClientModule(),
    ],
    syncActions: [
      ModelAction<ComposedState>.deterministic(
        name: 'sendPlay',
        guard: (cs) {
          final ch = cs.stateOf<MediationChannelState>('channel');
          final client = cs.stateOf<_BoundaryClientState>('client');
          return client.latestGen < 2 &&
              ch.inFlightRequests.length + ch.pendingReplies.length < 3;
        },
        step: (cs) {
          final ch = cs.stateOf<MediationChannelState>('channel');
          final client = cs.stateOf<_BoundaryClientState>('client');
          final nextGen = client.latestGen + 1;
          return cs.withModules({
            'channel': ch.sendRequest(
              MediationRequest(
                kind: 'play',
                targetId: 't$nextGen',
                generation: nextGen,
              ),
            ),
            'client': (latestGen: nextGen, activeGen: null),
          });
        },
      ),
      ModelAction<ComposedState>.deterministic(
        name: 'handleReply',
        guard: (cs) => cs
            .stateOf<MediationChannelState>('channel')
            .pendingReplies
            .isNotEmpty,
        step: (cs) {
          final ch = cs.stateOf<MediationChannelState>('channel');
          final client = cs.stateOf<_BoundaryClientState>('client');
          final reply = ch.pendingReplies.first;
          final stale = checkGeneration && reply.generation != client.latestGen;
          final nextActive = (!stale && reply.kind == 'activated')
              ? reply.generation
              : (!stale && reply.kind == 'authRequired')
              ? null
              : client.activeGen;
          return cs.withModules({
            'channel': ch.consumeReply(0),
            'client': (latestGen: client.latestGen, activeGen: nextActive),
          });
        },
      ),
    ],
    invariants: [
      TemporalProperty.invariant('ActiveMatchesLatestGeneration', (cs) {
        final client = cs.stateOf<_BoundaryClientState>('client');
        return client.activeGen == null || client.activeGen == client.latestGen;
      }),
    ],
  );
}

final class _PigeonChannelClient {
  _PigeonChannelClient({required this.checkGeneration}) {
    monitor = _channelSpec.createMonitor(name: 'PigeonChannelClient')
      ..onCreate(initialState: state);
  }

  final bool checkGeneration;
  late final TemporalMonitor<_ChannelClientState, void, String, void, void>
  monitor;

  int _latestGeneration = 0;
  String? _activeTrack;
  int? _activeGeneration;
  bool _disposed = false;

  _ChannelClientState get state => (
    latestGeneration: _latestGeneration,
    activeTrack: _activeTrack,
    activeGeneration: _activeGeneration,
  );

  int sendPlay(String trackSlug) {
    _latestGeneration++;
    _activeTrack = null;
    _activeGeneration = null;
    monitor.onStateChange(state, event: 'Play($trackSlug)');
    return _latestGeneration;
  }

  void onNativeActivatedCallback(int generation, String trackSlug) {
    if (_disposed) return;
    if (checkGeneration && generation != _latestGeneration) {
      monitor.onStateChange(state, event: 'IgnoreStaleCallback($generation)');
      return;
    }
    _activeTrack = trackSlug;
    _activeGeneration = generation;
    monitor.onStateChange(state, event: 'NativeActivated($generation)');
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    monitor.onDispose();
  }
}

TemporalGenerator<_PigeonChannelClient> _buildClientGenerator({
  required bool checkGeneration,
}) => TemporalGenerator<_PigeonChannelClient>(
  name: checkGeneration ? 'SafePigeonClient' : 'BuggyStalePigeonClient',
  create: (_, _) => _PigeonChannelClient(checkGeneration: checkGeneration),
  actions: [
    PbtAction.withInput<_PigeonChannelClient, String>(
      name: 'CallNativePlay',
      input: Gen.slug(),
      guard: (c) => !c._disposed,
      run: (client, trackSlug, ctx) {
        final gen = client.sendPlay(trackSlug);
        unawaited(
          ctx.fuzz
              .schedule<void>('pigeon:play:$trackSlug@g$gen', () {})
              .then(
                (_) => client.onNativeActivatedCallback(gen, trackSlug),
                onError: (_) {},
              ),
        );
      },
    ),
  ],
  dispose: (c) => c.dispose(),
  interleaving: AsyncInterleavingMode.concurrent,
  asyncErrorProbability: 0.0,
  drainBeforeCheck: true,
  requireTriggered: const ['ActiveMatchesLatestGeneration'],
);

Future<void> main() async {
  // 1. Model-check cross-boundary Pigeon/MethodChannel stale reply handling.
  final suite = const ModelChecker()
      .verifySuite<ComposedState>('PigeonChannelBoundary', [
        ModelScenario.pass(
          name: 'GenerationCheckedClient',
          buildModel: () => _buildBoundaryModel(checkGeneration: true),
        ),
        ModelScenario.negative(
          name: 'StaleCallbackAcceptedBug',
          buildModel: () => _buildBoundaryModel(checkGeneration: false),
          expectation: ModelExpectation.violatesInvariant(
            'ActiveMatchesLatestGeneration',
          ),
        ),
      ]);
  suite.assertAllMatched();
  print(suite.formatSummary().trimRight());

  // 2. Live async MethodChannel/Pigeon simulation with reordered replies.
  final safeRun = await runTemporalGenerator(
    _buildClientGenerator(checkGeneration: true),
    runs: 50,
    maxSteps: 12,
    seed: 2026,
    throwOnFailure: true,
  );
  print(safeRun.report!.formatSummary().trimRight());

  final buggyRun = await runTemporalGenerator(
    _buildClientGenerator(checkGeneration: false),
    runs: 50,
    maxSteps: 12,
    seed: 2026,
    throwOnFailure: false,
  );
  final failure = buggyRun.failure;
  if (buggyRun.passed ||
      failure == null ||
      failure.violation.propertyName != 'ActiveMatchesLatestGeneration') {
    throw StateError('Expected ActiveMatchesLatestGeneration failure.');
  }
  print(
    'Caught & shrank ${failure.violation.propertyName}: '
    '${failure.originalStepCount} -> ${failure.minimalSteps.length} steps',
  );
  print(
    'Minimized trace: '
    '${[for (final s in failure.minimalSteps) s.description].join(' -> ')}',
  );
}
