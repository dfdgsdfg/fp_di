import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

IdentityKey _k(String value) => ValueIdentityKey<String>(value);

class TestAppRoute extends NavigationRoute {
  TestAppRoute(this.name, {CanonicalPath<Object?>? path})
    : path = path ?? (PatternPath.root / name).toCanonical();
  final String name;
  @override
  IdentityKey get key => ValueIdentityKey<String>(name);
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
            key: _k('filtered'),
            builder: content,
            allowedRoutes: {next.patternPath},
          ),
        ),
      );
      expect(nav.state.value.visibleStack, isEmpty);
      final local = PageOverlayRoute<int>(key: _k('local'), builder: content);
      page.pushPageOverlay(local);
      await router.pushRoute(next);
      expect(nav.state.value.visibleStack.single.key, _k('filtered'));
      expect(page.state.value.stack, isEmpty);
      await expectLater(local.future, completion(isNull));
      mediator.dispose();
      mediator.dispose();
      expect(router.onSystemBack, isNull);
      await router.pop();
      expect(nav.state.value.currentPatternPath, next.patternPath);
      final queued = DialogOverlayRoute<void>(
        key: _k('detached'),
        builder: content,
      );
      scheduler.enqueue(AppOverlaySchedulerRoute(queued));
      expect(
        nav.state.value.stack.any((r) => r.key == _k('detached')),
        isFalse,
      );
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
      final delegate = NavigationRouterDelegate(router: router);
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
                  key: _k('modal'),
                  builder: content,
                  isDismissible: dismissible,
                )
              : DialogOverlayRoute<void>(
                  key: _k('modal'),
                  builder: content,
                  barrierDismissible: dismissible,
                );
          nav.add(PushOverlayEvent(route));
          expect(await delegate.popRoute(), isTrue);
          expect(router.currentState.length, 2);
          expect(nav.state.value.stack.isEmpty, dismissible);
          nav.add(
            const PopOverlayEvent(key: ValueIdentityKey<String>('modal')),
          );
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
      final delegate = NavigationRouterDelegate(router: router);
      addTearDown(delegate.dispose);
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
      )..initialize();
      addTearDown(mediator.dispose);
      expect(await mediator.handleSystemBack(), isFalse);
      expect(await delegate.popRoute(), isFalse);
      await router.pushRoute(TestAppRoute('next'));
      nav.add(
        PushOverlayEvent(
          PersistentOverlayRoute(key: _k('chrome'), builder: content),
        ),
      );
      expect(await mediator.handleSystemBack(), isFalse);
      expect(await delegate.popRoute(), isTrue);
      expect(router.currentState.length, 1);
      expect(nav.state.value.stack.single.key, _k('chrome'));
      nav.add(const PopOverlayEvent(key: ValueIdentityKey<String>('chrome')));
      nav.add(
        PushOverlayEvent(
          DialogOverlayRoute<void>(
            key: _k('invisible'),
            builder: content,
            allowedRoutes: {},
          ),
        ),
      );
      expect(await mediator.handleSystemBack(), isFalse);
    },
  );

  testWidgets(
    'V-T-NV-OVL-003 highest modal lane wins and custom barrier OverlayRoute '
    'handles system back through OverlayRoute contract',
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
        key: _k('dialog'),
        priority: 999,
        builder: content,
      );
      final custom = _CustomModalOverlayRoute(
        key: _k('custom-top'),
        priority: -1,
        builder: content,
        userDismissResult: 'custom-back',
      );
      nav.add(PushOverlayEvent(dialog));
      nav.add(
        PushOverlayEvent(
          BottomSheetOverlayRoute<void>(
            key: _k('sheet'),
            priority: -999,
            builder: content,
          ),
        ),
      );
      nav.add(PushOverlayEvent(custom));
      expect(await mediator.handleSystemBack(), isTrue);
      expect(await custom.future, 'custom-back');
      expect(await mediator.handleSystemBack(), isTrue);
      await expectLater(dialog.future, completion(isNull));
      expect(nav.state.value.topVisible?.key, _k('sheet'));
    },
  );

  testWidgets(
    'V-T-NV-OVL-003 non-barrier floating overlay above modal does not bypass '
    'modal system back',
    (tester) async {
      final router = RouterStateMachine(
        initialRoutes: [TestAppRoute('root'), TestAppRoute('detail')],
      );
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

      final modal = DialogOverlayRoute<String>(
        key: _k('under-fab-modal'),
        priority: 0,
        builder: content,
        userDismissResult: 'modal-dismissed',
      );
      final floatingFab = _FloatingNonBarrierOverlayRoute(
        key: _k('floating-fab'),
        priority: -100,
        builder: content,
      );
      await nav.push(modal);
      await nav.push(floatingFab);
      expect(nav.currentState.topVisible, same(floatingFab));

      // System back must target the topmost barrier modal beneath the FAB,
      // never popping the router while the modal is open.
      expect(await mediator.handleSystemBack(), isTrue);
      expect(await modal.future, 'modal-dismissed');
      expect(router.currentState.length, 2);
      expect(floatingFab.isDismissed, isFalse);

      // Once no barrier modal remains, back falls through to the router.
      expect(await mediator.handleSystemBack(), isFalse);
    },
  );
}

final class _FloatingNonBarrierOverlayRoute extends OverlayRoute<void> {
  _FloatingNonBarrierOverlayRoute({
    required this.key,
    required this.builder,
    this.priority = -100,
  });

  @override
  final IdentityKey key;

  @override
  final WidgetBuilder builder;

  @override
  final int priority;

  @override
  OverlayLayer get layer => OverlayLayer.dialog;

  @override
  bool get isPinned => true;

  @override
  bool get hasBarrier => false;
}

final class _CustomModalOverlayRoute extends OverlayRoute<String> {
  _CustomModalOverlayRoute({
    required this.key,
    required this.builder,
    this.priority = 0,
    this.userDismissResult,
  });

  @override
  final IdentityKey key;

  @override
  final WidgetBuilder builder;

  @override
  final int priority;

  @override
  final String? userDismissResult;

  @override
  OverlayLayer get layer => OverlayLayer.dialog;

  @override
  bool get hasBarrier => true;

  @override
  bool get isUserDismissible => true;
}
