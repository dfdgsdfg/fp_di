import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';
import 'package:fp_path/fp_path.dart';

import 'router_overlay_mediator_test.dart' show TestAppRoute;

IdentityKey _k(String value) => ValueIdentityKey<String>(value);

enum _PromptOutcome { accepted, later }

final class _RecordingObserver implements OverlayNavigatorObserver {
  final List<String> log = <String>[];

  @override
  void didPush(OverlayRoute<dynamic> route) => log.add('push:${route.key}');

  @override
  void didReplace({
    required OverlayRoute<dynamic> previousRoute,
    required OverlayRoute<dynamic> newRoute,
  }) => log.add('replace:${previousRoute.key}->${newRoute.key}');

  @override
  void didPop(OverlayRoute<dynamic> route, Object? result) =>
      log.add('pop:${route.key}:$result');
}

final class _StatefulModalContent extends StatefulWidget {
  const _StatefulModalContent({required this.label});
  final String label;

  @override
  State<_StatefulModalContent> createState() => _StatefulModalContentState();
}

class _StatefulModalContentState extends State<_StatefulModalContent> {
  int counter = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => setState(() => counter++),
    child: SizedBox(
      width: 120,
      height: 60,
      child: Text('${widget.label}:$counter'),
    ),
  );
}

void main() {
  group('V-T-NV-OVL-006 userDismissResult contract', () {
    testWidgets(
      'barrier tap delivers userDismissResult while popAll/setStack/replace/'
      'dispose deliver null',
      (tester) async {
        final nav = OverlayNavigatorStateMachine();
        await nav.init();
        addTearDown(() => nav.isDisposed ? null : nav.dispose());

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: OverlayHostView(
              overlayNavigator: nav,
              child: const SizedBox.expand(),
            ),
          ),
        );

        final explicitDialog = DialogOverlayRoute<_PromptOutcome>(
          key: _k('explicit'),
          userDismissResult: _PromptOutcome.later,
          builder: (context) => GestureDetector(
            onTap: () => OverlayRouteNavigator.of<_PromptOutcome>(
              context,
            ).pop(_PromptOutcome.accepted),
            child: const SizedBox(width: 80, height: 80, child: Text('Accept')),
          ),
        );
        await nav.push(explicitDialog);
        await tester.pump();
        await tester.tap(find.text('Accept'));
        await tester.pump();
        expect(await explicitDialog.future, _PromptOutcome.accepted);

        final barrierDialog = DialogOverlayRoute<_PromptOutcome>(
          key: _k('consent'),
          userDismissResult: _PromptOutcome.later,
          builder: (_) => const SizedBox(width: 80, height: 80),
        );
        await nav.push(barrierDialog);
        await tester.pump();
        await tester.tapAt(const Offset(5, 5));
        await tester.pump();
        expect(await barrierDialog.future, _PromptOutcome.later);

        final sheet = BottomSheetOverlayRoute<String>(
          key: _k('sheet'),
          userDismissResult: 'user-sheet-dismiss',
          builder: (_) => const SizedBox(width: 80, height: 80),
        );
        await nav.push(sheet);
        await tester.pump();
        await tester.tapAt(const Offset(5, 5));
        await tester.pump();
        expect(await sheet.future, 'user-sheet-dismiss');

        final poppedByAll = DialogOverlayRoute<_PromptOutcome>(
          key: _k('all'),
          userDismissResult: _PromptOutcome.later,
          builder: (_) => const SizedBox.shrink(),
        );
        await nav.push(poppedByAll);
        await nav.popAll();
        expect(await poppedByAll.future, isNull);

        final replaced = DialogOverlayRoute<_PromptOutcome>(
          key: _k('dup'),
          userDismissResult: _PromptOutcome.later,
          builder: (_) => const SizedBox.shrink(),
        );
        final replacement = DialogOverlayRoute<_PromptOutcome>(
          key: _k('dup'),
          userDismissResult: _PromptOutcome.later,
          builder: (_) => const SizedBox.shrink(),
        );
        await nav.push(replaced);
        await nav.push(replacement);
        expect(await replaced.future, isNull);

        await nav.setStack(const []);
        expect(await replacement.future, isNull);

        final disposedRoute = DialogOverlayRoute<_PromptOutcome>(
          key: _k('on-dispose'),
          userDismissResult: _PromptOutcome.later,
          builder: (_) => const SizedBox.shrink(),
        );
        await nav.push(disposedRoute);
        await nav.dispose();
        expect(await disposedRoute.future, isNull);
      },
    );

    test('system back delivers userDismissResult for dismissible dialogs and '
        'bottom sheets', () async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('home')]);
      final nav = OverlayNavigatorStateMachine();
      await router.init();
      await nav.init();
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
      )..initialize();
      addTearDown(router.dispose);
      addTearDown(nav.dispose);
      addTearDown(mediator.dispose);

      final dialog = DialogOverlayRoute<_PromptOutcome>(
        key: _k('back-dialog'),
        userDismissResult: _PromptOutcome.later,
        builder: (_) => const SizedBox.shrink(),
      );
      await nav.push(dialog);
      expect(await mediator.handleSystemBack(), isTrue);
      expect(await dialog.future, _PromptOutcome.later);

      final sheet = BottomSheetOverlayRoute<String>(
        key: _k('back-sheet'),
        userDismissResult: 'back-dismissed',
        builder: (_) => const SizedBox.shrink(),
      );
      await nav.push(sheet);
      expect(await mediator.handleSystemBack(), isTrue);
      expect(await sheet.future, 'back-dismissed');
    });
  });

  group('V-T-NV-OVL-006 SetStackOverlayEvent & OverlayNavigatorObserver', () {
    test('setStack atomically replaces non-preserved routes, preserves pinned '
        'and persistent by default, deduplicates incoming keys, and notifies '
        'observers', () async {
      final observer = _RecordingObserver();
      final nav = OverlayNavigatorStateMachine(
        debugModeOverride: false,
        observers: [observer],
      );
      await nav.init();
      addTearDown(nav.dispose);

      final persistent = PersistentOverlayRoute(
        key: _k('mini'),
        builder: (_) => const SizedBox.shrink(),
      );
      final pinned = DialogOverlayRoute<void>(
        key: _k('pinned'),
        isPinned: true,
        builder: (_) => const SizedBox.shrink(),
      );
      final transient = DialogOverlayRoute<void>(
        key: _k('transient'),
        builder: (_) => const SizedBox.shrink(),
      );
      await nav.push(persistent);
      await nav.push(pinned);
      await nav.push(transient);

      final dupFirst = DialogOverlayRoute<void>(
        key: _k('session'),
        builder: (_) => const SizedBox.shrink(),
      );
      final dupSecond = DialogOverlayRoute<void>(
        key: _k('session'),
        builder: (_) => const SizedBox.shrink(),
      );
      final blockedDebug = DebugOverlayRoute(
        key: _k('dbg'),
        builder: (_) => const SizedBox.shrink(),
      );

      await nav.setStack([dupFirst, dupSecond, blockedDebug]);
      await expectLater(transient.future, completes);
      await expectLater(dupFirst.future, completes);
      await expectLater(blockedDebug.future, completes);
      expect(nav.currentState.stack, [persistent, pinned, dupSecond]);

      // Retaining the exact same instance in setStack does not dismiss it.
      final fresh = DialogOverlayRoute<void>(
        key: _k('fresh'),
        builder: (_) => const SizedBox.shrink(),
      );
      await nav.setStack([dupSecond, fresh], preservePinned: false);
      await expectLater(pinned.future, completes);
      expect(nav.currentState.stack, [persistent, dupSecond, fresh]);

      await nav.pop(dupSecond.key);
      await expectLater(dupSecond.future, completes);

      expect(observer.log, contains('push:${_k('mini')}'));
      expect(observer.log, contains('push:${_k('session')}'));
      expect(observer.log, contains('pop:${_k('transient')}:null'));
      expect(observer.log, contains('pop:${_k('pinned')}:null'));
    });
  });

  group('V-T-NV-OVL-006 OverlayNavigatorProxy', () {
    testWidgets(
      'switches imperative and signal-driven navigators, syncs pattern path, '
      'suppresses detached emissions, and integrates with OverlayHostView',
      (tester) async {
        final base = OverlayNavigatorStateMachine();
        final session = OverlayNavigatorStateMachine();
        await base.init();
        await session.init();
        addTearDown(() => base.isDisposed ? null : base.dispose());
        addTearDown(() => session.isDisposed ? null : session.dispose());

        final switching = OverlayNavigatorProxy(initialNavigator: base);
        addTearDown(switching.dispose);

        final homePath = PatternPath.root / 'home';
        await switching.setCurrentPatternPath(homePath);
        await base.push(
          DialogOverlayRoute<void>(
            key: _k('guest-modal'),
            allowedRoutes: {homePath},
            builder: (_) => const Text('Guest Modal'),
          ),
        );

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: OverlayHostView(
              overlayNavigator: switching,
              child: const SizedBox.expand(),
            ),
          ),
        );
        expect(find.text('Guest Modal'), findsOneWidget);
        expect(switching.scopeGeneration, 0);

        // Session route filtered to homePath becomes immediately visible after
        // switch because OverlayNavigatorProxy syncs currentPatternPath.
        await session.push(
          DialogOverlayRoute<void>(
            key: _k('session-modal'),
            allowedRoutes: {homePath},
            builder: (_) => const Text('Session Modal'),
          ),
        );
        switching.switchNavigator(session);
        await tester.pump();
        expect(switching.scopeGeneration, 1);
        expect(switching.activeNavigator, same(session));
        expect(find.text('Guest Modal'), findsNothing);
        expect(find.text('Session Modal'), findsOneWidget);

        // Mutations on detached `base` do not leak into `switching`.
        final emissions = <OverlayNavigatorState>[];
        final unlisten = switching.state.listen(emissions.add);
        addTearDown(unlisten);
        await base.push(
          DialogOverlayRoute<void>(
            key: _k('stale-guest'),
            builder: (_) => const Text('Stale Guest'),
          ),
        );
        await tester.pump();
        expect(emissions, isEmpty);
        expect(find.text('Stale Guest'), findsNothing);

        // Signal-driven OverlayNavigatorProxy rejects imperative switch.
        final signal = MutableSignal<OverlayNavigator>(base);
        addTearDown(signal.dispose);
        final reactive = OverlayNavigatorProxy.fromSignal(signal);
        addTearDown(reactive.dispose);
        expect(() => reactive.switchNavigator(session), throwsStateError);
        signal.value = session;
        expect(reactive.scopeGeneration, 1);
        expect(reactive.activeNavigator, same(session));
      },
    );
  });

  group('V-T-NV-OVL-006 OverlayHostView renderer hook, exiting lifecycle & '
      'fp_key_flutter keys', () {
    testWidgets(
      'retainExitingRoutes keeps exiting route until onExitComplete and '
      'duplicate-key replacement resets state via IdentityKey.toLocalKey',
      (tester) async {
        final nav = OverlayNavigatorStateMachine();
        await nav.init();
        addTearDown(nav.dispose);

        VoidCallback? pendingExitComplete;
        VoidCallback? pendingUserDismiss;
        final isExitingLog = <bool>[];

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: OverlayHostView(
              overlayNavigator: nav,
              retainExitingRoutes: true,
              routeViewBuilder: (context, viewContext) {
                isExitingLog.add(viewContext.isExiting);
                pendingUserDismiss = viewContext.onUserDismiss;
                if (viewContext.isExiting) {
                  pendingExitComplete = viewContext.onExitComplete;
                }
                return Stack(
                  children: [
                    Align(child: viewContext.child),
                    if (viewContext.isExiting) const Text('Exiting...'),
                  ],
                );
              },
              child: const SizedBox.expand(),
            ),
          ),
        );

        final first = DialogOverlayRoute<String>(
          key: _k('modal'),
          userDismissResult: 'drag-dismissed',
          builder: (_) => const _StatefulModalContent(label: 'v1'),
        );
        await nav.push(first);
        await tester.pump();

        // Widget key is an fp_key_flutter LocalKey prefixed by route.key.
        final scopeWidget = tester.widget<OverlayRouteNavigator<dynamic>>(
          find.byType(OverlayRouteNavigator<dynamic>),
        );
        final identityKey = (scopeWidget.key! as LocalKey).tryToIdentityKey();
        expect(identityKey, isNotNull);
        expect(identityKey!.hasPrefix(_k('modal')), isTrue);

        // Increment internal widget state on v1.
        await tester.tap(find.text('v1:0'));
        await tester.pump();
        expect(find.text('v1:1'), findsOneWidget);

        // User dismiss via custom routeViewBuilder delivers userDismissResult
        // while keeping the exiting widget mounted until onExitComplete runs.
        pendingUserDismiss!();
        await tester.pump();
        expect(await first.future, 'drag-dismissed');
        expect(find.text('Exiting...'), findsOneWidget);
        expect(find.text('v1:1'), findsOneWidget);
        expect(pendingExitComplete, isNotNull);

        pendingExitComplete!();
        await tester.pump();
        expect(find.text('Exiting...'), findsNothing);
        expect(find.text('v1:1'), findsNothing);

        // Duplicate-key replacement resets widget state cleanly.
        final second = DialogOverlayRoute<void>(
          key: _k('dup-state'),
          builder: (_) => const _StatefulModalContent(label: 'a'),
        );
        await nav.push(second);
        await tester.pump();
        await tester.tap(find.text('a:0'));
        await tester.pump();
        expect(find.text('a:1'), findsOneWidget);

        final third = DialogOverlayRoute<void>(
          key: _k('dup-state'),
          builder: (_) => const _StatefulModalContent(label: 'b'),
        );
        await nav.push(third);
        await tester.pump();
        expect(find.text('b:0'), findsOneWidget);
        expect(isExitingLog, contains(true));
      },
    );
  });

  group(
    'V-T-NV-OVL-006 PriorityOverlayScheduler dedup & mediator snapshot',
    () {
      test('deduplicateByKey drops duplicate active and pending keys while '
          'settling dropped futures with null', () async {
        final scheduler = PriorityOverlayScheduler();
        addTearDown(scheduler.dispose);

        final first = DialogOverlayRoute<void>(
          key: _k('promo'),
          builder: (_) => const SizedBox.shrink(),
        );
        final dupActive = DialogOverlayRoute<void>(
          key: _k('promo'),
          builder: (_) => const SizedBox.shrink(),
        );
        final queued = DialogOverlayRoute<void>(
          key: _k('survey'),
          builder: (_) => const SizedBox.shrink(),
        );
        final dupPending = DialogOverlayRoute<void>(
          key: _k('survey'),
          builder: (_) => const SizedBox.shrink(),
        );

        scheduler.enqueue(AppOverlaySchedulerRoute(first));
        scheduler.enqueue(AppOverlaySchedulerRoute(dupActive));
        scheduler.enqueue(AppOverlaySchedulerRoute(queued));
        scheduler.enqueue(AppOverlaySchedulerRoute(dupPending));

        await expectLater(dupActive.future, completion(isNull));
        await expectLater(dupPending.future, completion(isNull));
        expect(scheduler.currentState.active?.route, same(first));
        expect(scheduler.currentState.pendingCount, 1);

        // PageOverlaySchedulerRoute deduplicates by (target, route.key).
        final pageA = PageOverlayStateMachine();
        final pageB = PageOverlayStateMachine();
        await pageA.init();
        await pageB.init();
        addTearDown(pageA.dispose);
        addTearDown(pageB.dispose);

        final pageRouteA1 = PageOverlayRoute<void>(
          key: _k('tip'),
          builder: (_) => const SizedBox.shrink(),
        );
        final pageRouteA2 = PageOverlayRoute<void>(
          key: _k('tip'),
          builder: (_) => const SizedBox.shrink(),
        );
        final pageRouteB = PageOverlayRoute<void>(
          key: _k('tip'),
          builder: (_) => const SizedBox.shrink(),
        );
        scheduler.enqueue(
          PageOverlaySchedulerRoute(target: pageA, route: pageRouteA1),
        );
        scheduler.enqueue(
          PageOverlaySchedulerRoute(target: pageA, route: pageRouteA2),
        );
        scheduler.enqueue(
          PageOverlaySchedulerRoute(target: pageB, route: pageRouteB),
        );
        await expectLater(pageRouteA2.future, completion(isNull));
        expect(scheduler.currentState.pendingCount, 3);

        // Opt-out allows duplicate keys when explicitly disabled.
        final nonDedup = PriorityOverlayScheduler(deduplicateByKey: false);
        addTearDown(nonDedup.dispose);
        final x1 = DialogOverlayRoute<void>(
          key: _k('x'),
          builder: (_) => const SizedBox.shrink(),
        );
        final x2 = DialogOverlayRoute<void>(
          key: _k('x'),
          builder: (_) => const SizedBox.shrink(),
        );
        nonDedup.enqueue(AppOverlaySchedulerRoute(x1));
        nonDedup.enqueue(AppOverlaySchedulerRoute(x2));
        expect(nonDedup.currentState.pendingCount, 1);
      });

      test(
        'RouterOverlayMediator.snapshot reports live diagnostic state across '
        'lifecycle',
        () async {
          final router = RouterStateMachine(
            initialRoutes: [TestAppRoute('home')],
          );
          final nav = OverlayNavigatorStateMachine();
          final scheduler = PriorityOverlayScheduler();
          final page = PageOverlayStateMachine();
          await router.init();
          await nav.init();
          await page.init();
          final mediator = RouterOverlayMediator(
            router: router,
            overlayNavigator: nav,
            scheduler: scheduler,
          );
          addTearDown(router.dispose);
          addTearDown(nav.dispose);
          addTearDown(scheduler.dispose);
          addTearDown(page.dispose);

          expect(mediator.snapshot.isInitialized, isFalse);
          expect(mediator.snapshot.isDisposed, isFalse);

          mediator.registerPageTarget(page);
          mediator.initialize();

          final activeRoute = DialogOverlayRoute<void>(
            key: _k('s1'),
            builder: (_) => const SizedBox.shrink(),
          );
          final pendingRoute = DialogOverlayRoute<void>(
            key: _k('s2'),
            builder: (_) => const SizedBox.shrink(),
          );
          scheduler.enqueue(AppOverlaySchedulerRoute(activeRoute));
          scheduler.enqueue(AppOverlaySchedulerRoute(pendingRoute));
          await Future<void>.value();

          final snap = mediator.snapshot;
          expect(snap.isInitialized, isTrue);
          expect(snap.isDisposed, isFalse);
          expect(snap.currentPatternPath, PatternPath.root / 'home');
          expect(snap.overlayStackLength, 1);
          expect(snap.visibleOverlayCount, 1);
          expect(snap.topVisibleKey, _k('s1'));
          expect(snap.schedulerActiveKey, _k('s1'));
          expect(snap.schedulerPendingCount, 1);
          expect(snap.registeredPageTargetCount, 1);

          mediator.dispose();
          final afterDispose = mediator.snapshot;
          expect(afterDispose.isDisposed, isTrue);
          expect(afterDispose.registeredPageTargetCount, 0);
          expect(afterDispose.schedulerActiveKey, isNull);
        },
      );
    },
  );

  group('V-T-NV-OVL-006 critique regression coverage', () {
    test(
      'disposed navigators settle PushOverlayEvent, SetStackOverlayEvent, '
      'and PushPageOverlayEvent via add/addCompletable without hanging',
      () async {
        final nav = OverlayNavigatorStateMachine();
        await nav.init();
        await nav.dispose();

        final r1 = DialogOverlayRoute<void>(
          key: _k('r1'),
          builder: (_) => const SizedBox.shrink(),
        );
        final r2 = DialogOverlayRoute<void>(
          key: _k('r2'),
          builder: (_) => const SizedBox.shrink(),
        );
        final r3 = DialogOverlayRoute<void>(
          key: _k('r3'),
          builder: (_) => const SizedBox.shrink(),
        );
        nav.add(PushOverlayEvent(r1));
        await nav.addCompletable(SetStackOverlayEvent([r2, r3]));
        await expectLater(r1.future, completes);
        await expectLater(r2.future, completes);
        await expectLater(r3.future, completes);

        final live = OverlayNavigatorStateMachine();
        await live.init();
        final switching = OverlayNavigatorProxy(initialNavigator: live);
        await switching.dispose();
        await live.dispose();

        final s1 = DialogOverlayRoute<void>(
          key: _k('s1'),
          builder: (_) => const SizedBox.shrink(),
        );
        final s2 = DialogOverlayRoute<void>(
          key: _k('s2'),
          builder: (_) => const SizedBox.shrink(),
        );
        switching.add(PushOverlayEvent(s1));
        await switching.addCompletable(SetStackOverlayEvent([s2]));
        await expectLater(s1.future, completes);
        await expectLater(s2.future, completes);

        final page = PageOverlayStateMachine();
        await page.init();
        await page.dispose();
        final p1 = PageOverlayRoute<void>(
          key: _k('p1'),
          builder: (_) => const SizedBox.shrink(),
        );
        page.add(PushPageOverlayEvent(p1));
        await expectLater(p1.future, completes);
      },
    );

    test('OverlayNavigatorProxy syncs stale non-null currentPatternPath '
        'when returning to base navigator with a single emission', () async {
      final base = OverlayNavigatorStateMachine();
      final session = OverlayNavigatorStateMachine();
      await base.init();
      await session.init();
      addTearDown(base.dispose);
      addTearDown(session.dispose);

      final loginPath = PatternPath.root / 'login';
      final clubPath = PatternPath.root / 'clubs';
      await base.setCurrentPatternPath(loginPath);
      final switching = OverlayNavigatorProxy(initialNavigator: base);
      addTearDown(switching.dispose);

      switching.switchNavigator(session);
      await switching.setCurrentPatternPath(clubPath);
      expect(session.currentState.currentPatternPath, clubPath);
      expect(base.currentState.currentPatternPath, loginPath);

      final emissions = <OverlayNavigatorState>[];
      final unlisten = switching.state.listen(emissions.add);
      addTearDown(unlisten);

      // Returning to base syncs stale /login -> /clubs in one emission.
      switching.switchNavigator(base);
      expect(base.currentState.currentPatternPath, clubPath);
      expect(switching.currentState.currentPatternPath, clubPath);
      expect(emissions, hasLength(1));
    });

    testWidgets(
      'OverlayHostView asserts routeViewBuilder when retainExitingRoutes is '
      'true, paints exiting below active with IgnorePointer, skips non-modal '
      'lanes by default, and clears exiting on scope switch',
      (tester) async {
        final navA = OverlayNavigatorStateMachine();
        final navB = OverlayNavigatorStateMachine();
        await navA.init();
        await navB.init();
        addTearDown(navA.dispose);
        addTearDown(navB.dispose);
        final switching = OverlayNavigatorProxy(initialNavigator: navA);
        addTearDown(switching.dispose);

        expect(
          () => OverlayHostView(
            overlayNavigator: switching,
            retainExitingRoutes: true,
            child: const SizedBox.expand(),
          ),
          throwsAssertionError,
        );

        final taps = <String>[];
        final exitCompletes = <IdentityKey, VoidCallback>{};
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: OverlayHostView(
              overlayNavigator: switching,
              retainExitingRoutes: true,
              routeViewBuilder: (_, vc) {
                if (vc.isExiting) {
                  exitCompletes[vc.route.key] = vc.onExitComplete;
                }
                return Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => taps.add('barrier:${vc.route.key}'),
                      ),
                    ),
                    Center(child: vc.child),
                  ],
                );
              },
              child: const SizedBox.expand(),
            ),
          ),
        );

        final persistent = PersistentOverlayRoute(
          key: _k('bar'),
          builder: (_) => const Text('Bar'),
        );
        await switching.push(persistent);
        await tester.pump();
        await switching.popAll(includePersistent: true);
        await tester.pump();
        // Persistent lane is NOT retained by default.
        expect(find.text('Bar'), findsNothing);
        expect(exitCompletes.containsKey(_k('bar')), isFalse);

        final first = DialogOverlayRoute<void>(
          key: _k('first'),
          builder: (_) => GestureDetector(
            onTap: () => taps.add('first'),
            child: const SizedBox(
              width: 100,
              height: 100,
              child: Text('First'),
            ),
          ),
        );
        final second = DialogOverlayRoute<void>(
          key: _k('second'),
          builder: (_) => GestureDetector(
            onTap: () => taps.add('second'),
            child: const SizedBox(
              width: 100,
              height: 100,
              child: Text('Second'),
            ),
          ),
        );
        await switching.push(first);
        await tester.pump();
        // Pop first and immediately push second (same lane & priority).
        await switching.pop(first.key);
        await switching.push(second);
        await tester.pump();

        expect(find.text('First'), findsOneWidget);
        expect(find.text('Second'), findsOneWidget);
        // Tap hits Second (active), NOT exiting First's barrier.
        await tester.tap(find.text('Second'));
        expect(taps, ['second']);

        // Switching scope immediately clears exiting routes.
        switching.switchNavigator(navB);
        await tester.pump();
        expect(find.text('First'), findsNothing);
        expect(find.text('Second'), findsNothing);
      },
    );

    testWidgets(
      'PageOverlayHost toggling useOverlayPortal true -> false hides cleanly '
      'without build-phase assertions',
      (tester) async {
        final page = PageOverlayStateMachine();
        await page.init();
        addTearDown(page.dispose);
        page.pushPageOverlay(
          PageOverlayRoute<void>(
            key: _k('tip'),
            builder: (_) => const Text('Portal Tip'),
          ),
        );

        Widget buildTree({required bool usePortal}) => Directionality(
          textDirection: TextDirection.ltr,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => PageOverlayHost(
                  pageOverlay: page,
                  useOverlayPortal: usePortal,
                  child: const Text('Page Body'),
                ),
              ),
            ],
          ),
        );

        await tester.pumpWidget(buildTree(usePortal: true));
        await tester.pump();
        expect(find.text('Portal Tip'), findsOneWidget);

        await tester.pumpWidget(buildTree(usePortal: false));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Portal Tip'), findsOneWidget);
      },
    );

    test('RouterOverlayMediator.snapshots streams reactive updates and '
        'unregisterPageTarget guards uninitialized targets', () async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('home')]);
      final nav = OverlayNavigatorStateMachine();
      final scheduler = PriorityOverlayScheduler();
      final uninitializedPage = PageOverlayStateMachine();
      await router.init();
      await nav.init();
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
        scheduler: scheduler,
      );
      addTearDown(router.dispose);
      addTearDown(nav.dispose);
      addTearDown(scheduler.dispose);
      addTearDown(uninitializedPage.dispose);

      final seen = <OverlayMediatorSnapshot>[];
      final unlisten = mediator.snapshots.listen(seen.add);
      addTearDown(unlisten);

      // Registering and unregistering an uninitialized target never throws.
      mediator.registerPageTarget(uninitializedPage);
      expect(
        () => mediator.unregisterPageTarget(uninitializedPage),
        returnsNormally,
      );
      mediator.initialize();

      final modal = DialogOverlayRoute<void>(
        key: _k('obs-modal'),
        builder: (_) => const SizedBox.shrink(),
      );
      await nav.push(modal);
      expect(mediator.snapshots.value.topVisibleKey, _k('obs-modal'));
      expect(seen.any((s) => s.topVisibleKey == _k('obs-modal')), isTrue);

      mediator.dispose();
      expect(mediator.snapshots.value.isDisposed, isTrue);
    });

    test('OverlayNavigatorStateMachine.onDispose settles all route futures '
        'even when an observer throws during didPop', () async {
      final throwingObserver = _ThrowingPopObserver();
      final nav = OverlayNavigatorStateMachine(observers: [throwingObserver]);
      await nav.init();

      final first = DialogOverlayRoute<void>(
        key: _k('first'),
        builder: (_) => const SizedBox.shrink(),
      );
      final second = DialogOverlayRoute<void>(
        key: _k('second'),
        builder: (_) => const SizedBox.shrink(),
      );
      await nav.push(first);
      await nav.push(second);

      // Even though observer throws on first didPop, both futures settle.
      try {
        await nav.dispose();
      } catch (_) {}
      await expectLater(first.future, completes);
      await expectLater(second.future, completes);
    });

    test('switchNavigator auto-withdraws scheduled route by default and '
        'promotes next candidate onto new navigator', () async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('home')]);
      final navA = OverlayNavigatorStateMachine();
      final navB = OverlayNavigatorStateMachine();
      await router.init();
      await navA.init();
      await navB.init();
      final switching = OverlayNavigatorProxy(initialNavigator: navA);
      final scheduler = PriorityOverlayScheduler();
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: switching,
        scheduler: scheduler,
      )..initialize();
      addTearDown(() async {
        mediator.dispose();
        scheduler.dispose();
        await switching.dispose();
        await navA.dispose();
        await navB.dispose();
        await router.dispose();
      });

      final modalA = DialogOverlayRoute<void>(
        key: _k('scheduled-a'),
        priority: 0,
        builder: (_) => const SizedBox.shrink(),
      );
      final modalB = DialogOverlayRoute<void>(
        key: _k('scheduled-b'),
        priority: 1,
        builder: (_) => const SizedBox.shrink(),
      );
      scheduler.enqueue(AppOverlaySchedulerRoute(modalA));
      scheduler.enqueue(AppOverlaySchedulerRoute(modalB));
      await Future<void>.value();
      expect(navA.currentState.stack, [modalA]);

      // Switching scopes withdraws modalA from navA and promotes modalB onto
      // navB.
      switching.switchNavigator(navB);
      await Future<void>.value();

      expect(modalA.isDismissed, isTrue);
      expect(navA.currentState.stack, isEmpty);
      expect(navB.currentState.stack, [modalB]);
      expect(modalB.isDismissed, isFalse);
    });

    test(
      'dropActiveSchedulerOverlayOnNavigatorSwitch: false retains active modal '
      'until explicit clear() and withdraws from origin without zombie',
      () async {
        final router = RouterStateMachine(
          initialRoutes: [TestAppRoute('home')],
        );
        final navA = OverlayNavigatorStateMachine();
        final navB = OverlayNavigatorStateMachine();
        await router.init();
        await navA.init();
        await navB.init();
        final switching = OverlayNavigatorProxy(initialNavigator: navA);
        final scheduler = PriorityOverlayScheduler();
        final mediator = RouterOverlayMediator(
          router: router,
          overlayNavigator: switching,
          scheduler: scheduler,
          dropActiveSchedulerOverlayOnNavigatorSwitch: false,
        )..initialize();
        addTearDown(() async {
          mediator.dispose();
          scheduler.dispose();
          await switching.dispose();
          await navA.dispose();
          await navB.dispose();
          await router.dispose();
        });

        final modal = DialogOverlayRoute<void>(
          key: _k('retained-a'),
          builder: (_) => const SizedBox.shrink(),
        );
        scheduler.enqueue(AppOverlaySchedulerRoute(modal));
        await Future<void>.value();
        expect(navA.currentState.stack, [modal]);

        switching.switchNavigator(navB);
        await Future<void>.value();
        expect(modal.isDismissed, isFalse);
        expect(navA.currentState.stack, [modal]);

        scheduler.clear();
        await Future<void>.value();

        expect(modal.isDismissed, isTrue);
        expect(navA.currentState.stack, isEmpty);
        expect(navB.currentState.stack, isEmpty);

        switching.switchNavigator(navA);
        expect(switching.currentState.topVisible, isNull);
      },
    );

    test(
      'allowedRoutes == null notice survives deep-link navigation while '
      'screen-bound allowedRoutes modal auto-withdraws or retains on opt-out',
      () async {
        final home = TestAppRoute('home');
        final my = TestAppRoute('my');
        final product = TestAppRoute('product');

        // Default mode: dropHiddenSchedulerOverlayOnRouteChange == true.
        final router1 = RouterStateMachine(initialRoutes: [home]);
        final nav1 = OverlayNavigatorStateMachine();
        final scheduler1 = PriorityOverlayScheduler();
        await router1.init();
        await nav1.init();
        final mediator1 = RouterOverlayMediator(
          router: router1,
          overlayNavigator: nav1,
          scheduler: scheduler1,
        )..initialize();
        addTearDown(() async {
          mediator1.dispose();
          scheduler1.dispose();
          await nav1.dispose();
          await router1.dispose();
        });

        final homeOnly = DialogOverlayRoute<void>(
          key: _k('home-only'),
          priority: 0,
          allowedRoutes: {home.patternPath},
          builder: (_) => const SizedBox.shrink(),
        );
        final sessionNotice = DialogOverlayRoute<void>(
          key: _k('session-notice'),
          priority: 1,
          builder: (_) => const SizedBox.shrink(),
        );
        scheduler1.enqueue(AppOverlaySchedulerRoute(homeOnly));
        scheduler1.enqueue(AppOverlaySchedulerRoute(sessionNotice));
        await Future<void>.value();
        expect(nav1.currentState.stack, [homeOnly]);

        // Deep link home -> my -> product withdraws homeOnly and promotes
        // sessionNotice, which survives across my -> product.
        await router1.pushRoute(my);
        await Future<void>.value();
        expect(homeOnly.isDismissed, isTrue);
        expect(nav1.currentState.stack, [sessionNotice]);

        await router1.pushRoute(product);
        await Future<void>.value();
        expect(sessionNotice.isDismissed, isFalse);
        expect(nav1.currentState.stack, [sessionNotice]);

        // Opt-out mode: dropHiddenSchedulerOverlayOnRouteChange == false.
        final router2 = RouterStateMachine(initialRoutes: [home]);
        final nav2 = OverlayNavigatorStateMachine();
        final scheduler2 = PriorityOverlayScheduler();
        await router2.init();
        await nav2.init();
        final mediator2 = RouterOverlayMediator(
          router: router2,
          overlayNavigator: nav2,
          scheduler: scheduler2,
          dropHiddenSchedulerOverlayOnRouteChange: false,
        )..initialize();
        addTearDown(() async {
          mediator2.dispose();
          scheduler2.dispose();
          await nav2.dispose();
          await router2.dispose();
        });

        final retained = DialogOverlayRoute<void>(
          key: _k('retained-home'),
          allowedRoutes: {home.patternPath},
          builder: (_) => const SizedBox.shrink(),
        );
        scheduler2.enqueue(AppOverlaySchedulerRoute(retained));
        await Future<void>.value();
        await router2.pushRoute(my);
        await Future<void>.value();
        expect(retained.isDismissed, isFalse);
        expect(nav2.currentState.stack, [retained]);
        expect(nav2.currentState.visibleStack, isEmpty);
      },
    );

    test('dropPendingPageOverlaysOnRouteChange drops pending page entries by '
        'default and defers to unregisterPageTarget when false', () async {
      final home = TestAppRoute('home');
      final detail = TestAppRoute('detail');

      // Default (true): route change drops active AND pending page entries.
      final router1 = RouterStateMachine(initialRoutes: [home]);
      final nav1 = OverlayNavigatorStateMachine();
      final page1 = PageOverlayStateMachine();
      final scheduler1 = PriorityOverlayScheduler();
      await router1.init();
      await nav1.init();
      await page1.init();
      final mediator1 =
          RouterOverlayMediator(
              router: router1,
              overlayNavigator: nav1,
              scheduler: scheduler1,
            )
            ..registerPageTarget(page1)
            ..initialize();
      addTearDown(() async {
        mediator1.dispose();
        scheduler1.dispose();
        await page1.dispose();
        await nav1.dispose();
        await router1.dispose();
      });

      final t1 = PageOverlayRoute<void>(
        key: _k('t1'),
        priority: 0,
        builder: (_) => const SizedBox.shrink(),
      );
      final t2 = PageOverlayRoute<void>(
        key: _k('t2'),
        priority: 1,
        builder: (_) => const SizedBox.shrink(),
      );
      scheduler1.enqueue(PageOverlaySchedulerRoute(target: page1, route: t1));
      scheduler1.enqueue(PageOverlaySchedulerRoute(target: page1, route: t2));
      await Future<void>.value();
      expect(page1.state.value.stack, [t1]);

      await router1.pushRoute(detail);
      await Future<void>.value();
      expect(t1.isDismissed, isTrue);
      expect(t2.isDismissed, isTrue);
      expect(page1.state.value.stack, isEmpty);
      expect(scheduler1.currentState.active, isNull);
      expect(scheduler1.currentState.pendingCount, 0);

      // Opt-out (false): pending page entries survive route change until
      // unregisterPageTarget drops them cleanly.
      final router2 = RouterStateMachine(initialRoutes: [home]);
      final nav2 = OverlayNavigatorStateMachine();
      final page2 = PageOverlayStateMachine();
      final scheduler2 = PriorityOverlayScheduler();
      await router2.init();
      await nav2.init();
      await page2.init();
      final mediator2 =
          RouterOverlayMediator(
              router: router2,
              overlayNavigator: nav2,
              scheduler: scheduler2,
              dropPendingPageOverlaysOnRouteChange: false,
            )
            ..registerPageTarget(page2)
            ..initialize();
      addTearDown(() async {
        mediator2.dispose();
        scheduler2.dispose();
        await page2.dispose();
        await nav2.dispose();
        await router2.dispose();
      });

      final u1 = PageOverlayRoute<void>(
        key: _k('u1'),
        priority: 0,
        builder: (_) => const SizedBox.shrink(),
      );
      final u2 = PageOverlayRoute<void>(
        key: _k('u2'),
        priority: 1,
        builder: (_) => const SizedBox.shrink(),
      );
      scheduler2.enqueue(PageOverlaySchedulerRoute(target: page2, route: u1));
      scheduler2.enqueue(PageOverlaySchedulerRoute(target: page2, route: u2));
      await Future<void>.value();

      await router2.pushRoute(detail);
      await Future<void>.value();
      expect(u1.isDismissed, isTrue);
      expect(u2.isDismissed, isFalse);
      expect(page2.state.value.stack, [u2]);

      mediator2.unregisterPageTarget(page2);
      await Future<void>.value();
      expect(u2.isDismissed, isTrue);
      expect(page2.state.value.stack, isEmpty);
    });

    test('re-enqueuing same or already-settled route instance preserves '
        'single-active invariant', () async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('home')]);
      final nav = OverlayNavigatorStateMachine();
      await router.init();
      await nav.init();
      final scheduler = PriorityOverlayScheduler();
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
        scheduler: scheduler,
      )..initialize();
      addTearDown(() async {
        mediator.dispose();
        scheduler.dispose();
        await nav.dispose();
        await router.dispose();
      });

      final first = DialogOverlayRoute<void>(
        key: _k('one'),
        builder: (_) => const SizedBox.shrink(),
      );
      final second = DialogOverlayRoute<void>(
        key: _k('two'),
        builder: (_) => const SizedBox.shrink(),
      );
      scheduler.enqueue(AppOverlaySchedulerRoute(first));
      scheduler.enqueue(AppOverlaySchedulerRoute(second));
      await Future<void>.value();

      // Re-enqueuing the exact same active route instance must NOT dismiss it.
      scheduler.enqueue(AppOverlaySchedulerRoute(first));
      await Future<void>.value();
      expect(first.isDismissed, isFalse);
      expect(nav.currentState.stack, [first]);
      expect(scheduler.currentState.active?.route, same(first));

      // Dismissing first promotes second; re-enqueuing settled first is no-op.
      await nav.pop(first.key);
      await Future<void>.value();
      expect(first.isDismissed, isTrue);
      expect(nav.currentState.stack, [second]);

      scheduler.enqueue(AppOverlaySchedulerRoute(first));
      await Future<void>.value();
      expect(nav.currentState.stack, [second]);
      expect(scheduler.currentState.pendingCount, 0);
    });

    test('handleSystemBack returns false and snapshot reports 0 overlays when '
        'overlayNavigator is disposed before mediator', () async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('home')]);
      final nav = OverlayNavigatorStateMachine();
      await router.init();
      await nav.init();
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
      )..initialize();
      addTearDown(() async {
        mediator.dispose();
        await router.dispose();
      });

      final modal = DialogOverlayRoute<void>(
        key: _k('blocking'),
        builder: (_) => const SizedBox.shrink(),
        barrierDismissible: false,
      );
      await nav.push(modal);
      expect(await mediator.handleSystemBack(), isTrue);

      await nav.dispose();
      expect(await mediator.handleSystemBack(), isFalse);
      expect(mediator.snapshot.overlayStackLength, 0);
      expect(mediator.snapshot.visibleOverlayCount, 0);
      expect(mediator.snapshot.topVisibleKey, isNull);
    });

    test('late dispose of superseded mediator does not clear newer mediator '
        'onSystemBack handler', () async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('home')]);
      final nav1 = OverlayNavigatorStateMachine();
      final nav2 = OverlayNavigatorStateMachine();
      await router.init();
      await nav1.init();
      await nav2.init();
      final oldMediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav1,
      )..initialize();
      final newMediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav2,
      )..initialize();
      addTearDown(() async {
        newMediator.dispose();
        oldMediator.dispose();
        await nav1.dispose();
        await nav2.dispose();
        await router.dispose();
      });

      oldMediator.dispose();
      expect(router.onSystemBack, isNotNull);

      final modal = DialogOverlayRoute<void>(
        key: _k('m2'),
        builder: (_) => const SizedBox.shrink(),
      );
      await nav2.push(modal);
      expect(await router.onSystemBack!.call(), isTrue);
      await Future<void>.value();
      expect(modal.isDismissed, isTrue);
    });

    test('PageOverlayStateMachine re-pushing same route instance does not '
        'prematurely settle its future', () async {
      final page = PageOverlayStateMachine();
      await page.init();
      addTearDown(page.dispose);

      final tip = PageOverlayRoute<void>(
        key: _k('tip'),
        builder: (_) => const SizedBox.shrink(),
      );
      page.pushPageOverlay(tip);
      await Future<void>.value();
      page.pushPageOverlay(tip);
      await Future<void>.value();

      expect(tip.isDismissed, isFalse);
      expect(page.state.value.stack, [tip]);
    });

    test('RouterOverlayMediator clears page overlays on scopeGeneration change '
        'even when route instances are identical', () async {
      final sharedRoute = TestAppRoute('shared');
      final r1 = RouterStateMachine(initialRoutes: [sharedRoute]);
      final r2 = RouterStateMachine(initialRoutes: [sharedRoute]);
      await r1.init();
      await r2.init();
      final switching = RouterProxy(initialRouter: r1);
      final nav = OverlayNavigatorStateMachine();
      final page = PageOverlayStateMachine();
      await nav.init();
      await page.init();
      final mediator =
          RouterOverlayMediator(router: switching, overlayNavigator: nav)
            ..registerPageTarget(page)
            ..initialize();
      addTearDown(() async {
        mediator.dispose();
        await page.dispose();
        await nav.dispose();
        await switching.dispose();
        await r1.dispose();
        await r2.dispose();
      });

      final tip = PageOverlayRoute<void>(
        key: _k('gen-tip'),
        builder: (_) => const SizedBox.shrink(),
      );
      page.pushPageOverlay(tip);
      await Future<void>.value();
      expect(page.state.value.stack, [tip]);

      switching.switchRouter(r2, scopeId: 's2');
      await Future<void>.value();
      expect(page.state.value.stack, isEmpty);
      expect(tip.isDismissed, isTrue);
    });

    test('OverlayNavigatorProxy syncs null currentPatternPath to avoid '
        'stale path regression', () async {
      final navA = OverlayNavigatorStateMachine();
      final navB = OverlayNavigatorStateMachine();
      await navA.init();
      await navB.init();
      await navB.setCurrentPatternPath(PatternPath.root / 'old');
      final switching = OverlayNavigatorProxy(initialNavigator: navA);
      addTearDown(() async {
        await switching.dispose();
        await navA.dispose();
        await navB.dispose();
      });

      expect(switching.currentState.currentPatternPath, isNull);
      switching.switchNavigator(navB);
      expect(switching.currentState.currentPatternPath, isNull);
      expect(navB.currentState.currentPatternPath, isNull);
    });

    test('already-dismissed routes are ignored by PushOverlayEvent, '
        'SetStackOverlayEvent, and PushPageOverlayEvent', () async {
      final nav = OverlayNavigatorStateMachine();
      final page = PageOverlayStateMachine();
      await nav.init();
      await page.init();
      addTearDown(() async {
        await nav.dispose();
        await page.dispose();
      });

      final live = DialogOverlayRoute<void>(
        key: _k('same-key'),
        builder: (_) => const SizedBox.shrink(),
      );
      await nav.push(live);

      final stale = DialogOverlayRoute<void>(
        key: _k('same-key'),
        builder: (_) => const SizedBox.shrink(),
      )..onDismiss(null);
      await nav.push(stale);
      expect(nav.currentState.stack, [live]);
      expect(live.isDismissed, isFalse);

      // SetStack with a dismissed candidate must not enter the stack or
      // replace the live pinned route sharing the same key.
      final livePinned = DialogOverlayRoute<void>(
        key: _k('pin-key'),
        isPinned: true,
        builder: (_) => const SizedBox.shrink(),
      );
      await nav.push(livePinned);
      final stalePinned = DialogOverlayRoute<void>(
        key: _k('pin-key'),
        builder: (_) => const SizedBox.shrink(),
      )..onDismiss(null);
      await nav.setStack([stalePinned]);
      expect(nav.currentState.stack, [livePinned]);
      expect(livePinned.isDismissed, isFalse);

      final liveTip = PageOverlayRoute<void>(
        key: _k('tip-key'),
        builder: (_) => const SizedBox.shrink(),
      );
      page.pushPageOverlay(liveTip);
      await Future<void>.value();
      final staleTip = PageOverlayRoute<void>(
        key: _k('tip-key'),
        builder: (_) => const SizedBox.shrink(),
      )..onDismiss(null);
      page.pushPageOverlay(staleTip);
      await Future<void>.value();
      expect(page.state.value.stack, [liveTip]);
      expect(liveTip.isDismissed, isFalse);
    });

    test('OverlayNavigatorProxy rejects uninitialized OverlayNavigator '
        'atomically without breaking active subscriptions', () async {
      final uninit = OverlayNavigatorStateMachine();
      expect(
        () => OverlayNavigatorProxy(initialNavigator: uninit),
        throwsStateError,
      );

      final live = OverlayNavigatorStateMachine();
      await live.init();
      final proxy = OverlayNavigatorProxy(initialNavigator: live);
      addTearDown(() async {
        await proxy.dispose();
        await live.dispose();
        await uninit.dispose();
      });

      final events = <int>[];
      final unsub = proxy.state.listen((s) => events.add(s.stack.length));
      addTearDown(unsub);

      expect(() => proxy.switchNavigator(uninit), throwsStateError);
      expect(proxy.activeNavigator, same(live));
      expect(proxy.scopeGeneration, 0);

      // Existing subscription remains intact after failed switch.
      final d = DialogOverlayRoute<void>(
        key: _k('still-live'),
        builder: (_) => const SizedBox.shrink(),
      );
      await live.push(d);
      expect(proxy.currentState.stack, [d]);
      expect(events, [1]);
    });

    testWidgets('OverlayHostView clears exiting routes when a nested '
        'OverlayNavigatorProxy switches internally', (tester) async {
      final navA = OverlayNavigatorStateMachine();
      final navB = OverlayNavigatorStateMachine();
      await navA.init();
      await navB.init();
      final inner = OverlayNavigatorProxy(initialNavigator: navA);
      final outer = OverlayNavigatorProxy(initialNavigator: inner);
      addTearDown(() async {
        await outer.dispose();
        await inner.dispose();
        await navA.dispose();
        await navB.dispose();
      });

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: OverlayHostView(
            overlayNavigator: outer,
            retainExitingRoutes: true,
            routeViewBuilder: (context, ctx) => SizedBox(
              key: ValueKey('view:${ctx.route.key}:${ctx.isExiting}'),
              child: ctx.child,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );

      final modal = DialogOverlayRoute<void>(
        key: _k('nested-exit'),
        builder: (_) => const Text('modal-body'),
      );
      await navA.push(modal);
      await tester.pump();
      expect(find.text('modal-body'), findsOneWidget);

      // Pop so modal enters _exitingRoutes (onExitComplete never called).
      await navA.pop(modal.key);
      await tester.pump();
      expect(find.text('modal-body'), findsOneWidget);

      // Switching the INNER proxy must clear _exitingRoutes on OverlayHostView.
      inner.switchNavigator(navB);
      await tester.pump();
      expect(find.text('modal-body'), findsNothing);
    });
  });
}

final class _ThrowingPopObserver implements OverlayNavigatorObserver {
  @override
  void didPush(OverlayRoute<dynamic> route) {}

  @override
  void didReplace({
    required OverlayRoute<dynamic> previousRoute,
    required OverlayRoute<dynamic> newRoute,
  }) {}

  @override
  void didPop(OverlayRoute<dynamic> route, Object? result) {
    throw StateError('observer boom');
  }
}
