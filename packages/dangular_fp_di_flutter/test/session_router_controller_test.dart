import 'dart:async';

import 'package:dangular_fp_di_flutter/dangular_fp_di_flutter.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_di/fp_di.dart';
import 'package:fp_di_flutter/fp_di_flutter.dart';
import 'package:fp_path/fp_path.dart';

final class _Route extends AppRoute {
  _Route(this.key);
  @override
  final String key;
  @override
  CanonicalPath<Object?> get path => (PatternPath.root / key).toCanonical();
  @override
  PatternPath<Object?> get patternPath => path.toPattern();
  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      PageRouteBuilderPage(key: pageKey);
}

class PageRouteBuilderPage extends Page<void> {
  const PageRouteBuilderPage({super.key});
  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    pageBuilder: (_, _, _) => const SizedBox(),
  );
}

final class _SessionValue {}

void main() {
  group('V-T-BD-FPDI-005', () {
    late Scope app;
    late ValueNotifier<Scope> scopes;
    late RouterStateMachine router;
    late FpDiSessionRouterController controller;

    setUp(() async {
      app = Scope();
      await app.initialize();
      scopes = ValueNotifier(app);
      router = RouterStateMachine(initialRoutes: [_Route('root')]);
      await router.init();
      controller = FpDiSessionRouterController(
        appScope: app,
        scopeListenable: scopes,
        rootRouter: router,
      );
    });
    tearDown(() async {
      await controller.closeSession();
      await app.dispose();
      await router.dispose();
      scopes.dispose();
    });

    test(
      'open initializes before publication and exposes session handles',
      () async {
        final gate = Completer<void>();
        final starting = controller.openSession(
          Module(
            components: [
              Component<_SessionValue>(
                dependency: Dependency(
                  create: () async {
                    await gate.future;
                    expect(scopes.value, same(app));
                    expect(controller.hasActiveSession, isFalse);
                    return _SessionValue();
                  },
                ),
              ),
            ],
          ),
        );
        expect(controller, isA<SessionRouterController>());
        final SessionRouterController contract = controller;
        expect(contract.activeSessionRouter, isNull);
        gate.complete();
        final session = await starting;
        expect(scopes.value, same(session));
        expect(controller.activeSessionScope, same(session));
        expect(controller.hasActiveSession, isTrue);
        expect(session.get<_SessionValue>(), isA<_SessionValue>());
        expect(controller.activeSessionRouter!.isDetached, isFalse);
      },
    );

    test('failed initialization leaves publication untouched and disposes '
        'acquired resources', () async {
      var disposed = false;
      final failure = StateError('session init');
      final module = Module(
        components: [
          Component<_SessionValue>(
            dependency: Dependency(
              create: _SessionValue.new,
              dispose: (_) => disposed = true,
            ),
          ),
          Component.effect(
            dependency: Dependency.require<_SessionValue>().map<void>(
              (_) => throw failure,
            ),
          ),
        ],
      );
      await expectLater(
        controller.openSession(module),
        throwsA(
          isA<ActivationException>().having(
            (e) => e.cause,
            'cause',
            same(failure),
          ),
        ),
      );
      expect(disposed, isTrue);
      expect(scopes.value, same(app));
      expect(controller.hasActiveSession, isFalse);
      expect(controller.activeSessionRouter, isNull);
    });

    testWidgets(
      'close detaches and switches synchronously before disposal; concurrent '
      'closes deduplicate',
      (tester) async {
        final gate = Completer<void>();
        var disposalStarted = false;
        var disposals = 0;
        bool? detachedAtDisposal;
        Scope? publishedAtDisposal;
        bool? activeAtDisposal;
        late SessionRouterProxy proxy;
        final session = await controller.openSession(
          Module(
            components: [
              Component<_SessionValue>(
                dependency: Dependency(
                  create: _SessionValue.new,
                  dispose: (_) async {
                    disposalStarted = true;
                    disposals++;
                    detachedAtDisposal = proxy.isDetached;
                    publishedAtDisposal = scopes.value;
                    activeAtDisposal = controller.hasActiveSession;
                    await gate.future;
                  },
                ),
              ),
            ],
          ),
        );
        proxy = controller.activeSessionRouter!;
        await proxy.pushRoute(_Route('session'));
        final before = router.currentState;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ScopeProvider.listenable(
              scope: scopes,
              child: Builder(
                builder: (context) {
                  final value = context.watchMaybeDi<_SessionValue>();
                  return Text(value == null ? 'app' : 'session');
                },
              ),
            ),
          ),
        );
        expect(find.text('session'), findsOneWidget);
        final closing = controller.closeSession();
        expect(proxy.isDetached, isTrue);
        expect(scopes.value, same(app));
        expect(controller.activeSessionScope, isNull);
        expect(identical(closing, controller.closeSession()), isTrue);
        expect(session.isDisposed, isTrue);
        await tester.pump();
        expect(disposalStarted, isTrue);
        expect(detachedAtDisposal, isTrue);
        expect(publishedAtDisposal, same(app));
        expect(activeAtDisposal, isFalse);
        expect(find.text('app'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await proxy.pushRoute(_Route('stale'));
        await proxy.pop();
        expect(router.currentState, same(before));
        gate.complete();
        await closing;
        await controller.closeSession();
        expect(disposals, 1);
        await tester.pumpWidget(const SizedBox());
      },
    );

    test('opening a replacement closes the previous scope first', () async {
      final previous = await controller.openSession(Module(components: []));
      final proxy = controller.activeSessionRouter!;
      final next = await controller.openSession(
        Module(
          components: [
            Component<_SessionValue>(
              dependency: Dependency(
                create: () {
                  expect(previous.isDisposed, isTrue);
                  expect(proxy.isDetached, isTrue);
                  expect(scopes.value, same(app));
                  return _SessionValue();
                },
              ),
            ),
          ],
        ),
      );
      expect(controller.activeSessionScope, same(next));
      expect(scopes.value, same(next));
    });

    test(
      'disposal failure settles concurrent closes and permits another session',
      () async {
        final failure = StateError('release');
        await controller.openSession(
          Module(
            components: [
              Component<_SessionValue>(
                dependency: Dependency(
                  create: _SessionValue.new,
                  dispose: (_) => throw failure,
                ),
              ),
            ],
          ),
        );
        final proxy = controller.activeSessionRouter!;
        final closing = controller.closeSession();
        expect(controller.closeSession(), same(closing));
        expect(scopes.value, same(app));
        expect(proxy.isDetached, isTrue);
        await expectLater(
          closing,
          throwsA(
            isA<DisposeException>().having(
              (e) => e.disposeFailures.single.error,
              'release failure',
              same(failure),
            ),
          ),
        );
        await controller.closeSession();
        final next = await controller.openSession(Module(components: []));
        expect(scopes.value, same(next));
      },
    );
  });
}
