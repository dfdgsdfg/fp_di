import 'dart:async';
import 'dart:math';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

const _seed = 0x6b003;
const _guard = Duration(seconds: 2);

class _Route extends NavigationRoute {
  _Route(this.name) : path = (PatternPath.root / name).toCanonical();
  final String name;
  @override
  IdentityKey get key => ValueIdentityKey<String>(name);
  @override
  final CanonicalPath<Object?> path;
  @override
  PatternPath<Object?> get patternPath => path.toPattern();
  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      RouterModalPage<void>(key: pageKey);
}

class _Custom extends RouterEvent with CompletableEventMixin {
  _Custom(this.route, [this.gate]);
  final NavigationRoute route;
  final Completer<void>? gate;
}

class _CustomCommand extends Command<RouterState, _Custom> {
  const _CustomCommand();
  @override
  Type get eventType => _Custom;
  @override
  FutureOr<void> execute(CommandContext<RouterState, _Custom> context) {
    void emit() => context.emit(
      RouterState(stack: [...context.currentState.stack, context.event.route]),
    );
    final gate = context.event.gate;
    if (gate != null) return gate.future.then((_) => emit());
    emit();
  }
}

void main() {
  for (var trial = 0; trial < 120; trial++) {
    final seed = _seed + trial;
    test('V-T-VR-QL-003 router seed=$seed trial=$trial', () async {
      final random = Random(seed);
      final routes = List.generate(5, (i) => _Route('route$i'));
      final router = RouterStateMachine(
        initialRoutes: [routes.first],
        extraCommands: const [_CustomCommand()],
      );
      await router.init();
      final proxy = RouterProxy(initialRouter: router);
      final futures = <Future<void>>[];
      var model = <NavigationRoute>[routes.first];
      final detachStep = 8 + random.nextInt(10);
      final disposeStep = 22 + random.nextInt(12);
      final gate = Completer<void>();
      var changes = 0;
      final unlisten = router.state.listen((state) {
        changes++;
        expect(
          state.stack,
          isNotEmpty,
          reason: 'seed=$seed emitted empty stack',
        );
      });
      try {
        for (var step = 0; step < 40; step++) {
          if (step == detachStep) await proxy.dispose();
          if (step == disposeStep) {
            // Dispose with both a running custom command and queued events.
            final held = _Custom(routes.last, gate);
            futures.add(router.addCompletable(held));
            futures.add(held.completer.future);
            futures.add(router.addCompletable(PushRouterEvent(routes.first)));
            futures.add(router.addCompletable(const PopRouterEvent()));
            await router.dispose();
            await Future.wait(futures).timeout(_guard);
            gate.complete();
          }
          final NavigationRouter target = random.nextBool() ? router : proxy;
          final inactive =
              router.isDisposed ||
              (identical(target, proxy) && proxy.isDisposed);
          final before = List<NavigationRoute>.of(router.currentState.stack);
          final beforeChanges = changes;
          final route = routes[random.nextInt(routes.length)];
          // Cycle operations, but shuffle their inputs and the dispatch target.
          final operation = (step + trial) % 8;
          late Future<void> done;
          switch (operation) {
            case 0:
            case 1:
              final duplicate = operation == 1;
              final pushed = random.nextBool() ? route : model.last;
              done = target.pushRoute(pushed, allowDuplicate: duplicate);
              if (!inactive && (duplicate || model.last.path != pushed.path)) {
                model.add(pushed);
              }
            case 2:
              done = target.pop();
              if (!inactive && model.length > 1) model.removeLast();
            case 3:
              done = target.popUntil((r) => r.path == route.path);
              if (!inactive) {
                while (model.length > 1 && model.last.path != route.path) {
                  model.removeLast();
                }
              }
            case 4:
              done = target.replaceTop(route);
              if (!inactive) model[model.length - 1] = route;
            case 5:
              final next = List<NavigationRoute>.generate(
                1 + random.nextInt(4),
                (_) => routes[random.nextInt(routes.length)],
              );
              done = target.setStack(next);
              if (!inactive) model = List.of(next);
            case 6:
              final custom = _Custom(route);
              done = target.addCompletable(custom);
              futures.add(custom.completer.future);
              if (!inactive) model.add(route);
            default:
              done = target.addCompletable(PushRouterEvent(route));
              if (!inactive && model.last.path != route.path) model.add(route);
          }
          futures.add(done);
          if (identical(target, proxy) && proxy.isDisposed) {
            // A detached call must settle within one microtask turn.
            var settled = false;
            unawaited(done.then((_) => settled = true));
            await Future<void>.value();
            expect(
              settled,
              isTrue,
              reason: 'detached step=$step operation=$operation',
            );
          }
          await done.timeout(_guard);
          expect(
            router.currentState.stack,
            orderedEquals(model),
            reason: 'step=$step operation=$operation',
          );
          expect(router.currentState.stack, isNotEmpty);
          if (inactive) {
            expect(router.currentState.stack, orderedEquals(before));
            expect(changes, beforeChanges);
          }
          if (!router.isDisposed) {
            final length = router.currentState.length;
            final duplicate = router.pushRoute(
              router.currentState.currentRoute,
            );
            futures.add(duplicate);
            await duplicate.timeout(_guard);
            expect(router.currentState.length, length);
          }
        }
        // Exercise every proxy entry point after detachment, including add().
        await proxy.dispose();
        final frozen = router.currentState;
        final count = changes;
        proxy.add(PushRouterEvent(routes.first));
        await Future.wait([
          proxy.pushRoute(routes.last, allowDuplicate: true),
          proxy.pop(),
          proxy.popUntil((_) => false),
          proxy.replaceTop(routes.last),
          proxy.setStack([routes.last]),
          proxy.addCompletable(_Custom(routes.last)),
          ...futures,
        ]).timeout(_guard);
        expect(router.currentState, same(frozen));
        expect(changes, count);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await router.dispose();
        unlisten();
      }
    });
  }
}
