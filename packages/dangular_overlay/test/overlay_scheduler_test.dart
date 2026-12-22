import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:flutter_test/flutter_test.dart';

import 'router_overlay_mediator_test.dart' show TestAppRoute, content;

DialogOverlayRoute<void> app(String id, {int priority = 0}) =>
    DialogOverlayRoute<void>(
      key: ValueIdentityKey<String>(id),
      builder: content,
      priority: priority,
    );

Future<void> flush() async {
  // Each completion can skip another dead target in a subsequent microtask.
  for (var i = 0; i < 10; i++) {
    await Future<void>.value();
  }
}

void main() {
  test(
    'V-T-NV-OVL-002 single active, ascending pending priority and FIFO ties',
    () async {
      final queue = PriorityOverlayScheduler();
      addTearDown(queue.dispose);
      final active = AppOverlaySchedulerRoute(app('active', priority: 99));
      final low = AppOverlaySchedulerRoute(app('low', priority: 7));
      final first = AppOverlaySchedulerRoute(app('first', priority: -1));
      final second = AppOverlaySchedulerRoute(app('second'), priority: -1);
      for (final r in [active, low, first, second]) {
        queue.enqueue(r);
      }
      expect(queue.state.value.active, active);
      expect(queue.state.value.pendingCount, 3);
      for (final r in [first, second, low]) {
        queue.notifyActiveDismissed();
        expect(queue.state.value.active, r);
      }
      queue.notifyActiveDismissed();
      expect(queue.state.value.active, isNull);
      expect(queue.state.value.pendingCount, 0);
      queue.notifyActiveDismissed();
      expect(queue.state.value.active, isNull);
    },
  );

  test(
    'V-T-NV-OVL-002 clear settles dropped futures; dispose detaches listeners',
    () async {
      final queue = PriorityOverlayScheduler();
      var changes = 0;
      final unsubscribe = queue.state.listen((_) => changes++);
      queue.enqueue(AppOverlaySchedulerRoute(app('active')));
      final pending = app('pending');
      queue.enqueue(AppOverlaySchedulerRoute(pending));
      queue.clear();
      await expectLater(pending.future, completion(isNull));
      expect(queue.state.value.active, isNull);
      expect(queue.state.value.pendingCount, 0);
      unsubscribe();
      final before = changes;
      queue.dispose();
      queue.dispose();
      final ignored = app('ignored');
      queue.enqueue(AppOverlaySchedulerRoute(ignored));
      await expectLater(ignored.future, completion(isNull));
      expect(changes, before);
    },
  );

  test('V-T-NV-OVL-002 mediator sequences app and page, skips dead and '
      'unregistered targets', () async {
    final router = RouterStateMachine(initialRoutes: [TestAppRoute('root')]);
    final nav = OverlayNavigatorStateMachine();
    final page = PageOverlayStateMachine();
    final dead = PageOverlayStateMachine();
    final unregistered = PageOverlayStateMachine();
    await router.init();
    await nav.init();
    await page.init();
    await dead.init();
    await unregistered.init();
    await dead.dispose();
    final queue = PriorityOverlayScheduler();
    final mediator = RouterOverlayMediator(
      router: router,
      overlayNavigator: nav,
      scheduler: queue,
    );
    mediator.registerPageTarget(page);
    mediator.registerPageTarget(dead);
    mediator.initialize();
    addTearDown(router.dispose);
    addTearDown(nav.dispose);
    addTearDown(page.dispose);
    addTearDown(unregistered.dispose);
    addTearDown(queue.dispose);
    addTearDown(mediator.dispose);
    final first = app('first');
    final last = app('last');
    final local = PageOverlayRoute<String>(
      key: const ValueIdentityKey<String>('local'),
      builder: content,
    );
    final deadRoute = PageOverlayRoute<void>(
      key: const ValueIdentityKey<String>('dead'),
      builder: content,
    );
    final missingRoute = PageOverlayRoute<void>(
      key: const ValueIdentityKey<String>('missing'),
      builder: content,
    );
    queue.enqueue(AppOverlaySchedulerRoute(first));
    queue.enqueue(AppOverlaySchedulerRoute(last, priority: 5));
    queue.enqueue(
      PageOverlaySchedulerRoute(target: page, route: local, priority: 0),
    );
    queue.enqueue(
      PageOverlaySchedulerRoute(target: dead, route: deadRoute, priority: -2),
    );
    queue.enqueue(
      PageOverlaySchedulerRoute(
        target: unregistered,
        route: missingRoute,
        priority: -1,
      ),
    );
    expect(nav.state.value.stack, [first]);
    expect(page.state.value.stack, isEmpty);
    nav.add(PopOverlayEvent(key: first.key));
    await flush();
    await expectLater(deadRoute.future, completion(isNull));
    await expectLater(missingRoute.future, completion(isNull));
    expect(nav.state.value.stack, isEmpty);
    expect(page.state.value.stack, [local]);
    page.popPageOverlay(local.key, 'done');
    await flush();
    expect(await local.future, 'done');
    expect(page.state.value.stack, isEmpty);
    expect(nav.state.value.stack, [last]);
    nav.add(PopOverlayEvent(key: last.key));
    await flush();
    expect(queue.state.value.active, isNull);
  });

  test('V-T-NV-OVL-002 existing active dispatches on initialize; stale '
      'completion cannot advance new queue', () async {
    final router = RouterStateMachine(initialRoutes: [TestAppRoute('root')]);
    final nav = OverlayNavigatorStateMachine();
    await router.init();
    await nav.init();
    addTearDown(router.dispose);
    addTearDown(nav.dispose);
    final queue = PriorityOverlayScheduler();
    addTearDown(queue.dispose);
    final old = app('old');
    queue.enqueue(AppOverlaySchedulerRoute(old));
    final mediator = RouterOverlayMediator(
      router: router,
      overlayNavigator: nav,
      scheduler: queue,
    )..initialize();
    addTearDown(mediator.dispose);
    expect(nav.state.value.stack, [old]);
    queue.clear();
    expect(nav.state.value.stack, isEmpty);
    await expectLater(old.future, completion(isNull));
    final current = AppOverlaySchedulerRoute(app('current'));
    queue.enqueue(current);
    queue.enqueue(AppOverlaySchedulerRoute(app('pending')));
    nav.add(PopOverlayEvent(key: old.key));
    await flush();
    expect(queue.state.value.active, current);
    expect(queue.state.value.pendingCount, 1);
    mediator.dispose();
    expect(queue.state.value.pendingCount, 0);
    nav.add(const PopOverlayEvent(key: ValueIdentityKey<String>('current')));
    await flush();
    expect(nav.state.value.stack, isEmpty);
  });

  test(
    'V-T-NV-OVL-002 unregister active page clears it and advances scheduler',
    () async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('root')]);
      final nav = OverlayNavigatorStateMachine();
      final page = PageOverlayStateMachine();
      await router.init();
      await nav.init();
      await page.init();
      final queue = PriorityOverlayScheduler();
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
        scheduler: queue,
      )..initialize();
      addTearDown(router.dispose);
      addTearDown(nav.dispose);
      addTearDown(page.dispose);
      addTearDown(queue.dispose);
      addTearDown(mediator.dispose);
      mediator.registerPageTarget(page);
      final local = PageOverlayRoute<void>(
        key: const ValueIdentityKey<String>('local'),
        builder: content,
      );
      queue.enqueue(PageOverlaySchedulerRoute(target: page, route: local));
      queue.enqueue(AppOverlaySchedulerRoute(app('next')));
      mediator.unregisterPageTarget(page);
      await flush();
      await expectLater(local.future, completion(isNull));
      expect(
        nav.state.value.stack.single.key,
        const ValueIdentityKey<String>('next'),
      );
    },
  );
}
