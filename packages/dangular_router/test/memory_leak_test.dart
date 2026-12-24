import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';

final class _TaggedPayload {
  _TaggedPayload(this.tag) : bytes = List<int>.filled(4096, tag.hashCode);

  final String tag;
  final List<int> bytes;
}

final class _TaggedRoute extends NavigationRoute {
  _TaggedRoute(this.name, this.payload)
    : path = (PatternPath.root / name).toCanonical();

  final String name;
  @override
  IdentityKey get key => ValueIdentityKey<String>(name);
  final _TaggedPayload payload;
  @override
  final CanonicalPath<Object?> path;
  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      _TaggedPage(key: pageKey, name: name, payload: payload);
}

final class _TaggedPage extends Page<void> {
  const _TaggedPage({
    required super.key,
    required super.name,
    required this.payload,
  });

  final _TaggedPayload payload;

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    transitionDuration: const Duration(milliseconds: 30),
    reverseTransitionDuration: const Duration(milliseconds: 30),
    pageBuilder: (_, _, _) => SizedBox(key: ValueKey<String>(payload.tag)),
  );
}

final class _GatedCustomEvent extends RouterEvent with CompletableEventMixin {
  _GatedCustomEvent(this.route, {this.gate, this.fail = false});

  final NavigationRoute route;
  final Completer<void>? gate;
  final bool fail;
}

final class _GatedCustomCommand
    extends Command<RouterState, _GatedCustomEvent> {
  const _GatedCustomCommand(this.retainedByCmd);

  final _TaggedPayload retainedByCmd;

  @override
  Type get eventType => _GatedCustomEvent;

  @override
  Future<void> execute(
    CommandContext<RouterState, _GatedCustomEvent> context,
  ) async {
    final gate = context.event.gate;
    if (gate != null) {
      await Future.any<void>([gate.future, context.cancelToken.whenCancelled]);
      if (context.cancelToken.isCancelled) return;
    }
    if (context.event.fail) {
      throw StateError('router command boom ${retainedByCmd.tag}');
    }
    context.emit(
      RouterState(stack: [...context.currentState.stack, context.event.route]),
    );
  }
}

final class _ThrowingRouterObserver implements StateMachineObserver {
  _ThrowingRouterObserver(this.payload, {required this.throwOnDispose});

  final _TaggedPayload payload;
  final bool throwOnDispose;
  int disposals = 0;

  @override
  void onCreate(StateMachine<dynamic, dynamic> machine) {}

  @override
  void onEvent(StateMachine<dynamic, dynamic> machine, Object event) {}

  @override
  void onChange(
    StateMachine<dynamic, dynamic> machine,
    Object? previous,
    Object? next,
  ) {}

  @override
  void onError(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  ) {}

  @override
  void onDispose(StateMachine<dynamic, dynamic> machine) {
    disposals++;
    if (throwOnDispose) {
      throw StateError('router observer dispose boom ${payload.tag}');
    }
  }
}

final class _RouterChurnHarness {
  final CancelSource parent = CancelSource();
  final List<WeakReference<Object>> _refs = <WeakReference<Object>>[];
  int _counter = 0;

  Future<void> churnCycle() async {
    final step = ++_counter;
    final rootPayload = _TaggedPayload('churnRoot_$step');
    final pushPayload = _TaggedPayload('churnPush_$step');
    final cmdPayload = _TaggedPayload('churnCmd_$step');
    final proxyPayload = _TaggedPayload('churnProxySub_$step');

    final root = _TaggedRoute('root_$step', rootPayload);
    final pushed = _TaggedRoute('pushed_$step', pushPayload);
    final router = RouterStateMachine(
      initialRoutes: [root],
      parentCancelToken: parent.token,
      extraCommands: [_GatedCustomCommand(cmdPayload)],
    );
    await router.init();
    final proxy = SessionRouterProxy(router);
    final unlisten = proxy.state.listen((_) {
      if (proxyPayload.bytes.isEmpty) throw StateError('unreachable');
    });
    final delegate = NavigationRouterDelegate(router: proxy);
    await proxy.pushRoute(pushed);
    await proxy.pop();
    proxy.detach();
    unlisten();
    delegate.dispose();
    await router.dispose();

    _refs
      ..add(WeakReference<Object>(router))
      ..add(WeakReference<Object>(proxy))
      ..add(WeakReference<Object>(delegate))
      ..add(WeakReference<Object>(root))
      ..add(WeakReference<Object>(pushed))
      ..add(WeakReference<Object>(rootPayload))
      ..add(WeakReference<Object>(pushPayload))
      ..add(WeakReference<Object>(cmdPayload))
      ..add(WeakReference<Object>(proxyPayload));
  }

  int countAliveRefs() {
    var alive = 0;
    for (final ref in _refs) {
      if (ref.target != null) alive++;
    }
    return alive;
  }

  void dispose() {
    parent.dispose();
  }
}

Future<void> _setupChildRouterChurn(
  DisposalLeakTracker tracker,
  CancelToken parentToken,
) async {
  for (var i = 0; i < 15; i++) {
    final rootPayload = _TaggedPayload('rRoot_$i');
    final childPayload = _TaggedPayload('rChild_$i');
    final cmdPayload = _TaggedPayload('rCmd_$i');
    final backPayload = _TaggedPayload('rBack_$i');

    final root = _TaggedRoute('root_$i', rootPayload);
    final child = _TaggedRoute('child_$i', childPayload);
    final router = RouterStateMachine(
      initialRoutes: [root],
      parentCancelToken: parentToken,
      extraCommands: [_GatedCustomCommand(cmdPayload)],
    );
    router.onSystemBack = () async => backPayload.bytes.isEmpty;

    tracker
      ..trackCreated(router, label: 'router_$i')
      ..trackCreated(root, label: 'rootRoute_$i')
      ..trackCreated(child, label: 'childRoute_$i')
      ..trackCreated(rootPayload, label: rootPayload.tag)
      ..trackCreated(childPayload, label: childPayload.tag)
      ..trackCreated(cmdPayload, label: cmdPayload.tag)
      ..trackCreated(backPayload, label: backPayload.tag);

    await router.init();
    await router.pushRoute(child);
    await router.pop();
    await router.dispose();

    tracker
      ..trackDisposed(backPayload)
      ..trackDisposed(cmdPayload)
      ..trackDisposed(childPayload)
      ..trackDisposed(rootPayload)
      ..trackDisposed(child)
      ..trackDisposed(root)
      ..trackDisposed(router);
  }
}

Future<void> _setupProxyAndDelegateChurn(
  DisposalLeakTracker tracker,
  RouterStateMachine rootRouter,
) async {
  for (var i = 0; i < 15; i++) {
    final subPayload = _TaggedPayload('proxySub_$i');
    final routePayload = _TaggedPayload('proxyRoute_$i');
    final route = _TaggedRoute('p_$i', routePayload);
    final proxy = SessionRouterProxy(rootRouter);
    final delegate = NavigationRouterDelegate(router: proxy);
    final unlisten = proxy.state.listen((_) {
      if (subPayload.bytes.isEmpty) throw StateError('unreachable');
    });

    tracker
      ..trackCreated(proxy, label: 'proxy_$i')
      ..trackCreated(delegate, label: 'delegate_$i')
      ..trackCreated(subPayload, label: subPayload.tag)
      ..trackCreated(routePayload, label: routePayload.tag)
      ..trackCreated(route, label: 'pRoute_$i');

    await proxy.pushRoute(route);
    await proxy.pop();
    proxy.detach();
    unlisten();
    delegate.dispose();

    tracker
      ..trackDisposed(route)
      ..trackDisposed(routePayload)
      ..trackDisposed(subPayload)
      ..trackDisposed(delegate)
      ..trackDisposed(proxy);
  }
}

Future<
  (RouterStateMachine, SessionRouterProxy, RouteExitTracker, Completer<void>)
>
_setupHeldDisposedHandles(DisposalLeakTracker tracker) async {
  final gate = Completer<void>();
  final cmdPayload = _TaggedPayload('heldCmd');
  final obsPayload = _TaggedPayload('heldObs');
  final backPayload = _TaggedPayload('heldBack');
  final activePayload = _TaggedPayload('heldActive');
  final queuedPayload = _TaggedPayload('heldQueued');

  final activeRoute = _TaggedRoute('active', activePayload);
  final queuedRoute = _TaggedRoute('queued', queuedPayload);
  final heldRouter = RouterStateMachine(
    initialRoutes: [_TaggedRoute('base', _TaggedPayload('baseHeld'))],
    extraCommands: [_GatedCustomCommand(cmdPayload)],
    observers: [_ThrowingRouterObserver(obsPayload, throwOnDispose: false)],
  );
  heldRouter.onSystemBack = () async => backPayload.bytes.isEmpty;
  await heldRouter.init();

  final activeEv = _GatedCustomEvent(activeRoute, gate: gate);
  final queuedEv = _GatedCustomEvent(queuedRoute);
  final activeFuture = heldRouter.addCompletable(activeEv);
  final queuedFuture = heldRouter.addCompletable(queuedEv);
  await heldRouter.dispose();
  await Future.wait([activeFuture, queuedFuture]);

  tracker
    ..trackCreated(cmdPayload, label: cmdPayload.tag)
    ..trackCreated(obsPayload, label: obsPayload.tag)
    ..trackCreated(backPayload, label: backPayload.tag)
    ..trackCreated(activePayload, label: activePayload.tag)
    ..trackCreated(queuedPayload, label: queuedPayload.tag)
    ..trackCreated(activeRoute, label: 'activeRoute')
    ..trackCreated(queuedRoute, label: 'queuedRoute')
    ..trackDisposed(queuedRoute)
    ..trackDisposed(activeRoute)
    ..trackDisposed(queuedPayload)
    ..trackDisposed(activePayload)
    ..trackDisposed(backPayload)
    ..trackDisposed(obsPayload)
    ..trackDisposed(cmdPayload);

  // Detached SessionRouterProxy must not pin an unreferenced router.
  final droppedSubPayload = _TaggedPayload('droppedProxySub');
  final droppedRouter = RouterStateMachine(
    initialRoutes: [_TaggedRoute('dropped', _TaggedPayload('droppedSnap'))],
  );
  await droppedRouter.init();
  final heldProxy = SessionRouterProxy(droppedRouter);
  final unlisten = heldProxy.state.listen((_) {
    if (droppedSubPayload.bytes.isEmpty) throw StateError('unreachable');
  });
  heldProxy.detach();
  unlisten();
  await droppedRouter.dispose();

  tracker
    ..trackCreated(droppedRouter, label: 'droppedRouter')
    ..trackCreated(droppedSubPayload, label: droppedSubPayload.tag)
    ..trackDisposed(droppedSubPayload)
    ..trackDisposed(droppedRouter);

  // Disposed RouteExitTracker must not pin pending matcher closures.
  final exitMatcherPayload = _TaggedPayload('exitMatcher');
  final heldExitTracker = RouteExitTracker();
  final waitFuture = heldExitTracker.waitForExit(
    (_) => exitMatcherPayload.bytes.isEmpty,
    timeout: const Duration(seconds: 5),
  );
  expect(waitFuture, completes);
  heldExitTracker.dispose();
  await waitFuture;

  tracker
    ..trackCreated(exitMatcherPayload, label: exitMatcherPayload.tag)
    ..trackDisposed(exitMatcherPayload);

  return (heldRouter, heldProxy, heldExitTracker, gate);
}

Future<void> _setupStateOverwriteAndEviction(
  DisposalLeakTracker tracker,
  RouterStateMachine router,
) async {
  for (var i = 0; i < 15; i++) {
    final p1 = _TaggedPayload('evict1_$i');
    final p2 = _TaggedPayload('evict2_$i');
    final r1 = _TaggedRoute('ev1_$i', p1);
    final r2 = _TaggedRoute('ev2_$i', p2);
    tracker
      ..trackCreated(p1, label: p1.tag)
      ..trackCreated(p2, label: p2.tag)
      ..trackCreated(r1, label: 'ev1_$i')
      ..trackCreated(r2, label: 'ev2_$i');

    await router.pushRoute(r1);
    await router.replaceTop(r2);
    await router.pop();

    tracker
      ..trackDisposed(r2)
      ..trackDisposed(r1)
      ..trackDisposed(p2)
      ..trackDisposed(p1);
  }
}

void _enqueueAndEvictOnDelegate(
  DisposalLeakTracker tracker,
  RouterStateMachine router,
  int index,
) {
  final p = _TaggedPayload('delEvict_$index');
  final r = _TaggedRoute('del_$index', p);
  tracker
    ..trackCreated(p, label: p.tag)
    ..trackCreated(r, label: 'del_$index');
  unawaited(router.pushRoute(r));
  unawaited(router.pop());
  tracker
    ..trackDisposed(r)
    ..trackDisposed(p);
}

Future<void> _setupPartialAndThrowingTeardown(
  DisposalLeakTracker tracker,
) async {
  final parent = CancelSource();
  final gate = Completer<void>();
  final boomPayload = _TaggedPayload('throwCmd');
  final obsPayload = _TaggedPayload('throwObs');
  final pendingPayload = _TaggedPayload('cancelPending');
  final pendingRoute = _TaggedRoute('cancelPending', pendingPayload);

  final router = RouterStateMachine(
    initialRoutes: [_TaggedRoute('root', _TaggedPayload('rootThrow'))],
    parentCancelToken: parent.token,
    extraCommands: [_GatedCustomCommand(boomPayload)],
    observers: [_ThrowingRouterObserver(obsPayload, throwOnDispose: true)],
  );
  await router.init();

  tracker
    ..trackCreated(router, label: 'throwingRouter')
    ..trackCreated(boomPayload, label: boomPayload.tag)
    ..trackCreated(obsPayload, label: obsPayload.tag)
    ..trackCreated(pendingPayload, label: pendingPayload.tag)
    ..trackCreated(pendingRoute, label: 'pendingRoute');

  // Run one failing command before gating and cancelling via parentCancelToken.
  await router.addCompletable(_GatedCustomEvent(pendingRoute, fail: true));
  final heldFuture = router.addCompletable(
    _GatedCustomEvent(pendingRoute, gate: gate),
  );
  final queuedFuture = router.pushRoute(pendingRoute);
  parent.cancel(const ExternalCancelReason('parent-abort'));
  await Future.wait([heldFuture, queuedFuture]);
  await router.dispose();
  gate.complete();
  parent.dispose();

  tracker
    ..trackDisposed(pendingRoute)
    ..trackDisposed(pendingPayload)
    ..trackDisposed(obsPayload)
    ..trackDisposed(boomPayload)
    ..trackDisposed(router);
}

Future<SessionRouterProxy> _setupNonLifoProxies(
  DisposalLeakTracker tracker,
  RouterStateMachine router,
) async {
  final p1 = _TaggedPayload('nonLifo1');
  final p2 = _TaggedPayload('nonLifo2');
  final proxy1 = SessionRouterProxy(router);
  final proxy2 = SessionRouterProxy(router);
  final survivor = SessionRouterProxy(router);

  final unlisten1 = proxy1.state.listen((_) {
    if (p1.bytes.isEmpty) throw StateError('unreachable');
  });
  final unlisten2 = proxy2.state.listen((_) {
    if (p2.bytes.isEmpty) throw StateError('unreachable');
  });

  tracker
    ..trackCreated(proxy1, label: 'nonLifoProxy1')
    ..trackCreated(proxy2, label: 'nonLifoProxy2')
    ..trackCreated(p1, label: p1.tag)
    ..trackCreated(p2, label: p2.tag);

  // Non-LIFO detach: detach proxy2 before proxy1, keeping survivor active.
  proxy2.detach();
  unlisten2();
  await router.pushRoute(_TaggedRoute('mid', _TaggedPayload('mid')));
  proxy1.detach();
  unlisten1();

  tracker
    ..trackDisposed(p2)
    ..trackDisposed(p1)
    ..trackDisposed(proxy2)
    ..trackDisposed(proxy1);

  return survivor;
}

Future<
  (
    RouterStateMachine,
    SessionRouterProxy,
    NavigationRouterDelegate,
    RouteExitTracker,
  )
>
_setupLateDispatchAfterDisposal(DisposalLeakTracker tracker) async {
  final router = RouterStateMachine(
    initialRoutes: [_TaggedRoute('root', _TaggedPayload('lateRoot'))],
  );
  await router.init();
  final proxy = SessionRouterProxy(router);
  final delegate = NavigationRouterDelegate(router: router);
  final exitTracker = RouteExitTracker();

  proxy.detach();
  delegate.dispose();
  exitTracker.dispose();
  await router.dispose();

  final lateRouterPayload = _TaggedPayload('lateRouterPayload');
  final lateProxyPayload = _TaggedPayload('lateProxyPayload');
  final lateRoute1 = _TaggedRoute('late1', lateRouterPayload);
  final lateRoute2 = _TaggedRoute('late2', lateProxyPayload);
  final lateExitPayload = _TaggedPayload('lateExitPayload');

  tracker
    ..trackCreated(lateRouterPayload, label: lateRouterPayload.tag)
    ..trackCreated(lateProxyPayload, label: lateProxyPayload.tag)
    ..trackCreated(lateRoute1, label: 'lateRoute1')
    ..trackCreated(lateRoute2, label: 'lateRoute2')
    ..trackCreated(lateExitPayload, label: lateExitPayload.tag);

  await router.pushRoute(lateRoute1);
  await proxy.pushRoute(lateRoute2);
  await delegate.setInitialRoutePath('/late');
  await delegate.setNewRoutePath('/late2');
  await exitTracker.waitForExit((_) => lateExitPayload.bytes.isEmpty);

  tracker
    ..trackDisposed(lateExitPayload)
    ..trackDisposed(lateRoute2)
    ..trackDisposed(lateRoute1)
    ..trackDisposed(lateProxyPayload)
    ..trackDisposed(lateRouterPayload);

  return (router, proxy, delegate, exitTracker);
}

Future<void> _pumpExitTrackerCycle(
  WidgetTester tester,
  DisposalLeakTracker tracker,
  RouterStateMachine router,
  RouteExitTracker exitTracker,
  int index,
) async {
  final p = _TaggedPayload('exitCycle_$index');
  final r = _TaggedRoute('exit_$index', p);
  tracker
    ..trackCreated(p, label: p.tag)
    ..trackCreated(r, label: 'exitRoute_$index');

  await router.pushRoute(r);
  await tester.pumpAndSettle();
  final exitFuture = exitTracker.waitForExit(
    (route) => route.settings.name == 'exit_$index',
  );
  await router.pop();
  await tester.pumpAndSettle();
  expect(await exitFuture, isTrue);

  tracker
    ..trackDisposed(r)
    ..trackDisposed(p);
}

void main() {
  group('dangular_router 7-probe notGced memory leak suite', () {
    test(
      'Bounded growth property test: repeated router/proxy/delegate churn retains zero objects',
      () async {
        final retentionReport =
            await memoryRetentionPropertyTest<_RouterChurnHarness>(
              generator: TemporalGenerator<_RouterChurnHarness>(
                name: 'RouterRepeatedChildChurn',
                create: (_, _) => _RouterChurnHarness(),
                dispose: (h) => h.dispose(),
                actions: [
                  PbtAction(
                    name: 'churnCycle',
                    run: (h, _, _) => h.churnCycle(),
                  ),
                ],
              ),
              measure: (h) => h.countAliveRefs(),
              metricName: 'aliveRouterRefs',
              unit: 'refs',
              runs: 6,
              maxSteps: 6,
              warmupCycles: 1,
              measureCycles: 3,
              onCycleEnd: (_) => DisposalLeakTracker.forceGc(cycles: 2),
              maxGrowth: 0,
              maxRetained: 0,
              seed: 2026,
            );
        expect(retentionReport.passed, isTrue);
        expect(retentionReport.maxObservedGrowth, 0);
      },
    );

    test('Probe 1a: long-lived CancelSource parent + RouterStateMachine churn '
        'retains nothing', () async {
      final parent = CancelSource();
      final tracker = DisposalLeakTracker();

      await _setupChildRouterChurn(tracker, parent.token);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      parent.dispose();
    });

    test(
      'Probe 1b: long-lived RouterStateMachine + '
      'SessionRouterProxy/NavigationRouterDelegate churn retains nothing',
      () async {
        final rootRouter = RouterStateMachine(
          initialRoutes: [_TaggedRoute('root', _TaggedPayload('stayRoot'))],
        );
        await rootRouter.init();
        final tracker = DisposalLeakTracker();

        await _setupProxyAndDelegateChurn(tracker, rootRouter);

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);

        await rootRouter.dispose();
      },
    );

    test('Probe 2: held disposed router, detached proxy, and disposed '
        'RouteExitTracker retain no payloads', () async {
      final tracker = DisposalLeakTracker();
      final (heldRouter, heldProxy, heldExitTracker, gate) =
          await _setupHeldDisposedHandles(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      if (!gate.isCompleted) gate.complete();
      expect(heldRouter.isDisposed, isTrue);
      expect(heldProxy.isDetached, isTrue);
      expect(await heldExitTracker.waitForExit((_) => true), isFalse);
    });

    test('Probe 3a: replaceTop and pop stack overwrite releases evicted routes '
        'and payloads', () async {
      final router = RouterStateMachine(
        initialRoutes: [_TaggedRoute('root', _TaggedPayload('stayRoot3a'))],
      );
      await router.init();
      final tracker = DisposalLeakTracker();

      await _setupStateOverwriteAndEviction(tracker, router);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      await router.dispose();
    });

    testWidgets(
      'Probe 3b & 7a: mounted NavigationRouterDelegate stack churn releases evicted '
      'routes and cached pages',
      (tester) async {
        final router = RouterStateMachine(
          initialRoutes: [_TaggedRoute('root', _TaggedPayload('stayRoot3b'))],
        );
        await router.init();
        final delegate = NavigationRouterDelegate(router: router);
        addTearDown(delegate.dispose);
        addTearDown(router.dispose);
        await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));

        final tracker = DisposalLeakTracker();
        for (var i = 0; i < 12; i++) {
          _enqueueAndEvictOnDelegate(tracker, router, i);
          await tester.pumpAndSettle();
        }
        expect(router.currentState.length, 1);

        final report = await tester.runAsync(
          () => tracker.collectLeaks(autoConnectVmService: false, gcCycles: 3),
        );
        expect(report!.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    test('Probe 4: exception, throwing observer, and parentCancelToken abort '
        'teardown retains nothing', () async {
      final tracker = DisposalLeakTracker();
      await _setupPartialAndThrowingTeardown(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
    });

    test('Probe 5: non-LIFO proxy detach releases detached proxies without '
        'breaking survivor', () async {
      final router = RouterStateMachine(
        initialRoutes: [_TaggedRoute('root', _TaggedPayload('stayRoot5'))],
      );
      await router.init();
      final tracker = DisposalLeakTracker();
      final survivor = await _setupNonLifoProxies(tracker, router);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      await survivor.pushRoute(
        _TaggedRoute('stillAlive', _TaggedPayload('stillAlive')),
      );
      expect(
        survivor.currentState.currentRoute.key,
        const ValueIdentityKey<String>('stillAlive'),
      );
      survivor.detach();
      await router.dispose();
    });

    test('Probe 6: late dispatches and waitForExit after disposal retain no '
        'payloads', () async {
      final tracker = DisposalLeakTracker();
      final (router, proxy, delegate, exitTracker) =
          await _setupLateDispatchAfterDisposal(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      expect(router.isDisposed, isTrue);
      expect(proxy.isDisposed, isTrue);
      expect(delegate.currentConfiguration, isNull);
      expect(await exitTracker.waitForExit((_) => true), isFalse);
    });

    testWidgets(
      'Probe 7b: RouteExitTracker releases exited TransitionRoutes across '
      'repeated cycles',
      (tester) async {
        final exitTracker = RouteExitTracker();
        final router = RouterStateMachine(
          initialRoutes: [_TaggedRoute('root', _TaggedPayload('stayRoot7b'))],
        );
        await router.init();
        final delegate = NavigationRouterDelegate(
          router: router,
          observers: [exitTracker],
        );
        addTearDown(exitTracker.dispose);
        addTearDown(delegate.dispose);
        addTearDown(router.dispose);
        await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));

        final tracker = DisposalLeakTracker();
        for (var i = 0; i < 6; i++) {
          await _pumpExitTrackerCycle(tester, tracker, router, exitTracker, i);
        }

        final report = await tester.runAsync(
          () => tracker.collectLeaks(autoConnectVmService: false, gcCycles: 3),
        );
        expect(report!.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    test('Probe 7c: RouterHistoryStore ring eviction and NavigatorObserver '
        'dispose release evicted route payloads', () async {
      final router = RouterStateMachine(
        initialRoutes: [_TaggedRoute('root', _TaggedPayload('stayRoot7c'))],
      );
      await router.init();
      final store = RouterHistoryStore(router, maxEntries: 3);
      final observer = RouterNavigatorObserver();
      final evictedTracker = DisposalLeakTracker();
      final remainderTracker = DisposalLeakTracker();
      await _pumpHistoryRingEviction(
        evictedTracker,
        remainderTracker,
        router,
        store,
      );

      // Live ring buffer (maxEntries: 3) evicted hist_0..hist_4 prior.
      final midReport = await evictedTracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(midReport.hasLeaks, isFalse, reason: midReport.formatSummary());
      expect(midReport.finalizedCount, midReport.createdCount);

      await _disposeAndTrackRemainder(remainderTracker, store, observer);

      final finalReport = await remainderTracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(
        finalReport.hasLeaks,
        isFalse,
        reason: finalReport.formatSummary(),
      );
      expect(finalReport.finalizedCount, finalReport.createdCount);

      await router.dispose();
    });

    test('Probe 7d: SwitchingRouter churn collects outgoing scoped routers, '
        'pageDecorators, and routes while keeping host live', () async {
      final guestRouter = RouterStateMachine(
        initialRoutes: [_TaggedRoute('guest', _TaggedPayload('stayGuest7d'))],
      );
      await guestRouter.init();
      final switching = SwitchingRouter(
        initialRouter: guestRouter,
        initialScopeId: 'guest',
      );
      final tracker = DisposalLeakTracker();

      for (var i = 0; i < 6; i++) {
        await _runSwitchingChurnCycle(tracker, switching, guestRouter, i);
      }
      expect(switching.activeRouter, same(guestRouter));

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      await switching.dispose();
      await guestRouter.dispose();
    });

    test('Probe 7e: Switching away from an in-flight async scoped router and '
        'disposing it collects cancelled command captures', () async {
      final guestRouter = RouterStateMachine(
        initialRoutes: [_TaggedRoute('guest', _TaggedPayload('stayGuest7e'))],
      );
      await guestRouter.init();
      final switching = SwitchingRouter(
        initialRouter: guestRouter,
        initialScopeId: 'guest',
      );
      final tracker = DisposalLeakTracker();

      for (var i = 0; i < 4; i++) {
        await _runCancelledSwitchCycle(tracker, switching, guestRouter, i);
      }

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      await switching.dispose();
      await guestRouter.dispose();
    });

    test(
      'Probe 7f: SwitchingRouter.fromSignal releases signal-driven '
      'RouteScope routers, decorators, and signal listeners on churn/dispose',
      () async {
        final guestRouter = RouterStateMachine(
          initialRoutes: [_TaggedRoute('guest', _TaggedPayload('stayGuest7f'))],
        );
        await guestRouter.init();
        final scopeSignal = MutableSignal<RouteScope>(
          RouteScope(router: guestRouter, id: 'guest'),
        );
        final switching = SwitchingRouter.fromSignal(scopeSignal);
        final tracker = DisposalLeakTracker();

        for (var i = 0; i < 5; i++) {
          await _runSignalSwitchChurnCycle(
            tracker,
            scopeSignal,
            guestRouter,
            i,
          );
        }

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);

        await switching.dispose();
        scopeSignal.dispose();
        await guestRouter.dispose();
      },
    );

    test(
      'Probe 7g: RouterSupervisor.fromSignal + StateMachinePlanKeySource churn '
      '(phase switches, failed rollbacks, reboots, disposal) retains zero '
      'objects',
      () async {
        final tracker = DisposalLeakTracker();

        for (var i = 0; i < 3; i++) {
          await _runRouterSupervisorChurn(tracker, i);
        }

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);
      },
    );
  });
}

Future<void> _pumpHistoryRingEviction(
  DisposalLeakTracker evictedTracker,
  DisposalLeakTracker remainderTracker,
  RouterStateMachine router,
  RouterHistoryStore store,
) async {
  for (var i = 0; i < 6; i++) {
    final p = _TaggedPayload('hist_$i');
    final r = _TaggedRoute('hist_$i', p);
    final tracker = i < 5 ? evictedTracker : remainderTracker;
    tracker
      ..trackCreated(p, label: p.tag)
      ..trackCreated(r, label: 'histRoute_$i');
    await router.pushRoute(r);
    await router.pop();
    if (i < 5) {
      tracker
        ..trackDisposed(r)
        ..trackDisposed(p);
    }
  }
}

Future<void> _disposeAndTrackRemainder(
  DisposalLeakTracker tracker,
  RouterHistoryStore store,
  RouterNavigatorObserver observer,
) async {
  final sub = observer.transitions.listen((_) {});
  for (final entry in store.current.entries) {
    for (final route in entry.stack) {
      if (route is _TaggedRoute && route.name.startsWith('hist_')) {
        tracker
          ..trackDisposed(route)
          ..trackDisposed(route.payload);
      }
    }
  }
  store.dispose();
  observer.dispose();
  await sub.cancel();
}

Future<void> _runSwitchingChurnCycle(
  DisposalLeakTracker tracker,
  SwitchingRouter switching,
  RouterStateMachine guestRouter,
  int index,
) async {
  final payload = _TaggedPayload('switchPayload_$index');
  final entry = _TaggedRoute('switchEntry_$index', payload);
  final scopedRouter = RouterStateMachine(
    initialRoutes: [entry],
    extraCommands: [_ScopedPayloadCommand(payload)],
  );
  await scopedRouter.init();
  tracker
    ..trackCreated(scopedRouter, label: 'scopedRouter_$index')
    ..trackCreated(payload, label: payload.tag)
    ..trackCreated(entry, label: 'switchEntry_$index');

  switching.switchRouter(
    scopedRouter,
    scopeId: 'session-$index',
    pageDecorator: (_, page) => _TaggedDecoratorPage(payload, page),
  );
  await switching.addCompletable(_ScopedPayloadEvent(entry));
  switching.switchRouter(guestRouter, scopeId: 'guest');
  await scopedRouter.dispose();
  tracker
    ..trackDisposed(scopedRouter)
    ..trackDisposed(entry)
    ..trackDisposed(payload);
}

Future<void> _runCancelledSwitchCycle(
  DisposalLeakTracker tracker,
  SwitchingRouter switching,
  RouterStateMachine guestRouter,
  int index,
) async {
  final payload = _TaggedPayload('cancelSwitchPayload_$index');
  final route = _TaggedRoute('cancelSwitchRoute_$index', payload);
  final gate = Completer<void>();
  final scopedRouter = RouterStateMachine(
    initialRoutes: [route],
    extraCommands: [_GatedScopedPayloadCommand(payload, gate)],
  );
  await scopedRouter.init();
  tracker
    ..trackCreated(scopedRouter, label: 'cancelScopedRouter_$index')
    ..trackCreated(payload, label: payload.tag)
    ..trackCreated(route, label: 'cancelSwitchRoute_$index');

  switching.switchRouter(scopedRouter, scopeId: 'cancel-$index');
  final inflight = switching.addCompletable(_ScopedPayloadEvent(route));
  await pumpEventQueue();
  switching.switchRouter(guestRouter, scopeId: 'guest');
  await scopedRouter.dispose();
  await inflight;
  tracker
    ..trackDisposed(scopedRouter)
    ..trackDisposed(route)
    ..trackDisposed(payload);
}

Future<void> _runSignalSwitchChurnCycle(
  DisposalLeakTracker tracker,
  MutableSignal<RouteScope> scopeSignal,
  RouterStateMachine guestRouter,
  int index,
) async {
  final payload = _TaggedPayload('signalScope_$index');
  final entry = _TaggedRoute('signalEntry_$index', payload);
  final scopedRouter = RouterStateMachine(initialRoutes: [entry]);
  await scopedRouter.init();
  tracker
    ..trackCreated(scopedRouter, label: 'signalRouter_$index')
    ..trackCreated(payload, label: payload.tag)
    ..trackCreated(entry, label: 'signalEntry_$index');

  scopeSignal.value = RouteScope(
    router: scopedRouter,
    id: 'sig-$index',
    pageDecorator: (_, page) => _TaggedDecoratorPage(payload, page),
  );
  await pumpEventQueue();
  scopeSignal.value = RouteScope(router: guestRouter, id: 'guest');
  await scopedRouter.dispose();
  tracker
    ..trackDisposed(scopedRouter)
    ..trackDisposed(entry)
    ..trackDisposed(payload);
}

final class _TaggedDecoratorPage extends Page<void> {
  const _TaggedDecoratorPage(this.payload, this.inner);
  final _TaggedPayload payload;
  final Page<dynamic> inner;

  @override
  Route<void> createRoute(BuildContext context) => inner.createRoute(context);
}

final class _ScopedPayloadEvent extends RouterEvent with CompletableEventMixin {
  _ScopedPayloadEvent(this.route);
  final _TaggedRoute route;
}

final class _ScopedPayloadCommand
    extends Command<RouterState, _ScopedPayloadEvent> {
  const _ScopedPayloadCommand(this.payload);
  final _TaggedPayload payload;

  @override
  void execute(CommandContext<RouterState, _ScopedPayloadEvent> context) {
    context.emit(
      RouterState(stack: [...context.currentState.stack, context.event.route]),
    );
  }
}

final class _GatedScopedPayloadCommand
    extends Command<RouterState, _ScopedPayloadEvent> {
  const _GatedScopedPayloadCommand(this.payload, this.gate);
  final _TaggedPayload payload;
  final Completer<void> gate;

  @override
  Future<void> execute(
    CommandContext<RouterState, _ScopedPayloadEvent> context,
  ) async {
    await Future.any<void>([gate.future, context.cancelToken.whenCancelled]);
  }
}

enum _SupervisorLeakPhase { splash, guest, member }

Future<void> _runRouterSupervisorChurn(
  DisposalLeakTracker tracker,
  int cycle,
) async {
  final prePayload = _TaggedPayload('supPre_${cycle}_0');
  final preRoute = _TaggedRoute('supPre_${cycle}_0', prePayload);
  final plan = SupervisorPlan<_SupervisorLeakPhase>(
    initial: _SupervisorLeakPhase.splash,
    transitions: const {
      _SupervisorLeakPhase.splash: {_SupervisorLeakPhase.guest},
      _SupervisorLeakPhase.guest: {_SupervisorLeakPhase.member},
      _SupervisorLeakPhase.member: {_SupervisorLeakPhase.guest},
    },
  );
  final keySource = StateMachinePlanKeySource<_SupervisorLeakPhase>(plan: plan);
  var seq = 0;
  var failNextFactory = false;

  final supervisor = RouterSupervisor<_SupervisorLeakPhase>.fromSignal(
    plan: keySource.plan,
    keySignal: keySource.keySignal,
    initialRoutes: [preRoute],
    factory: (phase, _) {
      if (failNextFactory) {
        failNextFactory = false;
        throw StateError('injected factory rollback $cycle');
      }
      final idx = ++seq;
      final payload = _TaggedPayload('sup_${cycle}_${phase.name}_$idx');
      final route = _TaggedRoute('sup_${cycle}_${phase.name}_$idx', payload);
      final router = RouterStateMachine(initialRoutes: [route]);
      tracker
        ..trackCreated(router, label: 'supRouter_${cycle}_$idx')
        ..trackCreated(route, label: 'supRoute_${cycle}_$idx')
        ..trackCreated(payload, label: payload.tag);
      return SupervisedRouteScope(
        router: router,
        scopeId: '${phase.name}-$idx',
        pageDecorator: (_, page) => _TaggedDecoratorPage(payload, page),
        onDispose: ({required exitTimedOut}) {
          tracker
            ..trackDisposed(router)
            ..trackDisposed(route)
            ..trackDisposed(payload);
        },
      );
    },
  );

  tracker
    ..trackCreated(supervisor, label: 'routerSupervisor_$cycle')
    ..trackCreated(keySource, label: 'planKeySource_$cycle')
    ..trackCreated(preRoute, label: 'supPreRoute_$cycle')
    ..trackCreated(prePayload, label: prePayload.tag);

  await supervisor.init();
  keySource.transitionTo(_SupervisorLeakPhase.guest);
  await pumpEventQueue();
  keySource.transitionTo(_SupervisorLeakPhase.member);
  await pumpEventQueue();

  failNextFactory = true;
  await expectLater(supervisor.reboot(), throwsStateError);
  await supervisor.reboot();
  keySource.transitionTo(_SupervisorLeakPhase.guest);
  await pumpEventQueue();

  await supervisor.dispose();
  keySource.dispose();

  tracker
    ..trackDisposed(supervisor)
    ..trackDisposed(keySource)
    ..trackDisposed(preRoute)
    ..trackDisposed(prePayload);
}
