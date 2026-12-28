import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

IdentityKey _k(String value) => ValueIdentityKey<String>(value);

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
        key: _k('d2'),
        builder: (_) => box('d2'),
        priority: 2,
      ),
      PersistentOverlayRoute(key: _k('p'), builder: (_) => box('p')),
      BottomSheetOverlayRoute<void>(key: _k('s'), builder: (_) => box('s')),
      DialogOverlayRoute<void>(
        key: _k('d0'),
        builder: (_) => box('d0'),
        allowedRoutes: {a},
      ),
      DialogOverlayRoute<void>(
        key: _k('never'),
        builder: (_) => box('never'),
        allowedRoutes: {},
      ),
    ];
    for (final r in routes) {
      nav.add(PushOverlayEvent(r));
    }
    nav.add(RouteChangedOverlayEvent(a));
    expect(nav.state.value.visibleStack.map((r) => r.key), [
      _k('p'),
      _k('s'),
      _k('d0'),
      _k('d2'),
    ]);
    expect(nav.state.value.paintStack.map((r) => r.key), [
      _k('p'),
      _k('s'),
      _k('d2'),
      _k('d0'),
    ]);
    expect(nav.state.value.topVisible?.key, _k('d0'));
    expect(() => nav.state.value.stack.clear(), throwsUnsupportedError);
    expect(() => nav.state.value.visibleStack.clear(), throwsUnsupportedError);
    nav.add(RouteChangedOverlayEvent(b));
    expect(nav.state.value.visibleStack.any((r) => r.key == _k('d0')), isFalse);
    nav.add(RouteChangedOverlayEvent(PatternPath.root / 'a'));
    expect(nav.state.value.visibleStack.any((r) => r.key == _k('d0')), isTrue);
    nav.add(const RouteChangedOverlayEvent(null));
    expect(nav.state.value.visibleStack.map((r) => r.key), [
      _k('p'),
      _k('s'),
      _k('d2'),
    ]);
  });

  test(
    'V-T-NV-OVL-001 replace, typed pop, lazy and idempotent results, dispose',
    () async {
      final nav = OverlayNavigatorStateMachine();
      expect(
        () =>
            nav.add(const PopOverlayEvent(key: ValueIdentityKey<String>('x'))),
        throwsStateError,
      );
      await nav.init();
      final old = DialogOverlayRoute<int>(
        key: _k('same'),
        builder: (_) => box('old'),
      );
      final next = DialogOverlayRoute<int>(
        key: _k('same'),
        builder: (_) => box('new'),
      );
      nav.add(PushOverlayEvent(old));
      nav.add(PushOverlayEvent(next));
      await expectLater(old.future, completion(isNull));
      expect(nav.state.value.stack, [next]);
      nav.add(
        const PopOverlayEvent(
          key: ValueIdentityKey<String>('same'),
          result: 42,
        ),
      );
      expect(await next.future, 42);
      next.onDismiss(9);
      expect(await next.future, 42);
      nav.add(const PopOverlayEvent(key: ValueIdentityKey<String>('missing')));
      final outstanding = DialogOverlayRoute<String>(
        key: _k('last'),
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
          final p = PersistentOverlayRoute(
            key: _k('p'),
            builder: (_) => box('p'),
          );
          final pin = DialogOverlayRoute<void>(
            key: _k('pin'),
            builder: (_) => box('pin'),
            isPinned: true,
          );
          final d = DialogOverlayRoute<void>(
            key: _k('d'),
            builder: (_) => box('d'),
          );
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

  testWidgets(
    'V-T-NV-OVL-001 custom OverlayRoute contract drives OverlayHostView '
    'default barrier, alignment, and dismissal without concrete UI switching',
    (tester) async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      addTearDown(nav.dispose);

      final custom = _CustomBarrierRoute(
        key: _k('custom-drawer'),
        builder: (_) => box('drawer'),
        userDismissResult: 'swiped-out',
      );
      await nav.push(custom);
      await tester.pumpWidget(host(nav));

      final align = tester.widget<Align>(find.byType(Align));
      expect(align.alignment, Alignment.centerRight);
      final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier));
      expect(barrier.dismissible, isTrue);
      expect(barrier.color, const Color(0x44000000));

      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(await custom.future, 'swiped-out');
      expect(nav.currentState.stack, isEmpty);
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
        key: _k('low'),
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
            key: _k('high'),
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
              key: _k(id),
              builder: (_) => box(id, onTap: () => taps.add(id)),
            ),
          ),
        );
      }
      expect(nav.state.value.visibleStack.map((r) => r.key), [
        _k('old'),
        _k('new'),
      ]);
      expect(nav.state.value.topVisible?.key, _k('new'));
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
                  key: _k('modal'),
                  isDismissible: dismissible,
                  barrierColor: const Color(0xFF123456),
                  builder: (_) => box('sheet'),
                )
              : DialogOverlayRoute<void>(
                  key: _k('modal'),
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
          nav.add(
            const PopOverlayEvent(key: ValueIdentityKey<String>('modal')),
          );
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
          PersistentOverlayRoute(key: _k('p'), builder: (_) => box('p')),
        ),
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
                      key: _k('during-build'),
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
          PersistentOverlayRoute(
            key: _k('stale'),
            builder: (_) => box('stale'),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('stale'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      second.add(const PopAllOverlayEvent(includePersistent: true));
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'popByPrefix dismisses scoped overlays while honoring pinned, persistent, '
    'and root identity',
    () async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      addTearDown(nav.dispose);

      final flowA = _k('flowA');
      final flowB = _k('flowB');
      final step1 = DialogOverlayRoute<void>(
        key: flowA / _k('step1'),
        builder: (_) => box('step1'),
      );
      final step2 = BottomSheetOverlayRoute<void>(
        key: flowA / _k('nested') / _k('step2'),
        builder: (_) => box('step2'),
      );
      final pinned = DialogOverlayRoute<void>(
        key: flowA / _k('pinned'),
        isPinned: true,
        builder: (_) => box('pinned'),
      );
      final persistent = PersistentOverlayRoute(
        key: flowA / _k('persistent'),
        builder: (_) => box('persistent'),
      );
      final other = DialogOverlayRoute<void>(
        key: flowB / _k('step1'),
        builder: (_) => box('other'),
      );

      for (final r in <OverlayRoute<dynamic>>[
        step1,
        step2,
        pinned,
        persistent,
        other,
      ]) {
        await nav.push(r);
      }

      await nav.popByPrefix(flowA);
      await expectLater(step1.future, completion(isNull));
      await expectLater(step2.future, completion(isNull));
      expect(nav.currentState.stack, [pinned, persistent, other]);

      await nav.popByPrefix(flowA, includePinned: true);
      await expectLater(pinned.future, completion(isNull));
      expect(nav.currentState.stack, [persistent, other]);

      await nav.popByPrefix(flowA, includePersistent: true);
      await expectLater(persistent.future, completion(isNull));
      expect(nav.currentState.stack, [other]);

      await nav.popByPrefix(
        IdentityKey.root,
        includePinned: true,
        includePersistent: true,
      );
      await expectLater(other.future, completion(isNull));
      expect(nav.currentState.stack, isEmpty);
    },
  );

  test('OverlayNavigatorStateMachine and PageOverlayStateMachine unwrap '
      'DelegatableEvent during live dispatch', () async {
    final nav = OverlayNavigatorStateMachine();
    final page = PageOverlayStateMachine();
    await nav.init();
    await page.init();
    addTearDown(() async {
      await nav.dispose();
      await page.dispose();
    });

    final dialog = DialogOverlayRoute<String>(
      key: _k('delegated-dialog'),
      builder: (_) => box('delegated'),
    );
    nav.add(_DelegatedOverlayEvent(PushOverlayEvent(dialog)));
    await Future<void>.value();
    expect(nav.currentState.stack, [dialog]);

    nav.add(
      _DelegatedOverlayEvent(
        PopOverlayEvent(key: _k('delegated-dialog'), result: 'ok'),
      ),
    );
    expect(await dialog.future, 'ok');
    expect(nav.currentState.stack, isEmpty);

    final tip = PageOverlayRoute<String>(
      key: _k('delegated-tip'),
      builder: (_) => box('tip'),
    );
    page.add(_DelegatedPageOverlayEvent(PushPageOverlayEvent(tip)));
    await Future<void>.value();
    expect(page.state.value.stack, [tip]);

    page.add(
      _DelegatedPageOverlayEvent(
        PopPageOverlayEvent(_k('delegated-tip'), 'done'),
      ),
    );
    expect(await tip.future, 'done');
    expect(page.state.value.stack, isEmpty);
  });
}

final class _DelegatedOverlayEvent extends OverlayNavigatorEvent
    implements DelegatableEvent<Object> {
  const _DelegatedOverlayEvent(this.event);

  @override
  final OverlayNavigatorEvent event;
}

final class _DelegatedPageOverlayEvent extends PageOverlayEvent
    implements DelegatableEvent<Object> {
  const _DelegatedPageOverlayEvent(this.event);

  @override
  final PageOverlayEvent event;
}

final class _CustomBarrierRoute extends OverlayRoute<String> {
  _CustomBarrierRoute({
    required this.key,
    required this.builder,
    this.userDismissResult,
  });

  @override
  final IdentityKey key;

  @override
  final WidgetBuilder builder;

  @override
  final String? userDismissResult;

  @override
  OverlayLayer get layer => OverlayLayer.dialog;

  @override
  bool get hasBarrier => true;

  @override
  bool get isUserDismissible => true;

  @override
  Color get barrierColor => const Color(0x44000000);

  @override
  AlignmentGeometry get defaultAlignment => Alignment.centerRight;
}
