import 'dart:async';

import 'package:dangular/dangular.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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

    testWidgets('V-T-NV-RTR-007 integrates SwitchingRouter with fp_di-managed '
        '_SessionRouter, ScopeBoundary decoration, and sync restore', (
      tester,
    ) async {
      final gate = Completer<void>();
      var cancelled = false;
      final guestRouter = RouterStateMachine(
        initialRoutes: [_Route('guest-home')],
      );
      await guestRouter.init();
      final switchingRouter = SwitchingRouter(
        initialRouter: guestRouter,
        initialScopeId: 'guest',
      );
      final sessionCtrl = FpDiSessionRouterController(
        appScope: app,
        scopeListenable: scopes,
        rootRouter: switchingRouter,
        sessionRouterResolver: (scope) => scope.get<_SessionRouter>(),
        sessionPageDecoratorBuilder: (sessionScope) => (route, page) {
          if (page is RouterMaterialPage<dynamic>) {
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

      // Execute a session-specific async command through SwitchingRouter.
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
  });
}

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
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: name,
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
