import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';

enum _TestEntry { internal, deepLink, notification }

final class _ModelRoute extends AppRoute {
  _ModelRoute(this.key, {CanonicalPath<Object?>? path})
    : path = path ?? (PatternPath.root / key).toCanonical();

  @override
  final String key;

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

TemporalModel<_RouterModelState> _buildRouterTemporalModel() {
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
    name: 'RouterQueueAndDetachModel',
    initialStates: const [start],
    actions: [
      ModelAction.nondet<_RouterModelState, String>(
        name: 'push',
        guard: (s) => !s.disposed && !s.inFlight && s.length < 3,
        choices: (_) => routes,
        step: (s, r) => s.top == r ? s : s.copyWith(stack: '${s.stack}/$r'),
      ),
      ModelAction.deterministic(
        name: 'pop',
        guard: (s) => !s.disposed && !s.inFlight,
        step: (s) {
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
          (ctx) => ctx.actionName != 'pop' || ctx.prevState.length == 1
              ? ctx.actionName != 'pop' || ctx.state.length == 1
              : ctx.state.length == ctx.prevState.length - 1,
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
    required this.acceptedSyncPopWhenIdle,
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
  final bool acceptedSyncPopWhenIdle;

  @override
  String toString() =>
      'Telemetry(stack=$stackKeys, len=$length, op=$lastOp, '
      'inFlight=$inFlightAsyncCount, pending=$pendingCompletersUnsettled, '
      'disposed=$isDisposed, detached=$proxyDetached)';
}

final class _AsyncGatedPush extends RouterEvent with CompletableEventMixin {
  _AsyncGatedPush(this.route, {super.policy});
  final AppRoute route;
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
  TemporalSpec.transition('pop-clamps-at-root', (prev, next, _) {
    if (!next.acceptedSyncPopWhenIdle) return true;
    if (prev.length == 1) return next.length == 1;
    return next.length == prev.length - 1;
  }),
  TemporalSpec.transition('push-dedups-top-path', (prev, next, _) {
    if (!next.acceptedSyncPushWhenIdle || next.lastAllowDuplicate) return true;
    if (next.lastTargetPath != prev.stackPaths.last) return true;
    return next.length == prev.length;
  }),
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
        if (!allowNextError) {
          unexpectedErrors.add(error);
        }
        allowNextError = false;
      },
    );
    proxy = SessionRouterProxy(router);
    _unlistenProxy = proxy.state.listen((_) {
      if (proxy.isDetached) {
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
  late final SessionRouterProxy proxy;
  late final void Function() _unlistenProxy;

  final List<Future<void>> _trackedFutures = <Future<void>>[];
  final List<Object> unexpectedErrors = <Object>[];
  int _pendingUnsettledCount = 0;
  int inFlightAsyncCount = 0;
  int proxyChangesAfterDetach = 0;
  bool allowNextError = false;
  bool _ready = false;
  bool _tornDown = false;

  @override
  TemporalSpec<_RouterTelemetry, String, String, String, String>
  get temporalSpec => _buildRouterTemporalSpec();

  Future<void> dispatchAndRecord(
    Future<void> future,
    String op, {
    bool isProxy = false,
    bool allowDuplicate = false,
    CanonicalPath<Object?>? targetPath,
    bool checkSyncPush = false,
    bool checkSyncPop = false,
  }) async {
    final blockedByDetachedProxy = isProxy && proxy.isDetached;
    final idleBefore =
        !blockedByDetachedProxy &&
        !router.isDisposed &&
        !router.cancelToken.isCancelled &&
        inFlightAsyncCount == 0 &&
        _pendingUnsettledCount == 0 &&
        !fuzz.hasPending;
    if (idleBefore) {
      await trackFuture(future, recordOnSettle: false);
      _record(
        op,
        allowDuplicate: allowDuplicate,
        targetPath: targetPath,
        acceptedSyncPushWhenIdle: checkSyncPush,
        acceptedSyncPopWhenIdle: checkSyncPop,
      );
    } else if (blockedByDetachedProxy) {
      await trackFuture(future, recordOnSettle: false);
      _record(op);
    } else {
      unawaited(trackFuture(future));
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
    bool acceptedSyncPopWhenIdle = false,
  }) {
    final stack = router.currentState.stack;
    return _RouterTelemetry(
      stackKeys: stack.map((r) => r.key).join('/'),
      stackPaths: [for (final r in stack) r.path],
      length: stack.length,
      isDisposed: router.isDisposed,
      isCancelled: router.cancelToken.isCancelled,
      proxyDetached: proxy.isDetached,
      proxyChangesAfterDetach: proxyChangesAfterDetach,
      inFlightAsyncCount: inFlightAsyncCount,
      pendingCompletersUnsettled: _pendingUnsettledCount,
      lastOp: lastOp,
      lastAllowDuplicate: lastAllowDuplicate,
      lastTargetPath: lastTargetPath,
      acceptedSyncPushWhenIdle: acceptedSyncPushWhenIdle,
      acceptedSyncPopWhenIdle: acceptedSyncPopWhenIdle,
    );
  }

  void _record(
    String op, {
    bool allowDuplicate = false,
    CanonicalPath<Object?>? targetPath,
    bool acceptedSyncPushWhenIdle = false,
    bool acceptedSyncPopWhenIdle = false,
  }) {
    if (_tornDown) return;
    recordTemporal(
      (m) => m.onStateChange(
        _buildTelemetry(
          op,
          lastAllowDuplicate: allowDuplicate,
          lastTargetPath: targetPath,
          acceptedSyncPushWhenIdle: acceptedSyncPushWhenIdle,
          acceptedSyncPopWhenIdle: acceptedSyncPopWhenIdle,
        ),
        label: op,
      ),
    );
  }

  Future<void> teardown() async {
    if (_tornDown) return;
    _tornDown = true;
    _unlistenProxy();
    proxy.detach();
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
          h.router.pushRoute(target),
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
          h.router.pushRoute(target, allowDuplicate: true),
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
          h.router.pushRoute(target, policy: RouterQueuePolicy.droppable),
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
        await h.dispatchAndRecord(h.router.pop(), 'pop', checkSyncPop: true);
      },
    ),
    PbtAction.guided(
      name: 'popUntil',
      run: (h, ctx) async {
        await h.ensureInit();
        final target = h.routes[ctx.rng.nextInt(h.routes.length)];
        await h.dispatchAndRecord(
          h.router.popUntil((r) => r.path == target.path),
          'popUntil',
        );
      },
    ),
    PbtAction.guided(
      name: 'replaceTop',
      run: (h, ctx) async {
        await h.ensureInit();
        final target = h.routes[ctx.rng.nextInt(h.routes.length)];
        await h.dispatchAndRecord(h.router.replaceTop(target), 'replaceTop');
      },
    ),
    PbtAction.guided(
      name: 'setStack_valid',
      run: (h, ctx) async {
        await h.ensureInit();
        final next = List<AppRoute>.generate(
          1 + ctx.rng.nextInt(3),
          (_) => h.routes[ctx.rng.nextInt(h.routes.length)],
        );
        await h.dispatchAndRecord(h.router.setStack(next), 'setStack_valid');
      },
    ),
    PbtAction.guided(
      name: 'setStack_empty_rejected',
      run: (h, _) async {
        await h.ensureInit();
        if (!h.router.isDisposed && !h.router.cancelToken.isCancelled) {
          h.allowNextError = true;
        }
        await h.dispatchAndRecord(
          h.router.setStack(const <AppRoute>[]),
          'setStack_empty_rejected',
        );
        h.allowNextError = false;
      },
    ),
    PbtAction.guided(
      name: 'resolve_primary',
      run: (h, _) async {
        await h.ensureInit();
        await h.dispatchAndRecord(
          h.router.addCompletable(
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
          h.router.addCompletable(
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
          h.router.addCompletable(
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
          h.router.addCompletable(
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
          h.router.addCompletable(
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
          h.router.addCompletable(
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
      weight: 2,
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
      weight: 2,
      guard: (h) => h.fuzz.hasPending,
      run: (h, ctx) async {
        await h.fuzz.completeRandom(ctx.rng, errorProbability: 0.25);
        h._record('release_gated_async');
      },
    ),
    PbtAction.guided(
      name: 'detach_proxy',
      guard: (h) => !h.proxy.isDetached,
      run: (h, _) {
        h.proxy.detach();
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
          h.proxy.pushRoute(target),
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
}
