import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';

typedef _FeedState = ({
  int activeGeneration,
  int? lastEmittedGeneration,
  bool disposed,
  bool emittedAfterDispose,
});
typedef _FeedSpec = TemporalSpec<_FeedState, void, String, void, void>;

final _FeedSpec _feedSpec = TemporalSpec.all([
  _FeedSpec.invariant(
    'OnlyLatestGenerationEmits',
    holds: (s) =>
        s.state!.lastEmittedGeneration == null ||
        s.state!.lastEmittedGeneration == s.state!.activeGeneration,
  ),
  _FeedSpec.invariant(
    'NoEmitAfterDispose',
    holds: (s) => !s.state!.emittedAfterDispose,
  ),
]);

final class _AsyncFeedHost {
  _AsyncFeedHost({required this.checkGeneration}) {
    monitor = _feedSpec.createMonitor(name: 'AsyncFeedHost')
      ..onCreate(initialState: state);
  }

  final bool checkGeneration;
  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  final List<String> emitted = <String>[];
  late final TemporalMonitor<_FeedState, void, String, void, void> monitor;

  int _activeGeneration = 0;
  int? _lastEmittedGeneration;
  bool _disposed = false;
  bool _emittedAfterDispose = false;

  _FeedState get state => (
    activeGeneration: _activeGeneration,
    lastEmittedGeneration: _lastEmittedGeneration,
    disposed: _disposed,
    emittedAfterDispose: _emittedAfterDispose,
  );

  int startRequest() {
    if (_disposed) return _activeGeneration;
    _activeGeneration++;
    _lastEmittedGeneration = null;
    monitor.onStateChange(state, event: 'Request#$_activeGeneration');
    return _activeGeneration;
  }

  void completeRequest(int generation, String payload) {
    if (checkGeneration && (_disposed || generation != _activeGeneration)) {
      return;
    }
    if (_disposed) {
      _emittedAfterDispose = true;
    } else {
      _lastEmittedGeneration = generation;
      emitted.add(payload);
      _controller.add(payload);
    }
    monitor.onStateChange(state, event: 'Complete#$generation');
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_controller.close());
    monitor.onStateChange(state, event: 'Dispose');
    monitor.onDispose();
  }
}

TemporalGenerator<_AsyncFeedHost> _buildAsyncGenerator({
  required bool checkGeneration,
}) => TemporalGenerator<_AsyncFeedHost>(
  name: checkGeneration ? 'SafeAsyncFeed' : 'BuggyStaleAsyncFeed',
  create: (_, _) => _AsyncFeedHost(checkGeneration: checkGeneration),
  actions: [
    PbtAction.withInput<_AsyncFeedHost, String>(
      name: 'FetchItem',
      input: Gen.slug(),
      guard: (h) => !h._disposed,
      run: (h, slug, ctx) {
        final gen = h.startRequest();
        unawaited(
          ctx.fuzz
              .schedule<void>('fetch:$slug@g$gen', () {})
              .then((_) => h.completeRequest(gen, slug), onError: (_) {}),
        );
      },
    ),
    PbtAction<_AsyncFeedHost>.sync(
      'Dispose',
      (h) => h.dispose(),
      guard: (h) => !h._disposed,
    ),
  ],
  dispose: (h) => h.dispose(),
  interleaving: AsyncInterleavingMode.concurrent,
  asyncErrorProbability: 0.0,
  drainBeforeCheck: true,
  requireTriggered: const ['OnlyLatestGenerationEmits', 'NoEmitAfterDispose'],
);

Future<void> main() async {
  // 1. Model-check composed built-in DartAsyncModel + StreamResourceModel.
  final asyncStreamModel = ComposedSystem.compose(
    name: 'AsyncEventLoopAndStream',
    modules: [
      DartAsyncModel(profile: AsyncProfile.eventLoop),
      StreamResourceModel(profile: StreamProfile.bufferedPause),
    ],
    syncActions: [
      ModelAction<ComposedState>.deterministic(
        name: 'enqueueBurst',
        guard: (cs) => cs.stateOf<DartAsyncState>('async').nextTaskId == 1,
        step: (cs) {
          final nextAsync = cs
              .stateOf<DartAsyncState>('async')
              .spawnTask('fetch')
              .state
              .enqueueMicrotask('m1')
              .enqueueEvent('e1');
          return cs.withModule('async', nextAsync);
        },
      ),
    ],
    transitions: [
      TemporalProperty.transition(
        'MicrotasksDrainBeforeEvents',
        prop<ModelStepContext<ComposedState>>((ctx) {
          if (ctx.actionName != 'async.drainEvent') return true;
          return ctx.prevState
              .stateOf<DartAsyncState>('async')
              .microtaskQueue
              .isEmpty;
        }, label: 'drainEvent requires empty microtaskQueue'),
      ),
    ],
  );
  final modelResult = const ModelChecker().verify(asyncStreamModel);
  if (!modelResult.passed) {
    throw StateError(modelResult.formatReport());
  }
  print(modelResult.formatReport().trimRight());

  // 2. Concurrent async race PBT: safe generation guard passes.
  final safeResult = await runTemporalGenerator(
    _buildAsyncGenerator(checkGeneration: true),
    runs: 50,
    maxSteps: 14,
    seed: 2026,
    throwOnFailure: true,
  );
  print(safeResult.report!.formatSummary().trimRight());

  // 3. Buggy host without generation guard hits out-of-order async race.
  final buggyResult = await runTemporalGenerator(
    _buildAsyncGenerator(checkGeneration: false),
    runs: 50,
    maxSteps: 14,
    seed: 2026,
    throwOnFailure: false,
  );
  final failure = buggyResult.failure;
  if (buggyResult.passed || failure == null) {
    throw StateError('Expected out-of-order race failure on buggy host.');
  }
  print(
    'Caught ${failure.violation.propertyName}: '
    '${failure.originalStepCount} -> ${failure.minimalSteps.length} steps',
  );
  print(
    'Minimized race trace: '
    '${[for (final s in failure.minimalSteps) s.description].join(' -> ')}',
  );
}
