import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:flutter/material.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';

IdentityKey _k(String value) => ValueIdentityKey<String>(value);

Widget content(String id, {VoidCallback? onTap}) => GestureDetector(
  behavior: HitTestBehavior.opaque,
  onTap: onTap,
  child: SizedBox(width: 80, height: 80, child: Text(id)),
);

Widget host(
  PageOverlayStateMachine page, {
  Widget? child,
  bool owned = false,
  bool useOverlayPortal = false,
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: owned
      ? PageOverlayHost.owned(
          pageOverlay: page,
          useOverlayPortal: useOverlayPortal,
          child: child ?? const SizedBox.expand(),
        )
      : PageOverlayHost(
          pageOverlay: page,
          useOverlayPortal: useOverlayPortal,
          child: child ?? const SizedBox.expand(),
        ),
);

void main() {
  test(
    'V-T-NV-OVL-004 page duplicate replacement, typed pop, popAll and disposal',
    () async {
      final page = PageOverlayStateMachine();
      await page.init();
      expect(page.isAlive, isTrue);
      final a = PageOverlayRoute<int>(
        key: _k('a'),
        builder: (_) => content('a'),
      );
      final b = PageOverlayRoute<int>(
        key: _k('a'),
        builder: (_) => content('b'),
      );
      page.pushPageOverlay(a);
      page.pushPageOverlay(b);
      await expectLater(a.future, completion(isNull));
      expect(page.state.value.stack, [b]);
      expect(() => page.state.value.stack.clear(), throwsUnsupportedError);
      page.popPageOverlay(_k('a'), 123);
      expect(await b.future, 123);
      page.popPageOverlay(_k('unknown'));
      final c = PageOverlayRoute<void>(
        key: _k('c'),
        builder: (_) => content('c'),
      );
      page.pushPageOverlay(c);
      page.popAllPageOverlays();
      await expectLater(c.future, completion(isNull));
      final d = PageOverlayRoute<void>(
        key: _k('d'),
        builder: (_) => content('d'),
      );
      page.pushPageOverlay(d);
      await page.dispose();
      await expectLater(d.future, completion(isNull));
      expect(page.isAlive, isFalse);
      final late = PageOverlayRoute<void>(
        key: _k('late'),
        builder: (_) => content('late'),
      );
      page.pushPageOverlay(late);
      await expectLater(late.future, completion(isNull));
    },
  );

  testWidgets(
    'V-T-NV-OVL-004 route navigator closes local overlay with typed result '
    'and keys widgets via fp_key_flutter',
    (tester) async {
      final page = PageOverlayStateMachine();
      await page.init();
      addTearDown(() => page.isDisposed ? null : page.dispose());
      final local = PageOverlayRoute<String>(
        key: _k('local'),
        builder: (context) => content(
          'local',
          onTap: () =>
              OverlayRouteNavigator.of<String>(context).pop('local-result'),
        ),
      );
      page.pushPageOverlay(local);
      await tester.pumpWidget(host(page));
      expect(find.text('local'), findsOneWidget);

      final navWidget = tester.widget<OverlayRouteNavigator<dynamic>>(
        find.byType(OverlayRouteNavigator<dynamic>),
      );
      final localKey = navWidget.key! as LocalKey;
      final identityKey = localKey.tryToIdentityKey();
      expect(identityKey, isNotNull);
      expect(identityKey!.hasPrefix(_k('local')), isTrue);

      await tester.tap(find.text('local'));
      await tester.pump();
      expect(await local.future, 'local-result');
      expect(find.text('local'), findsNothing);
    },
  );

  testWidgets(
    'V-T-NV-OVL-004 page overlays paint below global persistent surfaces and '
    'dialogs',
    (tester) async {
      final page = PageOverlayStateMachine();
      final nav = OverlayNavigatorStateMachine();
      await page.init();
      await nav.init();
      addTearDown(() => page.isDisposed ? null : page.dispose());
      addTearDown(nav.dispose);
      final taps = <String>[];
      page.pushPageOverlay(
        PageOverlayRoute<void>(
          key: _k('page'),
          builder: (_) => content('page', onTap: () => taps.add('page')),
        ),
      );
      nav.add(
        PushOverlayEvent(
          PersistentOverlayRoute(
            key: _k('persistent'),
            builder: (_) =>
                content('persistent', onTap: () => taps.add('persistent')),
          ),
        ),
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: OverlayHostView(
            overlayNavigator: nav,
            child: PageOverlayHost(
              pageOverlay: page,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.tapAt(const Offset(40, 40));
      expect(taps, ['persistent']);
      nav.add(
        PushOverlayEvent(
          DialogOverlayRoute<void>(
            key: _k('dialog'),
            builder: (_) => content('dialog', onTap: () => taps.add('dialog')),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(const Offset(400, 300));
      expect(taps.last, 'dialog');
      nav.add(const PopAllOverlayEvent(includePersistent: true));
      await tester.pump();
      await tester.tapAt(const Offset(40, 40));
      expect(taps.last, 'page');
      expect(find.text('page'), findsOneWidget);
    },
  );

  testWidgets(
    'V-T-NV-OVL-004 default PageOverlayHost preserves caller-owned machine on '
    'unmount and replacement',
    (tester) async {
      final first = PageOverlayStateMachine();
      final next = PageOverlayStateMachine();
      await first.init();
      await next.init();
      addTearDown(() => first.isDisposed ? null : first.dispose());
      addTearDown(() => next.isDisposed ? null : next.dispose());

      final open = PageOverlayRoute<void>(
        key: _k('open'),
        builder: (_) => content('open'),
      );
      first.pushPageOverlay(open);

      await tester.pumpWidget(host(first));
      expect(find.text('open'), findsOneWidget);

      // Swapping to another machine does not dispose caller-owned `first`.
      await tester.pumpWidget(host(next));
      expect(first.isAlive, isTrue);
      expect(first.isDisposed, isFalse);

      // Unmounting default host does not dispose caller-owned `next`.
      await tester.pumpWidget(const SizedBox());
      expect(next.isAlive, isTrue);
      expect(next.isDisposed, isFalse);

      // Caller explicitly disposes `first`, completing open future with null.
      await first.dispose();
      await expectLater(open.future, completion(isNull));
      expect(first.isAlive, isFalse);
    },
  );

  testWidgets(
    'V-T-NV-OVL-004 PageOverlayHost.owned disposes machine on unmount and '
    'resolves open futures',
    (tester) async {
      final page = PageOverlayStateMachine();
      await page.init();
      addTearDown(() => page.isDisposed ? null : page.dispose());
      final open = PageOverlayRoute<void>(
        key: _k('open'),
        builder: (_) => content('open'),
      );
      page.pushPageOverlay(open);
      await tester.pumpWidget(host(page, owned: true));
      await tester.pumpWidget(const SizedBox());
      await expectLater(open.future, completion(isNull));
      expect(page.isAlive, isFalse);
      final late = PageOverlayRoute<void>(
        key: _k('late'),
        builder: (_) => content('late'),
      );
      page.pushPageOverlay(late);
      await expectLater(late.future, completion(isNull));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'V-T-NV-OVL-004 PageOverlayHost.owned resubscribes, disposes replaced '
    'machine, and defers build-time mutations',
    (tester) async {
      final first = PageOverlayStateMachine();
      final next = PageOverlayStateMachine();
      await first.init();
      await next.init();
      addTearDown(() => first.isDisposed ? null : first.dispose());
      addTearDown(() => next.isDisposed ? null : next.dispose());
      final old = PageOverlayRoute<void>(
        key: _k('old'),
        builder: (_) => content('old'),
      );
      first.pushPageOverlay(old);
      await tester.pumpWidget(host(first, owned: true));
      await tester.pumpWidget(
        host(
          next,
          owned: true,
          child: Builder(
            builder: (_) {
              if (next.state.value.stack.isEmpty) {
                next.pushPageOverlay(
                  PageOverlayRoute<void>(
                    key: _k('build'),
                    builder: (_) => content('build'),
                  ),
                );
              }
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await tester.pump();
      await expectLater(old.future, completion(isNull));
      expect(first.isDisposed, isTrue);
      expect(find.text('old'), findsNothing);
      expect(find.text('build'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'V-T-NV-OVL-006 PageOverlayHost useOverlayPortal teleports above AppBar '
    'and ClipRect while staying below OverlayHostView',
    (tester) async {
      final page = PageOverlayStateMachine();
      final nav = OverlayNavigatorStateMachine();
      await page.init();
      await nav.init();
      addTearDown(() => page.isDisposed ? null : page.dispose());
      addTearDown(nav.dispose);

      final taps = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: OverlayHostView(
            overlayNavigator: nav,
            child: Navigator(
              pages: [
                MaterialPage<void>(
                  child: Scaffold(
                    appBar: AppBar(title: const Text('Clipped AppBar')),
                    body: ClipRect(
                      child: PageOverlayHost(
                        pageOverlay: page,
                        useOverlayPortal: true,
                        child: const Center(child: Text('Body')),
                      ),
                    ),
                  ),
                ),
              ],
              onDidRemovePage: (_) {},
            ),
          ),
        ),
      );

      final coachmark = PageOverlayRoute<String>(
        key: _k('coachmark'),
        builder: (context) => Align(
          alignment: Alignment.topCenter,
          child: GestureDetector(
            onTap: () {
              taps.add('coachmark');
              OverlayRouteNavigator.of<String>(context).pop('done');
            },
            child: const SizedBox(
              width: 160,
              height: 48,
              child: Text('Portal Coachmark'),
            ),
          ),
        ),
      );
      page.pushPageOverlay(coachmark);
      await tester.pump();

      expect(find.text('Portal Coachmark'), findsOneWidget);
      // Coachmark sits at the top (overlapping the AppBar region, y=20)
      // because OverlayPortal teleports out of Scaffold.body / ClipRect.
      final topLeft = tester.getTopLeft(find.text('Portal Coachmark'));
      expect(topLeft.dy, lessThan(40));

      // An app-global dialog still intercepts above the portal coachmark.
      final appDialog = DialogOverlayRoute<void>(
        key: _k('global-dialog'),
        builder: (_) => const Text('Global Modal'),
      );
      await nav.push(appDialog);
      await tester.pump();
      expect(find.text('Global Modal'), findsOneWidget);

      await nav.pop(appDialog.key);
      await tester.pump();

      await tester.tap(find.text('Portal Coachmark'));
      await tester.pump();
      expect(await coachmark.future, 'done');
      expect(taps, ['coachmark']);
      expect(find.text('Portal Coachmark'), findsNothing);
    },
  );

  test('popPageOverlaysByPrefix dismisses matching scoped overlays and honors '
      'IdentityKey.root', () async {
    final page = PageOverlayStateMachine();
    await page.init();
    addTearDown(() => page.isDisposed ? null : page.dispose());

    final flowA = _k('flowA');
    final flowB = _k('flowB');
    final a = PageOverlayRoute<void>(
      key: flowA / _k('a'),
      builder: (_) => content('a'),
    );
    final b = PageOverlayRoute<void>(
      key: flowA / _k('sub') / _k('b'),
      builder: (_) => content('b'),
    );
    final c = PageOverlayRoute<void>(
      key: flowB / _k('c'),
      builder: (_) => content('c'),
    );

    page.pushPageOverlay(a);
    page.pushPageOverlay(b);
    page.pushPageOverlay(c);

    page.popPageOverlaysByPrefix(flowA);
    await expectLater(a.future, completion(isNull));
    await expectLater(b.future, completion(isNull));
    expect(page.state.value.stack, [c]);

    page.popPageOverlaysByPrefix(IdentityKey.root);
    await expectLater(c.future, completion(isNull));
    expect(page.state.value.stack, isEmpty);
  });
}
