import 'package:temporal_prop/temporal_prop.dart';

/// Abstract state of the `MembershipEpisode` VM module for compositional
/// explicit-state model checking alongside `FlutterWidgetModel`,
/// `DartAsyncModel`, and `MediationChannelModel`.
final class EpisodeVmModelState {
  /// Identifier of the active episode content.
  final int contentId;

  /// Monotonic generation counter incremented on each retarget.
  final int generation;

  /// Whether an asynchronous initialization is currently in flight.
  final bool isBusy;

  /// Whether initialization has completed for the current episode.
  final bool isInitialized;

  /// Whether the media player has been activated for playback.
  final bool isReadyPlayer;

  /// Whether the user has access to the current episode.
  final bool canAccess;

  /// Whether a stale play notification was ever emitted.
  final bool stalePlayEmitted;

  /// Creates an [EpisodeVmModelState].
  const EpisodeVmModelState({
    required this.contentId,
    this.generation = 1,
    this.isBusy = false,
    this.isInitialized = false,
    this.isReadyPlayer = false,
    this.canAccess = true,
    this.stalePlayEmitted = false,
  });

  /// Returns a copy of this state with the given fields replaced.
  EpisodeVmModelState copyWith({
    int? contentId,
    int? generation,
    bool? isBusy,
    bool? isInitialized,
    bool? isReadyPlayer,
    bool? canAccess,
    bool? stalePlayEmitted,
  }) => EpisodeVmModelState(
    contentId: contentId ?? this.contentId,
    generation: generation ?? this.generation,
    isBusy: isBusy ?? this.isBusy,
    isInitialized: isInitialized ?? this.isInitialized,
    isReadyPlayer: isReadyPlayer ?? this.isReadyPlayer,
    canAccess: canAccess ?? this.canAccess,
    stalePlayEmitted: stalePlayEmitted ?? this.stalePlayEmitted,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EpisodeVmModelState &&
          contentId == other.contentId &&
          generation == other.generation &&
          isBusy == other.isBusy &&
          isInitialized == other.isInitialized &&
          isReadyPlayer == other.isReadyPlayer &&
          canAccess == other.canAccess &&
          stalePlayEmitted == other.stalePlayEmitted;

  @override
  int get hashCode => Object.hash(
    contentId,
    generation,
    isBusy,
    isInitialized,
    isReadyPlayer,
    canAccess,
    stalePlayEmitted,
  );

  @override
  String toString() =>
      'EpisodeVM(id=$contentId, gen=$generation, busy=$isBusy, '
      'init=$isInitialized, ready=$isReadyPlayer'
      '${stalePlayEmitted ? ', STALE_PLAY!' : ''})';
}

final class _EpisodeVmModule extends TemporalModule<EpisodeVmModelState> {
  final int initialContentId;

  _EpisodeVmModule({required this.initialContentId});

  @override
  String get name => 'vm';

  @override
  Iterable<EpisodeVmModelState> initialStates() => [
    EpisodeVmModelState(contentId: initialContentId),
  ];

  @override
  List<ModelAction<EpisodeVmModelState>> get actions => const [];
}

/// Builds the full composed verification model:
/// `FlutterWidgetModel ⊗ DartAsyncModel ⊗ MediationChannelModel ⊗ EpisodeVM`
///
/// Toggle [bugSkipGenerationGuard] or [bugStuckBusyOnError] to run negative
/// control checks proving the model checker catches each bug class.
TemporalModel<ComposedState> buildComposedMembershipEpisodeSystem({
  bool bugSkipGenerationGuard = false,
  bool bugStuckBusyOnError = false,
  int maxGenerations = 2,
  int maxTasks = 3,
}) {
  final widgetMod = FlutterWidgetModel(
    name: 'widget',
    profile: WidgetProfile.mountDispose,
    initialParamKey: 1,
    retargetParams: const [1, 2],
  );
  final asyncMod = DartAsyncModel(
    name: 'async',
    profile: AsyncProfile.awaitOnly,
  );
  final mediationMod = MediationChannelModel(
    name: 'mediation',
    profile: MediationProfile.reorderedAndStale,
  );
  final vmMod = _EpisodeVmModule(initialContentId: 1);

  return ComposedSystem.compose(
    name: 'MembershipEpisodeComposedSystem',
    modules: [widgetMod, asyncMod, mediationMod, vmMod],
    // Replace standalone widget retarget/dispose with synchronized cross-module
    // actions.
    suppressedLocalActions: const {'widget.didUpdateWidget', 'widget.dispose'},
    syncActions: [
      // 1. VM starts initial fetch -> spawns task bound to current generation.
      ModelAction<ComposedState>.deterministic(
        name: 'sync.startInit',
        guard: (cs) {
          final w = cs.stateOf<FlutterWidgetState>('widget');
          final a = cs.stateOf<DartAsyncState>('async');
          final vm = cs.stateOf<EpisodeVmModelState>('vm');
          return w.isMounted &&
              !vm.isBusy &&
              !vm.isInitialized &&
              a.nextTaskId <= maxTasks &&
              a.pendingTasks.every((t) => t.tokenId != vm.generation);
        },
        step: (cs) {
          final a = cs.stateOf<DartAsyncState>('async');
          final vm = cs.stateOf<EpisodeVmModelState>('vm');
          final spawned = a.spawnTask(
            'init:${vm.contentId}',
            tokenId: vm.generation,
          );
          return cs.withModules({
            'async': spawned.state,
            'vm': vm.copyWith(isBusy: true),
          });
        },
      ),

      // 2. Widget didUpdateWidget(nextEpisode) <-> VM retarget + cancel token.
      ModelAction.nondet<ComposedState, int>(
        name: 'sync.widgetHop',
        guard: (cs) {
          final w = cs.stateOf<FlutterWidgetState>('widget');
          final vm = cs.stateOf<EpisodeVmModelState>('vm');
          return w.isMounted && vm.generation < maxGenerations;
        },
        choices: (cs) {
          final vm = cs.stateOf<EpisodeVmModelState>('vm');
          return [1, 2].where((id) => id != vm.contentId);
        },
        step: (cs, nextId) {
          final w = cs.stateOf<FlutterWidgetState>('widget');
          final a = cs.stateOf<DartAsyncState>('async');
          final vm = cs.stateOf<EpisodeVmModelState>('vm');
          final nextGen = vm.generation + 1;
          return cs.withModules({
            'widget': w.copyWith(paramKey: nextId),
            // Cooperative cancellation: token canceled; Future stays in flight.
            'async': a.cancelToken(vm.generation),
            'vm': vm.copyWith(
              contentId: nextId,
              generation: nextGen,
              isBusy: false,
              isInitialized: false,
              isReadyPlayer: false,
            ),
          });
        },
      ),

      // 3. Pending init Future completes (success or error, in any order!).
      ModelAction<ComposedState>(
        name: 'sync.initFutureCompletes',
        guard: (cs) =>
            cs.stateOf<DartAsyncState>('async').pendingTasks.isNotEmpty,
        step: (cs) {
          final w = cs.stateOf<FlutterWidgetState>('widget');
          final a = cs.stateOf<DartAsyncState>('async');
          final med = cs.stateOf<MediationChannelState>('mediation');
          final vm = cs.stateOf<EpisodeVmModelState>('vm');

          final results = <ComposedState>[];
          for (final task in a.pendingTasks) {
            final nextAsync = a.removeTask(task.id);
            final taskGen = task.tokenId!;
            final taskContentId = int.parse(task.tag.split(':').last);
            final isCanceled = a.isTokenCanceled(taskGen) || w.isDisposed;

            // Branch A: Fetch succeeds.
            if (isCanceled && !bugSkipGenerationGuard) {
              results.add(cs.withModule('async', nextAsync));
            } else {
              final isStale = taskContentId != vm.contentId || w.isDisposed;
              final nextMed = w.isDisposed
                  ? med
                  : med.sendRequest(
                      MediationRequest(
                        kind: 'play',
                        targetId: taskContentId,
                        generation: taskGen,
                      ),
                    );
              final nextWidget = w.isDisposed
                  ? (bugSkipGenerationGuard ? w.recordVmUiEmit() : w)
                  : w;
              results.add(
                cs.withModules({
                  'async': nextAsync,
                  'widget': nextWidget,
                  'mediation': nextMed,
                  'vm': vm.copyWith(
                    isBusy: taskGen == vm.generation ? false : vm.isBusy,
                    isInitialized: true,
                    stalePlayEmitted: vm.stalePlayEmitted || isStale,
                  ),
                }),
              );
            }

            // Branch B: Fetch fails with error.
            if (!isCanceled && taskGen == vm.generation) {
              results.add(
                cs.withModules({
                  'async': nextAsync,
                  'vm': vm.copyWith(isBusy: bugStuckBusyOnError ? true : false),
                }),
              );
            }
          }
          return results;
        },
      ),

      // 4. Mediation delivers pending reply to VM.
      ModelAction<ComposedState>(
        name: 'sync.deliverMediationReply',
        guard: (cs) => cs
            .stateOf<MediationChannelState>('mediation')
            .pendingReplies
            .isNotEmpty,
        step: (cs) {
          final w = cs.stateOf<FlutterWidgetState>('widget');
          final med = cs.stateOf<MediationChannelState>('mediation');
          final vm = cs.stateOf<EpisodeVmModelState>('vm');

          final results = <ComposedState>[];
          for (var i = 0; i < med.pendingReplies.length; i++) {
            final reply = med.pendingReplies[i];
            final nextMed = med.consumeReply(i);
            if (w.isDisposed) {
              results.add(cs.withModule('mediation', nextMed));
              continue;
            }
            final nextReady = switch (reply.kind) {
              'activated' =>
                reply.targetId == vm.contentId ? true : vm.isReadyPlayer,
              'deactivated' || 'authRequired' => false,
              _ => vm.isReadyPlayer,
            };
            results.add(
              cs.withModules({
                'mediation': nextMed,
                'vm': vm.copyWith(isReadyPlayer: nextReady),
              }),
            );
          }
          return results;
        },
      ),

      // 5. Widget disposes -> cancels current VM generation token.
      ModelAction<ComposedState>.deterministic(
        name: 'sync.widgetDispose',
        guard: (cs) => cs.stateOf<FlutterWidgetState>('widget').isMounted,
        step: (cs) {
          final w = cs.stateOf<FlutterWidgetState>('widget');
          final a = cs.stateOf<DartAsyncState>('async');
          final vm = cs.stateOf<EpisodeVmModelState>('vm');
          return cs.withModules({
            'widget': w.copyWith(
              renderPhase: WidgetRenderPhase.disposed,
              routePhase: RouteLifecyclePhase.popped,
            ),
            'async': a.cancelToken(vm.generation),
          });
        },
      ),
    ],
    fairness: [
      FairnessConstraint.weakFair('sync.initFutureCompletes'),
      FairnessConstraint.weakFair('sync.deliverMediationReply'),
    ],
    invariants: [
      TemporalProperty.always(
        'noStalePlayAcrossHopOrDispose',
        prop<ComposedState>(
          (cs) => !cs.stateOf<EpisodeVmModelState>('vm').stalePlayEmitted,
          label: '!vm.stalePlayEmitted',
        ),
      ),
      TemporalProperty.always(
        'widgetAndVmTargetStayInSync',
        prop<ComposedState>(
          (cs) =>
              cs.stateOf<FlutterWidgetState>('widget').paramKey ==
              cs.stateOf<EpisodeVmModelState>('vm').contentId,
          label: 'widget.paramKey == vm.contentId',
        ),
      ),
    ],
    liveness: [
      TemporalProperty.leadsTo(
        'busyEventuallyResolvesOrDisposes',
        prop<ComposedState>(
          (cs) => cs.stateOf<EpisodeVmModelState>('vm').isBusy,
          label: 'vm.isBusy',
        ),
        prop<ComposedState>(
          (cs) =>
              !cs.stateOf<EpisodeVmModelState>('vm').isBusy ||
              cs.stateOf<FlutterWidgetState>('widget').isDisposed,
          label: '!vm.isBusy || widget.isDisposed',
        ),
      ),
    ],
  );
}
