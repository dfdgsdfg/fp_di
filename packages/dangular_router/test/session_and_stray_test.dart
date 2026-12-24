import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'router_state_machine_test.dart' show TestRoute;

final class _CompletePop extends PopRouterEvent with CompletableEventMixin {}

class _PlainRoute extends OverlayRoute<void> {
  _PlainRoute() : super(settings: const RouteSettings(name: 'plain'));
  @override
  Iterable<OverlayEntry> createOverlayEntries() => [
    OverlayEntry(builder: (_) => const SizedBox()),
  ];
}

class _ModalPage extends RouterModalPage<void> {
  const _ModalPage({super.key});
  @override
  Route<void> createRoute(BuildContext context) => DialogRoute<void>(
    context: context,
    settings: this,
    builder: (_) => const AlertDialog(content: Text('Owned modal')),
  );
}

final class _ModalAppRoute extends TestRoute {
  _ModalAppRoute() : super('modal');
  @override
  Page<dynamic> buildPage(LocalKey pageKey) => _ModalPage(key: pageKey);
}

void main() {
  testWidgets(
    'V-T-NV-RTR-004 plain routes unmount when their Navigator disposes',
    (tester) async {
      final tracker = RouteExitTracker();
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: key,
          navigatorObservers: [tracker],
          home: const SizedBox(),
        ),
      );
      key.currentState!.push<void>(_PlainRoute());
      await tester.pumpAndSettle();
      bool? result;
      final exit = tracker.waitForExit(
        (route) => route.settings.name == 'plain',
        timeout: const Duration(milliseconds: 50),
      );
      unawaited(exit.then((value) => result = value));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 51));
      expect(result, isTrue);
    },
  );

  test(
    'V-T-NV-RTR-004 detach synchronously settles and ignores every dispatch',
    () async {
      final router = RouterStateMachine(
        initialRoutes: [TestRoute('root'), TestRoute('session')],
      );
      await router.init();
      addTearDown(router.dispose);
      final proxy = SessionRouterProxy(router);
      await proxy.pushRoute(TestRoute('before'));
      final snapshot = proxy.currentState;
      proxy.detach();
      proxy.detach();
      final event = _CompletePop();
      proxy.add(event);
      expect(event.completer.isCompleted, isTrue);
      await event.completer.future;
      final awaited = _CompletePop();
      await proxy.addCompletable(awaited);
      await awaited.completer.future;
      await Future.wait([
        proxy.pop(),
        proxy.pushRoute(TestRoute('stale')),
        proxy.popUntil((_) => true),
        proxy.setStack([]),
        proxy.replaceTop(TestRoute('stale')),
      ]);
      expect(identical(router.currentState, snapshot), isTrue);
      expect(proxy.isDisposed, isTrue);
      await router.setStack([TestRoute('new-session')]);
      expect(identical(proxy.currentState, snapshot), isTrue);
    },
  );

  testWidgets(
    'V-T-NV-RTR-004 exit waits for transition unmount and supports timeout '
    'without frames',
    (tester) async {
      final tracker = RouteExitTracker();
      final router = RouterStateMachine(initialRoutes: [TestRoute('root')]);
      await router.init();
      final delegate = NavigationRouterDelegate(
        router: router,
        observers: [tracker],
      );
      addTearDown(delegate.dispose);
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      await router.pushRoute(TestRoute('session'));
      await tester.pumpAndSettle();
      var unmounted = false;
      final exit = tracker.waitForExit(
        (route) => route.settings.name == 'session',
      );
      unawaited(exit.then((value) => unmounted = value));
      await router.pop();
      await tester.pump();
      expect(unmounted, isFalse);
      await tester.pumpAndSettle();
      expect(await exit, isTrue);
      expect(unmounted, isTrue);
      expect(
        await tracker.waitForExit((route) => route.settings.name == 'absent'),
        isTrue,
      );
      final timeout = tracker.waitForExit(
        (route) => route.settings.name == 'root',
        timeout: const Duration(milliseconds: 30),
      );
      await tester.pump(const Duration(milliseconds: 31));
      expect(await timeout, isFalse);
      await tester.runAsync(() async {
        // A real timer must also settle the wait while no frames render.
        expect(
          await tracker.waitForExit(
            (route) => route.settings.name == 'root',
            timeout: const Duration(milliseconds: 20),
          ),
          isFalse,
        );
      });
      final navigatorExit = tracker.waitForExit((route) => true);
      await tester.pumpWidget(const SizedBox());
      expect(await navigatorExit, isTrue);
    },
  );

  testWidgets(
    'V-T-NV-RTR-004 raw showDialog is detected; owned modal pages are exempt',
    (tester) async {
      final violations = <Route<dynamic>>[];
      final detector = StrayModalRouteDetector(
        onStrayModalDetected: violations.add,
        assertInDebug: false,
      );
      final router = RouterStateMachine(
        initialRoutes: [
          TestRoute('root', child: const Scaffold(body: Text('Root'))),
        ],
      );
      await router.init();
      final delegate = NavigationRouterDelegate(
        router: router,
        observers: [detector],
      );
      addTearDown(delegate.dispose);
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      final context = tester.element(find.text('Root'));
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(content: Text('Raw modal')),
        ),
      );
      await tester.pumpAndSettle();
      expect(violations, hasLength(1));
      delegate.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      await router.pushRoute(_ModalAppRoute());
      await tester.pumpAndSettle();
      expect(find.text('Owned modal'), findsOneWidget);
      expect(violations, hasLength(1));
      final strict = StrayModalRouteDetector(
        onStrayModalDetected: violations.add,
      );
      expect(
        () => strict.didPush(
          DialogRoute<void>(context: context, builder: (_) => const SizedBox()),
          null,
        ),
        throwsAssertionError,
      );
      expect(violations, hasLength(2));
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('SessionRouterProxy detach stops pre-existing proxy.state listeners '
      'immediately', () async {
    final router = RouterStateMachine(initialRoutes: [TestRoute('root')]);
    await router.init();
    addTearDown(router.dispose);
    final proxy = SessionRouterProxy(router);
    final seen = <IdentityKey>[];
    final unlisten = proxy.state.listen((s) => seen.add(s.currentRoute.key));
    addTearDown(unlisten);
    await proxy.pushRoute(TestRoute('session'));
    expect(seen, const [ValueIdentityKey<String>('session')]);

    proxy.detach();
    await router.setStack([TestRoute('next-session')]);
    expect(seen, const [ValueIdentityKey<String>('session')]);
    expect(
      proxy.currentState.currentRoute.key,
      const ValueIdentityKey<String>('session'),
    );
  });

  testWidgets(
    'RouteExitTracker.dispose cancels timers and settles active/future waits with false',
    (tester) async {
      final tracker = RouteExitTracker();
      final router = RouterStateMachine(initialRoutes: [TestRoute('root')]);
      await router.init();
      final delegate = NavigationRouterDelegate(
        router: router,
        observers: [tracker],
      );
      addTearDown(delegate.dispose);
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));

      final pending = tracker.waitForExit(
        (route) => route.settings.name == 'root',
        timeout: const Duration(seconds: 5),
      );
      tracker.dispose();
      tracker.dispose();
      expect(await pending, isFalse);
      expect(
        await tracker.waitForExit((route) => route.settings.name == 'root'),
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
