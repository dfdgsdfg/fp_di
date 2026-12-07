import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

Widget box(String id, {VoidCallback? onTap}) => GestureDetector(
  behavior: HitTestBehavior.opaque,
  onTap: onTap,
  child: SizedBox(width: 80, height: 80, child: Text(id)),
);

Widget host(OverlayNavigatorStateMachine nav, {Widget? child}) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: OverlayHostView(
        overlayNavigator: nav,
        child: child ?? const SizedBox.expand(),
      ),
    );

void main() {
  test('V-T-NV-OVL-001 immutable stack, exact filtering, and deterministic '
      'ordering', () async {
    final nav = OverlayNavigatorStateMachine();
    await nav.init();
    addTearDown(nav.dispose);
    final a = PatternPath.root / 'a';
    final b = a / 'b';
    final routes = <OverlayRoute<dynamic>>[
      DialogOverlayRoute<void>(
        id: 'd2',
        builder: (_) => box('d2'),
        priority: 2,
      ),
      PersistentOverlayRoute(id: 'p', builder: (_) => box('p')),
      BottomSheetOverlayRoute<void>(id: 's', builder: (_) => box('s')),
      DialogOverlayRoute<void>(
        id: 'd0',
        builder: (_) => box('d0'),
        allowedRoutes: {a},
      ),
      DialogOverlayRoute<void>(
        id: 'never',
        builder: (_) => box('never'),
        allowedRoutes: {},
      ),
      DebugOverlayRoute(id: 'debug', builder: (_) => box('debug')),
    ];
    for (final r in routes) {
      nav.add(PushOverlayEvent(r));
    }
    nav.add(RouteChangedOverlayEvent(a));
    expect(nav.state.value.visibleStack.map((r) => r.id), [
      'p',
      's',
      'd0',
      'd2',
      'debug',
    ]);
    expect(nav.state.value.paintStack.map((r) => r.id), [
      'p',
      's',
      'd2',
      'd0',
      'debug',
    ]);
    expect(nav.state.value.topVisible, routes.last);
    expect(() => nav.state.value.stack.clear(), throwsUnsupportedError);
    expect(() => nav.state.value.visibleStack.clear(), throwsUnsupportedError);
    nav.add(RouteChangedOverlayEvent(b));
    expect(nav.state.value.visibleStack.any((r) => r.id == 'd0'), isFalse);
    nav.add(RouteChangedOverlayEvent(PatternPath.root / 'a'));
    expect(nav.state.value.visibleStack.any((r) => r.id == 'd0'), isTrue);
    nav.add(const RouteChangedOverlayEvent(null));
    expect(nav.state.value.visibleStack.map((r) => r.id), [
      'p',
      's',
      'd2',
      'debug',
    ]);
  });

  test(
    'V-T-NV-OVL-001 replace, typed pop, lazy and idempotent results, dispose',
    () async {
      final nav = OverlayNavigatorStateMachine();
      expect(() => nav.add(const PopOverlayEvent(id: 'x')), throwsStateError);
      await nav.init();
      final old = DialogOverlayRoute<int>(
        id: 'same',
        builder: (_) => box('old'),
      );
      final next = DialogOverlayRoute<int>(
        id: 'same',
        builder: (_) => box('new'),
      );
      nav.add(PushOverlayEvent(old));
      nav.add(PushOverlayEvent(next));
      await expectLater(old.future, completion(isNull));
      expect(nav.state.value.stack, [next]);
      nav.add(const PopOverlayEvent(id: 'same', result: 42));
      expect(await next.future, 42);
      next.onDismiss(9);
      expect(await next.future, 42);
      nav.add(const PopOverlayEvent(id: 'missing'));
      final outstanding = DialogOverlayRoute<String>(
        id: 'last',
        builder: (_) => box('last'),
      );
      nav.add(PushOverlayEvent(outstanding));
      await nav.dispose();
      await expectLater(outstanding.future, completion(isNull));
    },
  );

  test(
    'V-T-NV-OVL-001 popAll flags independently preserve persistent and pinned',
    () async {
      for (final includePersistent in [false, true]) {
        for (final includePinned in [false, true]) {
          final nav = OverlayNavigatorStateMachine();
          await nav.init();
          final p = PersistentOverlayRoute(id: 'p', builder: (_) => box('p'));
          final pin = DialogOverlayRoute<void>(
            id: 'pin',
            builder: (_) => box('pin'),
            isPinned: true,
          );
          final d = DialogOverlayRoute<void>(id: 'd', builder: (_) => box('d'));
          for (final r in [p, pin, d]) {
            nav.add(PushOverlayEvent(r));
          }
          nav.add(
            PopAllOverlayEvent(
              includePinned: includePinned,
              includePersistent: includePersistent,
            ),
          );
          expect(nav.state.value.stack, [
            if (!includePersistent) p,
            if (!includePinned) pin,
          ]);
          await expectLater(d.future, completion(isNull));
          if (includePersistent) {
            await expectLater(p.future, completion(isNull));
          }
          if (includePinned) await expectLater(pin.future, completion(isNull));
          await nav.dispose();
        }
      }
    },
  );

  test(
    'V-T-NV-OVL-001 debug mode rejection completes the ignored future',
    () async {
      final nav = OverlayNavigatorStateMachine(debugModeOverride: false);
      await nav.init();
      addTearDown(nav.dispose);
      final debug = DebugOverlayRoute(
        id: 'debug',
        builder: (_) => box('debug'),
      );
      nav.add(PushOverlayEvent(debug));
      expect(nav.state.value.stack, isEmpty);
      await expectLater(debug.future, completion(isNull));
    },
  );

  testWidgets(
    'V-T-NV-OVL-001 lower priority renders on top; typed navigator pop',
    (tester) async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      addTearDown(nav.dispose);
      final tapped = <String>[];
      final low = DialogOverlayRoute<String>(
        id: 'low',
        priority: -1,
        builder: (context) => box(
          'low',
          onTap: () {
            tapped.add('low');
            OverlayRouteNavigator.of<String>(context).pop('answer');
          },
        ),
      );
      nav.add(PushOverlayEvent(low));
      nav.add(
        PushOverlayEvent(
          DialogOverlayRoute<void>(
            id: 'high',
            priority: 9,
            builder: (_) => box('high', onTap: () => tapped.add('high')),
          ),
        ),
      );
      await tester.pumpWidget(host(nav));
      expect(nav.state.value.topVisible, low);
      await tester.tapAt(tester.getCenter(find.text('low')));
      await tester.pump();
      expect(tapped, ['low']);
      expect(await low.future, 'answer');
      expect(find.text('low'), findsNothing);
    },
  );

  testWidgets(
    'V-T-NV-OVL-001 equal priorities retain insertion order and newest hit '
    'target',
    (tester) async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      addTearDown(nav.dispose);
      final taps = <String>[];
      for (final id in ['old', 'new']) {
        nav.add(
          PushOverlayEvent(
            DialogOverlayRoute<void>(
              id: id,
              builder: (_) => box(id, onTap: () => taps.add(id)),
            ),
          ),
        );
      }
      expect(nav.state.value.visibleStack.map((r) => r.id), ['old', 'new']);
      expect(nav.state.value.topVisible?.id, 'new');
      await tester.pumpWidget(host(nav));
      await tester.tapAt(const Offset(400, 300));
      expect(taps, ['new']);
    },
  );

  testWidgets(
    'V-T-NV-OVL-001 modal barriers absorb taps and respect dismissibility',
    (tester) async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      addTearDown(nav.dispose);
      var underlying = 0;
      await tester.pumpWidget(
        host(
          nav,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => underlying++,
            child: const SizedBox.expand(),
          ),
        ),
      );
      for (final dismissible in [false, true]) {
        for (final sheet in [false, true]) {
          final OverlayRoute<dynamic> route = sheet
              ? BottomSheetOverlayRoute<void>(
                  id: 'modal',
                  isDismissible: dismissible,
                  barrierColor: const Color(0xFF123456),
                  builder: (_) => box('sheet'),
                )
              : DialogOverlayRoute<void>(
                  id: 'modal',
                  barrierDismissible: dismissible,
                  barrierColor: const Color(0xFF123456),
                  builder: (_) => box('dialog'),
                );
          nav.add(PushOverlayEvent(route));
          await tester.pump();
          final barrier = tester.widget<ModalBarrier>(
            find.byType(ModalBarrier),
          );
          expect(barrier.color, const Color(0xFF123456));
          await tester.tapAt(const Offset(5, 5));
          await tester.pump();
          expect(underlying, 0);
          expect(nav.state.value.stack.isEmpty, dismissible);
          nav.add(const PopOverlayEvent(id: 'modal'));
          await expectLater(route.future, completion(isNull));
        }
      }
    },
  );

  testWidgets(
    'V-T-NV-OVL-001 persistent and debug uncovered regions pass taps through',
    (tester) async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      addTearDown(nav.dispose);
      var taps = 0;
      nav.add(
        PushOverlayEvent(
          PersistentOverlayRoute(id: 'p', builder: (_) => box('p')),
        ),
      );
      nav.add(
        PushOverlayEvent(DebugOverlayRoute(id: 'd', builder: (_) => box('d'))),
      );
      await tester.pumpWidget(
        host(
          nav,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.expand(),
          ),
        ),
      );
      expect(find.byType(ModalBarrier), findsNothing);
      await tester.tapAt(const Offset(700, 500));
      expect(taps, 1);
    },
  );

  testWidgets(
    'V-T-NV-OVL-001 host resubscribes and defers updates during build',
    (tester) async {
      final first = OverlayNavigatorStateMachine();
      final second = OverlayNavigatorStateMachine();
      await first.init();
      await second.init();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await tester.pumpWidget(host(first));
      await tester.pumpWidget(
        host(
          second,
          child: Builder(
            builder: (_) {
              if (second.state.value.stack.isEmpty) {
                second.add(
                  PushOverlayEvent(
                    PersistentOverlayRoute(
                      id: 'during-build',
                      builder: (_) => box('during-build'),
                    ),
                  ),
                );
              }
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('during-build'), findsOneWidget);
      first.add(
        PushOverlayEvent(
          PersistentOverlayRoute(id: 'stale', builder: (_) => box('stale')),
        ),
      );
      await tester.pump();
      expect(find.text('stale'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      second.add(const PopAllOverlayEvent(includePersistent: true));
      expect(tester.takeException(), isNull);
    },
  );
}
