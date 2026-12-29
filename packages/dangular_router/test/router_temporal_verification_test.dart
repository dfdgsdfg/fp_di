import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';

enum _TestEntry { internal, deepLink, notification }

final class _ModelRoute extends NavigationRoute {
  _ModelRoute(this.name, {CanonicalPath<Object?>? path})
    : path = path ?? (PatternPath.root / name).toCanonical();

  final String name;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      RouterModalPage<void>(key: pageKey);
}

final class _RouterModelState {
  const _RouterModelState({
    required this.stack,
    required this.inFlight,
    required this.queued,
    required this.burstRemaining,
    required this.proxyDetached,
    required this.disposed,
  });

  final String stack;
  final bool inFlight;
  final int queued;
  final int burstRemaining;
  final bool proxyDetached;
  final bool disposed;

  List<String> get segments => stack.split('/');

  int get length => segments.length;

  String get top => segments.last;

  _RouterModelState copyWith({
    String? stack,
    bool? inFlight,
    int? queued,
    int? burstRemaining,
    bool? proxyDetached,
    bool? disposed,
  }) => _RouterModelState(
    stack: stack ?? this.stack,
    inFlight: inFlight ?? this.inFlight,
    queued: queued ?? this.queued,
    burstRemaining: burstRemaining ?? this.burstRemaining,
    proxyDetached: proxyDetached ?? this.proxyDetached,
    disposed: disposed ?? this.disposed,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _RouterModelState &&
          other.stack == stack &&
          other.inFlight == inFlight &&
          other.queued == queued &&
          other.burstRemaining == burstRemaining &&
          other.proxyDetached == proxyDetached &&
          other.disposed == disposed;

  @override
  int get hashCode => Object.hash(
    stack,
    inFlight,
    queued,
    burstRemaining,
    proxyDetached,
    disposed,
  );

  @override
  String toString() =>
      'Model(stack=$stack, inFlight=$inFlight, queued=$queued, '
      'burst=$burstRemaining, detached=$proxyDetached, disposed=$disposed)';
}

TemporalModel<_RouterModelState> _buildRouterTemporalModel({
  bool injectPostDisposeMutation = false,
}) {
  const routes = <String>['r0', 'r1', 'r2'];
  const start = _RouterModelState(
    stack: 'r0',
    inFlight: false,
    queued: 0,
    burstRemaining: 2,
    proxyDetached: false,
    disposed: false,
  );
  return TemporalModel<_RouterModelState>(
    name: injectPostDisposeMutation
        ? 'RouterQueueAndDetachMutantModel'
        : 'RouterQueueAndDetachModel',
    initialStates: const [start],
    actions: [
      ModelAction.nondet<_RouterModelState, String>(
        name: 'push',
        guard: (s) => (s.disposed || (!s.inFlight && s.length < 3)),
        choices: (_) => routes,
        step: (s, r) {
          if (s.disposed) {
            return injectPostDisposeMutation
                ? s.copyWith(stack: '${s.stack}/$r')
                : s;
          }
          return s.top == r ? s : s.copyWith(stack: '${s.stack}/$r');
        },
      ),
      ModelAction.deterministic(
        name: 'pop',
        guard: (s) => s.disposed || !s.inFlight,
        step: (s) {
          if (s.disposed) return s;
          final segs = s.segments;
          if (segs.length <= 1) return s;
          return s.copyWith(stack: segs.sublist(0, segs.length - 1).join('/'));
        },
      ),
      ModelAction.nondet<_RouterModelState, String>(
        name: 'replaceTop',
        guard: (s) => !s.disposed && !s.inFlight,
        choices: (_) => routes,
        step: (s, r) {
          final segs = s.segments;
          segs[segs.length - 1] = r;
          return s.copyWith(stack: segs.join('/'));
        },
      ),
      ModelAction.deterministic(
        name: 'startAsync',
        guard: (s) => !s.disposed && !s.inFlight,
        step: (s) => s.copyWith(inFlight: true, burstRemaining: 2),
      ),
      ModelAction.deterministic(
        name: 'enqueueQueued',
        guard: (s) =>
            !s.disposed && s.inFlight && s.queued < 2 && s.burstRemaining > 0,
        step: (s) => s.copyWith(
          queued: s.queued + 1,
          burstRemaining: s.burstRemaining - 1,
        ),
      ),
      ModelAction.deterministic(
        name: 'enqueueRestartable',
        guard: (s) => !s.disposed && s.inFlight && s.burstRemaining > 0,
        // Restartable replaces any queued pending same-type command (clamps queued <= 1).
        step: (s) =>
            s.copyWith(queued: 1, burstRemaining: s.burstRemaining - 1),
      ),
      ModelAction.deterministic(
        name: 'enqueueDroppable',
        guard: (s) => !s.disposed && s.inFlight && s.burstRemaining > 0,
        // Droppable ignores arrival while busy.
        step: (s) => s.copyWith(burstRemaining: s.burstRemaining - 1),
      ),
      ModelAction.deterministic(
        name: 'completeAsync',
        guard: (s) => !s.disposed && s.inFlight,
        step: (s) {
          final nextSegs = s.segments;
          final pushed = nextSegs.length < 3 ? '${s.stack}/r2' : s.stack;
          final stillBusy = s.queued > 0;
          return s.copyWith(
            stack: pushed,
            inFlight: stillBusy,
            queued: stillBusy ? s.queued - 1 : 0,
            burstRemaining: stillBusy ? s.burstRemaining : 2,
          );
        },
      ),
      ModelAction.deterministic(
        name: 'detachProxy',
        guard: (s) => !s.proxyDetached,
        step: (s) => s.copyWith(proxyDetached: true),
      ),
      ModelAction.deterministic(
        name: 'dispose',
        guard: (s) => !s.disposed,
        step: (s) => s.copyWith(
          disposed: true,
          inFlight: false,
          queued: 0,
          burstRemaining: 0,
        ),
      ),
    ],
    fairness: [FairnessConstraint.weakFair('completeAsync')],
    invariants: [
      TemporalProperty.always(
        'stack-never-empty',
        prop((s) => s.length >= 1, label: 'stack non-empty'),
      ),
      TemporalProperty.always(
        'bounded-queue',
        prop((s) => s.queued >= 0 && s.queued <= 2, label: '0 <= queued <= 2'),
      ),
    ],
    transitions: [
      TemporalProperty.transition(
        'disposed-freezes-stack',
        prop<ModelStepContext<_RouterModelState>>(
          (ctx) =>
              !ctx.prevState.disposed || ctx.state.stack == ctx.prevState.stack,
          label: 'disposed stack immutable',
        ),
      ),
      TemporalProperty.transition(
        'proxy-detach-monotone',
        prop<ModelStepContext<_RouterModelState>>(
          (ctx) => !ctx.prevState.proxyDetached || ctx.state.proxyDetached,
          label: 'proxy detach monotone',
        ),
      ),
      TemporalProperty.transition(
        'pop-clamps-at-root',
        prop<ModelStepContext<_RouterModelState>>(
          (ctx) => ctx.actionName != 'pop' || ctx.prevState.disposed
              ? true
              : (ctx.prevState.length == 1
                    ? ctx.state.length == 1
                    : ctx.state.length == ctx.prevState.length - 1),
          label: 'pop clamps at length 1',
        ),
      ),
    ],
    liveness: [
      TemporalProperty.leadsTo(
        'async-settles',
        prop((s) => s.inFlight, label: 'inFlight'),
        prop((s) => !s.inFlight || s.disposed, label: 'idle or disposed'),
      ),
    ],
  );
}

final class _RouterTelemetry {
  const _RouterTelemetry({
    required this.stackKeys,
    required this.stackPaths,
    required this.length,
    required this.isDisposed,
    required this.isCancelled,
    required this.proxyDetached,
    required this.proxyChangesAfterDetach,
    required this.inFlightAsyncCount,
    required this.pendingCompletersUnsettled,
    required this.lastOp,
    required this.lastAllowDuplicate,
    required this.lastTargetPath,
    required this.acceptedSyncPushWhenIdle,
    required this.pushedSameTopPath,
    required this.pushDedupHeld,
    required this.acceptedSyncPopWhenIdle,
    required this.popClampedHeld,
    required this.delegatedSettled,
  });

  final String stackKeys;
  final List<CanonicalPath<Object?>> stackPaths;
  final int length;
  final bool isDisposed;
  final bool isCancelled;
  final bool proxyDetached;
  final int proxyChangesAfterDetach;
  final int inFlightAsyncCount;
  final int pendingCompletersUnsettled;
  final String lastOp;
  final bool lastAllowDuplicate;
  final CanonicalPath<Object?>? lastTargetPath;
  final bool acceptedSyncPushWhenIdle;
  final bool pushedSameTopPath;
  final bool pushDedupHeld;
  final bool acceptedSyncPopWhenIdle;
  final bool popClampedHeld;
  final bool delegatedSettled;

  @override
  String toString() =>
      'Telemetry(stack=$stackKeys, len=$length, op=$lastOp, '
      'inFlight=$inFlightAsyncCount, pending=$pendingCompletersUnsettled, '
      'disposed=$isDisposed, detached=$proxyDetached)';
}

final class _AsyncGatedPush extends RouterEvent with CompletableEventMixin {
  _AsyncGatedPush(this.route, {super.policy});
  final NavigationRoute route;
}

final class _AsyncGatedCommand extends Command<RouterState, _AsyncGatedPush> {
  _AsyncGatedCommand(this.host);
  final _RouterVerificationHarness host;

  @override
  Type get eventType => _AsyncGatedPush;

  @override
  Future<void> execute(
    CommandContext<RouterState, _AsyncGatedPush> context,
  ) async {
    host.inFlightAsyncCount++;
    host._record('async_entered');
    try {
      await Future.any<void>([
        host.fuzz.schedule<void>(
          'gated_${context.event.route.key}',
          () {},
          onError: () => StateError('simulated async failure'),
        ),
        context.cancelToken.whenCancelled,
      ]);
      if (context.cancelToken.isCancelled) return;
      final stack = context.currentState.stack;
      if (stack.last.path != context.event.route.path) {
        context.emit(RouterState(stack: [...stack, context.event.route]));
      }
    } finally {
      host.inFlightAsyncCount--;
      host._record('async_exited');
    }
  }
}

final class _BuggyNoDedupPushCommand
    extends Command<RouterState, PushRouterEvent> {
  @override
  Type get eventType => PushRouterEvent;

  @override
  void execute(CommandContext<RouterState, PushRouterEvent> context) {
    // Ignore duplicate top-path suppression for negative mutation test.
    context.emit(
      RouterState(stack: [...context.currentState.stack, context.event.route]),
    );
  }
}

final class _TestResolver implements RouteResolver<_TestEntry> {
  @override
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required _TestEntry entryType,
    required RouteStackMutationType mutationType,
  }) {
    if (parseResult case RouteParseSuccess(:final routes)) {
      return RouteResolveProceed(routes, mutationType);
    }
    if (entryType == _TestEntry.deepLink) {
      return RouteResolveRedirect([
        _ModelRoute('fallback'),
      ], RouteStackMutationType.setStack);
    }
    return const RouteResolveRejected('invalid route');
  }
}

final class _ObservedRouter extends RouterStateMachine {
  _ObservedRouter({
    required super.initialRoutes,
    required super.parser,
    required super.resolver,
    required super.parentCancelToken,
    required super.extraCommands,
    required this.onRouterError,
  });

  final void Function(Object error) onRouterError;

  @override
  void onError(Object error, StackTrace stackTrace) => onRouterError(error);
}

TemporalSpec<_RouterTelemetry, String, String, String, String>
_buildRouterTemporalSpec() => TemporalSpec.all([
  TemporalSpec.invariant(
    'stack-never-empty',
    holds: (s) =>
        !s.hasState || (s.state!.length >= 1 && s.state!.stackPaths.isNotEmpty),
  ),
  TemporalSpec.invariant(
    'detached-proxy-silent',
    holds: (s) => !s.hasState || s.state!.proxyChangesAfterDetach == 0,
  ),
  TemporalSpec.invariant(
    'single-active-command',
    holds: (s) => !s.hasState || s.state!.inFlightAsyncCount <= 1,
  ),
  TemporalSpec.transition(
    'disposed-freezes-stack',
    (prev, next, _) => !prev.isDisposed || next.stackKeys == prev.stackKeys,
  ),
  TemporalSpec.invariant(
    'pop-clamps-at-root',
    when: (s) => s.hasState && s.state!.acceptedSyncPopWhenIdle,
    holds: (s) => s.state!.popClampedHeld,
  ),
  TemporalSpec.invariant(
    'push-dedups-top-path',
    when: (s) =>
        s.hasState &&
        s.state!.acceptedSyncPushWhenIdle &&
        !s.state!.lastAllowDuplicate &&
        s.state!.pushedSameTopPath,
    holds: (s) => s.state!.pushDedupHeld,
  ),
  TemporalSpec.invariant(
    'delegated-completable-always-settles',
    when: (s) => s.hasState && s.state!.lastOp == 'delegated_completable_event',
    holds: (s) => s.state!.delegatedSettled,
  ),
  TemporalSpec.leadsTo(
    'async-command-settles',
    trigger: (s) => s.hasState && s.state!.inFlightAsyncCount > 0,
    target: (s) => s.hasState && s.state!.inFlightAsyncCount == 0,
    allowDispose: true,
  ),
  TemporalSpec.leadsTo(
    'pending-completers-settle',
    trigger: (s) => s.hasState && s.state!.pendingCompletersUnsettled > 0,
    target: (s) => s.hasState && s.state!.pendingCompletersUnsettled == 0,
    allowDispose: true,
  ),
]);

final _itemPattern = (() {
  const idParam = PathParam<int>(name: 'id', codec: PathCodecs.integer);
  return PatternPath.root.literal('item').param(idParam).withAliases([
    PatternPath.root.literal('legacy').param(idParam),
  ]);
})();

final class _RouterVerificationHarness
    with TemporalHostMixin<_RouterTelemetry, String, String, String, String> {
  _RouterVerificationHarness(this.fuzz, {this.injectDedupBug = false})
    : parentSource = CancelSource(),
      routes = <_ModelRoute>[
        _ModelRoute('home'),
        _ModelRoute('profile'),
        _ModelRoute('item:7', path: _itemPattern.toCanonical(7)),
        _ModelRoute('settings'),
      ] {
    final parser = PatternRouteParser([
      RouteDefinition<()>(
        pattern: PatternPath.root / 'home',
        name: 'home',
        builder: (p) => [_ModelRoute('home', path: p)],
      ),
      RouteDefinition<int>(
        pattern: _itemPattern,
        name: 'item',
        builder: (p) => [_ModelRoute('item:${p.params}', path: p)],
      ),
      RouteDefinition<()>(
        pattern: PatternPath.root / 'settings',
        name: 'settings',
        builder: (p) => [_ModelRoute('settings', path: p)],
      ),
    ]);
    router = _ObservedRouter(
      initialRoutes: [routes.first],
      parser: parser,
      resolver: _TestResolver(),
      parentCancelToken: parentSource.token,
      extraCommands: [
        _AsyncGatedCommand(this),
        if (injectDedupBug) _BuggyNoDedupPushCommand(),
      ],
      onRouterError: (error) {
        if (error is StateError && error.message == 'simulated async failure') {
          return;
        }
        if (expectedEmptyStackErrors > 0 && error is ArgumentError) {
          expectedEmptyStackErrors--;
        } else {
          unexpectedErrors.add(error);
        }
      },
    );
    proxy = RouterProxy(initialRouter: router);
    _unlistenProxy = proxy.state.listen((_) {
      if (proxy.isDisposed) {
        proxyChangesAfterDetach++;
      }
    });
    initTemporalMonitor(
      initialState: _buildTelemetry('create'),
      hasInitialState: true,
    );
  }

  final AsyncFuzzController fuzz;
  final bool injectDedupBug;
  final CancelSource parentSource;
  final List<_ModelRoute> routes;
  late final _ObservedRouter router;
  late final RouterProxy proxy;
  late final void Function() _unlistenProxy;

  final List<Future<void>> _trackedFutures = <Future<void>>[];
  final List<Object> unexpectedErrors = <Object>[];
  int _pendingUnsettledCount = 0;
  int inFlightAsyncCount = 0;
  int proxyChangesAfterDetach = 0;
  int expectedEmptyStackErrors = 0;
  bool _ready = false;
  bool _tornDown = false;

  @override
  TemporalSpec<_RouterTelemetry, String, String, String, String>
  get temporalSpec => _buildRouterTemporalSpec();

  Future<void> dispatchAndRecord(
    Future<void> Function() dispatch,
    String op, {
    bool isProxy = false,
    bool allowDuplicate = false,
    CanonicalPath<Object?>? targetPath,
    bool checkSyncPush = false,
    bool checkSyncPop = false,
  }) async {
    final blockedByDetachedProxy = isProxy && proxy.isDisposed;
    final idleBefore =
        !blockedByDetachedProxy &&
        !router.isDisposed &&
        !router.cancelToken.isCancelled &&
        inFlightAsyncCount == 0 &&
        _pendingUnsettledCount == 0 &&
        !fuzz.hasPending;
    if (idleBefore) {
      final prevLen = router.currentState.length;
      final prevTopPath = router.currentState.currentPath;
      await trackFuture(dispatch(), recordOnSettle: false);
      final nextLen = router.currentState.length;
      final pushedSameTop =
          checkSyncPush && !allowDuplicate && targetPath == prevTopPath;
      final dedupHeld = !pushedSameTop || nextLen == prevLen;
      final popHeld =
          !checkSyncPop ||
          (prevLen == 1 ? nextLen == 1 : nextLen == prevLen - 1);
      _record(
        op,
        allowDuplicate: allowDuplicate,
        targetPath: targetPath,
        acceptedSyncPushWhenIdle: checkSyncPush,
        pushedSameTopPath: pushedSameTop,
        pushDedupHeld: dedupHeld,
        acceptedSyncPopWhenIdle: checkSyncPop,
        popClampedHeld: popHeld,
      );
    } else if (blockedByDetachedProxy) {
      await trackFuture(dispatch(), recordOnSettle: false);
      _record(op);
    } else {
      unawaited(trackFuture(dispatch()));
      _record(op);
    }
  }

  Future<void> ensureInit() async {
    if (_ready) return;
    _ready = true;
    await router.init();
  }

  Future<void> trackFuture(Future<void> future, {bool recordOnSettle = true}) {
    _pendingUnsettledCount++;
    late final Future<void> wrapped;
    wrapped = future.whenComplete(() {
      _pendingUnsettledCount--;
      if (recordOnSettle) _record('future_settled');
    });
    _trackedFutures.add(wrapped);
    return wrapped;
  }

  _RouterTelemetry _buildTelemetry(
    String lastOp, {
    bool lastAllowDuplicate = false,
    CanonicalPath<Object?>? lastTargetPath,
    bool acceptedSyncPushWhenIdle = false,
    bool pushedSameTopPath = false,
    bool pushDedupHeld = true,
    bool acceptedSyncPopWhenIdle = false,
    bool popClampedHeld = true,
    bool delegatedSettled = true,
  }) {
    final stack = router.currentState.stack;
    return _RouterTelemetry(
      stackKeys: stack.map((r) => r.key).join('/'),
      stackPaths: [for (final r in stack) r.path],
      length: stack.length,
      isDisposed: router.isDisposed,
      isCancelled: router.cancelToken.isCancelled,
      proxyDetached: proxy.isDisposed,
      proxyChangesAfterDetach: proxyChangesAfterDetach,
      inFlightAsyncCount: inFlightAsyncCount,
      pendingCompletersUnsettled: _pendingUnsettledCount,
      lastOp: lastOp,
      lastAllowDuplicate: lastAllowDuplicate,
      lastTargetPath: lastTargetPath,
      acceptedSyncPushWhenIdle: acceptedSyncPushWhenIdle,
      pushedSameTopPath: pushedSameTopPath,
      pushDedupHeld: pushDedupHeld,
      acceptedSyncPopWhenIdle: acceptedSyncPopWhenIdle,
      popClampedHeld: popClampedHeld,
      delegatedSettled: delegatedSettled,
    );
  }

  void _record(
    String op, {
    bool allowDuplicate = false,
    CanonicalPath<Object?>? targetPath,
    bool acceptedSyncPushWhenIdle = false,
    bool pushedSameTopPath = false,
    bool pushDedupHeld = true,
    bool acceptedSyncPopWhenIdle = false,
    bool popClampedHeld = true,
    bool delegatedSettled = true,
  }) {
    if (_tornDown) return;
    recordTemporal(
      (m) => m.onStateChange(
        _buildTelemetry(
          op,
          lastAllowDuplicate: allowDuplicate,
          lastTargetPath: targetPath,
          acceptedSyncPushWhenIdle: acceptedSyncPushWhenIdle,
          pushedSameTopPath: pushedSameTopPath,
          pushDedupHeld: pushDedupHeld,
          acceptedSyncPopWhenIdle: acceptedSyncPopWhenIdle,
          popClampedHeld: popClampedHeld,
          delegatedSettled: delegatedSettled,
        ),
        label: op,
      ),
    );
  }

  Future<void> teardown() async {
    if (_tornDown) return;
    _tornDown = true;
    _unlistenProxy();
    await proxy.dispose();
    await router.dispose();
    if (_trackedFutures.isNotEmpty) {
      await Future.wait(_trackedFutures);
    }
    expect(unexpectedErrors, isEmpty);
    parentSource.dispose();
    disposeTemporalMonitor();
  }
}

TemporalGenerator<_RouterVerificationHarness> _buildRouterGenerator({
  bool injectDedupBug = false,
}) => TemporalGenerator<_RouterVerificationHarness>(
  name: injectDedupBug ? 'RouterTemporalBuggyPbt' : 'RouterTemporalPbt',
  create: (_, fuzz) =>
      _RouterVerificationHarness(fuzz, injectDedupBug: injectDedupBug),
  dispose: (h) => h.teardown(),
  actions: [
    PbtAction.guided(
      name: 'push_seq',
      weight: 3,
      run: (h, ctx) async {
        await h.ensureInit();
        final useTop = ctx.rng.nextBool();
        final target = useTop
            ? h.routes.firstWhere(
                (r) => r.path == h.router.currentState.currentPath,
                orElse: () => h.routes[0],
              )
            : h.routes[ctx.rng.nextInt(h.routes.length)];
        await h.dispatchAndRecord(
          () => h.router.pushRoute(target),
          'push_seq',
          targetPath: target.path,
          checkSyncPush: true,
        );
      },
    ),
    PbtAction.guided(
      name: 'push_dup',
      run: (h, ctx) async {
        await h.ensureInit();
        final target = h.routes[ctx.rng.nextInt(h.routes.length)];
        await h.dispatchAndRecord(
          () => h.router.pushRoute(target, allowDuplicate: true),
          'push_dup',
          allowDuplicate: true,
        );
      },
    ),
    PbtAction.guided(
      name: 'push_droppable',
      run: (h, ctx) async {
        await h.ensureInit();
        final target = h.routes[ctx.rng.nextInt(h.routes.length)];
        await h.dispatchAndRecord(
          () => h.router.pushRoute(target, policy: RouterQueuePolicy.droppable),
          'push_droppable',
        );
      },
    ),
    PbtAction.guided(
      name: 'push_restartable',
      run: (h, ctx) async {
        await h.ensureInit();
        final target = h.routes[ctx.rng.nextInt(h.routes.length)];
        await h.dispatchAndRecord(
          () =>
              h.router.pushRoute(target, policy: RouterQueuePolicy.restartable),
          'push_restartable',
        );
      },
    ),
    PbtAction.guided(
      name: 'pop',
      weight: 2,
      run: (h, _) async {
        await h.ensureInit();
        await h.dispatchAndRecord(
          () => h.router.pop(),
          'pop',
          checkSyncPop: true,
        );
      },
    ),
    PbtAction.guided(
      name: 'forPage_valid_and_stale_pop',
      weight: 2,
      run: (h, _) async {
        await h.ensureInit();
        final snap = h.router.currentState;
        final topId = snap.pageIdentityAt(snap.length - 1);
        final idleBefore =
            !h.router.isDisposed &&
            !h.router.cancelToken.isCancelled &&
            h.inFlightAsyncCount == 0 &&
            h._pendingUnsettledCount == 0 &&
            !h.fuzz.hasPending;
        if (idleBefore) {
          final prevLen = snap.length;
          // Dispatching two PopRouterEvent.forPage events from the same
          // snapshot must pop at most once (second is stale and ignored).
          await h.trackFuture(
            h.router.addCompletable(PopRouterEvent.forPage(topId)),
            recordOnSettle: false,
          );
          await h.trackFuture(
            h.router.addCompletable(PopRouterEvent.forPage(topId)),
            recordOnSettle: false,
          );
          final nextLen = h.router.currentState.length;
          final expectedLen = prevLen == 1 ? 1 : prevLen - 1;
          expect(nextLen, expectedLen);
          h._record('forPage_valid_and_stale_pop');
        } else {
          unawaited(
            h.trackFuture(
              h.router.addCompletable(PopRouterEvent.forPage(topId)),
            ),
          );
          h._record('forPage_valid_and_stale_pop');
        }
      },
    ),
    PbtAction.guided(
      name: 'delegated_completable_event',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final inner = _CompletablePush(
          h.routes[ctx.rng.nextInt(h.routes.length)],
        );
        final wrapped = _DelegatedRouterEvent(inner);
        final blocked =
            h.proxy.isDisposed ||
            h.router.isDisposed ||
            h.router.cancelToken.isCancelled;
        if (blocked) {
          h.proxy.add(wrapped);
          await Future<void>.value();
          h._record(
            'delegated_completable_event',
            delegatedSettled: inner.completer.isCompleted,
          );
        } else {
          final idle =
              h.inFlightAsyncCount == 0 &&
              h._pendingUnsettledCount == 0 &&
              !h.fuzz.hasPending;
          h.proxy.add(wrapped);
          if (idle) {
            await h.trackFuture(inner.completer.future, recordOnSettle: false);
            h._record(
              'delegated_completable_event',
              delegatedSettled: inner.completer.isCompleted,
            );
          } else {
            unawaited(h.trackFuture(inner.completer.future));
            h._record('delegated_completable_event', delegatedSettled: true);
          }
        }
      },
    ),
    PbtAction.guided(
      name: 'popUntil',
      run: (h, ctx) async {
        await h.ensureInit();
        final target = h.routes[ctx.rng.nextInt(h.routes.length)];
        await h.dispatchAndRecord(
          () => h.router.popUntil((r) => r.path == target.path),
          'popUntil',
        );
      },
    ),
    PbtAction.guided(
      name: 'replaceTop',
      run: (h, ctx) async {
        await h.ensureInit();
        final target = h.routes[ctx.rng.nextInt(h.routes.length)];
        await h.dispatchAndRecord(
          () => h.router.replaceTop(target),
          'replaceTop',
        );
      },
    ),
    PbtAction.guided(
      name: 'setStack_valid',
      run: (h, ctx) async {
        await h.ensureInit();
        final next = List<NavigationRoute>.generate(
          1 + ctx.rng.nextInt(3),
          (_) => h.routes[ctx.rng.nextInt(h.routes.length)],
        );
        await h.dispatchAndRecord(
          () => h.router.setStack(next),
          'setStack_valid',
        );
      },
    ),
    PbtAction.guided(
      name: 'setStack_empty_rejected',
      run: (h, _) async {
        await h.ensureInit();
        if (!h.router.isDisposed && !h.router.cancelToken.isCancelled) {
          h.expectedEmptyStackErrors++;
        }
        await h.dispatchAndRecord(
          () => h.router.setStack(const <NavigationRoute>[]),
          'setStack_empty_rejected',
        );
      },
    ),
    PbtAction.guided(
      name: 'resolve_primary',
      run: (h, _) async {
        await h.ensureInit();
        await h.dispatchAndRecord(
          () => h.router.addCompletable(
            ResolveRawPathRouterEvent(
              Uri.parse('/item/7'),
              entryType: _TestEntry.internal,
            ),
          ),
          'resolve_primary',
        );
      },
    ),
    PbtAction.guided(
      name: 'resolve_alias',
      run: (h, _) async {
        await h.ensureInit();
        await h.dispatchAndRecord(
          () => h.router.addCompletable(
            ResolveRawPathRouterEvent(
              Uri.parse('/legacy/9'),
              entryType: _TestEntry.internal,
            ),
          ),
          'resolve_alias',
        );
      },
    ),
    PbtAction.guided(
      name: 'resolve_invalid',
      run: (h, _) async {
        await h.ensureInit();
        await h.dispatchAndRecord(
          () => h.router.addCompletable(
            ResolveRawPathRouterEvent(
              Uri.parse('/item/bad'),
              entryType: _TestEntry.deepLink,
            ),
          ),
          'resolve_invalid',
        );
      },
    ),
    PbtAction.guided(
      name: 'resolve_not_found',
      run: (h, _) async {
        await h.ensureInit();
        await h.dispatchAndRecord(
          () => h.router.addCompletable(
            ResolveRawPathRouterEvent(
              Uri.parse('/missing'),
              entryType: _TestEntry.notification,
            ),
          ),
          'resolve_not_found',
        );
      },
    ),
    PbtAction.guided(
      name: 'resolve_push_mutation',
      run: (h, _) async {
        await h.ensureInit();
        await h.dispatchAndRecord(
          () => h.router.addCompletable(
            ResolveRawPathRouterEvent(
              Uri.parse('/settings'),
              entryType: _TestEntry.internal,
              mutationType: RouteStackMutationType.push,
            ),
          ),
          'resolve_push_mutation',
        );
      },
    ),
    PbtAction.guided(
      name: 'resolve_pop_until_mutation',
      run: (h, _) async {
        await h.ensureInit();
        await h.dispatchAndRecord(
          () => h.router.addCompletable(
            ResolveRawPathRouterEvent(
              Uri.parse('/home'),
              entryType: _TestEntry.internal,
              mutationType: RouteStackMutationType.popUntil,
            ),
          ),
          'resolve_pop_until_mutation',
        );
      },
    ),
    PbtAction.guided(
      name: 'start_gated_async',
      weight: 3,
      run: (h, ctx) async {
        await h.ensureInit();
        final route = h.routes[ctx.rng.nextInt(h.routes.length)];
        unawaited(
          h.trackFuture(h.router.addCompletable(_AsyncGatedPush(route))),
        );
        h._record('start_gated_async');
      },
    ),
    PbtAction.guided(
      name: 'burst_queued_policies',
      weight: 2,
      guard: (h) => h.inFlightAsyncCount > 0,
      run: (h, ctx) async {
        await h.ensureInit();
        final r1 = h.routes[ctx.rng.nextInt(h.routes.length)];
        final r2 = h.routes[ctx.rng.nextInt(h.routes.length)];
        unawaited(
          h.trackFuture(
            h.router.addCompletable(
              _AsyncGatedPush(r1, policy: RouterQueuePolicy.droppable),
            ),
          ),
        );
        unawaited(
          h.trackFuture(
            h.router.pushRoute(r1, policy: RouterQueuePolicy.restartable),
          ),
        );
        unawaited(
          h.trackFuture(
            h.router.pushRoute(r2, policy: RouterQueuePolicy.restartable),
          ),
        );
        unawaited(
          h.trackFuture(
            h.router.pushRoute(r2, policy: RouterQueuePolicy.droppable),
          ),
        );
        h._record('burst_queued_policies');
      },
    ),
    PbtAction.guided(
      name: 'release_gated_async',
      weight: 4,
      guard: (h) => h.fuzz.hasPending,
      run: (h, ctx) async {
        await h.fuzz.completeRandom(ctx.rng, errorProbability: 0.25);
        h._record('release_gated_async');
      },
    ),
    PbtAction.guided(
      name: 'detach_proxy',
      guard: (h) => !h.proxy.isDisposed,
      run: (h, _) async {
        await h.proxy.dispose();
        h._record('detach_proxy');
      },
    ),
    PbtAction.guided(
      name: 'dispatch_via_proxy',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final target = h.routes[ctx.rng.nextInt(h.routes.length)];
        await h.dispatchAndRecord(
          () => h.proxy.pushRoute(target),
          'dispatch_via_proxy',
          isProxy: true,
        );
      },
    ),
    PbtAction.guided(
      name: 'cancel_parent_token',
      guard: (h) => !h.parentSource.isCancelled,
      run: (h, _) {
        h.parentSource.cancel(const ExternalCancelReason('pbt-cancel'));
        h._record('cancel_parent_token');
      },
    ),
    PbtAction.guided(
      name: 'dispose_router',
      guard: (h) => !h.router.isDisposed,
      run: (h, _) async {
        await h.router.dispose();
        h._record('dispose_router');
      },
    ),
  ],
);

void main() {
  test(
    'ModelChecker verifies bounded router queue, detach, and liveness model',
    () {
      final result = const ModelChecker().verify(_buildRouterTemporalModel());
      expect(result.passed, isTrue, reason: result.formatReport());
      expect(result.statesExplored, greaterThan(0));
    },
  );

  test('TemporalGenerator verifies router TemporalSpec with zero vacuous '
      'properties and full action coverage', () async {
    final result = await runTemporalGenerator(
      _buildRouterGenerator(),
      runs: 100,
      maxSteps: 20,
      seed: 20261214,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue, reason: '${result.failure}');
    final report = result.report!;
    expect(report.vacuousProperties, isEmpty);
    for (final entry in report.actionStats.entries) {
      expect(entry.value.executed, greaterThan(0), reason: entry.key);
    }
  });

  test('TemporalGenerator detects injected top-path dedup regression and '
      'shrinks counterexample', () async {
    final result = await runTemporalGenerator(
      _buildRouterGenerator(injectDedupBug: true),
      runs: 40,
      maxSteps: 15,
      seed: 99,
      shrink: true,
    );
    expect(result.passed, isFalse);
    expect(result.failure, isNotNull);
    expect(result.failure!.violation.propertyName, 'push-dedups-top-path');
    expect(
      result.failure!.minimalSteps.length,
      lessThanOrEqualTo(result.failure!.originalStepCount),
    );
  });

  test('V-T-NV-RTR-007 ModelChecker verifies RouterProxy generation '
      'monotonicity, stale emission isolation, and expired pop filtering', () {
    final result = const ModelChecker().verify(_buildSwitchingModel());
    expect(result.passed, isTrue, reason: result.formatReport());
    expect(result.statesExplored, greaterThan(0));
  });

  test('V-T-NV-RTR-007 TemporalGenerator verifies live RouterProxy '
      'transitions, detached isolation, and expired pop filtering', () async {
    final result = await runTemporalGenerator(
      _buildSwitchingGenerator(),
      runs: 80,
      maxSteps: 18,
      seed: 20261215,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue, reason: '${result.failure}');
    final report = result.report!;
    expect(report.vacuousProperties, isEmpty);
    for (final entry in report.actionStats.entries) {
      expect(entry.value.executed, greaterThan(0), reason: entry.key);
    }
  });

  test('V-T-NV-RTR-008 ModelChecker bridges RouteScopeGraph.product and '
      'verifies legal graph reachability and invariants', () {
    final result = const ModelChecker().verify(_buildScopeGraphBridgeModel());
    expect(result.passed, isTrue, reason: result.formatReport());
    expect(result.statesExplored, 6);
  });

  test('ModelChecker mutation controls verify router and switching models '
      'detect post-dispose mutations, stale leaks, and expired pops', () {
    final postDisposeMutant = const ModelChecker().verify(
      _buildRouterTemporalModel(injectPostDisposeMutation: true),
    );
    expect(postDisposeMutant.passed, isFalse);

    final staleLeakMutant = const ModelChecker().verify(
      _buildSwitchingModel(injectStaleLeakBug: true),
    );
    expect(staleLeakMutant.passed, isFalse);

    final expiredPopMutant = const ModelChecker().verify(
      _buildSwitchingModel(injectExpiredPopBug: true),
    );
    expect(expiredPopMutant.passed, isFalse);
  });

  test('V-T-NV-RTR-007 TemporalGenerator verifies nested '
      'RouterProxy(RouterProxy) multi-layer pageIdentityPrefix pop '
      'routing, stale rejection, and mid-run dispose', () async {
    final result = await runTemporalGenerator(
      _buildNestedSwitchingGenerator(),
      runs: 60,
      maxSteps: 18,
      seed: 20261231,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue, reason: '${result.failure}');
    final report = result.report!;
    expect(report.vacuousProperties, isEmpty);
    for (final entry in report.actionStats.entries) {
      expect(entry.value.executed, greaterThan(0), reason: entry.key);
    }
  });

  test('V-T-NV-RTR-008 TemporalGenerator verifies StateMachinePlanKeySource + '
      'RouterProxy.fromSignal with SignalBatch coalescing, forPage, '
      'DelegatableEvent, and mid-run dispose', () async {
    final result = await runTemporalGenerator(
      _buildSignalSwitchGenerator(),
      runs: 60,
      maxSteps: 18,
      seed: 20261216,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue, reason: '${result.failure}');
    final report = result.report!;
    expect(report.vacuousProperties, isEmpty);
    for (final entry in report.actionStats.entries) {
      expect(entry.value.executed, greaterThan(0), reason: entry.key);
    }
  });
}

final class _SwitchingModelState {
  const _SwitchingModelState({
    required this.activeRouter,
    required this.generation,
    required this.staleLeaks,
    required this.expiredPopsAccepted,
    required this.disposed,
  });

  final int activeRouter; // 0 = guest, 1 = session1, 2 = session2
  final int generation;
  final int staleLeaks;
  final int expiredPopsAccepted;
  final bool disposed;

  _SwitchingModelState copyWith({
    int? activeRouter,
    int? generation,
    int? staleLeaks,
    int? expiredPopsAccepted,
    bool? disposed,
  }) => _SwitchingModelState(
    activeRouter: activeRouter ?? this.activeRouter,
    generation: generation ?? this.generation,
    staleLeaks: staleLeaks ?? this.staleLeaks,
    expiredPopsAccepted: expiredPopsAccepted ?? this.expiredPopsAccepted,
    disposed: disposed ?? this.disposed,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _SwitchingModelState &&
          other.activeRouter == activeRouter &&
          other.generation == generation &&
          other.staleLeaks == staleLeaks &&
          other.expiredPopsAccepted == expiredPopsAccepted &&
          other.disposed == disposed;

  @override
  int get hashCode => Object.hash(
    activeRouter,
    generation,
    staleLeaks,
    expiredPopsAccepted,
    disposed,
  );
}

TemporalModel<_SwitchingModelState> _buildSwitchingModel({
  bool injectStaleLeakBug = false,
  bool injectExpiredPopBug = false,
}) {
  const start = _SwitchingModelState(
    activeRouter: 0,
    generation: 0,
    staleLeaks: 0,
    expiredPopsAccepted: 0,
    disposed: false,
  );
  return TemporalModel<_SwitchingModelState>(
    name: 'RouterProxyModel',
    initialStates: const [start],
    actions: [
      ModelAction.deterministic(
        name: 'switchToSession1',
        guard: (s) => !s.disposed && s.activeRouter != 1 && s.generation < 3,
        step: (s) => s.copyWith(activeRouter: 1, generation: s.generation + 1),
      ),
      ModelAction.deterministic(
        name: 'switchToSession2',
        guard: (s) => !s.disposed && s.activeRouter == 1 && s.generation < 3,
        step: (s) => s.copyWith(activeRouter: 2, generation: s.generation + 1),
      ),
      ModelAction.deterministic(
        name: 'switchBackGuest',
        guard: (s) => !s.disposed && s.activeRouter > 0 && s.generation < 3,
        step: (s) => s.copyWith(activeRouter: 0, generation: s.generation + 1),
      ),
      ModelAction.nondet<_SwitchingModelState, int>(
        name: 'staleEmissionFromDetached',
        guard: (s) => !s.disposed && s.generation > 0,
        choices: (s) => [0, 1, 2].where((r) => r != s.activeRouter).toList(),
        step: (s, sourceRouter) {
          final isDetached = sourceRouter != s.activeRouter;
          final leaked = isDetached && injectStaleLeakBug;
          return s.copyWith(staleLeaks: s.staleLeaks + (leaked ? 1 : 0));
        },
      ),
      ModelAction.nondet<_SwitchingModelState, int>(
        name: 'expiredGenerationPop',
        guard: (s) => !s.disposed && s.generation > 0,
        choices: (s) => List<int>.generate(s.generation, (g) => g),
        step: (s, popGen) {
          final expired = popGen != s.generation;
          final accepted = expired && injectExpiredPopBug;
          return s.copyWith(
            expiredPopsAccepted: s.expiredPopsAccepted + (accepted ? 1 : 0),
          );
        },
      ),
      ModelAction.deterministic(
        name: 'dispose',
        guard: (s) => !s.disposed,
        step: (s) => s.copyWith(disposed: true),
      ),
    ],
    invariants: [
      TemporalProperty.always(
        'zero-stale-leaks',
        prop((s) => s.staleLeaks == 0, label: 'staleLeaks == 0'),
      ),
      TemporalProperty.always(
        'zero-expired-pops',
        prop(
          (s) => s.expiredPopsAccepted == 0,
          label: 'expiredPopsAccepted == 0',
        ),
      ),
    ],
    transitions: [
      TemporalProperty.transition(
        'generation-monotone',
        prop<ModelStepContext<_SwitchingModelState>>(
          (ctx) => ctx.state.generation >= ctx.prevState.generation,
          label: 'scopeGeneration monotone',
        ),
      ),
      TemporalProperty.transition(
        'switch-increments-generation',
        prop<ModelStepContext<_SwitchingModelState>>(
          (ctx) =>
              ctx.state.activeRouter == ctx.prevState.activeRouter ||
              ctx.state.generation == ctx.prevState.generation + 1,
          label: 'switchRouter increments generation',
        ),
      ),
    ],
  );
}

final class _SwitchingPbtHarness
    with
        TemporalHostMixin<
          _SwitchingPbtSnapshot,
          String,
          String,
          String,
          String
        > {
  _SwitchingPbtHarness() {
    guestRouter = RouterStateMachine(initialRoutes: [_ModelRoute('guest')]);
    switching = RouterProxy(
      initialRouter: guestRouter,
      initialScopeId: 'guest',
    );
    _unlisten = switching.state.listen((_) {
      emissionCount++;
    });
    initTemporalMonitor(initialState: _buildSnapshot(), hasInitialState: true);
  }

  late final RouterStateMachine guestRouter;
  late final RouterProxy switching;
  late final void Function() _unlisten;
  final List<RouterStateMachine> sessionRouters = <RouterStateMachine>[];
  final List<RouterStateMachine> detachedRouters = <RouterStateMachine>[];
  final List<_ModelRoute> routes = <_ModelRoute>[
    _ModelRoute('r0'),
    _ModelRoute('r1'),
    _ModelRoute('r2'),
  ];

  bool _guestInit = false;
  bool _tornDown = false;
  final List<IdentityKey> priorGenerationIdentities = <IdentityKey>[];
  int nextSessionId = 1;
  int emissionCount = 0;
  int staleLeaks = 0;
  int expiredPopsAccepted = 0;
  int prevGeneration = 0;
  int currentGeneration = 0;
  bool lastPostDisposeSettled = true;
  String lastLabel = 'init';

  @override
  TemporalSpec<_SwitchingPbtSnapshot, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'switching-zero-stale-leaks',
      holds: (s) => !s.hasState || s.state!.staleLeaks == 0,
    ),
    TemporalSpec.invariant(
      'switching-zero-expired-pops',
      when: (s) => s.hasState && s.state!.lastLabel == 'expired_pop_rejected',
      holds: (s) => s.state!.expiredPopsAccepted == 0,
    ),
    TemporalSpec.invariant(
      'switching-post-dispose-settles',
      when: (s) => s.hasState && s.state!.lastLabel == 'post_dispose_dispatch',
      holds: (s) => s.state!.lastPostDisposeSettled,
    ),
    TemporalSpec.invariant(
      'switching-generation-monotone',
      holds: (s) =>
          !s.hasState || s.state!.generation >= s.state!.prevGeneration,
    ),
    TemporalSpec.invariant(
      'switching-stack-non-empty',
      holds: (s) => !s.hasState || s.state!.stackLength >= 1,
    ),
  ]);

  _SwitchingPbtSnapshot _buildSnapshot() => _SwitchingPbtSnapshot(
    scopeId: switching.currentState.scopeId,
    prevGeneration: prevGeneration,
    generation: currentGeneration,
    stackLength: switching.currentState.length,
    staleLeaks: staleLeaks,
    expiredPopsAccepted: expiredPopsAccepted,
    lastPostDisposeSettled: lastPostDisposeSettled,
    lastLabel: lastLabel,
  );

  void recordStep(String label, {bool postDisposeSettled = true}) {
    if (_tornDown) return;
    lastLabel = label;
    lastPostDisposeSettled = postDisposeSettled;
    prevGeneration = currentGeneration;
    currentGeneration = switching.currentState.scopeGeneration;
    recordTemporal((m) => m.onStateChange(_buildSnapshot(), label: label));
  }

  Future<void> ensureGuestInit() async {
    if (!_guestInit) {
      await guestRouter.init();
      _guestInit = true;
    }
  }

  Future<void> dispose() async {
    if (_tornDown) return;
    _tornDown = true;
    _unlisten();
    await switching.dispose();
    for (final session in sessionRouters) {
      await session.dispose();
    }
    await guestRouter.dispose();
    disposeTemporalMonitor();
  }
}

final class _SwitchingPbtSnapshot {
  const _SwitchingPbtSnapshot({
    required this.scopeId,
    required this.prevGeneration,
    required this.generation,
    required this.stackLength,
    required this.staleLeaks,
    required this.expiredPopsAccepted,
    required this.lastPostDisposeSettled,
    required this.lastLabel,
  });

  final String? scopeId;
  final int prevGeneration;
  final int generation;
  final int stackLength;
  final int staleLeaks;
  final int expiredPopsAccepted;
  final bool lastPostDisposeSettled;
  final String lastLabel;
}

TemporalGenerator<_SwitchingPbtHarness> _buildSwitchingGenerator() =>
    TemporalGenerator<_SwitchingPbtHarness>(
      name: 'RouterProxyTemporalPbt',
      create: (_, _) => _SwitchingPbtHarness(),
      dispose: (h) => h.dispose(),
      actions: [
        PbtAction.guided(
          name: 'switch_to_session',
          weight: 2,
          guard: (h) => !h.switching.isDisposed,
          run: (h, _) async {
            await h.ensureGuestInit();
            final stateBefore = h.switching.currentState;
            h.priorGenerationIdentities.add(
              stateBefore.pageIdentityAt(stateBefore.length - 1),
            );
            final previous = h.switching.activeRouter as RouterStateMachine?;
            if (previous != null && !identical(previous, h.guestRouter)) {
              h.detachedRouters.add(previous);
            }
            final tag = 'session_${h.nextSessionId++}';
            final next = RouterStateMachine(
              initialRoutes: [_ModelRoute('entry_$tag')],
            );
            await next.init();
            h.sessionRouters.add(next);
            h.switching.switchRouter(next, scopeId: tag);
            h.recordStep('switch_to_session');
          },
        ),
        PbtAction.guided(
          name: 'switch_back_guest',
          guard: (h) =>
              !h.switching.isDisposed &&
              !identical(h.switching.activeRouter, h.guestRouter),
          run: (h, _) async {
            await h.ensureGuestInit();
            final stateBefore = h.switching.currentState;
            h.priorGenerationIdentities.add(
              stateBefore.pageIdentityAt(stateBefore.length - 1),
            );
            final previous = h.switching.activeRouter as RouterStateMachine?;
            if (previous != null && !identical(previous, h.guestRouter)) {
              h.detachedRouters.add(previous);
            }
            h.switching.switchRouter(h.guestRouter, scopeId: 'guest');
            h.recordStep('switch_back_guest');
          },
        ),
        PbtAction.guided(
          name: 'push_on_active',
          weight: 2,
          guard: (h) => !h.switching.isDisposed,
          run: (h, ctx) async {
            await h.ensureGuestInit();
            final route = h.routes[ctx.rng.nextInt(h.routes.length)];
            await h.switching.pushRoute(route);
            h.recordStep('push_on_active');
          },
        ),
        PbtAction.guided(
          name: 'mutate_detached_router',
          guard: (h) => !h.switching.isDisposed && h.detachedRouters.isNotEmpty,
          run: (h, ctx) async {
            final detached =
                h.detachedRouters[ctx.rng.nextInt(h.detachedRouters.length)];
            final before = h.emissionCount;
            await detached.pushRoute(_ModelRoute('detached_noise'));
            if (h.emissionCount != before) {
              h.staleLeaks++;
            }
            h.recordStep('mutate_detached_router');
          },
        ),
        PbtAction.guided(
          name: 'expired_pop_rejected',
          guard: (h) =>
              !h.switching.isDisposed &&
              h.switching.scopeGeneration > 0 &&
              h.switching.currentState.length > 1 &&
              h.priorGenerationIdentities.isNotEmpty,
          run: (h, ctx) async {
            final beforeLen = h.switching.currentState.length;
            final stale =
                h.priorGenerationIdentities[ctx.rng.nextInt(
                  h.priorGenerationIdentities.length,
                )];
            await h.switching.addCompletable(PopRouterEvent.forPage(stale));
            if (h.switching.currentState.length != beforeLen) {
              h.expiredPopsAccepted++;
            }
            h.recordStep('expired_pop_rejected');
          },
        ),
        PbtAction.guided(
          name: 'dispose_switching_mid_run',
          weight: 1,
          guard: (h) => !h.switching.isDisposed,
          run: (h, _) async {
            await h.ensureGuestInit();
            await h.switching.dispose();
            h.recordStep('dispose_switching_mid_run');
          },
        ),
        PbtAction.guided(
          name: 'post_dispose_dispatch',
          weight: 2,
          guard: (h) => h.switching.isDisposed,
          run: (h, _) async {
            final ev = _CompletablePush(_ModelRoute('after_dispose'));
            h.switching.add(ev);
            await h.switching.pushRoute(_ModelRoute('after_dispose_2'));
            h.recordStep(
              'post_dispose_dispatch',
              postDisposeSettled: ev.completer.isCompleted,
            );
          },
        ),
      ],
    );

final class _CompletablePush extends RouterEvent
    with CompletableEventMixin
    implements DelegatableEvent<Object> {
  _CompletablePush(NavigationRoute route) : event = PushRouterEvent(route);

  @override
  final PushRouterEvent event;
}

final class _DelegatedRouterEvent extends RouterEvent
    implements DelegatableEvent<Object> {
  _DelegatedRouterEvent(this.event);

  @override
  final RouterEvent event;
}

final class _NestedSwitchingSnapshot {
  const _NestedSwitchingSnapshot({
    required this.outerGeneration,
    required this.prevOuterGeneration,
    required this.stackLength,
    required this.validPopWorked,
    required this.stalePopRejected,
    required this.postDisposeSettled,
    required this.lastAction,
  });

  final int outerGeneration;
  final int prevOuterGeneration;
  final int stackLength;
  final bool validPopWorked;
  final bool stalePopRejected;
  final bool postDisposeSettled;
  final String lastAction;
}

final class _NestedSwitchingHarness
    with
        TemporalHostMixin<
          _NestedSwitchingSnapshot,
          String,
          String,
          String,
          String
        > {
  _NestedSwitchingHarness() {
    leafA1 = RouterStateMachine(initialRoutes: [_ModelRoute('a1')]);
    leafA2 = RouterStateMachine(initialRoutes: [_ModelRoute('a2')]);
    leafB1 = RouterStateMachine(initialRoutes: [_ModelRoute('b1')]);
    leafB2 = RouterStateMachine(initialRoutes: [_ModelRoute('b2')]);
    innerA = RouterProxy(initialRouter: leafA1, initialScopeId: 'a1');
    innerB = RouterProxy(initialRouter: leafB1, initialScopeId: 'b1');
    outer = RouterProxy(initialRouter: innerA, initialScopeId: 'innerA');
    initTemporalMonitor(initialState: _snapshot('init'), hasInitialState: true);
  }

  late final RouterStateMachine leafA1;
  late final RouterStateMachine leafA2;
  late final RouterStateMachine leafB1;
  late final RouterStateMachine leafB2;
  late final RouterProxy innerA;
  late final RouterProxy innerB;
  late final RouterProxy outer;

  final List<IdentityKey> staleIdentities = <IdentityKey>[];
  bool _initialized = false;
  bool _tornDown = false;
  int _seq = 0;
  int _prevGen = 0;
  int _currGen = 0;

  RouterStateMachine get activeLeaf {
    final activeInner = outer.activeRouter as RouterProxy;
    return activeInner.activeRouter! as RouterStateMachine;
  }

  @override
  String get temporalMonitorName => 'NestedRouterProxyPbt';

  @override
  TemporalSpec<_NestedSwitchingSnapshot, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'nested-stack-non-empty',
      holds: (s) => !s.hasState || s.state!.stackLength >= 1,
    ),
    TemporalSpec.invariant(
      'nested-generation-monotone',
      holds: (s) =>
          !s.hasState ||
          s.state!.outerGeneration >= s.state!.prevOuterGeneration,
    ),
    TemporalSpec.invariant(
      'nested-valid-forPage-pops-leaf',
      when: (s) => s.hasState && s.state!.lastAction == 'valid_nested_forPage',
      holds: (s) => s.state!.validPopWorked,
    ),
    TemporalSpec.invariant(
      'nested-stale-forPage-rejected',
      when: (s) => s.hasState && s.state!.lastAction == 'stale_nested_forPage',
      holds: (s) => s.state!.stalePopRejected,
    ),
    TemporalSpec.invariant(
      'nested-post-dispose-settles',
      when: (s) =>
          s.hasState && s.state!.lastAction == 'post_dispose_nested_dispatch',
      holds: (s) => s.state!.postDisposeSettled,
    ),
  ]);

  Future<void> ensureInit() async {
    if (_initialized) return;
    _initialized = true;
    await leafA1.init();
    await leafA2.init();
    await leafB1.init();
    await leafB2.init();
  }

  _NestedSwitchingSnapshot _snapshot(
    String action, {
    bool validPopWorked = true,
    bool stalePopRejected = true,
    bool postDisposeSettled = true,
  }) => _NestedSwitchingSnapshot(
    outerGeneration: _currGen,
    prevOuterGeneration: _prevGen,
    stackLength: outer.currentState.length,
    validPopWorked: validPopWorked,
    stalePopRejected: stalePopRejected,
    postDisposeSettled: postDisposeSettled,
    lastAction: action,
  );

  void record(
    String action, {
    bool validPopWorked = true,
    bool stalePopRejected = true,
    bool postDisposeSettled = true,
  }) {
    if (_tornDown) return;
    _prevGen = _currGen;
    _currGen = outer.currentState.scopeGeneration;
    recordTemporal(
      (m) => m.onStateChange(
        _snapshot(
          action,
          validPopWorked: validPopWorked,
          stalePopRejected: stalePopRejected,
          postDisposeSettled: postDisposeSettled,
        ),
        label: action,
      ),
    );
  }

  Future<void> dispose() async {
    if (_tornDown) return;
    _tornDown = true;
    await outer.dispose();
    await innerA.dispose();
    await innerB.dispose();
    await leafA1.dispose();
    await leafA2.dispose();
    await leafB1.dispose();
    await leafB2.dispose();
    disposeTemporalMonitor();
  }
}

TemporalGenerator<_NestedSwitchingHarness> _buildNestedSwitchingGenerator() =>
    TemporalGenerator<_NestedSwitchingHarness>(
      name: 'NestedRouterProxyPbt',
      create: (_, _) => _NestedSwitchingHarness(),
      dispose: (h) => h.dispose(),
      actions: [
        PbtAction.guided(
          name: 'push_on_outer',
          weight: 3,
          guard: (h) => !h.outer.isDisposed,
          run: (h, ctx) async {
            await h.ensureInit();
            // Mix shared route names across scopes so generation-prefix
            // collisions on identical (key, index, path) are actively hunted.
            final name = ctx.rng.nextBool() ? 'shared' : 'n-${++h._seq}';
            await h.outer.pushRoute(_ModelRoute(name), allowDuplicate: true);
            h.record('push_on_outer');
          },
        ),
        PbtAction.guided(
          name: 'switch_inner',
          weight: 2,
          guard: (h) => !h.outer.isDisposed,
          run: (h, _) async {
            await h.ensureInit();
            final before = h.outer.currentState;
            h.staleIdentities.add(before.pageIdentityAt(before.length - 1));
            final activeInner = h.outer.activeRouter as RouterProxy;
            if (identical(activeInner, h.innerA)) {
              final next = identical(h.innerA.activeRouter, h.leafA1)
                  ? h.leafA2
                  : h.leafA1;
              h.innerA.switchRouter(
                next,
                scopeId: identical(next, h.leafA1) ? 'a1' : 'a2',
              );
            } else {
              final next = identical(h.innerB.activeRouter, h.leafB1)
                  ? h.leafB2
                  : h.leafB1;
              h.innerB.switchRouter(
                next,
                scopeId: identical(next, h.leafB1) ? 'b1' : 'b2',
              );
            }
            h.record('switch_inner');
          },
        ),
        PbtAction.guided(
          name: 'switch_outer',
          weight: 2,
          guard: (h) => !h.outer.isDisposed,
          run: (h, _) async {
            await h.ensureInit();
            final before = h.outer.currentState;
            h.staleIdentities.add(before.pageIdentityAt(before.length - 1));
            final next = identical(h.outer.activeRouter, h.innerA)
                ? h.innerB
                : h.innerA;
            h.outer.switchRouter(
              next,
              scopeId: identical(next, h.innerA) ? 'innerA' : 'innerB',
            );
            h.record('switch_outer');
          },
        ),
        PbtAction.guided(
          name: 'valid_nested_forPage',
          weight: 3,
          guard: (h) => !h.outer.isDisposed && h.outer.currentState.length > 1,
          run: (h, _) async {
            await h.ensureInit();
            final leaf = h.activeLeaf;
            final beforeLen = leaf.currentState.length;
            final snap = h.outer.currentState;
            final topId = snap.pageIdentityAt(snap.length - 1);
            await h.outer.addCompletable(PopRouterEvent.forPage(topId));
            h.record(
              'valid_nested_forPage',
              validPopWorked: leaf.currentState.length == beforeLen - 1,
            );
          },
        ),
        PbtAction.guided(
          name: 'stale_nested_forPage',
          weight: 2,
          guard: (h) =>
              !h.outer.isDisposed &&
              h.outer.currentState.length > 1 &&
              h.staleIdentities.isNotEmpty,
          run: (h, ctx) async {
            await h.ensureInit();
            final leaf = h.activeLeaf;
            final beforeLen = leaf.currentState.length;
            final stale =
                h.staleIdentities[ctx.rng.nextInt(h.staleIdentities.length)];
            await h.outer.addCompletable(PopRouterEvent.forPage(stale));
            h.record(
              'stale_nested_forPage',
              stalePopRejected: leaf.currentState.length == beforeLen,
            );
          },
        ),
        PbtAction.guided(
          name: 'dispose_outer_mid_run',
          weight: 1,
          guard: (h) => !h.outer.isDisposed,
          run: (h, _) async {
            await h.ensureInit();
            await h.outer.dispose();
            h.record('dispose_outer_mid_run');
          },
        ),
        PbtAction.guided(
          name: 'post_dispose_nested_dispatch',
          weight: 2,
          guard: (h) => h.outer.isDisposed,
          run: (h, _) async {
            final ev = _CompletablePush(_ModelRoute('after_nested_dispose'));
            h.outer.add(_DelegatedRouterEvent(ev));
            await Future<void>.value();
            h.record(
              'post_dispose_nested_dispatch',
              postDisposeSettled: ev.completer.isCompleted,
            );
          },
        ),
      ],
    );

enum _AuthNode { guest, onboarding, session }

enum _MaintNode { online, maintenance }

TemporalModel<(_AuthNode, _MaintNode)> _buildScopeGraphBridgeModel() {
  final authGraph = RouteScopeGraph<_AuthNode>(
    initial: _AuthNode.guest,
    transitions: {
      _AuthNode.guest: {_AuthNode.onboarding},
      _AuthNode.onboarding: {_AuthNode.session},
      _AuthNode.session: {_AuthNode.guest},
    },
  );
  final maintGraph = RouteScopeGraph<_MaintNode>(
    initial: _MaintNode.online,
    transitions: {
      _MaintNode.online: {_MaintNode.maintenance},
      _MaintNode.maintenance: {_MaintNode.online},
    },
  );
  final product = authGraph.product(maintGraph);
  return TemporalModel<(_AuthNode, _MaintNode)>(
    name: 'RouteScopeGraphProductModel',
    initialStates: [product.initial],
    actions: [
      ModelAction.nondet<(_AuthNode, _MaintNode), (_AuthNode, _MaintNode)>(
        name: 'step',
        guard: (s) => product.targetsOf(s).isNotEmpty,
        choices: (s) => product.targetsOf(s),
        step: (_, target) => target,
      ),
    ],
    invariants: [
      TemporalProperty.always(
        'always-in-product-nodes',
        prop((s) => product.nodes.contains(s), label: 'declared product node'),
      ),
    ],
    transitions: [
      TemporalProperty.transition(
        'every-step-legal-in-product',
        prop<ModelStepContext<(_AuthNode, _MaintNode)>>(
          (ctx) => product.canTransition(ctx.prevState, ctx.state),
          label: 'legal product edge',
        ),
      ),
    ],
  );
}

final class _SignalSwitchHarness
    with
        TemporalHostMixin<
          _SignalSwitchSnapshot,
          String,
          String,
          String,
          String
        > {
  _SignalSwitchHarness() {
    routers = <_AuthNode, RouterStateMachine>{
      _AuthNode.guest: RouterStateMachine(
        initialRoutes: [_ModelRoute('guest')],
      ),
      _AuthNode.onboarding: RouterStateMachine(
        initialRoutes: [_ModelRoute('onboarding')],
      ),
      _AuthNode.session: RouterStateMachine(
        initialRoutes: [_ModelRoute('session')],
      ),
    };
    controller = StateMachinePlanKeySource<_AuthNode>(
      plan: RouteScopeGraph<_AuthNode>(
        initial: _AuthNode.guest,
        transitions: {
          _AuthNode.guest: {_AuthNode.onboarding},
          _AuthNode.onboarding: {_AuthNode.session},
          _AuthNode.session: {_AuthNode.guest},
        },
      ),
    );
    scopeSignal = controller.keySignal.map(
      (k) => RouteScope(router: routers[k]!, id: k.name),
    );
    switching = RouterProxy.fromSignal(scopeSignal);
    _unlisten = switching.state.listen((_) => emissions++);
    initTemporalMonitor(initialState: _buildSnapshot(), hasInitialState: true);
  }

  late final Map<_AuthNode, RouterStateMachine> routers;
  late final StateMachinePlanKeySource<_AuthNode> controller;
  late final Signal<RouteScope> scopeSignal;
  late final RouterProxy switching;
  late final void Function() _unlisten;

  bool _initDone = false;
  bool _tornDown = false;
  int emissions = 0;
  int staleLeaks = 0;
  int prevGeneration = 0;
  int currentGeneration = 0;
  int _seq = 0;
  final List<IdentityKey> priorIdentities = <IdentityKey>[];
  String lastLabel = 'init';
  bool lastBatchCoalesced = true;
  bool lastPostDisposeOk = true;

  @override
  TemporalSpec<_SignalSwitchSnapshot, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'signal-switch-zero-stale-leaks',
      holds: (s) => !s.hasState || s.state!.staleLeaks == 0,
    ),
    TemporalSpec.invariant(
      'signal-switch-generation-monotone',
      holds: (s) =>
          !s.hasState || s.state!.generation >= s.state!.prevGeneration,
    ),
    TemporalSpec.invariant(
      'signal-switch-matches-controller',
      when: (s) => s.hasState && !s.state!.disposed,
      holds: (s) => s.state!.scopeId == s.state!.controllerKey,
    ),
    TemporalSpec.invariant(
      'signal-batch-multi-hop-coalesced',
      when: (s) => s.hasState && s.state!.lastLabel == 'signal_batch_multi_hop',
      holds: (s) => s.state!.batchCoalesced,
    ),
    TemporalSpec.invariant(
      'signal-post-dispose-silent-and-settled',
      when: (s) =>
          s.hasState && s.state!.lastLabel == 'post_dispose_signal_dispatch',
      holds: (s) => s.state!.postDisposeOk,
    ),
  ]);

  _SignalSwitchSnapshot _buildSnapshot() => _SignalSwitchSnapshot(
    controllerKey: controller.currentKey.name,
    scopeId: switching.currentState.scopeId ?? '',
    prevGeneration: prevGeneration,
    generation: currentGeneration,
    staleLeaks: staleLeaks,
    disposed: switching.isDisposed,
    lastLabel: lastLabel,
    batchCoalesced: lastBatchCoalesced,
    postDisposeOk: lastPostDisposeOk,
  );

  void recordStep(
    String label, {
    bool batchCoalesced = true,
    bool postDisposeOk = true,
  }) {
    if (_tornDown) return;
    lastLabel = label;
    lastBatchCoalesced = batchCoalesced;
    lastPostDisposeOk = postDisposeOk;
    prevGeneration = currentGeneration;
    currentGeneration = switching.currentState.scopeGeneration;
    recordTemporal((m) => m.onStateChange(_buildSnapshot(), label: label));
  }

  Future<void> ensureInit() async {
    if (_initDone) return;
    _initDone = true;
    for (final router in routers.values) {
      await router.init();
    }
  }

  Future<void> dispose() async {
    if (_tornDown) return;
    _tornDown = true;
    _unlisten();
    await switching.dispose();
    controller.dispose();
    for (final router in routers.values) {
      await router.dispose();
    }
    disposeTemporalMonitor();
  }
}

final class _SignalSwitchSnapshot {
  const _SignalSwitchSnapshot({
    required this.controllerKey,
    required this.scopeId,
    required this.prevGeneration,
    required this.generation,
    required this.staleLeaks,
    required this.disposed,
    required this.lastLabel,
    required this.batchCoalesced,
    required this.postDisposeOk,
  });

  final String controllerKey;
  final String scopeId;
  final int prevGeneration;
  final int generation;
  final int staleLeaks;
  final bool disposed;
  final String lastLabel;
  final bool batchCoalesced;
  final bool postDisposeOk;
}

TemporalGenerator<_SignalSwitchHarness> _buildSignalSwitchGenerator() =>
    TemporalGenerator<_SignalSwitchHarness>(
      name: 'SignalSwitchAlgebraicPbt',
      create: (_, _) => _SignalSwitchHarness(),
      dispose: (h) => h.dispose(),
      actions: [
        PbtAction.guided(
          name: 'legal_transition',
          weight: 3,
          guard: (h) =>
              !h.switching.isDisposed &&
              h.controller.plan.targetsOf(h.controller.currentKey).isNotEmpty,
          run: (h, ctx) async {
            await h.ensureInit();
            final before = h.switching.currentState;
            h.priorIdentities.add(before.pageIdentityAt(before.length - 1));
            final choices = h.controller.plan
                .targetsOf(h.controller.currentKey)
                .toList();
            final target = choices[ctx.rng.nextInt(choices.length)];
            h.controller.transitionTo(target);
            h.recordStep('legal_transition');
          },
        ),
        PbtAction.guided(
          name: 'signal_batch_multi_hop',
          weight: 2,
          guard: (h) => !h.switching.isDisposed,
          run: (h, _) async {
            await h.ensureInit();
            final beforeGen = h.switching.scopeGeneration;
            final before = h.switching.currentState;
            h.priorIdentities.add(before.pageIdentityAt(before.length - 1));
            SignalBatch.run(() {
              final hop1 = h.controller.plan
                  .targetsOf(h.controller.currentKey)
                  .first;
              h.controller.transitionTo(hop1);
              final hop2 = h.controller.plan.targetsOf(hop1).first;
              h.controller.transitionTo(hop2);
            });
            final genDelta = h.switching.scopeGeneration - beforeGen;
            h.recordStep(
              'signal_batch_multi_hop',
              batchCoalesced: genDelta <= 1,
            );
          },
        ),
        PbtAction.guided(
          name: 'forPage_and_delegated_event',
          weight: 2,
          guard: (h) => !h.switching.isDisposed,
          run: (h, ctx) async {
            await h.ensureInit();
            await h.switching.pushRoute(_ModelRoute('sig-${++h._seq}'));
            final snap = h.switching.currentState;
            if (ctx.rng.nextBool() && h.priorIdentities.isNotEmpty) {
              final stale =
                  h.priorIdentities[ctx.rng.nextInt(h.priorIdentities.length)];
              final beforeLen = snap.length;
              await h.switching.addCompletable(PopRouterEvent.forPage(stale));
              expect(h.switching.currentState.length, beforeLen);
            } else {
              final topId = snap.pageIdentityAt(snap.length - 1);
              await h.switching.addCompletable(PopRouterEvent.forPage(topId));
            }
            final inner = _CompletablePush(_ModelRoute('del-${++h._seq}'));
            h.switching.add(_DelegatedRouterEvent(inner));
            await inner.completer.future;
            h.recordStep('forPage_and_delegated_event');
          },
        ),
        PbtAction.guided(
          name: 'illegal_transition_rejected',
          guard: (h) => !h.switching.isDisposed,
          run: (h, _) async {
            await h.ensureInit();
            for (final candidate in _AuthNode.values) {
              if (!h.controller.canTransitionTo(candidate)) {
                expect(h.controller.tryTransitionTo(candidate), isFalse);
                break;
              }
            }
            h.recordStep('illegal_transition_rejected');
          },
        ),
        PbtAction.guided(
          name: 'inactive_branch_mutation_isolated',
          guard: (h) => !h.switching.isDisposed,
          run: (h, _) async {
            await h.ensureInit();
            final inactive = _AuthNode.values.firstWhere(
              (n) => n != h.controller.currentKey,
            );
            final before = h.emissions;
            await h.routers[inactive]!.pushRoute(_ModelRoute('inactive_noise'));
            if (h.emissions != before) {
              h.staleLeaks++;
            }
            h.recordStep('inactive_branch_mutation_isolated');
          },
        ),
        PbtAction.guided(
          name: 'dispose_signal_switching_mid_run',
          weight: 1,
          guard: (h) => !h.switching.isDisposed,
          run: (h, _) async {
            await h.ensureInit();
            await h.switching.dispose();
            h.recordStep('dispose_signal_switching_mid_run');
          },
        ),
        PbtAction.guided(
          name: 'post_dispose_signal_dispatch',
          weight: 2,
          guard: (h) => h.switching.isDisposed,
          run: (h, _) async {
            final beforeEmissions = h.emissions;
            final next = h.controller.plan
                .targetsOf(h.controller.currentKey)
                .first;
            h.controller.transitionTo(next);
            final ev = _CompletablePush(_ModelRoute('after_sig_dispose'));
            h.switching.add(_DelegatedRouterEvent(ev));
            await Future<void>.value();
            h.recordStep(
              'post_dispose_signal_dispatch',
              postDisposeOk:
                  h.emissions == beforeEmissions && ev.completer.isCompleted,
            );
          },
        ),
      ],
    );
