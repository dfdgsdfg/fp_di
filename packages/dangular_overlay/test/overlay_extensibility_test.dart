import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

import 'router_overlay_mediator_test.dart' show TestAppRoute;

class CustomOverlayEvent extends OverlayNavigatorEvent {
  const CustomOverlayEvent(this.route);
  final OverlayRoute<dynamic> route;
}

class CustomPageOverlayEvent extends PageOverlayEvent {
  const CustomPageOverlayEvent(this.route);
  final PageOverlayRoute<dynamic> route;
}

class CustomOverlayCommand
    extends Command<OverlayNavigatorState, CustomOverlayEvent> {
  @override
  Type get eventType => CustomOverlayEvent;
  @override
  void execute(CommandContext<OverlayNavigatorState, CustomOverlayEvent> c) =>
      c.emit(OverlayNavigatorState(stack: [c.event.route]));
}

class CustomPageCommand
    extends Command<PageOverlayState, CustomPageOverlayEvent> {
  @override
  Type get eventType => CustomPageOverlayEvent;
  @override
  void execute(CommandContext<PageOverlayState, CustomPageOverlayEvent> c) =>
      c.emit(PageOverlayState(stack: [c.event.route]));
}

class OverridePush extends Command<OverlayNavigatorState, PushOverlayEvent> {
  @override
  Type get eventType => PushOverlayEvent;
  @override
  void execute(CommandContext<OverlayNavigatorState, PushOverlayEvent> c) =>
      c.event.route.onDismiss(null);
}

class OverridePagePush extends Command<PageOverlayState, PushPageOverlayEvent> {
  @override
  Type get eventType => PushPageOverlayEvent;
  @override
  void execute(CommandContext<PageOverlayState, PushPageOverlayEvent> c) =>
      c.event.route.onDismiss(null);
}

class ExtendedNavigator extends OverlayNavigatorStateMachine {
  ExtendedNavigator({super.extraCommands});
}

class ExtendedPageOverlay extends PageOverlayStateMachine {
  ExtendedPageOverlay({super.extraCommands});
}

final class _PopOnlyOverlayObserver extends OverlayNavigatorObserver {
  final popped = <IdentityKey>[];

  @override
  void didPop(OverlayRoute<dynamic> route, Object? result) {
    popped.add(route.key);
  }
}

class FakeOverlayNavigator implements OverlayNavigator {
  final _emitter = SeededStateEmitter<OverlayNavigatorState>(
    initialState: OverlayNavigatorState(),
  );
  @override
  StateSource<OverlayNavigatorState> get state => _emitter;
  @override
  OverlayNavigatorState get currentState => _emitter.value;
  @override
  bool get isDisposed => false;
  @override
  void add(OverlayNavigatorEvent event) {
    switch (event) {
      case PushOverlayEvent(:final route):
        _emitter.emit(
          OverlayNavigatorState(
            stack: [...currentState.stack, route],
            currentPatternPath: currentState.currentPatternPath,
          ),
        );
      case PopOverlayEvent(:final key, :final result):
        for (final route in currentState.stack.where((r) => r.key == key)) {
          route.dismissDynamic(result);
        }
        _emitter.emit(
          OverlayNavigatorState(
            stack: currentState.stack.where((r) => r.key != key).toList(),
            currentPatternPath: currentState.currentPatternPath,
          ),
        );
      case PopOverlayByPrefixEvent(
        :final prefix,
        :final includePinned,
        :final includePersistent,
      ):
        bool preserve(OverlayRoute<dynamic> r) =>
            !r.key.hasPrefix(prefix) ||
            (r.layer == OverlayLayer.persistent
                ? !includePersistent
                : r.isPinned && !includePinned);
        for (final route in currentState.stack.where((r) => !preserve(r))) {
          route.onDismiss(null);
        }
        _emitter.emit(
          OverlayNavigatorState(
            stack: currentState.stack.where(preserve).toList(),
            currentPatternPath: currentState.currentPatternPath,
          ),
        );
      case SetStackOverlayEvent(
        :final routes,
        :final preservePinned,
        :final preservePersistent,
      ):
        bool preserve(OverlayRoute<dynamic> r) =>
            r.layer == OverlayLayer.persistent
            ? preservePersistent
            : r.isPinned && preservePinned;
        final incomingKeys = routes.map((r) => r.key).toSet();
        for (final route in currentState.stack) {
          if (!preserve(route) || incomingKeys.contains(route.key)) {
            if (!routes.any((r) => identical(r, route))) {
              route.onDismiss(null);
            }
          }
        }
        final kept = currentState.stack
            .where((r) => preserve(r) && !incomingKeys.contains(r.key))
            .toList();
        _emitter.emit(
          OverlayNavigatorState(
            stack: [...kept, ...routes],
            currentPatternPath: currentState.currentPatternPath,
          ),
        );
      case RouteChangedOverlayEvent(:final patternPath):
        _emitter.emit(
          OverlayNavigatorState(
            stack: currentState.stack,
            currentPatternPath: patternPath,
          ),
        );
      default:
        throw UnsupportedError('$event');
    }
  }

  @override
  Future<void> addCompletable(OverlayNavigatorEvent event) async => add(event);
  @override
  Future<void> push(OverlayRoute<dynamic> route) =>
      addCompletable(PushOverlayEvent(route));
  @override
  Future<void> pop(IdentityKey key, [Object? result]) =>
      addCompletable(PopOverlayEvent(key: key, result: result));
  @override
  Future<void> popByPrefix(
    IdentityKey prefix, {
    bool includePinned = false,
    bool includePersistent = false,
  }) => addCompletable(
    PopOverlayByPrefixEvent(
      prefix: prefix,
      includePinned: includePinned,
      includePersistent: includePersistent,
    ),
  );
  @override
  Future<void> popAll({
    bool includePinned = false,
    bool includePersistent = false,
  }) async {
    for (final route in currentState.stack.toList()) {
      if (route.layer == OverlayLayer.persistent
          ? includePersistent
          : !route.isPinned || includePinned) {
        await pop(route.key);
      }
    }
  }

  @override
  Future<void> setStack(
    List<OverlayRoute<dynamic>> routes, {
    bool preservePinned = true,
    bool preservePersistent = true,
  }) => addCompletable(
    SetStackOverlayEvent(
      routes,
      preservePinned: preservePinned,
      preservePersistent: preservePersistent,
    ),
  );

  @override
  Future<void> setCurrentPatternPath(PatternPath<Object?>? patternPath) =>
      addCompletable(RouteChangedOverlayEvent(patternPath));
  void close() => _emitter.close();
}

class CustomOverlayScheduler implements OverlayScheduler {
  final _emitter = SeededStateEmitter<OverlaySchedulerState>(
    initialState: const OverlaySchedulerState(),
  );
  int dismissals = 0;
  int clears = 0;
  @override
  bool isDisposed = false;
  @override
  StateSource<OverlaySchedulerState> get state => _emitter;
  @override
  OverlaySchedulerState get currentState => _emitter.value;
  @override
  void enqueue(OverlaySchedulerRoute route) =>
      _emitter.emit(OverlaySchedulerState(active: route));
  @override
  bool cancel(OverlaySchedulerRoute entry) => false;
  @override
  void notifyActiveDismissed() {
    dismissals++;
    _emitter.emit(const OverlaySchedulerState());
  }

  @override
  void removeWhere(
    bool Function(OverlaySchedulerRoute entry) predicate, {
    bool includeActive = false,
  }) {
    final active = currentState.active;
    if (includeActive && active != null && predicate(active)) {
      _emitter.emit(const OverlaySchedulerState());
      active.route.onDismiss(null);
    }
  }

  @override
  void clear() {
    clears++;
    final active = currentState.active;
    _emitter.emit(const OverlaySchedulerState());
    active?.route.onDismiss(null);
  }

  @override
  void dispose() {
    clear();
    isDisposed = true;
    _emitter.close();
  }
}

Widget content(BuildContext context) => const Text('custom overlay');

void main() {
  test('V-T-NV-OVL-005 plain subclasses handle custom events', () async {
    final nav = ExtendedNavigator(extraCommands: [CustomOverlayCommand()]);
    final page = ExtendedPageOverlay(extraCommands: [CustomPageCommand()]);
    await nav.init();
    await page.init();
    addTearDown(nav.dispose);
    addTearDown(page.dispose);
    final route = DialogOverlayRoute<int>(
      key: const ValueIdentityKey<String>('custom'),
      builder: content,
    );
    final local = PageOverlayRoute<int>(
      key: const ValueIdentityKey<String>('local'),
      builder: content,
    );
    await nav.addCompletable(CustomOverlayEvent(route));
    await page.addCompletable(CustomPageOverlayEvent(local));
    expect(nav.currentState.stack, [route]);
    expect(page.state.value.stack, [local]);
    await nav.pop(route.key, 42);
    page.popPageOverlay(local.key, 7);
    await expectLater(route.future, completion(42));
    await expectLater(local.future, completion(7));
  });

  test('extraCommands override built-in handlers without duplicates', () async {
    final nav = OverlayNavigatorStateMachine(extraCommands: [OverridePush()]);
    final page = PageOverlayStateMachine(extraCommands: [OverridePagePush()]);
    await nav.init();
    await page.init();
    addTearDown(nav.dispose);
    addTearDown(page.dispose);
    final route = DialogOverlayRoute<void>(
      key: const ValueIdentityKey<String>('override'),
      builder: content,
    );
    final local = PageOverlayRoute<void>(
      key: const ValueIdentityKey<String>('override'),
      builder: content,
    );
    await nav.push(route);
    await page.addCompletable(PushPageOverlayEvent(local));
    expect(nav.currentState.stack, isEmpty);
    expect(page.state.value.stack, isEmpty);
    await expectLater(route.future, completion(isNull));
    await expectLater(local.future, completion(isNull));
  });

  test(
    'navigator convenience methods preserve defaults and typed results',
    () async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      addTearDown(nav.dispose);
      final path = PatternPath.root / 'page';
      await nav.setCurrentPatternPath(path);
      expect(nav.currentState.currentPatternPath, path);
      final persistent = PersistentOverlayRoute(
        key: const ValueIdentityKey<String>('persistent'),
        builder: content,
      );
      final modal = DialogOverlayRoute<int>(
        key: const ValueIdentityKey<String>('modal'),
        builder: content,
      );
      await nav.push(persistent);
      await nav.push(modal);
      await nav.popAll();
      expect(nav.currentState.stack, [persistent]);
      await expectLater(modal.future, completion(isNull));
      await nav.popAll(includePinned: true, includePersistent: true);
      expect(nav.currentState.stack, isEmpty);
      await expectLater(persistent.future, completion(isNull));
    },
  );

  test(
    'OverlayNavigatorObserver supports selective override via extends',
    () async {
      final observer = _PopOnlyOverlayObserver();
      final nav = OverlayNavigatorStateMachine(observers: [observer]);
      await nav.init();
      addTearDown(nav.dispose);

      final route = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('selective-obs'),
        builder: content,
      );
      await nav.push(route);
      await nav.pop(route.key);
      expect(observer.popped, [
        const ValueIdentityKey<String>('selective-obs'),
      ]);
    },
  );

  test('PriorityOverlayScheduler exposes state and disposal', () {
    for (final scheduler in [PriorityOverlayScheduler()]) {
      expect(scheduler, isA<PriorityOverlayScheduler>());
      expect(scheduler.isDisposed, isFalse);
      final route = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('scheduled'),
        builder: content,
      );
      scheduler.enqueue(AppOverlaySchedulerRoute(route));
      expect(scheduler.currentState.active?.route, route);
      scheduler.dispose();
      expect(scheduler.isDisposed, isTrue);
      expect(scheduler.currentState.active, isNull);
    }
  });

  testWidgets('V-T-NV-OVL-005 custom interfaces render, sync and dismiss', (
    tester,
  ) async {
    final root = TestAppRoute('root');
    final router = RouterStateMachine(initialRoutes: [root]);
    await router.init();
    addTearDown(router.dispose);
    final nav = FakeOverlayNavigator();
    final scheduler = CustomOverlayScheduler();
    addTearDown(nav.close);
    addTearDown(scheduler.dispose);
    final mediator = RouterOverlayMediator(
      router: router,
      overlayNavigator: nav,
      scheduler: scheduler,
    )..initialize();
    expect(mediator, isA<OverlayMediator>());
    addTearDown(mediator.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: OverlayHostView(overlayNavigator: nav, child: const SizedBox()),
      ),
    );
    expect(nav.currentState.currentPatternPath, root.patternPath);
    final route = DialogOverlayRoute<int>(
      key: const ValueIdentityKey<String>('custom'),
      builder: (context) => GestureDetector(
        onTap: () => OverlayRouteNavigator.of<int>(context).pop(42),
        child: const Text('custom overlay'),
      ),
    );
    scheduler.enqueue(AppOverlaySchedulerRoute(route));
    await tester.pump();
    expect(find.text('custom overlay'), findsOneWidget);
    await tester.tap(find.text('custom overlay'));
    await tester.pump();
    await expectLater(route.future, completion(42));
    expect(scheduler.dismissals, 1);
    expect(find.text('custom overlay'), findsNothing);
    final next = TestAppRoute('next');
    await router.pushRoute(next);
    expect(nav.currentState.currentPatternPath, next.patternPath);
    scheduler.enqueue(
      AppOverlaySchedulerRoute(
        DialogOverlayRoute<void>(
          key: const ValueIdentityKey<String>('back'),
          builder: content,
        ),
      ),
    );
    expect(await mediator.handleSystemBack(), isTrue);
    await tester.pump();
    expect(nav.currentState.stack, isEmpty);
    mediator.dispose();
    expect(router.onSystemBack, isNull);
    expect(scheduler.clears, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
