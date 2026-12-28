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

  group('V-T-NV-OVL-006 SwitchingOverlayNavigator', () {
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

        final switching = SwitchingOverlayNavigator(initialNavigator: base);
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
        // switch because SwitchingOverlayNavigator syncs currentPatternPath.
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

        // Signal-driven SwitchingOverlayNavigator rejects imperative switch.
        final signal = MutableSignal<OverlayNavigator>(base);
        addTearDown(signal.dispose);
        final reactive = SwitchingOverlayNavigator.fromSignal(signal);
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
}
