import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

class TestAppRoute extends AppRoute {
  TestAppRoute(this.key, {CanonicalPath<Object?>? path})
    : path = path ?? (PatternPath.root / key).toCanonical();
  @override
  final String key;
  @override
  final CanonicalPath<Object?> path;
  @override
  PatternPath<Object?> get patternPath => path.toPattern();
  @override
  Page<dynamic> buildPage(LocalKey pageKey) => TestPage(key: pageKey);
}

class TestPage extends Page<void> {
  const TestPage({required super.key});
  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    pageBuilder: (_, _, _) => const SizedBox(),
  );
}

Widget content(BuildContext context) => const SizedBox(width: 50, height: 50);

void main() {
  testWidgets(
    'V-T-NV-OVL-003 initial route sync, exact filters, page transition '
    'clearing, disposal',
    (tester) async {
      final root = TestAppRoute('root');
      final next = TestAppRoute('next');
      final router = RouterStateMachine(initialRoutes: [root]);
      final nav = OverlayNavigatorStateMachine();
      final page = PageOverlayStateMachine();
      final scheduler = PriorityOverlayScheduler();
      await router.init();
      await nav.init();
      await page.init();
      addTearDown(router.dispose);
      addTearDown(nav.dispose);
      addTearDown(page.dispose);
      addTearDown(scheduler.dispose);
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
        scheduler: scheduler,
      );
      mediator.registerPageTarget(page);
      mediator.initialize();
      mediator.initialize();
      expect(nav.state.value.currentPatternPath, root.patternPath);
      nav.add(
        PushOverlayEvent(
          DialogOverlayRoute<void>(
            id: 'filtered',
            builder: content,
            allowedRoutes: {next.patternPath},
          ),
        ),
      );
      expect(nav.state.value.visibleStack, isEmpty);
      final local = PageOverlayRoute<int>(id: 'local', builder: content);
      page.pushPageOverlay(local);
      await router.pushRoute(next);
      expect(nav.state.value.visibleStack.single.id, 'filtered');
      expect(page.state.value.stack, isEmpty);
      await expectLater(local.future, completion(isNull));
      mediator.dispose();
      mediator.dispose();
      expect(router.onSystemBack, isNull);
      await router.pop();
      expect(nav.state.value.currentPatternPath, next.patternPath);
      final queued = DialogOverlayRoute<void>(id: 'detached', builder: content);
      scheduler.enqueue(AppOverlaySchedulerRoute(queued));
      expect(nav.state.value.stack.any((r) => r.id == 'detached'), isFalse);
    },
  );

  testWidgets(
    'V-T-NV-OVL-003 popRoute consumes dismissible and blocking modals',
    (tester) async {
      final router = RouterStateMachine(
        initialRoutes: [TestAppRoute('root'), TestAppRoute('next')],
      );
      final nav = OverlayNavigatorStateMachine();
      await router.init();
      await nav.init();
      addTearDown(router.dispose);
      addTearDown(nav.dispose);
      final delegate = AppRouterDelegate(router: router);
      addTearDown(delegate.dispose);
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
      )..initialize();
      addTearDown(mediator.dispose);
      for (final sheet in [false, true]) {
        for (final dismissible in [false, true]) {
          final route = sheet
              ? BottomSheetOverlayRoute<void>(
                  id: 'modal',
                  builder: content,
                  isDismissible: dismissible,
                )
              : DialogOverlayRoute<void>(
                  id: 'modal',
                  builder: content,
                  barrierDismissible: dismissible,
                );
          nav.add(PushOverlayEvent(route));
          expect(await delegate.popRoute(), isTrue);
          expect(router.currentState.length, 2);
          expect(nav.state.value.stack.isEmpty, dismissible);
          nav.add(const PopOverlayEvent(id: 'modal'));
          await expectLater(route.future, completion(isNull));
        }
      }
    },
  );

  testWidgets(
    'V-T-NV-OVL-003 persistent, debug, empty and invisible modals fall through',
    (tester) async {
      final root = TestAppRoute('root');
      final router = RouterStateMachine(initialRoutes: [root]);
      final nav = OverlayNavigatorStateMachine();
      await router.init();
      await nav.init();
      addTearDown(router.dispose);
      addTearDown(nav.dispose);
      final delegate = AppRouterDelegate(router: router);
      addTearDown(delegate.dispose);
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
      )..initialize();
      addTearDown(mediator.dispose);
      expect(await mediator.handleSystemBack(), isFalse);
      expect(await delegate.popRoute(), isFalse);
      for (final debug in [false, true]) {
        await router.pushRoute(TestAppRoute('next'));
        nav.add(
          PushOverlayEvent(
            debug
                ? DebugOverlayRoute(id: 'chrome', builder: content)
                : PersistentOverlayRoute(id: 'chrome', builder: content),
          ),
        );
        expect(await mediator.handleSystemBack(), isFalse);
        expect(await delegate.popRoute(), isTrue);
        expect(router.currentState.length, 1);
        expect(nav.state.value.stack.single.id, 'chrome');
        nav.add(const PopOverlayEvent(id: 'chrome'));
      }
      nav.add(
        PushOverlayEvent(
          DialogOverlayRoute<void>(
            id: 'invisible',
            builder: content,
            allowedRoutes: {},
          ),
        ),
      );
      expect(await mediator.handleSystemBack(), isFalse);
    },
  );

  testWidgets(
    'V-T-NV-OVL-003 top debug falls through over a dialog; highest lane wins',
    (tester) async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('root')]);
      final nav = OverlayNavigatorStateMachine();
      await router.init();
      await nav.init();
      addTearDown(router.dispose);
      addTearDown(nav.dispose);
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
      )..initialize();
      addTearDown(mediator.dispose);
      final dialog = DialogOverlayRoute<void>(
        id: 'dialog',
        priority: 999,
        builder: content,
      );
      nav.add(PushOverlayEvent(dialog));
      nav.add(
        PushOverlayEvent(
          BottomSheetOverlayRoute<void>(
            id: 'sheet',
            priority: -999,
            builder: content,
          ),
        ),
      );
      nav.add(
        PushOverlayEvent(DebugOverlayRoute(id: 'debug', builder: content)),
      );
      expect(await mediator.handleSystemBack(), isFalse);
      nav.add(const PopOverlayEvent(id: 'debug'));
      expect(await mediator.handleSystemBack(), isTrue);
      await expectLater(dialog.future, completion(isNull));
      expect(nav.state.value.topVisible?.id, 'sheet');
    },
  );
}
