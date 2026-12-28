import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

class TestRoute extends NavigationRoute {
  TestRoute(this.name, {CanonicalPath<Object?>? path, this.child})
    : path = path ?? (PatternPath.root / name).toCanonical();
  final String name;
  @override
  IdentityKey get key => ValueIdentityKey<String>(name);
  @override
  final CanonicalPath<Object?> path;
  final Widget? child;
  @override
  PatternPath<Object?> get patternPath => path.toPattern();
  @override
  Page<dynamic> buildPage(LocalKey pageKey) => PageRouteBuilderPage(
    key: pageKey,
    name: name,
    child: child ?? Text(name, textDirection: TextDirection.ltr),
  );
}

class PageRouteBuilderPage extends Page<void> {
  const PageRouteBuilderPage({
    required super.key,
    required super.name,
    required this.child,
  });
  final Widget child;
  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    transitionDuration: const Duration(milliseconds: 100),
    reverseTransitionDuration: const Duration(milliseconds: 100),
    pageBuilder: (_, _, _) => child,
  );
}

final class _AwaitedPush extends RouterEvent with CompletableEventMixin {
  _AwaitedPush(this.route, {this.gate, this.fail = false, super.policy});
  final NavigationRoute route;
  final Completer<void>? gate;
  final bool fail;
}

final class _GatedCommand extends Command<RouterState, _AwaitedPush> {
  _GatedCommand(this.started);
  final List<IdentityKey> started;
  @override
  Type get eventType => _AwaitedPush;
  @override
  Future<void> execute(
    CommandContext<RouterState, _AwaitedPush> context,
  ) async {
    started.add(context.event.route.key);
    if (context.event.gate != null) await context.event.gate!.future;
    if (context.event.fail) throw StateError('Command failed');
    context.emit(
      RouterState(stack: [...context.currentState.stack, context.event.route]),
    );
  }
}

final class ObservedRouter extends RouterStateMachine {
  ObservedRouter({
    required super.initialRoutes,
    super.extraCommands,
    super.parser,
    super.resolver,
  });
  final errors = <Object>[];
  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

class CustomRouterEvent extends RouterEvent {
  CustomRouterEvent(this.route, {this.gate});
  final NavigationRoute route;
  final Completer<void>? gate;
}

class CustomRouterCommand extends Command<RouterState, CustomRouterEvent> {
  @override
  Type get eventType => CustomRouterEvent;
  @override
  Future<void> execute(CommandContext<RouterState, CustomRouterEvent> c) async {
    await c.event.gate?.future;
    c.emit(RouterState(stack: [...c.currentState.stack, c.event.route]));
  }
}

class ExtendedRouter extends RouterStateMachine {
  ExtendedRouter({required super.initialRoutes, super.extraCommands});
}

void main() {
  test(
    "V-T-NV-RTR-005 custom events and plain router subclass share FIFO",
    () async {
      final gate = Completer<void>();
      final router = ExtendedRouter(
        initialRoutes: [TestRoute("root")],
        extraCommands: [CustomRouterCommand()],
      );
      await router.init();
      addTearDown(router.dispose);
      var settled = false;
      final custom = router
          .addCompletable(CustomRouterEvent(TestRoute("custom"), gate: gate))
          .then((_) => settled = true);
      final builtIn = router.pushRoute(TestRoute("built-in"));
      await Future<void>.delayed(Duration.zero);
      expect(settled, isFalse);
      expect(router.currentState.length, 1);
      gate.complete();
      await Future.wait([custom, builtIn]);
      expect(settled, isTrue);
      expect(router.currentState.stack.map((route) => route.key), const [
        ValueIdentityKey<String>('root'),
        ValueIdentityKey<String>('custom'),
        ValueIdentityKey<String>('built-in'),
      ]);
    },
  );

  test(
    'V-T-NV-RTR-001 mutations preserve stack invariants and deduplicate',
    () async {
      final root = TestRoute('root');
      final router = ObservedRouter(initialRoutes: [root]);
      await router.init();
      addTearDown(router.dispose);
      expect(() => RouterState(stack: []), throwsArgumentError);
      expect(() => router.currentState.stack.clear(), throwsUnsupportedError);
      await router.pop();
      expect(router.currentState.length, 1);
      final a = TestRoute('a');
      await router.pushRoute(a);
      await router.pushRoute(TestRoute('another-key', path: a.path));
      expect(router.currentState.length, 2);
      await router.pushRoute(a, allowDuplicate: true);
      expect(router.currentState.length, 3);
      await router.replaceTop(TestRoute('b'));
      expect(
        router.currentState.currentRoute.key,
        const ValueIdentityKey<String>('b'),
      );
      await router.popUntil(
        (route) => route.key == const ValueIdentityKey<String>('a'),
      );
      expect(router.currentState.length, 2);
      await router.popUntil((route) => false);
      expect(router.currentState.stack, [root]);
      await router.setStack([root, a]);
      await router.setStack([]);
      expect(router.errors.single, isArgumentError);
      expect(router.currentState.stack, [root, a]);
      expect(router.currentState.currentPath, a.path);
      expect(router.currentState.currentPatternPath, a.patternPath);
    },
  );

  test('V-T-NV-RTR-001 FIFO queue serializes different event types', () async {
    final gate = Completer<void>();
    final started = <IdentityKey>[];
    final router = ObservedRouter(
      initialRoutes: [TestRoute('root')],
      extraCommands: [_GatedCommand(started)],
    );
    await router.init();
    addTearDown(router.dispose);
    final event = _AwaitedPush(TestRoute('a'), gate: gate);
    final first = router.addCompletable(event);
    final second = router.pushRoute(TestRoute('b'));
    final third = router.pop();
    expect(started, const [ValueIdentityKey<String>('a')]);
    expect(router.currentState.length, 1);
    gate.complete();
    await Future.wait([first, second, third, event.completer.future]);
    expect(router.currentState.stack.map((r) => r.key), const [
      ValueIdentityKey<String>('root'),
      ValueIdentityKey<String>('a'),
    ]);
  });

  test(
    'V-T-NV-RTR-001 restartable supersedes queued same-type work only',
    () async {
      final gate = Completer<void>();
      final started = <IdentityKey>[];
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        extraCommands: [_GatedCommand(started)],
      );
      await router.init();
      addTearDown(router.dispose);
      final active = _AwaitedPush(TestRoute('active'), gate: gate);
      final stale = _AwaitedPush(TestRoute('stale'));
      final latest = _AwaitedPush(
        TestRoute('latest'),
        policy: RouterQueuePolicy.restartable,
      );
      final first = router.addCompletable(active);
      final staleFuture = router.addCompletable(stale);
      final other = router.pushRoute(TestRoute('other'));
      final last = router.addCompletable(latest);
      await Future.wait([staleFuture, stale.completer.future]);
      expect(started, const [ValueIdentityKey<String>('active')]);
      gate.complete();
      await Future.wait([
        first,
        other,
        last,
        active.completer.future,
        latest.completer.future,
      ]);
      expect(started, const [
        ValueIdentityKey<String>('active'),
        ValueIdentityKey<String>('latest'),
      ]);
      expect(router.currentState.stack.map((r) => r.key), const [
        ValueIdentityKey<String>('root'),
        ValueIdentityKey<String>('active'),
        ValueIdentityKey<String>('other'),
        ValueIdentityKey<String>('latest'),
      ]);
    },
  );

  test(
    'V-T-NV-RTR-001 droppable settles while same type is active or queued',
    () async {
      final gate = Completer<void>();
      final started = <IdentityKey>[];
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        extraCommands: [_GatedCommand(started)],
      );
      await router.init();
      addTearDown(router.dispose);
      final first = router.addCompletable(
        _AwaitedPush(TestRoute('active'), gate: gate),
      );
      final dropped = _AwaitedPush(
        TestRoute('dropped'),
        policy: RouterQueuePolicy.droppable,
      );
      await router.addCompletable(dropped);
      await dropped.completer.future;
      final queued = router.pushRoute(TestRoute('queued'));
      await router.pushRoute(
        TestRoute('drop-queued'),
        policy: RouterQueuePolicy.droppable,
      );
      gate.complete();
      await Future.wait([first, queued]);
      expect(router.currentState.stack.map((r) => r.key), const [
        ValueIdentityKey<String>('root'),
        ValueIdentityKey<String>('active'),
        ValueIdentityKey<String>('queued'),
      ]);
    },
  );

  test(
    'V-T-NV-RTR-001 errors and disposal settle active and pending futures',
    () async {
      final gate = Completer<void>();
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        extraCommands: [_GatedCommand([])],
      );
      await router.init();
      final bad = _AwaitedPush(TestRoute('bad'), fail: true);
      await router.addCompletable(bad);
      await bad.completer.future;
      expect(router.errors.single, isStateError);
      final active = _AwaitedPush(TestRoute('late'), gate: gate);
      final queued = _AwaitedPush(TestRoute('queued'));
      final futures = [
        router.addCompletable(active),
        router.addCompletable(queued),
      ];
      await router.dispose();
      await Future.wait([
        ...futures,
        active.completer.future,
        queued.completer.future,
      ]);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      await router.pushRoute(TestRoute('disposed'));
      expect(router.currentState.length, 1);
    },
  );

  test('parentCancelToken cancellation settles active and queued futures '
      'without dispose', () async {
    final parent = CancelSource();
    final gate = Completer<void>();
    final router = RouterStateMachine(
      initialRoutes: [TestRoute('root')],
      parentCancelToken: parent.token,
      extraCommands: [_GatedCommand([])],
    );
    await router.init();
    addTearDown(router.dispose);
    final active = _AwaitedPush(TestRoute('active'), gate: gate);
    final queued = _AwaitedPush(TestRoute('queued'));
    final futures = [
      router.addCompletable(active),
      router.addCompletable(queued),
    ];
    parent.cancel(const ExternalCancelReason('logout'));
    await Future.wait([
      ...futures,
      active.completer.future,
      queued.completer.future,
    ]);
    expect(router.isDisposed, isFalse);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(router.currentState.stack.map((r) => r.key), const [
      ValueIdentityKey<String>('root'),
    ]);
  });

  test(
    're-entrant pushRoute inside state listener keeps strict FIFO order',
    () async {
      final router = ObservedRouter(initialRoutes: [TestRoute('root')]);
      await router.init();
      addTearDown(router.dispose);
      var pushedFollowUp = false;
      final observedTops = <IdentityKey>[];
      final unlisten = router.state.listen((state) {
        observedTops.add(state.currentRoute.key);
        if (!pushedFollowUp &&
            state.currentRoute.key == const ValueIdentityKey<String>('first')) {
          pushedFollowUp = true;
          router.add(PushRouterEvent(TestRoute('second')));
        }
      });
      addTearDown(unlisten);
      await router.pushRoute(TestRoute('first'));
      expect(observedTops, const [
        ValueIdentityKey<String>('first'),
        ValueIdentityKey<String>('second'),
      ]);
      expect(router.currentState.stack.map((r) => r.key), const [
        ValueIdentityKey<String>('root'),
        ValueIdentityKey<String>('first'),
        ValueIdentityKey<String>('second'),
      ]);
    },
  );
}
