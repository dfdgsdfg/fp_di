import 'dart:async';
import 'dart:math' show Random;

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/verification.dart';
import 'package:test/test.dart';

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
  final observedLookups = <String?>[];
  final observedLazyValues = <String>[];
  StreamSubscription<DiException>? errorSub;
  late final void Function() listener;
  int holdSeq = 0;
  int listenerCalls = 0;
  int listenerAttachedCount = 0;
  int errorCount = 0;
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
    final raw = Scope();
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
    expect(initAction.guard!(host), isFalse);

    hold.close();
    await host.dispose();
    expect(disposeAction.guard!(host), isFalse);
    expect(childAction.guard!(host), isFalse);
    expect(lookupAction.guard!(host), isFalse);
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
        ScopePbtActions.disposeNode<_DiPbtHarness, String>(
          name: 'dispose_root_node',
          weight: 1,
          classification: 'dispose_root_node',
          nodeOf: (h) => h.rootNode,
          onPending: (h, f) => h.pending.add(f),
          onError: (h, _, _) => h.errorCount++,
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
          weight: 4,
          fuzzOf: (h) => h.fuzz,
          yieldMicrotask: false,
        ),
        DiFuzzPbtActions.completeAllPending<_DiPbtHarness>(
          name: 'drain_fuzz',
          weight: 2,
          fuzzOf: (h) => h.fuzz,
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
            'pause_errors',
            'resume_errors',
            'add_listener',
            'remove_listener',
            'arm_dispose_throw',
            'init_child_a',
            'drain_fuzz',
            'force_lazy_a',
            'drain_fuzz',
            'init_child_b',
            'drain_fuzz',
            'init_root',
            'cancel_external',
            'drain_fuzz',
            'lookup_child_a',
            'open_hold_b',
            'dispose_child_a_force',
            'drain_fuzz',
            'dispose_root_node',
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
