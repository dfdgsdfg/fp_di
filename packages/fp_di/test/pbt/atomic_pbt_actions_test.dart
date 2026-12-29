import 'dart:async';
import 'dart:math' show Random;

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

import '../support/atomic_pbt_actions.dart';

const _kRoot = TypedIdentityKey<String>.named('root');
const _kOpt = TypedIdentityKey<String>.named('opt');
const _kChildA = TypedIdentityKey<String>.named('childA');
const _kChildB = TypedIdentityKey<String>.named('childB');
const _kLazyA = TypedIdentityKey<Lazy<String>>.named('lazyA');

final class _TrackedController implements CancelController {
  _TrackedController({CancelToken? parent})
    : _inner = CancelSource(parent: parent);

  final CancelSource _inner;

  @override
  CancelToken get token => _inner.token;

  @override
  bool get isCancelled => _inner.isCancelled;

  @override
  CancelReason? get reason => _inner.reason;

  @override
  Future<CancelReason> get whenCancelled => _inner.whenCancelled;

  @override
  CancelListener addListener(CancelListener onCancel) =>
      _inner.addListener(onCancel);

  @override
  void cancel([CancelReason? reason]) => _inner.cancel(reason);

  @override
  void dispose() => _inner.dispose();
}

final class _DiPbtHarness {
  _DiPbtHarness(this.fuzz) {
    final spec = DiTemporalSpecs.lifecycle(allowDispose: true);
    rawRoot = Scope(
      cancelControllerFactory: ({parent}) {
        final ctrl = _TrackedController(parent: parent);
        controllers.add(ctrl);
        return ctrl;
      },
      module: Module(
        components: [
          Component<String>(
            key: _kRoot,
            dependency: Dependency<String>(
              create: () => fuzz.schedule<String>('root_create', () => 'root'),
              dispose: (_) => fuzz.schedule<void>('root_dispose', () {
                if (throwOnNextDispose) {
                  throwOnNextDispose = false;
                  throw StateError('armed root dispose boom');
                }
              }),
            ),
          ),
          Component.value(value: 'opt_live', key: _kOpt),
        ],
      ),
    );
    root = TemporalScope(
      rawRoot,
      spec: spec,
      childSpec: (_) => spec,
      onTemporalViolation: (v, _) => violations.add(v),
    );
    errorSub = root.errors.listen(errors.add);
    listener = () => listenerCalls++;
  }

  final AsyncFuzzController fuzz;
  final Random _drainRng = Random(1);
  late final Scope rawRoot;
  late final TemporalScope root;
  Scope? childA;
  Scope? childB;
  final holdsA = <DisposeHold>[];
  final holdsB = <DisposeHold>[];
  final controllers = <CancelController>[];
  final pending = <Future<Object?>>[];
  final violations = <TemporalViolation>[];
  final errors = <DiException>[];
  final extraErrorSubs = <StreamSubscription<DiException>>[];
  final extraErrors = <DiException>[];
  final reentrantErrors = <Object>[];
  final observedLookups = <String?>[];
  final observedLazyValues = <String>[];
  final observedNodeValues = <String>[];
  final observedDescriptions = <String>[];
  StreamSubscription<DiException>? errorSub;
  late final void Function() listener;
  int holdSeq = 0;
  int listenerCalls = 0;
  int listenerAttachedCount = 0;
  int errorCount = 0;
  int foundNodesCount = 0;
  Duration elapsedTime = Duration.zero;
  bool throwOnNextDispose = false;

  DisposeHold? peekHoldA() => holdsA.isEmpty ? null : holdsA.last;
  DisposeHold? peekHoldB() => holdsB.isEmpty ? null : holdsB.last;

  CancelController? activeController() {
    for (final ctrl in controllers) {
      if (!ctrl.isCancelled) return ctrl;
    }
    return null;
  }

  Lazy<String>? get lazyA {
    final c = childA;
    if (c == null || !c.isInitialized) return null;
    final phase = c.state.phase;
    if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
      return null;
    }
    return c.maybeGet<Lazy<String>>(key: _kLazyA);
  }

  ComponentNode<String>? get rootNode {
    final phase = root.state.phase;
    if (!root.isInitialized ||
        phase == ScopePhase.disposing ||
        phase == ScopePhase.disposed) {
      return null;
    }
    return root.findNode<String>(key: _kRoot);
  }

  ComponentNode<String>? get childANode {
    final c = childA;
    if (c == null || !c.isInitialized) return null;
    final phase = c.state.phase;
    if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
      return null;
    }
    return c.findNode<String>(key: _kChildA);
  }

  Module buildChildAModule() => Module(
    components: [
      Component<String>(
        key: _kChildA,
        dependency:
            (
              Dependency.maybe<String>(key: _kOpt),
              Dependency.cancellation(),
            ).zip.map(
              (pair) => fuzz.schedule<String>('childA_create', () {
                return 'a:${pair.$1 ?? 'none'}';
              }),
              dispose: (_) => fuzz.schedule<void>('childA_dispose', () {
                if (throwOnNextDispose) {
                  throwOnNextDispose = false;
                  throw StateError('armed childA dispose boom');
                }
              }),
            ),
      ),
      Component<Lazy<String>>(
        key: _kLazyA,
        dependency: Dependency.cancellation().map((token) async {
          final task = fuzz.schedule<String>('lazyA_create', () => 'lazy_ok');
          final done = Completer<String>();
          final detach = token.addListener(() {
            if (!done.isCompleted) done.complete('aborted');
          });
          unawaited(
            task.then(
              (v) {
                if (!done.isCompleted) done.complete(v);
              },
              onError: (Object e, StackTrace st) {
                if (!done.isCompleted) done.completeError(e, st);
              },
            ),
          );
          try {
            return await done.future;
          } finally {
            detach();
          }
        }).lazy(),
      ),
    ],
  );

  Module buildChildBModule() => Module(
    components: [
      Component<String>(
        key: _kChildB,
        dependency: Dependency<String>(
          create: () => fuzz.schedule<String>('childB_create', () => 'b'),
          dispose: (_) => fuzz.schedule<void>('childB_dispose', () {}),
        ),
      ),
    ],
  );

  void _drainFuzzSync() {
    var drained = 0;
    while (fuzz.hasPending && drained < 400) {
      unawaited(fuzz.completeRandom(_drainRng));
      drained++;
    }
  }

  Future<void> drainAndDispose() async {
    for (final hold in holdsA) {
      hold.close();
    }
    holdsA.clear();
    for (final hold in holdsB) {
      hold.close();
    }
    holdsB.clear();
    if (errorSub case final sub?) {
      if (sub.isPaused) sub.resume();
    }

    for (var turn = 0; turn < 60 && fuzz.hasPending; turn++) {
      _drainFuzzSync();
      await Future<void>.delayed(Duration.zero);
    }

    var settled = false;
    final disposeFuture = root.dispose(ignoreHolds: true);
    unawaited(
      disposeFuture.then<void>(
        (_) => settled = true,
        onError: (Object _, StackTrace _) => settled = true,
      ),
    );
    for (var turn = 0; !settled && turn < 200; turn++) {
      _drainFuzzSync();
      await Future<void>.delayed(Duration.zero);
    }
    try {
      await disposeFuture;
    } on Object {
      // Armed dispose errors are expected and verified by the monitor trace.
    }
    for (var turn = 0; turn < 60 && fuzz.hasPending; turn++) {
      _drainFuzzSync();
      await Future<void>.delayed(Duration.zero);
    }
    for (final future in pending) {
      try {
        await future;
      } on Object {
        // Expected cancellation or armed failure errors.
      }
    }
    pending.clear();
    await errorSub?.cancel();
    errorSub = null;
    for (final sub in extraErrorSubs) {
      await sub.cancel();
    }
    extraErrorSubs.clear();
    root.checkQuiescence();
    if (childA case final TemporalScope tsA) {
      tsA.checkQuiescence();
    }
    if (childB case final TemporalScope tsB) {
      tsB.checkQuiescence();
    }
    expect(violations, isEmpty, reason: 'unexpected TemporalViolation');
  }
}

void main() {
  test('ScopePbtActions guards gate invalid lifecycle transitions', () async {
    final raw = Scope(
      module: Module(
        components: [Component.value(value: 'v', key: _kRoot)],
      ),
    );
    final host = TemporalScope(raw, spec: DiTemporalSpecs.lifecycle());
    final initAction = ScopePbtActions.initialize<TemporalScope>(
      scopeOf: (h) => h,
    );
    final childAction = ScopePbtActions.createChild<TemporalScope>(
      parentOf: (h) => h,
    );
    final disposeAction = ScopePbtActions.dispose<TemporalScope>(
      scopeOf: (h) => h,
    );
    final hold = host.disposeHold(debugLabel: 'g');
    final closeAction = ScopePbtActions.closeHold<TemporalScope>(
      holdOf: (_) => hold,
    );
    final lookupAction = ScopePbtActions.lookup<TemporalScope, String>(
      scopeOf: (h) => h,
      key: _kRoot,
      optional: true,
    );
    final getWhenAvailAction =
        ScopePbtActions.getWhenAvailable<TemporalScope, String>(
          scopeOf: (h) => h,
          key: _kRoot,
        );
    final findNodeAction = ScopePbtActions.findNode<TemporalScope, String>(
      scopeOf: (h) => h,
      key: _kRoot,
    );
    final nodeAction = ScopePbtActions.node<TemporalScope, String>(
      scopeOf: (h) => h,
      key: _kRoot,
    );
    ComponentNode<String>? rootNode;
    final readNodeValAction =
        ScopePbtActions.readNodeValue<TemporalScope, String>(
          nodeOf: (_) => rootNode,
        );
    final awaitNodeAction =
        ScopePbtActions.awaitNodeActive<TemporalScope, String>(
          nodeOf: (_) => rootNode,
        );
    final describeAction = ScopePbtActions.describe<TemporalScope>(
      scopeOf: (h) => h,
    );
    final listenErrorsAction = ScopePbtActions.listenErrors<TemporalScope>(
      scopeOf: (h) => h,
    );
    final addThrowingListenerAction =
        ScopePbtActions.addThrowingListener<TemporalScope>(scopeOf: (h) => h);
    final addReentrantListenerAction =
        ScopePbtActions.addReentrantListener<TemporalScope>(
          scopeOf: (h) => h,
          onTrigger: (_, _) {},
        );
    final sub = host.errors.listen((_) {});
    final pauseAction = ScopePbtActions.pauseErrors<TemporalScope>(
      subscriptionOf: (_) => sub,
    );
    final resumeAction = ScopePbtActions.resumeErrors<TemporalScope>(
      subscriptionOf: (_) => sub,
    );
    final source = CancelSource();
    final cancelCtrlAction = ScopePbtActions.cancelController<TemporalScope>(
      controllerOf: (_) => source,
    );

    expect(initAction.guard!(host), isTrue);
    expect(childAction.guard!(host), isTrue);
    expect(disposeAction.guard!(host), isTrue);
    expect(closeAction.guard!(host), isTrue);
    expect(lookupAction.guard!(host), isTrue);
    expect(getWhenAvailAction.guard!(host), isTrue);
    expect(findNodeAction.guard!(host), isTrue);
    expect(nodeAction.guard!(host), isFalse);
    expect(readNodeValAction.guard!(host), isFalse);
    expect(awaitNodeAction.guard!(host), isFalse);
    expect(describeAction.guard!(host), isTrue);
    expect(listenErrorsAction.guard!(host), isTrue);
    expect(addThrowingListenerAction.guard!(host), isTrue);
    expect(addReentrantListenerAction.guard!(host), isTrue);
    expect(pauseAction.guard!(host), isTrue);
    expect(resumeAction.guard!(host), isFalse);
    expect(cancelCtrlAction.guard!(host), isTrue);

    sub.pause();
    expect(pauseAction.guard!(host), isFalse);
    expect(resumeAction.guard!(host), isTrue);
    await sub.cancel();

    source.cancel();
    expect(cancelCtrlAction.guard!(host), isFalse);
    source.dispose();

    await host.initialize();
    rootNode = host.node<String>(key: _kRoot);
    expect(initAction.guard!(host), isFalse);
    expect(nodeAction.guard!(host), isTrue);
    expect(readNodeValAction.guard!(host), isTrue);
    expect(awaitNodeAction.guard!(host), isTrue);

    hold.close();
    await host.dispose();
    expect(disposeAction.guard!(host), isFalse);
    expect(childAction.guard!(host), isFalse);
    expect(lookupAction.guard!(host), isFalse);
    expect(getWhenAvailAction.guard!(host), isFalse);
    expect(findNodeAction.guard!(host), isFalse);
    expect(nodeAction.guard!(host), isFalse);
    expect(readNodeValAction.guard!(host), isFalse);
    expect(awaitNodeAction.guard!(host), isFalse);
    expect(addThrowingListenerAction.guard!(host), isFalse);
    expect(addReentrantListenerAction.guard!(host), isFalse);
    expect(describeAction.guard!(host), isFalse);
  });

  test('ScopePbtActions and DiFuzzPbtActions preserve TemporalViolation '
      'and unit scheduling', () async {
    final fuzz = AsyncFuzzController();
    final violations = <TemporalViolation>[];
    final spec = DiTemporalSpecs.never(
      'alwaysFailOnTransition',
      (s) => s.event is ScopeInitialized,
    );
    final raw = Scope(
      module: Module(
        components: [
          Component<String>(
            key: _kRoot,
            dependency: Dependency<String>(
              create: () => fuzz.schedule<String>('unit_create', () => 'ok'),
            ),
          ),
        ],
      ),
    );
    final scope = TemporalScope(raw, spec: spec);
    var caughtErrorCallbacks = 0;

    final syncChildViolation = ScopePbtActions.createChild<Scope>(
      parentOf: (s) => s,
      onCreated: (_, _) {
        throw TemporalViolation(
          monitorName: 'syncSpec',
          propertyName: 'syncProp',
          propertyKind: 'always',
          formulaDescription: 'syncFormula',
          reason: 'boom',
          stepIndex: 0,
          formattedTrace: const [],
        );
      },
      onError: (_, _, _) => caughtErrorCallbacks++,
    );
    expect(
      () => syncChildViolation.execute(
        scope,
        PbtContext(
          rng: Random(1),
          fuzz: fuzz,
          onClassify: (_) {},
          onTag: (_, _) {},
        ),
      ),
      throwsA(isA<TemporalViolation>()),
    );

    final initViolation = ScopePbtActions.initialize<Scope>(
      scopeOf: (s) => s,
      awaitCompletion: true,
      onError: (_, _, _) => caughtErrorCallbacks++,
    );
    final initFuture = Future<void>.value(
      initViolation.execute(
        scope,
        PbtContext(
          rng: Random(2),
          fuzz: fuzz,
          onClassify: (_) {},
          onTag: (_, _) {},
        ),
      ),
    );
    unawaited(
      initFuture.catchError((Object e) {
        if (e is TemporalViolation) violations.add(e);
      }),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fuzz.pendingLabels, equals(['unit_create']));

    final succeedOne = DiFuzzPbtActions.succeedOne<AsyncFuzzController>(
      fuzzOf: (f) => f,
    );
    await succeedOne.execute(
      fuzz,
      PbtContext(
        rng: Random(3),
        fuzz: fuzz,
        onClassify: (_) {},
        onTag: (_, _) {},
      ),
    );
    await initFuture.catchError((Object _) {});
    expect(violations, hasLength(1));
    expect(caughtErrorCallbacks, equals(0));

    final seenLabels = <String>[];
    var flushed = 0;
    var elapsed = Duration.zero;
    final pbtCtx = PbtContext(
      rng: Random(4),
      fuzz: fuzz,
      onClassify: (_) {},
      onTag: (_, _) {},
    );
    unawaited(fuzz.schedule<void>('task_first', () {}).catchError((_) {}));
    unawaited(fuzz.schedule<void>('task_second', () {}).catchError((_) {}));
    unawaited(fuzz.schedule<void>('task_third', () {}).catchError((_) {}));

    await DiFuzzPbtActions.completeOldest<AsyncFuzzController>(
      fuzzOf: (f) => f,
      flush: (_) => flushed++,
      onAfter: (_, label) => seenLabels.add(label),
    ).execute(fuzz, pbtCtx);
    await DiFuzzPbtActions.completeNewest<AsyncFuzzController>(
      fuzzOf: (f) => f,
      asError: true,
      flush: (_) => flushed++,
      onAfter: (_, label) => seenLabels.add(label),
    ).execute(fuzz, pbtCtx);
    await DiFuzzPbtActions.completeByLabel<AsyncFuzzController>(
      name: 'by_label',
      fuzzOf: (f) => f,
      matchesLabel: (l) => l == 'task_second',
      onAfter: (_, label) => seenLabels.add(label),
    ).execute(fuzz, pbtCtx);
    await DiFuzzPbtActions.yieldMicrotask<AsyncFuzzController>(
      flush: (_) => flushed++,
    ).execute(fuzz, pbtCtx);
    await DiFuzzPbtActions.elapseTime<AsyncFuzzController>(
      durationOf: (_, _) => const Duration(milliseconds: 50),
      elapse: (_, d) => elapsed += d,
    ).execute(fuzz, pbtCtx);

    expect(seenLabels, equals(['task_first', 'task_third', 'task_second']));
    expect(flushed, equals(3));
    expect(elapsed, equals(const Duration(milliseconds: 50)));
    await scope.dispose();
  });

  test(
    'ScopePbtActions + TemporalGenerator verifies multi-actor DI lifecycle',
    () async {
      final actions = <PbtAction<_DiPbtHarness>>[
        ScopePbtActions.initialize<_DiPbtHarness>(
          name: 'init_root',
          weight: 2,
          classification: 'init_root',
          scopeOf: (h) => h.root,
          onPending: (h, f) => h.pending.add(f),
          onError: (h, _, _) => h.errorCount++,
        ),
        ScopePbtActions.createChild<_DiPbtHarness>(
          name: 'create_child_a',
          weight: 2,
          classification: 'create_child_a',
          parentOf: (h) => h.root,
          guard: (h) => h.childA == null,
          moduleOf: (h, _) => h.buildChildAModule(),
          onCreated: (h, child) => h.childA = child,
        ),
        ScopePbtActions.createChild<_DiPbtHarness>(
          name: 'create_child_b',
          weight: 2,
          classification: 'create_child_b',
          parentOf: (h) => h.root,
          guard: (h) => h.childB == null,
          moduleOf: (h, _) => h.buildChildBModule(),
          onCreated: (h, child) => h.childB = child,
        ),
        ScopePbtActions.initialize<_DiPbtHarness>(
          name: 'init_child_a',
          weight: 2,
          classification: 'init_child_a',
          scopeOf: (h) => h.childA,
          onPending: (h, f) => h.pending.add(f),
          onError: (h, _, _) => h.errorCount++,
        ),
        ScopePbtActions.initialize<_DiPbtHarness>(
          name: 'init_child_b',
          weight: 2,
          classification: 'init_child_b',
          scopeOf: (h) => h.childB,
          onPending: (h, f) => h.pending.add(f),
          onError: (h, _, _) => h.errorCount++,
        ),
        ScopePbtActions.openHold<_DiPbtHarness>(
          name: 'open_hold_a',
          weight: 2,
          classification: 'open_hold_a',
          scopeOf: (h) => h.childA,
          labelOf: (h, _) => 'holdA-${h.holdSeq++}',
          onCreated: (h, hold) => h.holdsA.add(hold),
        ),
        ScopePbtActions.openHold<_DiPbtHarness>(
          name: 'open_hold_b',
          weight: 2,
          classification: 'open_hold_b',
          scopeOf: (h) => h.childB,
          labelOf: (h, _) => 'holdB-${h.holdSeq++}',
          onCreated: (h, hold) => h.holdsB.add(hold),
        ),
        ScopePbtActions.closeHold<_DiPbtHarness>(
          name: 'close_hold_a',
          weight: 2,
          classification: 'close_hold_a',
          holdOf: (h) => h.peekHoldA(),
          onAfter: (h) => h.holdsA.removeLast(),
        ),
        ScopePbtActions.closeHold<_DiPbtHarness>(
          name: 'close_hold_b',
          weight: 2,
          classification: 'close_hold_b',
          holdOf: (h) => h.peekHoldB(),
          onAfter: (h) => h.holdsB.removeLast(),
        ),
        ScopePbtActions.forceLazy<_DiPbtHarness, String>(
          name: 'force_lazy_a',
          weight: 2,
          classification: 'force_lazy_a',
          lazyOf: (h) => h.lazyA,
          onValue: (h, v) => h.observedLazyValues.add(v),
          onPending: (h, f) => h.pending.add(f),
          onError: (h, _, _) => h.errorCount++,
        ),
        ScopePbtActions.lookup<_DiPbtHarness, String>(
          name: 'lookup_child_a',
          weight: 2,
          classification: 'lookup_child_a',
          scopeOf: (h) => h.childA,
          key: _kChildA,
          optional: true,
          onValue: (h, v) => h.observedLookups.add(v),
        ),
        ScopePbtActions.getWhenAvailable<_DiPbtHarness, String>(
          name: 'get_when_available_a',
          weight: 1,
          classification: 'get_when_available_a',
          scopeOf: (h) => h.childA,
          key: _kChildA,
          onPending: (h, f) => h.pending.add(f),
          onValue: (h, v) => h.observedLookups.add(v),
          onError: (h, _, _) => h.errorCount++,
        ),
        ScopePbtActions.findNode<_DiPbtHarness, String>(
          name: 'find_node_a',
          weight: 1,
          classification: 'find_node_a',
          scopeOf: (h) => h.childA,
          key: _kChildA,
          onNode: (h, n) {
            if (n != null) h.foundNodesCount++;
          },
        ),
        ScopePbtActions.node<_DiPbtHarness, String>(
          name: 'node_root',
          weight: 1,
          classification: 'node_root',
          scopeOf: (h) => h.root,
          key: _kRoot,
          onNode: (h, _) => h.foundNodesCount++,
        ),
        ScopePbtActions.readNodeValue<_DiPbtHarness, String>(
          name: 'read_node_value_a',
          weight: 1,
          classification: 'read_node_value_a',
          nodeOf: (h) => h.childANode,
          onValue: (h, v) => h.observedNodeValues.add(v),
          onError: (h, _, _) => h.errorCount++,
        ),
        ScopePbtActions.awaitNodeActive<_DiPbtHarness, String>(
          name: 'await_node_active_a',
          weight: 1,
          classification: 'await_node_active_a',
          nodeOf: (h) => h.childANode,
          onPending: (h, f) => h.pending.add(f),
          onValue: (h, v) => h.observedNodeValues.add(v),
          onError: (h, _, _) => h.errorCount++,
        ),
        ScopePbtActions.describe<_DiPbtHarness>(
          name: 'describe_root',
          weight: 1,
          classification: 'describe_root',
          scopeOf: (h) => h.root,
          onDescription: (h, text) => h.observedDescriptions.add(text),
        ),
        ScopePbtActions.disposeNode<_DiPbtHarness, String>(
          name: 'dispose_root_node',
          weight: 1,
          classification: 'dispose_root_node',
          nodeOf: (h) => h.rootNode,
          onPending: (h, f) => h.pending.add(f),
          onError: (h, _, _) => h.errorCount++,
        ),
        ScopePbtActions.listenErrors<_DiPbtHarness>(
          name: 'listen_errors_extra',
          weight: 1,
          classification: 'listen_errors_extra',
          scopeOf: (h) => h.root,
          guard: (h) => h.extraErrorSubs.isEmpty,
          onException: (h, e) => h.extraErrors.add(e),
          onCreated: (h, s) => h.extraErrorSubs.add(s),
        ),
        ScopePbtActions.pauseErrors<_DiPbtHarness>(
          name: 'pause_errors',
          weight: 1,
          classification: 'pause_errors',
          subscriptionOf: (h) => h.errorSub,
        ),
        ScopePbtActions.resumeErrors<_DiPbtHarness>(
          name: 'resume_errors',
          weight: 1,
          classification: 'resume_errors',
          subscriptionOf: (h) => h.errorSub,
        ),
        ScopePbtActions.cancelErrors<_DiPbtHarness>(
          name: 'cancel_errors',
          weight: 1,
          classification: 'cancel_errors',
          subscriptionOf: (h) => h.errorSub,
          onAfter: (h) => h.errorSub = null,
        ),
        ScopePbtActions.cancelController<_DiPbtHarness>(
          name: 'cancel_external',
          weight: 1,
          classification: 'cancel_external',
          controllerOf: (h) => h.activeController(),
          reasonOf: (_, _) => const ExternalCancelReason('pbt_cancel'),
        ),
        ScopePbtActions.addListener<_DiPbtHarness>(
          name: 'add_listener',
          weight: 1,
          classification: 'add_listener',
          scopeOf: (h) => h.root,
          listenerOf: (h) => h.listener,
          onAfter: (h) => h.listenerAttachedCount++,
        ),
        ScopePbtActions.removeListener<_DiPbtHarness>(
          name: 'remove_listener',
          weight: 1,
          classification: 'remove_listener',
          scopeOf: (h) => h.root,
          listenerOf: (h) => h.listener,
          guard: (h) => h.listenerAttachedCount > 0,
          onAfter: (h) => h.listenerAttachedCount--,
        ),
        ScopePbtActions.addThrowingListener<_DiPbtHarness>(
          name: 'add_throwing_listener',
          weight: 1,
          classification: 'add_throwing_listener',
          scopeOf: (h) => h.root,
        ),
        ScopePbtActions.addReentrantListener<_DiPbtHarness>(
          name: 'add_reentrant_listener',
          weight: 1,
          classification: 'add_reentrant_listener',
          scopeOf: (h) => h.root,
          onTrigger: (h, scope) {
            try {
              unawaited(
                scope.initialize().then<void>(
                  (_) {},
                  onError: (Object error, StackTrace _) {
                    h.reentrantErrors.add(error);
                  },
                ),
              );
            } on Object catch (error) {
              h.reentrantErrors.add(error);
            }
          },
        ),
        DiFuzzPbtActions.armToggle<_DiPbtHarness, bool>(
          name: 'arm_dispose_throw',
          weight: 1,
          classification: 'arm_dispose_throw',
          modeOf: (_, _) => true,
          apply: (h, v) => h.throwOnNextDispose = v,
        ),
        ScopePbtActions.disposeIgnoreHolds<_DiPbtHarness>(
          name: 'dispose_child_a_force',
          weight: 1,
          classification: 'dispose_child_a_force',
          scopeOf: (h) => h.childA,
          onPending: (h, f) => h.pending.add(f),
          onError: (h, _, _) => h.errorCount++,
        ),
        ScopePbtActions.dispose<_DiPbtHarness>(
          name: 'dispose_root',
          weight: 1,
          classification: 'dispose_root',
          scopeOf: (h) => h.root,
          onPending: (h, f) => h.pending.add(f),
          onError: (h, _, _) => h.errorCount++,
        ),
        DiFuzzPbtActions.completeOne<_DiPbtHarness>(
          name: 'complete_one_fuzz',
          weight: 3,
          fuzzOf: (h) => h.fuzz,
          errorProbability: 0.1,
          yieldMicrotask: false,
        ),
        DiFuzzPbtActions.succeedOne<_DiPbtHarness>(
          name: 'succeed_one_fuzz',
          weight: 2,
          fuzzOf: (h) => h.fuzz,
          yieldMicrotask: false,
        ),
        DiFuzzPbtActions.failOne<_DiPbtHarness>(
          name: 'fail_one_fuzz',
          weight: 1,
          fuzzOf: (h) => h.fuzz,
          yieldMicrotask: false,
        ),
        DiFuzzPbtActions.completeOldest<_DiPbtHarness>(
          name: 'complete_oldest_fuzz',
          weight: 2,
          fuzzOf: (h) => h.fuzz,
          yieldMicrotask: false,
        ),
        DiFuzzPbtActions.completeNewest<_DiPbtHarness>(
          name: 'complete_newest_fuzz',
          weight: 2,
          fuzzOf: (h) => h.fuzz,
          yieldMicrotask: false,
        ),
        DiFuzzPbtActions.completeByLabel<_DiPbtHarness>(
          name: 'complete_child_fuzz',
          weight: 2,
          fuzzOf: (h) => h.fuzz,
          matchesLabel: (label) => label.startsWith('child'),
          yieldMicrotask: false,
        ),
        DiFuzzPbtActions.yieldMicrotask<_DiPbtHarness>(
          name: 'yield_microtask',
          weight: 1,
        ),
        DiFuzzPbtActions.elapseTime<_DiPbtHarness>(
          name: 'elapse_time',
          weight: 1,
          durationOf: (_, _) => const Duration(milliseconds: 25),
          elapse: (h, d) => h.elapsedTime += d,
        ),
        DiFuzzPbtActions.completeAllPending<_DiPbtHarness>(
          name: 'drain_fuzz',
          weight: 2,
          fuzzOf: (h) => h.fuzz,
          errorProbability: 0.0,
        ),
      ];

      List<int> prefix(List<String> names) => [
        for (final name in names) actions.indexWhere((a) => a.name == name),
      ];

      final generator = TemporalGenerator<_DiPbtHarness>(
        name: 'ScopeAtomicPbt',
        create: (_, fuzz) => _DiPbtHarness(fuzz),
        dispose: (h) => h.drainAndDispose(),
        checkQuiescence: false,
        actions: actions,
        initialPrefixes: [
          prefix([
            'create_child_a',
            'create_child_b',
            'open_hold_a',
            'close_hold_a',
            'open_hold_b',
            'close_hold_b',
            'listen_errors_extra',
            'pause_errors',
            'resume_errors',
            'add_listener',
            'remove_listener',
            'add_throwing_listener',
            'add_reentrant_listener',
            'arm_dispose_throw',
            'init_child_a',
            'complete_child_fuzz',
            'yield_microtask',
            'drain_fuzz',
            'get_when_available_a',
            'force_lazy_a',
            'drain_fuzz',
            'lookup_child_a',
            'find_node_a',
            'read_node_value_a',
            'await_node_active_a',
            'describe_root',
            'elapse_time',
          ]),
          prefix([
            'create_child_a',
            'create_child_b',
            'init_root',
            'succeed_one_fuzz',
            'drain_fuzz',
            'node_root',
            'init_child_a',
            'complete_oldest_fuzz',
            'init_child_b',
            'complete_newest_fuzz',
            'drain_fuzz',
            'cancel_external',
            'dispose_child_a_force',
            'complete_one_fuzz',
            'drain_fuzz',
            'dispose_root_node',
            'fail_one_fuzz',
            'drain_fuzz',
            'cancel_errors',
            'dispose_root',
            'drain_fuzz',
          ]),
        ],
      );

      final result = await runTemporalGenerator(
        generator,
        runs: 25,
        maxSteps: 30,
        seed: 20261229,
        throwOnFailure: true,
      );
      expect(result.passed, isTrue);
      final stats = result.report!.actionStats;
      for (final action in actions) {
        expect(
          stats[action.name]?.executed,
          greaterThan(0),
          reason: action.name,
        );
      }
      expect(
        result.report!.classifications.keys,
        containsAll([
          'init_root',
          'create_child_a',
          'get_when_available_a',
          'find_node_a',
          'node_root',
          'read_node_value_a',
          'await_node_active_a',
          'describe_root',
          'listen_errors_extra',
          'add_throwing_listener',
          'add_reentrant_listener',
          'dispose_child_a_force',
          'force_lazy_a',
          'pause_errors',
          'cancel_errors',
          'cancel_external',
          'arm_dispose_throw',
          'dispose_root',
        ]),
      );
    },
  );
}
