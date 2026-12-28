import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'router_state_machine_test.dart' show TestRoute;

class _PlainRoute extends OverlayRoute<void> {
  _PlainRoute() : super(settings: const RouteSettings(name: 'plain'));
  @override
  Iterable<OverlayEntry> createOverlayEntries() => [
    OverlayEntry(builder: (_) => const SizedBox()),
  ];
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
    'RouteExitTracker.dispose cancels timers and settles active/future waits '
    'with false',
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
