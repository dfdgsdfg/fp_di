import 'dart:async';

import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart'
    show CoordinationTemporalObserver;
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

import '../support/test_routes.dart' show TestAppRoute;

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

  group('SM OOP contracts, shared CommandLane, and observer capability', () {
    test('OverlayNavigatorStateMachine serializes async extraCommands with '
        'built-in events on shared commandLane without interleaving', () async {
      final gate = Completer<void>();
      final log = <String>[];
      final nav = OverlayNavigatorStateMachine(
        extraCommands: [_AsyncSequentialOverlayCommand(gate, log)],
      );
      await nav.init();
      addTearDown(nav.dispose);

      final refreshed = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('refreshed'),
        builder: content,
      );
      final followUp = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('follow-up'),
        builder: content,
      );
      final targetPath = PatternPath.root.literal('home');

      final asyncFuture = nav.addCompletable(
        _AsyncRefreshOverlayEvent(refreshed),
      );
      final pushFuture = nav.push(followUp);
      final routeChangeFuture = nav.setCurrentPatternPath(targetPath);

      await Future<void>.delayed(Duration.zero);
      expect(log, ['refresh:start']);
      expect(nav.currentState.stack, isEmpty);
      expect(nav.currentState.currentPatternPath, isNull);

      gate.complete();
      await Future.wait([asyncFuture, pushFuture, routeChangeFuture]);

      expect(log, ['refresh:start', 'refresh:end']);
      expect(nav.currentState.stack, [refreshed, followUp]);
      expect(nav.currentState.currentPatternPath, targetPath);
    });

    test('queued PushOverlayEvent and SetStackOverlayEvent settle route '
        'futures on dispose and on parentCancelToken cancellation', () async {
      // 1) Disposal while queued on commandLane
      final disposeGate = Completer<void>();
      final nav1 = OverlayNavigatorStateMachine(
        extraCommands: [
          _AsyncSequentialOverlayCommand(disposeGate, <String>[]),
        ],
      );
      await nav1.init();

      final held = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('held'),
        builder: content,
      );
      final queuedPush = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('queued-push'),
        builder: content,
      );
      final queuedSet = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('queued-set'),
        builder: content,
      );

      final f0 = nav1.addCompletable(_AsyncRefreshOverlayEvent(held));
      final f1 = nav1.push(queuedPush);
      final f2 = nav1.setStack([queuedSet]);
      await Future<void>.delayed(Duration.zero);

      await nav1.dispose();
      await Future.wait([f0, f1, f2]);
      expect(queuedPush.isDismissed, isTrue);
      expect(queuedSet.isDismissed, isTrue);
      await expectLater(queuedPush.future, completion(isNull));
      await expectLater(queuedSet.future, completion(isNull));
      disposeGate.complete();

      // 2) parentCancelToken cancellation without dispose
      final parentCancel = CancelSource();
      addTearDown(parentCancel.dispose);
      final cancelGate = Completer<void>();
      final nav2 = OverlayNavigatorStateMachine(
        parentCancelToken: parentCancel.token,
        extraCommands: [_AsyncSequentialOverlayCommand(cancelGate, <String>[])],
      );
      await nav2.init();
      addTearDown(nav2.dispose);

      final queuedCancel = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('queued-cancel'),
        builder: content,
      );
      final postCancel = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('post-cancel'),
        builder: content,
      );

      final c0 = nav2.addCompletable(_AsyncRefreshOverlayEvent(held));
      final c1 = nav2.push(queuedCancel);
      await Future<void>.delayed(Duration.zero);

      parentCancel.cancel(const ExternalCancelReason('logout'));
      await Future.wait([c0, c1]);
      await expectLater(queuedCancel.future, completion(isNull));

      // Post-cancel dispatch must also settle cleanly without hanging.
      await nav2.push(postCancel);
      await expectLater(postCancel.future, completion(isNull));
      cancelGate.complete();
    });

    test(
      'subclass OOP overrides via on/onPlan, applyDefaultOverlayEvent, '
      'OverlayObserverNotifier capability, and SM constructor parity',
      () async {
        final navObs = _RecordingOverlayObserver();
        final smObs = _RecordingSmObserver();
        final emitter = SeededStateEmitter<OverlayNavigatorState>(
          initialState: OverlayNavigatorState(),
        );
        addTearDown(emitter.close);

        final nav = _OopOverlayNavigator(
          observers: [navObs],
          stateMachineObservers: [smObs],
          stateEmitter: emitter,
        );
        await nav.init();
        addTearDown(nav.dispose);

        expect(nav.capability<OverlayNavigator>(), same(nav));
        expect(nav.capability<OverlayObserverNotifier>(), isNotNull);

        final r1 = DialogOverlayRoute<String>(
          key: const ValueIdentityKey<String>('r1'),
          builder: content,
        );
        final r2 = DialogOverlayRoute<String>(
          key: const ValueIdentityKey<String>('r2'),
          builder: content,
        );

        // Overridden PushOverlayEvent delegates to applyDefaultOverlayEvent
        await nav.push(r1);
        expect(nav.interceptedPushes, [r1.key]);
        expect(navObs.events, ['push:r1']);
        expect(smObs.events, contains(PushOverlayEvent));

        // Standalone extraCommand notifies observers via capability
        await nav.addCompletable(_NotifyCustomPushEvent(r2));
        expect(nav.currentState.stack, [r1, r2]);
        expect(navObs.events, ['push:r1', 'push:r2']);

        // Re-entrant onPlan child dispatch shares commandLane cleanly.
        final r3 = DialogOverlayRoute<String>(
          key: const ValueIdentityKey<String>('r3'),
          builder: content,
        );
        await nav.addCompletable(_PlanPushOverlayEvent(r3));
        expect(nav.currentState.stack, [r1, r2, r3]);
        expect(navObs.events, ['push:r1', 'push:r2', 'push:r3']);

        // DelegatableEvent wrapping a non-OverlayNavigatorEvent must NOT be
        // misclassified as dropped after executing.
        final r4 = DialogOverlayRoute<String>(
          key: const ValueIdentityKey<String>('r4'),
          builder: content,
        );
        await nav.addCompletable(
          _DelegatedForeignOverlayEvent(_ForeignPayload(r4)),
        );
        expect(nav.currentState.stack, [r1, r2, r3, r4]);
        expect(r4.isDismissed, isFalse);

        // Custom onUnstartedEventSettled hook runs when machine is disposed.
        await nav.dispose();
        final droppedCustom = DialogOverlayRoute<void>(
          key: const ValueIdentityKey<String>('dropped-custom'),
          builder: content,
        );
        nav.add(_NotifyCustomPushEvent(droppedCustom));
        await expectLater(droppedCustom.future, completion(isNull));
        expect(nav.unstartedReasons, [UnstartedEventReason.inactive]);
      },
    );

    test(
      'PageOverlayStateMachine supports shared commandLane, subclass '
      'overrides, applyDefaultPageOverlayEvent, and cancel settlement',
      () async {
        final gate = Completer<void>();
        final parentCancel = CancelSource();
        addTearDown(parentCancel.dispose);
        final smObs = _RecordingSmObserver();
        final emitter = SeededStateEmitter<PageOverlayState>(
          initialState: PageOverlayState(),
        );
        addTearDown(emitter.close);

        final page = _OopPageOverlayMachine(
          gate: gate,
          observers: [smObs],
          parentCancelToken: parentCancel.token,
          stateEmitter: emitter,
        );
        await page.init();
        addTearDown(page.dispose);

        expect(page.capability<PageOverlayTarget>(), same(page));

        final r1 = PageOverlayRoute<void>(
          key: const ValueIdentityKey<String>('p1'),
          builder: content,
        );
        final r2 = PageOverlayRoute<void>(
          key: const ValueIdentityKey<String>('p2'),
          builder: content,
        );

        final gatedFuture = page.addCompletable(_AsyncPageOverlayEvent(r1));
        final queuedFuture = page.addCompletable(PushPageOverlayEvent(r2));
        await Future<void>.delayed(Duration.zero);
        expect(page.state.value.stack, isEmpty);

        gate.complete();
        await Future.wait([gatedFuture, queuedFuture]);
        expect(page.state.value.stack, [r1, r2]);
        expect(page.interceptedPushes, [r2.key]);
        expect(smObs.events, contains(PushPageOverlayEvent));

        // Cancel parent token -> isAlive becomes false & new pushes settle
        parentCancel.cancel(const ExternalCancelReason('page-closed'));
        expect(page.isAlive, isFalse);
        final r3 = PageOverlayRoute<void>(
          key: const ValueIdentityKey<String>('p3'),
          builder: content,
        );
        page.pushPageOverlay(r3);
        await expectLater(r3.future, completion(isNull));
      },
    );

    test(
      'CommandPlan.dispatch dropped/cancelled settles overlay route future',
      () async {
        final gate = Completer<void>();
        final nav = _PlanDropOverlayNavigator(gate);
        await nav.init();
        addTearDown(nav.dispose);

        final held = DialogOverlayRoute<void>(
          key: const ValueIdentityKey<String>('held'),
          builder: content,
        );
        final planRoute = DialogOverlayRoute<void>(
          key: const ValueIdentityKey<String>('plan-route'),
          builder: content,
        );
        final holdFuture = nav.addCompletable(_HoldOverlayEvent(held));
        final planCancel = CancelSource();
        addTearDown(planCancel.dispose);
        final planFuture = nav.runPlan(
          CommandPlan.dispatch(PushOverlayEvent(planRoute)),
          cancelToken: planCancel.token,
        );
        await Future<void>.delayed(Duration.zero);
        planCancel.cancel(const ExternalCancelReason('plan-cancelled'));

        expect(await planFuture, PlanOutcome.cancelled);
        expect(planRoute.isDismissed, isTrue);
        gate.complete();
        await holdFuture;
      },
    );

    test(
      'onPlan<PushOverlayEvent> override does not falsely dismiss active route',
      () async {
        final nav = _PlanOverrideOverlayNavigator();
        await nav.init();
        addTearDown(nav.dispose);

        final route = DialogOverlayRoute<void>(
          key: const ValueIdentityKey<String>('plan-override'),
          builder: content,
        );
        await nav.push(route);
        expect(nav.currentState.stack, [route]);
        expect(route.isDismissed, isFalse);
      },
    );

    test('re-entrant dispose inside CommandObserver.onCommandStart settles '
        'overlay route future', () async {
      late final OverlayNavigatorStateMachine nav;
      final obs = _DisposeOnPushStartObserver(() => nav);
      nav = OverlayNavigatorStateMachine(stateMachineObservers: [obs]);
      await nav.init();

      final route = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('dispose-on-start'),
        builder: content,
      );
      await nav.push(route);
      expect(route.isDismissed, isTrue);
      expect(nav.isDisposed, isTrue);
    });

    test('await nav.push after dispose or cancel observes isDismissed '
        'synchronously on return', () async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      await nav.dispose();

      final route = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('sync-dismissed'),
        builder: content,
      );
      await nav.push(route);
      expect(route.isDismissed, isTrue);
    });

    test('CoordinationTemporalObserver verifies event_conservation and lane '
        'exclusion across OverlayNavigatorStateMachine and '
        'PageOverlayStateMachine', () async {
      final violations = <Object>[];

      // 1) OverlayNavigatorStateMachine
      final navGate = Completer<void>();
      final nav = OverlayNavigatorStateMachine(
        extraCommands: [_AsyncSequentialOverlayCommand(navGate, <String>[])],
      );
      final navTemporal = CoordinationTemporalObserver.attach(
        nav,
        includeLiveness: true,
        onTemporalViolation: (v, _) => violations.add(v),
      );
      await nav.init();
      final r1 = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('t-r1'),
        builder: content,
      );
      final r2 = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('t-r2'),
        builder: content,
      );
      final r3 = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('t-r3'),
        builder: content,
      );
      final f0 = nav.addCompletable(_AsyncRefreshOverlayEvent(r1));
      final f1 = nav.push(r2);
      await Future<void>.delayed(Duration.zero);
      await nav.dispose();
      await Future.wait([f0, f1]);
      nav.add(PushOverlayEvent(r3));
      navGate.complete();
      navTemporal.dispose();
      expect(r2.isDismissed, isTrue);
      expect(r3.isDismissed, isTrue);

      // 2) PageOverlayStateMachine
      final pageGate = Completer<void>();
      final page = _OopPageOverlayMachine(gate: pageGate);
      final pageTemporal = CoordinationTemporalObserver.attach(
        page,
        includeLiveness: true,
        onTemporalViolation: (v, _) => violations.add(v),
      );
      await page.init();
      final p1 = PageOverlayRoute<void>(
        key: const ValueIdentityKey<String>('t-p1'),
        builder: content,
      );
      final p2 = PageOverlayRoute<void>(
        key: const ValueIdentityKey<String>('t-p2'),
        builder: content,
      );
      final pf0 = page.addCompletable(_AsyncPageOverlayEvent(p1));
      final pf1 = page.addCompletable(PushPageOverlayEvent(p2));
      await Future<void>.delayed(Duration.zero);
      await page.dispose();
      await Future.wait([pf0, pf1]);
      pageGate.complete();
      pageTemporal.dispose();
      expect(p2.isDismissed, isTrue);

      expect(violations, isEmpty);
    });

    test('CancelGuardedOverlayEvent, CancelGuardedPageOverlayEvent, and '
        'LaneQueueBehavior integrate with commandLane, '
        'onUnstartedEventSettled, and lane_queue_non_preemption', () async {
      final violations = <Object>[];

      // 1) OverlayNavigatorStateMachine: eventCancelToken + LaneQueueBehavior
      final gate = Completer<void>();
      final nav = _LaneBehaviorOverlayNavigator(gate);
      final navTemporal = CoordinationTemporalObserver.attach(
        nav,
        includeLiveness: true,
        onTemporalViolation: (v, _) => violations.add(v),
      );
      await nav.init();
      addTearDown(() async {
        if (!nav.isDisposed) await nav.dispose();
        navTemporal.dispose();
      });

      final proxy = OverlayNavigatorProxy(initialNavigator: nav);
      addTearDown(proxy.dispose);

      // Pre-cancelled event dropped immediately by OverlayNavigatorProxy.
      final preCancel = CancelSource()
        ..cancel(const ExternalCancelReason('pre-cancel'));
      addTearDown(preCancel.dispose);
      final preCancelledRoute = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('pre-cancelled'),
        builder: content,
      );
      await proxy.addCompletable(
        CancelGuardedOverlayEvent(
          PushOverlayEvent(preCancelledRoute),
          cancelToken: preCancel.token,
        ),
      );
      expect(preCancelledRoute.isDismissed, isTrue);
      expect(nav.currentState.stack, isEmpty);

      // Hold commandLane with an async command.
      final held = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('held-lane'),
        builder: content,
      );
      final heldFuture = nav.addCompletable(_HoldOverlayEvent(held));
      await Future<void>.delayed(Duration.zero);

      // Queue a nested CancelGuardedOverlayEvent and cancel while queued.
      final outerGuard = CancelSource();
      final innerGuard = CancelSource();
      addTearDown(outerGuard.dispose);
      addTearDown(innerGuard.dispose);
      final queuedCancelled = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('queued-cancel'),
        builder: content,
      );
      final queuedCancelFuture = nav.addCompletable(
        CancelGuardedOverlayEvent(
          CancelGuardedOverlayEvent(
            PushOverlayEvent(queuedCancelled),
            cancelToken: innerGuard.token,
          ),
          cancelToken: outerGuard.token,
        ),
      );
      innerGuard.cancel(const ExternalCancelReason('inner-cancel'));
      await queuedCancelFuture;
      expect(queuedCancelled.isDismissed, isTrue);

      // Queue PushOverlayEvent (r1), drop r2 via dropIfBusy, then replace r1
      // with r3 via replaceQueued without interrupting the active holder.
      final r1 = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('queued-r1'),
        builder: content,
      );
      final r2 = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('dropped-r2'),
        builder: content,
      );
      final r3 = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('latest-r3'),
        builder: content,
      );
      final f1 = nav.push(r1);
      nav.nextPushBehavior = LaneQueueBehavior.dropIfBusy;
      await nav.push(r2);
      expect(r2.isDismissed, isTrue);

      nav.nextPushBehavior = LaneQueueBehavior.replaceQueued;
      final f3 = nav.push(r3);
      nav.nextPushBehavior = LaneQueueBehavior.enqueue;

      await f1;
      expect(r1.isDismissed, isTrue);
      expect(nav.currentState.stack, isEmpty);

      gate.complete();
      await Future.wait([heldFuture, f3]);
      expect(nav.currentState.stack, [r3]);
      expect(r3.isDismissed, isFalse);
      expect(nav.unstartedReasons, [
        UnstartedEventReason.cancelled,
        UnstartedEventReason.policyDropped,
        UnstartedEventReason.policyDropped,
      ]);

      // 2) PageOverlayStateMachine: guarded cancel + replaceQueued.
      final pageGate = Completer<void>();
      final page = _LaneBehaviorPageOverlayMachine(pageGate);
      final pageTemporal = CoordinationTemporalObserver.attach(
        page,
        includeLiveness: true,
        onTemporalViolation: (v, _) => violations.add(v),
      );
      await page.init();
      addTearDown(() async {
        if (!page.isDisposed) await page.dispose();
        pageTemporal.dispose();
      });

      final pHeld = PageOverlayRoute<void>(
        key: const ValueIdentityKey<String>('p-held'),
        builder: content,
      );
      final pHeldFuture = page.addCompletable(_AsyncPageOverlayEvent(pHeld));
      await Future<void>.delayed(Duration.zero);

      final pGuard = CancelSource();
      addTearDown(pGuard.dispose);
      final pCancelled = PageOverlayRoute<void>(
        key: const ValueIdentityKey<String>('p-cancel'),
        builder: content,
      );
      final pCancelFuture = page.addCompletable(
        CancelGuardedPageOverlayEvent(
          PushPageOverlayEvent(pCancelled),
          cancelToken: pGuard.token,
        ),
      );
      pGuard.cancel(const ExternalCancelReason('page-nav-cancel'));
      await pCancelFuture;
      expect(pCancelled.isDismissed, isTrue);

      final pStale = PageOverlayRoute<void>(
        key: const ValueIdentityKey<String>('p-stale'),
        builder: content,
      );
      final pLatest = PageOverlayRoute<void>(
        key: const ValueIdentityKey<String>('p-latest'),
        builder: content,
      );
      final pStaleFuture = page.addCompletable(PushPageOverlayEvent(pStale));
      page.nextPushBehavior = LaneQueueBehavior.replaceQueued;
      final pLatestFuture = page.addCompletable(PushPageOverlayEvent(pLatest));
      page.nextPushBehavior = LaneQueueBehavior.enqueue;
      await pStaleFuture;
      expect(pStale.isDismissed, isTrue);

      pageGate.complete();
      await Future.wait([pHeldFuture, pLatestFuture]);
      expect(page.state.value.stack, [pHeld, pLatest]);
      expect(page.unstartedReasons, [
        UnstartedEventReason.cancelled,
        UnstartedEventReason.policyDropped,
      ]);

      await nav.dispose();
      navTemporal.dispose();
      await page.dispose();
      pageTemporal.dispose();
      expect(violations, isEmpty);
    });
  });
}

final class _AsyncRefreshOverlayEvent extends OverlayNavigatorEvent {
  const _AsyncRefreshOverlayEvent(this.route);
  final OverlayRoute<dynamic> route;
}

final class _AsyncSequentialOverlayCommand
    extends Command<OverlayNavigatorState, _AsyncRefreshOverlayEvent> {
  _AsyncSequentialOverlayCommand(this.gate, this.log);
  final Completer<void> gate;
  final List<String> log;

  @override
  Type get eventType => _AsyncRefreshOverlayEvent;

  @override
  CommandPolicy get policy => const CommandPolicy.sequential();

  @override
  Future<void> execute(
    CommandContext<OverlayNavigatorState, _AsyncRefreshOverlayEvent> c,
  ) async {
    log.add('refresh:start');
    await gate.future;
    if (c.cancelToken.isCancelled) return;
    c.emit(
      OverlayNavigatorState(
        stack: [...c.currentState.stack, c.event.route],
        currentPatternPath: c.currentState.currentPatternPath,
      ),
    );
    log.add('refresh:end');
  }
}

final class _NotifyCustomPushEvent extends OverlayNavigatorEvent {
  const _NotifyCustomPushEvent(this.route);
  final OverlayRoute<dynamic> route;
}

final class _NotifyCustomPushCommand
    extends Command<OverlayNavigatorState, _NotifyCustomPushEvent> {
  const _NotifyCustomPushCommand();

  @override
  Type get eventType => _NotifyCustomPushEvent;

  @override
  void execute(
    CommandContext<OverlayNavigatorState, _NotifyCustomPushEvent> c,
  ) {
    c.emit(
      OverlayNavigatorState(
        stack: [...c.currentState.stack, c.event.route],
        currentPatternPath: c.currentState.currentPatternPath,
      ),
    );
    c.capability<OverlayObserverNotifier>()?.notifyDidPush(c.event.route);
  }
}

final class _PlanPushOverlayEvent extends OverlayNavigatorEvent {
  const _PlanPushOverlayEvent(this.route);
  final OverlayRoute<dynamic> route;
}

final class _ForeignPayload {
  const _ForeignPayload(this.route);
  final OverlayRoute<dynamic> route;
}

final class _DelegatedForeignOverlayEvent extends OverlayNavigatorEvent
    implements DelegatableEvent<_ForeignPayload> {
  const _DelegatedForeignOverlayEvent(this.event);
  @override
  final _ForeignPayload event;
}

final class _ForeignOverlayCommand
    extends Command<OverlayNavigatorState, _ForeignPayload> {
  const _ForeignOverlayCommand();
  @override
  Type get eventType => _ForeignPayload;
  @override
  void execute(CommandContext<OverlayNavigatorState, _ForeignPayload> c) {
    c.emit(
      OverlayNavigatorState(
        stack: [...c.currentState.stack, c.event.route],
        currentPatternPath: c.currentState.currentPatternPath,
      ),
    );
  }
}

final class _OopOverlayNavigator extends OverlayNavigatorStateMachine {
  _OopOverlayNavigator({
    super.observers,
    super.stateMachineObservers,
    super.stateEmitter,
  }) : super(extraCommands: const [_NotifyCustomPushCommand()]) {
    on(
      _InterceptingPushCommand(this),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
    onPlan<_PlanPushOverlayEvent>(
      (event) => CommandPlan.dispatch(PushOverlayEvent(event.route)),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
    onDelegated(
      const _ForeignOverlayCommand(),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
  }

  final interceptedPushes = <IdentityKey>[];
  final unstartedReasons = <UnstartedEventReason>[];

  @override
  void onUnstartedEventSettled(
    OverlayNavigatorEvent event,
    UnstartedEventReason reason,
  ) {
    unstartedReasons.add(reason);
    if (event is _NotifyCustomPushEvent) {
      event.route.onDismiss(null);
    }
    super.onUnstartedEventSettled(event, reason);
  }
}

final class _InterceptingPushCommand
    extends Command<OverlayNavigatorState, PushOverlayEvent> {
  const _InterceptingPushCommand(this.owner);
  final _OopOverlayNavigator owner;

  @override
  Type get eventType => PushOverlayEvent;

  @override
  void execute(CommandContext<OverlayNavigatorState, PushOverlayEvent> c) {
    owner.interceptedPushes.add(c.event.route.key);
    owner.applyDefaultOverlayEvent(c);
  }
}

final class _RecordingOverlayObserver extends OverlayNavigatorObserver {
  final events = <String>[];

  String _name(OverlayRoute<dynamic> route) =>
      (route.key as ValueIdentityKey<String>).value;

  @override
  void didPush(OverlayRoute<dynamic> route) =>
      events.add('push:${_name(route)}');

  @override
  void didReplace({
    required OverlayRoute<dynamic> previousRoute,
    required OverlayRoute<dynamic> newRoute,
  }) => events.add('replace:${_name(previousRoute)}->${_name(newRoute)}');

  @override
  void didPop(OverlayRoute<dynamic> route, Object? result) =>
      events.add('pop:${_name(route)}');
}

final class _RecordingSmObserver extends StateMachineObserver {
  final events = <Type>[];

  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {
    events.add(event.runtimeType);
  }
}

final class _AsyncPageOverlayEvent extends PageOverlayEvent {
  const _AsyncPageOverlayEvent(this.route);
  final PageOverlayRoute<dynamic> route;
}

final class _OopPageOverlayMachine extends PageOverlayStateMachine {
  _OopPageOverlayMachine({
    required Completer<void> gate,
    super.observers,
    super.parentCancelToken,
    super.stateEmitter,
  }) {
    on(
      _AsyncPageOverlayCommand(gate),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
    on(
      _InterceptingPagePushCommand(this),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
  }

  final interceptedPushes = <IdentityKey>[];
}

final class _AsyncPageOverlayCommand
    extends Command<PageOverlayState, _AsyncPageOverlayEvent> {
  const _AsyncPageOverlayCommand(this.gate);
  final Completer<void> gate;

  @override
  Type get eventType => _AsyncPageOverlayEvent;

  @override
  Future<void> execute(
    CommandContext<PageOverlayState, _AsyncPageOverlayEvent> c,
  ) async {
    await gate.future;
    if (c.cancelToken.isCancelled) return;
    c.emit(PageOverlayState(stack: [...c.currentState.stack, c.event.route]));
  }
}

final class _InterceptingPagePushCommand
    extends Command<PageOverlayState, PushPageOverlayEvent> {
  const _InterceptingPagePushCommand(this.owner);
  final _OopPageOverlayMachine owner;

  @override
  Type get eventType => PushPageOverlayEvent;

  @override
  void execute(CommandContext<PageOverlayState, PushPageOverlayEvent> c) {
    owner.interceptedPushes.add(c.event.route.key);
    owner.applyDefaultPageOverlayEvent(c);
  }
}

final class _HoldOverlayEvent extends OverlayNavigatorEvent {
  const _HoldOverlayEvent(this.route);
  final OverlayRoute<dynamic> route;
}

final class _HoldOverlayCommand
    extends Command<OverlayNavigatorState, _HoldOverlayEvent> {
  const _HoldOverlayCommand(this.gate);
  final Completer<void> gate;
  @override
  Type get eventType => _HoldOverlayEvent;
  @override
  Future<void> execute(
    CommandContext<OverlayNavigatorState, _HoldOverlayEvent> c,
  ) async {
    await gate.future;
  }
}

final class _PlanDropOverlayNavigator extends OverlayNavigatorStateMachine {
  _PlanDropOverlayNavigator(Completer<void> gate) {
    on(_HoldOverlayCommand(gate), dispatch: DispatchPolicy.onLane(commandLane));
  }
}

final class _CommitPlanPushEvent extends OverlayNavigatorEvent {
  const _CommitPlanPushEvent(this.route);
  final OverlayRoute<dynamic> route;
}

final class _CommitPlanPushCommand
    extends Command<OverlayNavigatorState, _CommitPlanPushEvent> {
  const _CommitPlanPushCommand();
  @override
  Type get eventType => _CommitPlanPushEvent;
  @override
  void execute(CommandContext<OverlayNavigatorState, _CommitPlanPushEvent> c) {
    c.emit(
      OverlayNavigatorState(
        stack: [...c.currentState.stack, c.event.route],
        currentPatternPath: c.currentState.currentPatternPath,
      ),
    );
  }
}

final class _PlanOverrideOverlayNavigator extends OverlayNavigatorStateMachine {
  _PlanOverrideOverlayNavigator() {
    on(
      const _CommitPlanPushCommand(),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
    onPlan<PushOverlayEvent>(
      (event) => CommandPlan.dispatch(_CommitPlanPushEvent(event.route)),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
  }
}

final class _DisposeOnPushStartObserver extends StateMachineObserver
    with CommandObserver {
  _DisposeOnPushStartObserver(this.navOf);
  final OverlayNavigatorStateMachine Function() navOf;
  var _triggered = false;

  @override
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {
    if (!_triggered && event is PushOverlayEvent) {
      _triggered = true;
      unawaited(Future<void>.sync(navOf().dispose));
    }
  }
}

final class _LaneBehaviorOverlayNavigator extends OverlayNavigatorStateMachine {
  _LaneBehaviorOverlayNavigator(Completer<void> gate) {
    on(_HoldOverlayCommand(gate), dispatch: DispatchPolicy.onLane(commandLane));
  }

  LaneQueueBehavior nextPushBehavior = LaneQueueBehavior.enqueue;
  final unstartedReasons = <UnstartedEventReason>[];

  @override
  LaneQueueBehavior laneQueueBehavior(OverlayNavigatorEvent event) =>
      event is PushOverlayEvent
      ? nextPushBehavior
      : super.laneQueueBehavior(event);

  @override
  void onUnstartedEventSettled(
    OverlayNavigatorEvent event,
    UnstartedEventReason reason,
  ) {
    unstartedReasons.add(reason);
    super.onUnstartedEventSettled(event, reason);
  }
}

final class _LaneBehaviorPageOverlayMachine extends PageOverlayStateMachine {
  _LaneBehaviorPageOverlayMachine(Completer<void> gate) {
    on(
      _AsyncPageOverlayCommand(gate),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
  }

  LaneQueueBehavior nextPushBehavior = LaneQueueBehavior.enqueue;
  final unstartedReasons = <UnstartedEventReason>[];

  @override
  LaneQueueBehavior laneQueueBehavior(PageOverlayEvent event) =>
      event is PushPageOverlayEvent
      ? nextPushBehavior
      : super.laneQueueBehavior(event);

  @override
  void onUnstartedEventSettled(
    PageOverlayEvent event,
    UnstartedEventReason reason,
  ) {
    unstartedReasons.add(reason);
    super.onUnstartedEventSettled(event, reason);
  }
}
