import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

void main() {
  group('StreamResourceModel (Tier 1 stdlib)', () {
    test('value equality and hashing distinguish state fields accurately', () {
      const a = StreamResourceState(
        kind: StreamKind.singleSubscription,
        phase: StreamLifecyclePhase.paused,
        activeListeners: 1,
        bufferedEvents: 2,
      );
      const b = StreamResourceState(
        kind: StreamKind.singleSubscription,
        phase: StreamLifecyclePhase.paused,
        activeListeners: 1,
        bufferedEvents: 2,
      );
      const c = StreamResourceState(
        kind: StreamKind.broadcast,
        phase: StreamLifecyclePhase.open,
        activeListeners: 2,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test('passes safety and liveness across single-subscription and broadcast '
        'profiles', () {
      for (final kind in StreamKind.values) {
        for (final profile in StreamProfile.values) {
          final model = ComposedSystem.compose(
            name: 'Stream_${kind.name}_${profile.name}',
            modules: [StreamResourceModel(kind: kind, profile: profile)],
          );
          final result = const ModelChecker().verify(model);
          expect(
            result.passed,
            isTrue,
            reason: '${model.name}: ${result.formatReport()}',
          );
          expect(result.truncated, isFalse);
        }
      }
    });

    test('catches noAddAfterClose when emitting to a closed stream', () {
      final model = ComposedSystem.compose(
        name: 'StreamAddAfterClose',
        modules: [StreamResourceModel(profile: StreamProfile.bufferedPause)],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyEmitAfterClose',
            guard: (cs) =>
                cs.stateOf<StreamResourceState>('stream').phase ==
                StreamLifecyclePhase.closed,
            step: (cs) => cs.withModule(
              'stream',
              cs.stateOf<StreamResourceState>('stream').recordAdd(),
            ),
          ),
        ],
      );

      final result = const ModelChecker().verify(model);
      expect(result.passed, isFalse);
      expect(result.violatedProperty, 'stream.noAddAfterClose');
    });

    test(
      'catches boundedPauseBuffer when pause buffer overflows maxBuffer',
      () {
        final model = ComposedSystem.compose(
          name: 'StreamBufferOverflow',
          modules: [
            StreamResourceModel(
              profile: StreamProfile.bufferedPause,
              maxBuffer: 1,
            ),
          ],
          syncActions: [
            ModelAction<ComposedState>.deterministic(
              name: 'unguardedEmitWhilePaused',
              guard: (cs) =>
                  cs.stateOf<StreamResourceState>('stream').phase ==
                  StreamLifecyclePhase.paused,
              step: (cs) => cs.withModule(
                'stream',
                cs.stateOf<StreamResourceState>('stream').recordAdd(),
              ),
            ),
          ],
        );

        final result = const ModelChecker().verify(model);
        expect(result.passed, isFalse);
        expect(result.violatedProperty, 'stream.boundedPauseBuffer');
      },
    );

    test('catches noSubscriptionLeakOnDispose when host disposes with active '
        'listener', () {
      final model = ComposedSystem.compose(
        name: 'StreamSubscriptionLeak',
        modules: [StreamResourceModel(allowClose: false)],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'leakyHostDispose',
            guard: (cs) {
              final s = cs.stateOf<StreamResourceState>('stream');
              return !s.controllerDisposed && s.activeListeners > 0;
            },
            step: (cs) => cs.withModule(
              'stream',
              cs.stateOf<StreamResourceState>('stream').recordDispose(),
            ),
          ),
        ],
      );

      final result = const ModelChecker().verify(model);
      expect(result.passed, isFalse);
      expect(result.violatedProperty, 'stream.noSubscriptionLeakOnDispose');
    });
  });
}
