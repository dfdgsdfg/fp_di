import 'package:temporal_prop/packs.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

void main() {
  group('NetworkCacheRetryModel (Tier 2 reference protocol pack)', () {
    test('value equality holds across states', () {
      final a = NetworkCacheRetryState(
        connectivity: ConnectivityPhase.online,
        cache: CacheFreshness.fresh,
        currentGeneration: 2,
        inFlightGenerations: const [2],
        appliedVersion: 1,
      );
      final b = NetworkCacheRetryState(
        connectivity: ConnectivityPhase.online,
        cache: CacheFreshness.fresh,
        currentGeneration: 2,
        inFlightGenerations: const [2],
        appliedVersion: 1,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('passes safety and liveness under both NetworkProfiles', () {
      for (final profile in NetworkProfile.values) {
        final model = ComposedSystem.compose(
          name: 'Network_${profile.name}',
          modules: [NetworkCacheRetryModel(profile: profile)],
        );
        final result = const ModelChecker().verify(model);
        expect(
          result.passed,
          isTrue,
          reason: '${model.name}: ${result.formatReport()}',
        );
        expect(result.truncated, isFalse);
      }
    });

    test('catches noStaleGenerationOverwrite when stale reply overwrites newer '
        'version', () {
      final model = ComposedSystem.compose(
        name: 'NetworkStaleOverwrite',
        modules: [
          NetworkCacheRetryModel(profile: NetworkProfile.reorderedRetry),
        ],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'unguardedStaleReply',
            guard: (cs) {
              final s = cs.stateOf<NetworkCacheRetryState>('network');
              return s.inFlightGenerations.any((g) => g < s.appliedVersion);
            },
            step: (cs) {
              final s = cs.stateOf<NetworkCacheRetryState>('network');
              final staleGen = s.inFlightGenerations.firstWhere(
                (g) => g < s.appliedVersion,
              );
              return cs.withModule(
                'network',
                s.applyReply(staleGen, guardGeneration: false),
              );
            },
          ),
        ],
      );

      final result = const ModelChecker().verify(model);
      expect(result.passed, isFalse);
      expect(result.violatedProperty, 'network.noStaleGenerationOverwrite');
    });

    test('catches noCorruptedOptimisticRollback when rollback reverts a newer '
        'commit', () {
      final model = ComposedSystem.compose(
        name: 'NetworkCorruptRollback',
        modules: [
          NetworkCacheRetryModel(profile: NetworkProfile.reorderedRetry),
        ],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'unguardedOptimisticRollback',
            guard: (cs) {
              final s = cs.stateOf<NetworkCacheRetryState>('network');
              final opt = s.pendingOptimisticGeneration;
              return opt != null &&
                  s.inFlightGenerations.contains(opt) &&
                  s.appliedVersion != opt;
            },
            step: (cs) {
              final s = cs.stateOf<NetworkCacheRetryState>('network');
              return cs.withModule(
                'network',
                s.failReply(
                  s.pendingOptimisticGeneration!,
                  guardRollback: false,
                ),
              );
            },
          ),
        ],
      );

      final result = const ModelChecker().verify(model);
      expect(result.passed, isFalse);
      expect(result.violatedProperty, 'network.noCorruptedOptimisticRollback');
    });
  });

  group('MediaPlaybackSessionModel (Tier 2 reference protocol pack)', () {
    test('passes safety and liveness under both PlaybackProfiles', () {
      for (final profile in PlaybackProfile.values) {
        final model = ComposedSystem.compose(
          name: 'Media_${profile.name}',
          modules: [MediaPlaybackSessionModel(profile: profile)],
        );
        final result = const ModelChecker().verify(model);
        expect(
          result.passed,
          isTrue,
          reason: '${model.name}: ${result.formatReport()}',
        );
        expect(result.truncated, isFalse);
      }
    });

    test('catches noPlaybackWhileRouteCovered when route cover leaves player '
        'playing', () {
      final model = ComposedSystem.compose(
        name: 'MediaCoveredPlaying',
        modules: [
          MediaPlaybackSessionModel(
            profile: PlaybackProfile.audioFocusAndRoute,
          ),
        ],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyPlayWhileCovered',
            guard: (cs) =>
                cs.stateOf<MediaPlaybackSessionState>('media').routeCovered,
            step: (cs) => cs.withModule(
              'media',
              cs
                  .stateOf<MediaPlaybackSessionState>('media')
                  .copyWith(phase: PlaybackPhase.playing),
            ),
          ),
        ],
      );

      final result = const ModelChecker().verify(model);
      expect(result.passed, isFalse);
      expect(result.violatedProperty, 'media.noPlaybackWhileRouteCovered');
    });

    test('catches noPlaybackWhileAppPaused and noPlaybackAfterFocusLoss', () {
      final pausedModel = ComposedSystem.compose(
        name: 'MediaAppPausedPlaying',
        modules: [
          MediaPlaybackSessionModel(
            profile: PlaybackProfile.audioFocusAndRoute,
          ),
        ],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyPlayWhilePaused',
            guard: (cs) =>
                cs.stateOf<MediaPlaybackSessionState>('media').appPaused,
            step: (cs) => cs.withModule(
              'media',
              cs
                  .stateOf<MediaPlaybackSessionState>('media')
                  .copyWith(phase: PlaybackPhase.playing),
            ),
          ),
        ],
      );

      final pausedResult = const ModelChecker().verify(pausedModel);
      expect(pausedResult.passed, isFalse);
      expect(pausedResult.violatedProperty, 'media.noPlaybackWhileAppPaused');

      final focusModel = ComposedSystem.compose(
        name: 'MediaFocusLossPlaying',
        modules: [
          MediaPlaybackSessionModel(profile: PlaybackProfile.basicFocus),
        ],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyPlayWithoutFocus',
            guard: (cs) =>
                cs.stateOf<MediaPlaybackSessionState>('media').audioFocus ==
                AudioFocusPhase.lost,
            step: (cs) => cs.withModule(
              'media',
              cs
                  .stateOf<MediaPlaybackSessionState>('media')
                  .copyWith(phase: PlaybackPhase.playing),
            ),
          ),
        ],
      );

      final focusResult = const ModelChecker().verify(focusModel);
      expect(focusResult.passed, isFalse);
      expect(focusResult.violatedProperty, 'media.noPlaybackAfterFocusLoss');
    });

    test('catches noCommandsAfterDispose', () {
      final model = ComposedSystem.compose(
        name: 'MediaCmdAfterDispose',
        modules: [MediaPlaybackSessionModel()],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyCommandAfterDispose',
            guard: (cs) =>
                cs.stateOf<MediaPlaybackSessionState>('media').phase ==
                PlaybackPhase.disposed,
            step: (cs) => cs.withModule(
              'media',
              cs
                  .stateOf<MediaPlaybackSessionState>('media')
                  .recordCommand(PlaybackPhase.playing),
            ),
          ),
        ],
      );

      final result = const ModelChecker().verify(model);
      expect(result.passed, isFalse);
      expect(result.violatedProperty, 'media.noCommandsAfterDispose');
    });
  });
}
