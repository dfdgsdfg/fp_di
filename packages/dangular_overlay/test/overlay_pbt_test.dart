import 'dart:math';

import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

const _seed = 0x6b004;
const _guard = Duration(seconds: 2);
Widget _content(BuildContext context) => const SizedBox();

class _Route extends AppRoute {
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

Future<void> _flush() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.value();
  }
}

void main() {
  for (var trial = 0; trial < 120; trial++) {
    final seed = _seed + trial;
    test('V-T-VR-QL-003 overlays seed=$seed trial=$trial', () async {
      final random = Random(seed);
      final paths = List.generate(3, (i) => PatternPath.root / 'page$i');
      final router = RouterStateMachine(initialRoutes: [_Route('page0')]);
      final nav = OverlayNavigatorStateMachine(debugModeOverride: true);
      await router.init();
      await nav.init();
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
      )..initialize();
      final created = <OverlayRoute<dynamic>>[];
      final completed = <OverlayRoute<dynamic>>{};
      final futures = <Future<dynamic>>[];
      var model = <OverlayRoute<dynamic>>[];
      PatternPath<Object?>? current = paths.first;
      void track(OverlayRoute<dynamic> route) {
        created.add(route);
        futures.add(
          route.future.then((value) {
            completed.add(route);
            return value;
          }),
        );
      }

      void check(int step) {
        expect(
          nav.currentState.stack,
          orderedEquals(model),
          reason: 'stack step=$step',
        );
        final indices = List.generate(model.length, (i) => i)
          ..removeWhere(
            (i) =>
                model[i].allowedRoutes != null &&
                !model[i].allowedRoutes!.contains(current),
          );
        indices.sort((a, b) {
          final lane = model[a].layer.index.compareTo(model[b].layer.index);
          if (lane != 0) return lane;
          final priority = model[a].priority.compareTo(model[b].priority);
          return priority == 0 ? a.compareTo(b) : priority;
        });
        expect(
          nav.currentState.visibleStack,
          orderedEquals(indices.map((i) => model[i])),
          reason: 'visible step=$step',
        );
        for (final route in created.where((r) => !model.contains(r))) {
          expect(
            completed.contains(route),
            isTrue,
            reason: 'unsettled removed ${route.key} step=$step',
          );
        }
      }

      try {
        for (var step = 0; step < 48; step++) {
          final op = (step + trial) % 8;
          if (op < 4) {
            final key = ValueIdentityKey<String>('id${random.nextInt(6)}');
            final priority = random.nextInt(9) - 4;
            final Set<PatternPath<Object?>>? allowed = switch (random.nextInt(
              4,
            )) {
              0 => null,
              1 => <PatternPath<Object?>>{},
              2 => {paths[random.nextInt(paths.length)]},
              _ => {paths[0], paths[2]},
            };
            final dismissible = random.nextBool();
            final OverlayRoute<dynamic> route = switch (op) {
              0 => DialogOverlayRoute<void>(
                key: key,
                builder: _content,
                priority: priority,
                allowedRoutes: allowed,
                barrierDismissible: dismissible,
              ),
              1 => BottomSheetOverlayRoute<void>(
                key: key,
                builder: _content,
                priority: priority,
                allowedRoutes: allowed,
                isDismissible: dismissible,
              ),
              2 => PersistentOverlayRoute(
                key: key,
                builder: _content,
                priority: priority,
                allowedRoutes: allowed,
              ),
              _ => DebugOverlayRoute(
                key: key,
                builder: _content,
                priority: priority,
                allowedRoutes: allowed,
              ),
            };
            track(route);
            model = [...model.where((r) => r.key != key), route];
            await nav.addCompletable(PushOverlayEvent(route));
          } else if (op == 4) {
            final key = ValueIdentityKey<String>('id${random.nextInt(6)}');
            model.removeWhere((r) => r.key == key);
            await nav.addCompletable(PopOverlayEvent(key: key));
          } else if (op == 5) {
            final pinned = random.nextBool();
            final persistent = random.nextBool();
            model.removeWhere(
              (r) => r is PersistentOverlayRoute
                  ? persistent
                  : (!r.isPinned || pinned),
            );
            await nav.addCompletable(
              PopAllOverlayEvent(
                includePinned: pinned,
                includePersistent: persistent,
              ),
            );
          } else if (op == 6) {
            current = random.nextInt(4) == 0
                ? null
                : paths[random.nextInt(paths.length)];
            await nav.addCompletable(RouteChangedOverlayEvent(current));
          } else {
            // Compute the top independently: highest lane, lowest priority,
            // and latest insertion win within a lane.
            final visible = model
                .where(
                  (r) =>
                      r.allowedRoutes == null ||
                      r.allowedRoutes!.contains(current),
                )
                .toList();
            visible.sort((a, b) {
              final lane = a.layer.index.compareTo(b.layer.index);
              if (lane != 0) return lane;
              final priority = b.priority.compareTo(a.priority);
              return priority == 0
                  ? model.indexOf(a).compareTo(model.indexOf(b))
                  : priority;
            });
            final top = visible.isEmpty ? null : visible.last;
            expect(nav.currentState.topVisible, same(top));
            final modal =
                top is DialogOverlayRoute || top is BottomSheetOverlayRoute;
            expect(await mediator.handleSystemBack(), modal);
            final dismiss = switch (top) {
              DialogOverlayRoute(:final barrierDismissible) =>
                barrierDismissible,
              BottomSheetOverlayRoute(:final isDismissible) => isDismissible,
              _ => false,
            };
            if (dismiss) model.remove(top);
          }
          await _flush();
          check(step);
        }
        await nav.dispose();
        await Future.wait(futures).timeout(_guard);
        expect(completed, containsAll(created));
      } finally {
        mediator.dispose();
        await nav.dispose();
        await router.dispose();
      }

      // A separate scheduler phase keeps direct pushes out of the single-active
      // oracle. Unique IDs make overlap observable across app and page targets.
      final scheduledRouter = RouterStateMachine(
        initialRoutes: [_Route('root')],
      );
      final scheduledNav = OverlayNavigatorStateMachine();
      final pages = List.generate(3, (_) => PageOverlayStateMachine());
      await scheduledRouter.init();
      await scheduledNav.init();
      for (final page in pages) {
        await page.init();
      }
      final scheduler = PriorityOverlayScheduler();
      final bridge = RouterOverlayMediator(
        router: scheduledRouter,
        overlayNavigator: scheduledNav,
        scheduler: scheduler,
      );
      final registered = {pages[0], pages[1]};
      for (final page in registered) {
        bridge.registerPageTarget(page);
      }
      bridge.initialize();
      final entries = <OverlaySchedulerRoute>[];
      final scheduledFutures = <Future<dynamic>>[];
      try {
        final first = AppOverlaySchedulerRoute(
          DialogOverlayRoute<void>(
            key: const ValueIdentityKey<String>('blocker'),
            builder: _content,
          ),
        );
        scheduler.enqueue(first);
        scheduledFutures.add(first.route.future);
        for (var i = 0; i < 18; i++) {
          final priority = random.nextInt(7) - 3;
          final OverlaySchedulerRoute entry = random.nextBool()
              ? AppOverlaySchedulerRoute(
                  DialogOverlayRoute<void>(
                    key: ValueIdentityKey<String>('app$i'),
                    builder: _content,
                  ),
                  priority: priority,
                )
              : PageOverlaySchedulerRoute(
                  target: pages[random.nextInt(pages.length)],
                  route: PageOverlayRoute<void>(
                    key: ValueIdentityKey<String>('local$i'),
                    builder: _content,
                  ),
                  priority: priority,
                );
          entries.add(entry);
          scheduledFutures.add(entry.route.future);
          scheduler.enqueue(entry);
          expect(scheduledNav.currentState.stack, [first.route]);
          expect(pages.expand((p) => p.state.value.stack), isEmpty);
        }
        // Kill a registered target while its entries wait behind the blocker.
        await pages[1].dispose();
        await scheduledNav.pop(first.route.key);
        for (var step = 0; step < 20; step++) {
          if (step == 1 + trial % 4) {
            if (random.nextBool()) {
              bridge.unregisterPageTarget(pages[0]);
              registered.remove(pages[0]);
            } else {
              await pages[0].dispose();
            }
          }
          await _flush();
          // Priority ordering uses FIFO ties, independently of the scheduler.
          OverlaySchedulerRoute? expected;
          while (entries.isNotEmpty) {
            var best = 0;
            for (var i = 1; i < entries.length; i++) {
              if (entries[i].priority < entries[best].priority) best = i;
            }
            final next = entries.removeAt(best);
            if (next is PageOverlaySchedulerRoute &&
                (!registered.contains(next.target) || !next.target.isAlive)) {
              continue;
            }
            expected = next;
            break;
          }
          expect(
            scheduler.currentState.active,
            same(expected),
            reason: 'scheduler step=$step',
          );
          final rendered = [
            ...scheduledNav.currentState.stack,
            ...pages.expand(
              (p) => p.isAlive
                  ? p.state.value.stack
                  : <PageOverlayRoute<dynamic>>[],
            ),
          ];
          expect(rendered.length, lessThanOrEqualTo(1));
          expect(
            rendered,
            expected == null ? isEmpty : orderedEquals([expected.route]),
          );
          if (expected == null) {
            expect(scheduler.currentState.pendingCount, 0);
            break;
          }
          if (step == 5 && trial.isEven) {
            scheduler.dispose();
            break;
          }
          switch (expected) {
            case AppOverlaySchedulerRoute(:final route):
              await scheduledNav.pop(route.key);
            case PageOverlaySchedulerRoute(:final target, :final route):
              target.popPageOverlay(route.key);
          }
        }
        scheduler.dispose();
        await Future.wait(scheduledFutures).timeout(_guard);
        await _flush();
        expect(scheduledNav.currentState.stack, isEmpty);
        expect(
          pages.where((p) => p.isAlive).expand((p) => p.state.value.stack),
          isEmpty,
        );
      } finally {
        bridge.dispose();
        scheduler.dispose();
        await scheduledNav.dispose();
        for (final page in pages) {
          await page.dispose();
        }
        await scheduledRouter.dispose();
      }
    });
  }
}
