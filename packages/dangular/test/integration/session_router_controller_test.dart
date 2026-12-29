import 'dart:async';

import 'package:dangular/dangular.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/integration_verification.dart';

final class _Route extends NavigationRoute {
  _Route(this.name);
  final String name;
  @override
  IdentityKey get key => ValueIdentityKey<String>(name);
  @override
  CanonicalPath<Object?> get path => (PatternPath.root / name).toCanonical();
  @override
  PatternPath<Object?> get patternPath => path.toPattern();
  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      PageRouteBuilderPage(key: pageKey);
}

class PageRouteBuilderPage extends Page<void> {
  const PageRouteBuilderPage({super.key});
  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    pageBuilder: (_, _, _) => const SizedBox(),
  );
}

final class _SessionValue {}

void main() {
  group('V-T-BD-FPDI-005', () {
    late Scope app;
    late ValueNotifier<Scope> scopes;
    late RouterStateMachine router;
    late FpDiSessionRouterController controller;

    setUp(() async {
      app = Scope();
      await app.initialize();
      scopes = ValueNotifier(app);
      router = RouterStateMachine(initialRoutes: [_Route('root')]);
      await router.init();
      controller = FpDiSessionRouterController(
        appScope: app,
        scopeListenable: scopes,
        rootRouter: router,
      );
    });
    tearDown(() async {
      await controller.closeSession();
      await app.dispose();
      await router.dispose();
      scopes.dispose();
    });

    test(
      'open initializes before publication and exposes session handles',
      () async {
        final gate = Completer<void>();
        final starting = controller.openSession(
          Module(
            components: [
              Component<_SessionValue>(
                dependency: Dependency(
                  create: () async {
                    await gate.future;
                    expect(scopes.value, same(app));
                    expect(controller.hasActiveSession, isFalse);
                    return _SessionValue();
                  },
                ),
              ),
            ],
          ),
        );
        expect(controller, isA<SessionRouterController>());
        final SessionRouterController contract = controller;
        expect(contract.activeSessionRouter, isNull);
        gate.complete();
        final session = await starting;
        expect(scopes.value, same(session));
        expect(controller.activeSessionScope, same(session));
        expect(controller.hasActiveSession, isTrue);
        expect(session.get<_SessionValue>(), isA<_SessionValue>());
        expect(controller.activeSessionRouter!.isDetached, isFalse);
      },
    );

    test('failed initialization leaves publication untouched and disposes '
        'acquired resources', () async {
      var disposed = false;
      final failure = StateError('session init');
      final module = Module(
        components: [
          Component<_SessionValue>(
            dependency: Dependency(
              create: _SessionValue.new,
              dispose: (_) => disposed = true,
            ),
          ),
          Component.effect(
            dependency: Dependency.require<_SessionValue>().map<void>(
              (_) => throw failure,
            ),
          ),
        ],
      );
      await expectLater(
        controller.openSession(module),
        throwsA(
          isA<ActivationException>().having(
            (e) => e.cause,
            'cause',
            same(failure),
          ),
        ),
      );
      expect(disposed, isTrue);
      expect(scopes.value, same(app));
      expect(controller.hasActiveSession, isFalse);
      expect(controller.activeSessionRouter, isNull);
    });

    testWidgets(
      'close detaches and switches synchronously before disposal; concurrent '
      'closes deduplicate',
      (tester) async {
        final gate = Completer<void>();
        var disposalStarted = false;
        var disposals = 0;
        bool? detachedAtDisposal;
        Scope? publishedAtDisposal;
        bool? activeAtDisposal;
        late SessionRouterProxy proxy;
        final session = await controller.openSession(
          Module(
            components: [
              Component<_SessionValue>(
                dependency: Dependency(
                  create: _SessionValue.new,
                  dispose: (_) async {
                    disposalStarted = true;
                    disposals++;
                    detachedAtDisposal = proxy.isDetached;
                    publishedAtDisposal = scopes.value;
                    activeAtDisposal = controller.hasActiveSession;
                    await gate.future;
                  },
                ),
              ),
            ],
          ),
        );
        proxy = controller.activeSessionRouter!;
        await proxy.pushRoute(_Route('session'));
        final before = router.currentState;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ScopeProvider.listenable(
              scope: scopes,
              child: Builder(
                builder: (context) {
                  final value = context.watchMaybeDi<_SessionValue>();
                  return Text(value == null ? 'app' : 'session');
                },
              ),
            ),
          ),
        );
        expect(find.text('session'), findsOneWidget);
        final closing = controller.closeSession();
        expect(proxy.isDetached, isTrue);
        expect(scopes.value, same(app));
        expect(controller.activeSessionScope, isNull);
        expect(identical(closing, controller.closeSession()), isTrue);
        expect(session.isDisposed, isTrue);
        await tester.pump();
        expect(disposalStarted, isTrue);
        expect(detachedAtDisposal, isTrue);
        expect(publishedAtDisposal, same(app));
        expect(activeAtDisposal, isFalse);
        expect(find.text('app'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await proxy.pushRoute(_Route('stale'));
        await proxy.pop();
        expect(router.currentState, same(before));
        gate.complete();
        await closing;
        await controller.closeSession();
        expect(disposals, 1);
        await tester.pumpWidget(const SizedBox());
      },
    );

    test('opening a replacement closes the previous scope first', () async {
      final previous = await controller.openSession(Module(components: []));
      final proxy = controller.activeSessionRouter!;
      final next = await controller.openSession(
        Module(
          components: [
            Component<_SessionValue>(
              dependency: Dependency(
                create: () {
                  expect(previous.isDisposed, isTrue);
                  expect(proxy.isDetached, isTrue);
                  expect(scopes.value, same(app));
                  return _SessionValue();
                },
              ),
            ),
          ],
        ),
      );
      expect(controller.activeSessionScope, same(next));
      expect(scopes.value, same(next));
    });

    test(
      'disposal failure settles concurrent closes and permits another session',
      () async {
        final failure = StateError('release');
        await controller.openSession(
          Module(
            components: [
              Component<_SessionValue>(
                dependency: Dependency(
                  create: _SessionValue.new,
                  dispose: (_) => throw failure,
                ),
              ),
            ],
          ),
        );
        final proxy = controller.activeSessionRouter!;
        final closing = controller.closeSession();
        expect(controller.closeSession(), same(closing));
        expect(scopes.value, same(app));
        expect(proxy.isDetached, isTrue);
        await expectLater(
          closing,
          throwsA(
            isA<DisposeException>().having(
              (e) => e.disposeFailures.single.error,
              'release failure',
              same(failure),
            ),
          ),
        );
        await controller.closeSession();
        final next = await controller.openSession(Module(components: []));
        expect(scopes.value, same(next));
      },
    );

    testWidgets('V-T-NV-RTR-007 integrates RouterProxy with fp_di-managed '
        '_SessionRouter, ScopeBoundary decoration, and sync restore', (
      tester,
    ) async {
      final gate = Completer<void>();
      var cancelled = false;
      final guestRouter = RouterStateMachine(
        initialRoutes: [_Route('guest-home')],
      );
      await guestRouter.init();
      final switchingRouter = RouterProxy(
        initialRouter: guestRouter,
        initialScopeId: 'guest',
      );
      final sessionCtrl = FpDiSessionRouterController(
        appScope: app,
        scopeListenable: scopes,
        rootRouter: switchingRouter,
        sessionRouterResolver: (scope) => scope.get<_SessionRouter>(),
        sessionPageDecoratorBuilder: (sessionScope) => (route, page) {
          if (page is NoTransitionRouterPage<dynamic>) {
            return page.withChild(
              ScopeBoundary(
                scope: sessionScope,
                builder: (_, _, child) => child!,
                child: page.child,
              ),
            );
          }
          return page;
        },
      );
      addTearDown(() async {
        await sessionCtrl.closeSession();
        await switchingRouter.dispose();
        await guestRouter.dispose();
      });

      final delegate = NavigationRouterDelegate(router: switchingRouter);
      addTearDown(delegate.dispose);
      await tester.pumpWidget(
        ScopeProvider.listenable(
          scope: scopes,
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            routerDelegate: delegate,
          ),
        ),
      );
      expect(switchingRouter.activeRouter, same(guestRouter));
      expect(switchingRouter.currentState.scopeId, 'guest');

      Module buildSessionModule(String userName) => Module(
        components: [
          Component<_SessionValue>(
            dependency: Dependency(create: _SessionValue.new),
          ),
          Component<_UserBanner>(
            dependency: Dependency(create: () => _UserBanner(userName)),
          ),
          stateMachineComponent<_SessionRouter>(
            dependency: Dependency.cancellation().map(
              (cancelToken) => _SessionRouter(
                parentCancelToken: cancelToken,
                gate: gate,
                onCancelled: () => cancelled = true,
              ),
            ),
          ),
        ],
      );

      final session = await sessionCtrl.openSession(
        buildSessionModule('bound-user'),
      );
      await tester.pumpAndSettle();

      final activeSessionRouter = session.get<_SessionRouter>();
      expect(switchingRouter.activeRouter, same(activeSessionRouter));
      expect(switchingRouter.currentState.scopeId, 'session');
      expect(
        switchingRouter.currentState.currentRoute.key,
        const ValueIdentityKey<String>('member-home'),
      );
      expect(find.text('bound-user'), findsOneWidget);

      // Execute a session-specific async command through RouterProxy.
      final inflight = switchingRouter.addCompletable(_SessionAsyncEvent());
      await tester.pump();

      final closingSession = sessionCtrl.closeSession();
      // Synchronously restored guestRouter before awaiting disposal.
      expect(switchingRouter.activeRouter, same(guestRouter));
      expect(switchingRouter.currentState.scopeId, 'guest');
      await tester.pumpAndSettle();
      await closingSession;
      await inflight;

      expect(cancelled, isTrue);
      expect(activeSessionRouter.isDisposed, isTrue);
      expect(session.isDisposed, isTrue);
      expect(guestRouter.isDisposed, isFalse);

      // Opening a second session cleanly creates a fresh _SessionRouter.
      final session2 = await sessionCtrl.openSession(
        buildSessionModule('user-2'),
      );
      await tester.pumpAndSettle();
      expect(
        switchingRouter.activeRouter,
        same(session2.get<_SessionRouter>()),
      );
      expect(find.text('user-2'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    test(
      'concurrent openSession calls never leak superseded scopes and '
      'closeSession during openSession never revives a logged-out session',
      () async {
        final gate1 = Completer<void>();
        final gate2 = Completer<void>();
        final disposed = <String>[];

        Module buildGated(String label, Completer<void> gate) => Module(
          components: [
            Component<_SessionValue>(
              dependency: Dependency(
                create: () async {
                  await gate.future;
                  return _SessionValue();
                },
                dispose: (_) => disposed.add(label),
              ),
            ),
          ],
        );

        // Concurrent open/open race: first open enters initialize(), second
        // supersedes it -> first scope must be disposed cleanly on completion
        // and never leak or overwrite the winning second session.
        final s1Started = Completer<void>();
        final open1 = controller.openSession(
          Module(
            components: [
              Component<_SessionValue>(
                dependency: Dependency(
                  create: () async {
                    if (!s1Started.isCompleted) s1Started.complete();
                    await gate1.future;
                    return _SessionValue();
                  },
                  dispose: (_) => disposed.add('s1'),
                ),
              ),
            ],
          ),
        );
        await s1Started.future;
        final open2 = controller.openSession(buildGated('s2', gate2));
        // Attach error expectation before completing gate1 so open1's rejection
        // is observed cleanly without an unhandled async error.
        final open1Check = expectLater(open1, throwsStateError);
        gate1.complete();
        gate2.complete();
        await open1Check;
        final s2 = await open2;
        expect(controller.activeSessionScope, same(s2));
        expect(disposed, contains('s1'));

        await controller.closeSession();
        expect(disposed, containsAll(['s1', 's2']));
        expect(controller.hasActiveSession, isFalse);

        // Open/close race: logout during openSession must never revive session.
        final s3Started = Completer<void>();
        final gate3 = Completer<void>();
        final open3 = controller.openSession(
          Module(
            components: [
              Component<_SessionValue>(
                dependency: Dependency(
                  create: () async {
                    if (!s3Started.isCompleted) s3Started.complete();
                    await gate3.future;
                    return _SessionValue();
                  },
                  dispose: (_) => disposed.add('s3'),
                ),
              ),
            ],
          ),
        );
        await s3Started.future;
        await controller.closeSession();
        final open3Check = expectLater(open3, throwsStateError);
        gate3.complete();
        await open3Check;
        expect(controller.hasActiveSession, isFalse);
        expect(scopes.value, same(app));
        expect(disposed, contains('s3'));
      },
    );

    test(
      'V-T-BD-FPDI-005 TemporalGenerator verifies FpDiSessionRouterController '
      'open/open and open/close races never leak or revive scopes',
      () async {
        final result = await runTemporalGenerator(
          _buildSessionControllerRaceGenerator(),
          runs: 40,
          maxSteps: 14,
          seed: 20261228,
          throwOnFailure: true,
        );
        expect(result.passed, isTrue, reason: '${result.failure}');
        final report = result.report!;
        expect(report.vacuousProperties, isEmpty);
        for (final entry in report.actionStats.entries) {
          expect(entry.value.executed, greaterThan(0), reason: entry.key);
        }
      },
    );

    test('SessionRouterProxy detach settles dispatches, freezes listeners, and '
        'unwraps DelegatableEvent CompletableEvents', () async {
      final base = RouterStateMachine(
        initialRoutes: [_Route('root'), _Route('session')],
      );
      await base.init();
      addTearDown(base.dispose);

      final proxy = SessionRouterProxy(base);
      final seen = <IdentityKey>[];
      final unlisten = proxy.state.listen((s) => seen.add(s.currentRoute.key));
      addTearDown(unlisten);

      await proxy.pushRoute(_Route('before'));
      expect(seen, const [ValueIdentityKey<String>('before')]);
      final snapshot = proxy.currentState;

      proxy.detach();
      proxy.detach();

      final popEv = _SessionCompletablePop();
      proxy.add(popEv);
      expect(popEv.completer.isCompleted, isTrue);

      final delegatedInner = _SessionCompletablePop();
      proxy.add(_SessionDelegatedEvent(delegatedInner));
      expect(delegatedInner.completer.isCompleted, isTrue);

      await Future.wait([
        proxy.pop(),
        proxy.pushRoute(_Route('stale')),
        proxy.popUntil((_) => true),
        proxy.setStack([]),
        proxy.replaceTop(_Route('stale')),
      ]);
      expect(identical(base.currentState, snapshot), isTrue);
      expect(proxy.isDisposed, isTrue);

      await base.setStack([_Route('next-session')]);
      expect(seen, const [ValueIdentityKey<String>('before')]);
      expect(identical(proxy.currentState, snapshot), isTrue);
    });

    test(
      'H2: re-entrant closeSession inside scopeListenable listener during '
      'openSession restores guest router cleanly and throws superseded error',
      () async {
        final guestRouter = RouterStateMachine(
          initialRoutes: [_Route('guest')],
        );
        await guestRouter.init();
        final switching = RouterProxy(
          initialRouter: guestRouter,
          initialScopeId: 'guest',
        );
        final ctrl = FpDiSessionRouterController(
          appScope: app,
          scopeListenable: scopes,
          rootRouter: switching,
          sessionRouterResolver: (scope) => scope.get<RouterStateMachine>(),
        );
        addTearDown(() async {
          await ctrl.closeSession();
          await switching.dispose();
          await guestRouter.dispose();
        });

        var reentered = false;
        void listener() {
          if (!identical(scopes.value, app) && !reentered) {
            reentered = true;
            unawaited(ctrl.closeSession());
          }
        }

        scopes.addListener(listener);
        addTearDown(() => scopes.removeListener(listener));

        await expectLater(
          ctrl.openSession(
            Module(
              components: [
                stateMachineComponent<RouterStateMachine>(
                  dependency: Dependency(
                    create: () =>
                        RouterStateMachine(initialRoutes: [_Route('session')]),
                  ),
                ),
              ],
            ),
          ),
          throwsStateError,
        );

        expect(reentered, isTrue);
        expect(ctrl.hasActiveSession, isFalse);
        expect(scopes.value, same(app));
        expect(switching.activeRouter, same(guestRouter));
        expect(switching.currentState.scopeId, 'guest');
      },
    );

    test(
      'H4 & MED-05: SessionRouterProxy cancels queued FIFO events on detach '
      'and preserves state.value == currentState inside SignalBatch',
      () async {
        final gate = Completer<void>();
        final busyRouter = RouterStateMachine(
          initialRoutes: [_Route('login')],
          extraCommands: [_GateCommand(gate)],
        );
        await busyRouter.init();
        addTearDown(busyRouter.dispose);

        final proxy = SessionRouterProxy(busyRouter);
        // Access state before batch to initialize mirror.
        expect(proxy.state.value.currentPath.toString(), '/login');

        busyRouter.add(_GateEvent());
        final queuedPush = proxy.pushRoute(_Route('secret'));
        await Future<void>.delayed(Duration.zero);

        proxy.detach();
        await queuedPush;
        gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(busyRouter.currentState.currentPath.toString(), '/login');

        // Verify MED-05: detach inside SignalBatch freezes mirror consistently.
        final proxy2 = SessionRouterProxy(busyRouter);
        final mirrorState = proxy2.state;
        expect(mirrorState.value.currentPath.toString(), '/login');
        SignalBatch.run(() {
          busyRouter.add(PushRouterEvent(_Route('inside-batch')));
          proxy2.detach();
        });
        expect(proxy2.state.value, same(proxy2.currentState));
        expect(proxy2.state.value.currentPath.toString(), '/inside-batch');
      },
    );
  });
}

final class _GateEvent extends RouterEvent {}

final class _GateCommand extends Command<RouterState, _GateEvent> {
  _GateCommand(this.gate);
  final Completer<void> gate;

  @override
  Future<void> execute(CommandContext<RouterState, _GateEvent> context) =>
      gate.future;
}

final class _SessionCompletablePop extends RouterEvent
    with CompletableEventMixin
    implements DelegatableEvent<Object> {
  @override
  final PopRouterEvent event = const PopRouterEvent();
}

final class _SessionDelegatedEvent extends RouterEvent
    implements DelegatableEvent<Object> {
  const _SessionDelegatedEvent(this.event);

  @override
  final RouterEvent event;
}

final class _SessionRaceTelemetry {
  const _SessionRaceTelemetry({
    required this.hasActive,
    required this.pendingOpens,
    required this.leakedDisposedCount,
    required this.closedWithoutActive,
    required this.lastAction,
  });

  final bool hasActive;
  final int pendingOpens;
  final int leakedDisposedCount;
  final bool closedWithoutActive;
  final String lastAction;
}

final class _SessionRaceHarness
    with
        TemporalHostMixin<
          _SessionRaceTelemetry,
          String,
          String,
          String,
          String
        > {
  final Scope app = Scope();
  late final ValueNotifier<Scope> scopes;
  late final RouterStateMachine router;
  late final FpDiSessionRouterController controller;
  final List<Completer<void>> openGates = <Completer<void>>[];
  final List<Future<void>> openFutures = <Future<void>>[];
  final Map<int, bool> createdDisposed = <int, bool>{};
  int seq = 0;
  bool initialized = false;
  bool lastOpWasClose = false;

  @override
  String get temporalMonitorName => 'SessionControllerRacePbt';

  @override
  TemporalSpec<_SessionRaceTelemetry, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'no-leaked-scopes-at-rest',
      when: (s) => s.hasState && s.state!.pendingOpens == 0,
      holds: (s) => s.state!.leakedDisposedCount == 0,
    ),
    TemporalSpec.invariant(
      'close-never-revives-session',
      when: (s) =>
          s.hasState &&
          s.state!.lastAction == 'drain_after_close' &&
          s.state!.pendingOpens == 0,
      holds: (s) => s.state!.closedWithoutActive,
    ),
  ]);

  Future<void> ensureInit() async {
    if (initialized) return;
    initialized = true;
    await app.initialize();
    scopes = ValueNotifier<Scope>(app);
    router = RouterStateMachine(initialRoutes: [_Route('root')]);
    await router.init();
    controller = FpDiSessionRouterController(
      appScope: app,
      scopeListenable: scopes,
      rootRouter: router,
    );
    initTemporalMonitor(
      initialState: _buildTelemetry('init'),
      hasInitialState: true,
    );
  }

  void startOpen() {
    lastOpWasClose = false;
    final id = ++seq;
    final gate = Completer<void>();
    openGates.add(gate);
    final module = Module(
      components: [
        Component<_SessionValue>(
          dependency: Dependency(
            create: () async {
              createdDisposed[id] = false;
              await gate.future;
              return _SessionValue();
            },
            dispose: (_) {
              createdDisposed[id] = true;
            },
          ),
        ),
      ],
    );
    openFutures.add(
      controller
          .openSession(module)
          .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  Future<void> releaseOneGate() async {
    if (openGates.isEmpty) return;
    final gate = openGates.removeAt(0);
    if (!gate.isCompleted) gate.complete();
    for (var i = 0; i < 6; i++) {
      await Future<void>.value();
    }
  }

  Future<void> drainAll() async {
    for (final gate in openGates) {
      if (!gate.isCompleted) gate.complete();
    }
    openGates.clear();
    await Future.wait(List<Future<void>>.of(openFutures));
    openFutures.clear();
    for (var i = 0; i < 6; i++) {
      await Future<void>.value();
    }
  }

  _SessionRaceTelemetry _buildTelemetry(String action) {
    final activeCount = controller.hasActiveSession ? 1 : 0;
    final aliveCount = createdDisposed.values.where((d) => !d).length;
    final leaked = openGates.isEmpty
        ? (aliveCount - activeCount).clamp(0, 999)
        : 0;
    return _SessionRaceTelemetry(
      hasActive: controller.hasActiveSession,
      pendingOpens: openGates.length,
      leakedDisposedCount: leaked,
      closedWithoutActive:
          !controller.hasActiveSession && identical(scopes.value, app),
      lastAction: action,
    );
  }

  void record(String action) {
    recordTemporal(
      (m) => m.onStateChange(_buildTelemetry(action), label: action),
    );
  }

  Future<void> teardown() async {
    if (!initialized) return;
    await drainAll();
    await controller.closeSession();
    expect(createdDisposed.values.every((d) => d), isTrue);
    await router.dispose();
    await app.dispose();
    scopes.dispose();
    disposeTemporalMonitor();
  }
}

TemporalGenerator<_SessionRaceHarness> _buildSessionControllerRaceGenerator() =>
    TemporalGenerator<_SessionRaceHarness>(
      name: 'SessionControllerRacePbt',
      create: (_, _) => _SessionRaceHarness(),
      dispose: (h) => h.teardown(),
      actions: [
        PbtAction.guided(
          name: 'start_gated_open',
          weight: 3,
          run: (h, _) async {
            await h.ensureInit();
            h.startOpen();
            h.record('start_gated_open');
          },
        ),
        PbtAction.guided(
          name: 'release_one_open',
          weight: 2,
          guard: (h) => h.openGates.isNotEmpty,
          run: (h, _) async {
            await h.ensureInit();
            await h.releaseOneGate();
            h.record('release_one_open');
          },
        ),
        PbtAction.guided(
          name: 'close_session',
          weight: 2,
          run: (h, _) async {
            await h.ensureInit();
            h.lastOpWasClose = true;
            await h.controller.closeSession();
            h.record('close_session');
          },
        ),
        PbtAction.guided(
          name: 'drain_all_opens',
          weight: 2,
          run: (h, _) async {
            await h.ensureInit();
            final wasClose = h.lastOpWasClose;
            await h.drainAll();
            h.record(wasClose ? 'drain_after_close' : 'drain_all_opens');
          },
        ),
      ],
    );

final class _UserBanner {
  const _UserBanner(this.name);
  final String name;
}

final class _ScopedDiRoute extends NavigationRoute {
  _ScopedDiRoute(this.name);

  final String name;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  CanonicalPath<Object?> get path => (PatternPath.root / name).toCanonical();

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => NoTransitionRouterPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    child: Builder(
      builder: (context) =>
          Scaffold(body: Text(context.di<_UserBanner>().name)),
    ),
  );
}

final class _SessionRouter extends RouterStateMachine {
  _SessionRouter({
    required super.parentCancelToken,
    required Completer<void> gate,
    required void Function() onCancelled,
  }) : super(
         initialRoutes: [_ScopedDiRoute('member-home')],
         extraCommands: [
           _SessionAsyncCommand(gate: gate, onCancelled: onCancelled),
         ],
       );
}

final class _SessionAsyncEvent extends RouterEvent with CompletableEventMixin {}

final class _SessionAsyncCommand
    extends Command<RouterState, _SessionAsyncEvent> {
  _SessionAsyncCommand({required this.gate, required this.onCancelled});
  final Completer<void> gate;
  final void Function() onCancelled;

  @override
  Future<void> execute(
    CommandContext<RouterState, _SessionAsyncEvent> context,
  ) async {
    await Future.any<void>([gate.future, context.cancelToken.whenCancelled]);
    if (context.cancelToken.isCancelled) {
      onCancelled();
    }
    context.emit(
      RouterState(stack: [...context.currentState.stack, _Route('late')]),
    );
  }
}
