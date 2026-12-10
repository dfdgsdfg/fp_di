import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';

typedef _StreamSessionState = ({
  bool subscribed,
  bool controllerClosed,
  bool disposed,
});
typedef _StreamSpec =
    TemporalSpec<_StreamSessionState, void, String, void, void>;

final _StreamSpec _streamSpec = TemporalSpec.all([
  _StreamSpec.invariant(
    'CancelSubscriptionBeforeClose',
    holds: (s) => !s.state!.controllerClosed || !s.state!.subscribed,
  ),
  _StreamSpec.invariant(
    'NoLeakedSubscriptionOnDispose',
    holds: (s) =>
        !s.state!.disposed ||
        (!s.state!.subscribed && s.state!.controllerClosed),
  ),
  _StreamSpec.always(
    'NoEmitAfterClose',
    (t) => t
        .once((s) => s.state!.controllerClosed)
        .implies(t.prop((s) => s.event != 'Emit')),
  ),
  _StreamSpec.leadsTo(
    'CloseEventuallyDisposes',
    trigger: (s) => s.state!.controllerClosed,
    target: (s) => s.state!.disposed,
  ),
]);

TemporalSnapshot<_StreamSessionState, void, String, void, void> _projectStream(
  _StreamSessionState state, {
  _StreamSessionState? prevState,
  String? actionName,
}) => TemporalSnapshot<_StreamSessionState, void, String, void, void>(
  stepIndex: prevState == null ? 0 : 1,
  kind: prevState == null
      ? TemporalStepKind.create
      : TemporalStepKind.transition,
  prevState: prevState,
  state: state,
  hasState: true,
  event: actionName,
  status: TemporalTransitionStatus.init,
);

TemporalModel<_StreamSessionState> _buildStreamModel({
  bool allowCloseWhileSubscribed = false,
}) => TemporalModel<_StreamSessionState>(
  name: allowCloseWhileSubscribed
      ? 'StreamCloseBeforeCancelBug'
      : 'StreamDisposeOrdered',
  initialStates: const [
    (subscribed: false, controllerClosed: false, disposed: false),
  ],
  isTerminalState: (s) => s.disposed,
  actions: [
    ModelAction<_StreamSessionState>.deterministic(
      name: 'Subscribe',
      guard: (s) => !s.subscribed && !s.controllerClosed && !s.disposed,
      step: (s) => (
        subscribed: true,
        controllerClosed: s.controllerClosed,
        disposed: s.disposed,
      ),
    ),
    ModelAction<_StreamSessionState>.deterministic(
      name: 'Emit',
      guard: (s) => s.subscribed && !s.controllerClosed && !s.disposed,
      step: (s) => s,
    ),
    ModelAction<_StreamSessionState>.deterministic(
      name: 'CancelSubscription',
      guard: (s) => s.subscribed && !s.disposed,
      step: (s) => (
        subscribed: false,
        controllerClosed: s.controllerClosed,
        disposed: s.disposed,
      ),
    ),
    ModelAction<_StreamSessionState>.deterministic(
      name: 'CloseController',
      guard: (s) =>
          !s.controllerClosed &&
          !s.disposed &&
          (allowCloseWhileSubscribed || !s.subscribed),
      step: (s) => (
        subscribed: s.subscribed,
        controllerClosed: true,
        disposed: s.disposed,
      ),
    ),
    ModelAction<_StreamSessionState>.deterministic(
      name: 'DisposeHost',
      guard: (s) => s.controllerClosed && !s.disposed,
      step: (s) => (
        subscribed: s.subscribed,
        controllerClosed: s.controllerClosed,
        disposed: true,
      ),
    ),
  ],
  fairness: [FairnessConstraint.weakFair('DisposeHost')],
).withSpec(_streamSpec, project: _projectStream);

final class _StreamSessionHost {
  _StreamSessionHost({required this.buggyLateEmit}) {
    monitor = _streamSpec.createMonitor(name: 'StreamSessionHost')
      ..onCreate(initialState: state);
  }

  final bool buggyLateEmit;
  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  final List<String> received = <String>[];
  late final TemporalMonitor<_StreamSessionState, void, String, void, void>
  monitor;

  StreamSubscription<String>? _sub;
  bool _subscribed = false;
  bool _controllerClosed = false;
  bool _disposed = false;

  bool get subscribed => _subscribed;
  bool get controllerClosed => _controllerClosed;
  bool get disposed => _disposed;

  _StreamSessionState get state => (
    subscribed: _subscribed,
    controllerClosed: _controllerClosed,
    disposed: _disposed,
  );

  void subscribe() {
    if (_subscribed || _controllerClosed || _disposed) return;
    _sub = _controller.stream.listen(received.add);
    _subscribed = true;
    monitor.onStateChange(state, event: 'Subscribe');
  }

  void emit(String payload) {
    if (!buggyLateEmit && (_controllerClosed || _disposed)) return;
    monitor.onStateChange(state, event: 'Emit');
    if (!_controllerClosed) {
      _controller.add(payload);
    }
  }

  void cancelSubscription() {
    if (!_subscribed || _disposed) return;
    unawaited(_sub?.cancel());
    _sub = null;
    _subscribed = false;
    monitor.onStateChange(state, event: 'CancelSubscription');
  }

  void closeAndDispose() {
    if (_disposed) return;
    if (_subscribed) {
      cancelSubscription();
    }
    if (!_controllerClosed) {
      unawaited(_controller.close());
      _controllerClosed = true;
      monitor.onStateChange(state, event: 'CloseController');
    }
    _disposed = true;
    monitor.onStateChange(state, event: 'DisposeHost');
  }

  void dispose() {
    closeAndDispose();
    monitor.onDispose();
  }
}

TemporalGenerator<_StreamSessionHost> _buildGenerator({
  required bool buggyLateEmit,
}) => TemporalGenerator<_StreamSessionHost>(
  name: buggyLateEmit ? 'BuggyLateEmitStream' : 'SafeStreamSession',
  create: (_, _) => _StreamSessionHost(buggyLateEmit: buggyLateEmit),
  actions: [
    PbtAction<_StreamSessionHost>.sync(
      'Subscribe',
      (h) => h.subscribe(),
      guard: (h) => !h.subscribed && !h.controllerClosed && !h.disposed,
    ),
    PbtAction.withInput<_StreamSessionHost, String>(
      name: 'Emit',
      input: Gen.slug(),
      guard: (h) => !h.controllerClosed && !h.disposed,
      run: (h, payload, ctx) {
        unawaited(
          ctx.fuzz
              .schedule<void>('emit:$payload', () {})
              .then((_) => h.emit(payload), onError: (_) {}),
        );
      },
    ),
    PbtAction<_StreamSessionHost>.sync(
      'CancelSubscription',
      (h) => h.cancelSubscription(),
      guard: (h) => h.subscribed && !h.disposed,
    ),
    PbtAction<_StreamSessionHost>.sync(
      'Dispose',
      (h) => h.closeAndDispose(),
      guard: (h) => !h.disposed,
    ),
  ],
  dispose: (h) => h.dispose(),
  interleaving: AsyncInterleavingMode.concurrent,
  asyncErrorProbability: 0.0,
  drainBeforeCheck: true,
  checkQuiescence: true,
  requireTriggered: const [
    'CancelSubscriptionBeforeClose',
    'NoLeakedSubscriptionOnDispose',
    'NoEmitAfterClose',
    'CloseEventuallyDisposes',
  ],
);

Future<void> main() async {
  // 1. Stream dispose-ordering Pass/Negative ModelChecker suite.
  final suite = const ModelChecker().verifySuite<_StreamSessionState>(
    'StreamDisposeOrdering',
    [
      ModelScenario.pass(name: 'OrderedDispose', buildModel: _buildStreamModel),
      ModelScenario.negative(
        name: 'CloseBeforeCancelBug',
        buildModel: () => _buildStreamModel(allowCloseWhileSubscribed: true),
        expectation: ModelExpectation.violatesInvariant(
          'CancelSubscriptionBeforeClose',
        ),
      ),
    ],
  );
  suite.assertAllMatched();
  print(suite.formatSummary().trimRight());
  print('Shortest counterexample for CloseBeforeCancelBug:');
  for (final step in suite.outcomes[1].result.counterexample) {
    print('  $step');
  }

  // 2. Composed built-in DartAsyncModel + StreamResourceModel check.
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
  final asyncResult = const ModelChecker().verify(asyncStreamModel);
  if (!asyncResult.passed) {
    throw StateError(asyncResult.formatReport());
  }
  print(asyncResult.formatReport().trimRight());

  // 3. Live async stream PBT under concurrent interleaving.
  final safeRun = await runTemporalGenerator(
    _buildGenerator(buggyLateEmit: false),
    runs: 40,
    maxSteps: 12,
    seed: 2026,
    throwOnFailure: true,
  );
  print(safeRun.report!.formatSummary().trimRight());

  final buggyRun = await runTemporalGenerator(
    _buildGenerator(buggyLateEmit: true),
    runs: 40,
    maxSteps: 12,
    seed: 2026,
    throwOnFailure: false,
  );
  final failure = buggyRun.failure;
  if (buggyRun.passed ||
      failure == null ||
      failure.violation.propertyName != 'NoEmitAfterClose') {
    throw StateError(
      'Expected NoEmitAfterClose failure on buggy stream host, got: '
      'passed=${buggyRun.passed}, violation=${failure?.violation.propertyName}',
    );
  }
  print(
    'Caught & shrank ${failure.violation.propertyName}: '
    '${failure.originalStepCount} -> ${failure.minimalSteps.length} steps',
  );
  print(
    'Minimized race trace: '
    '${[for (final s in failure.minimalSteps) s.description].join(' -> ')}',
  );
}
