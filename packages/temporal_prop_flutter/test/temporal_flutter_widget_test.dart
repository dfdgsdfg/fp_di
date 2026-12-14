import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

import '../example/example.dart' as example_app;

final class _CounterWidgetVM
    with TemporalHostMixin<int, String, String, void, void> {
  final bool strongLiveness;
  final Duration? busyTimeout;
  int count = 0;

  _CounterWidgetVM({this.strongLiveness = false, this.busyTimeout}) {
    initTemporalMonitor(initialState: count);
  }

  @override
  TemporalSpec<int, String, String, void, void> get temporalSpec =>
      TemporalSpec.all([
        TemporalSpec.invariant(
          'noSyncNotifDuringBuild',
          when: (s) => s.widget?.isBuilding == true,
          holds: (s) => s.notification == null,
        ),
        TemporalSpec.invariant(
          'noLeakedTimersOnDispose',
          when: (s) => s.widget?.isDisposed == true && s.asyncEnv != null,
          holds: (s) => s.asyncEnv!.activeTimers == 0,
        ),
        TemporalSpec.invariant(
          'noPendingMicrotasksOnDispose',
          when: (s) => s.widget?.isDisposed == true && s.asyncEnv != null,
          holds: (s) => s.asyncEnv!.pendingMicrotasks == 0,
        ),
        TemporalSpec.leadsTo(
          'busyResolves',
          trigger: (s) => s.status.isBusy,
          target: (s) => s.status.isIdle,
          within: busyTimeout,
          allowDispose: !strongLiveness,
        ),
      ], debugLabel: 'CounterWidgetVM');

  void emitNotification(String msg) {
    recordTemporal((m) => m.onNotification(msg));
  }

  void startBusy() {
    recordTemporal((m) => m.onTransitionStatus(TemporalTransitionStatus.busy));
  }

  void finishBusy() {
    recordTemporal((m) => m.onTransitionStatus(TemporalTransitionStatus.idle));
  }

  void dispose() => disposeTemporalMonitor();
}

final class _OrderProbeVM
    with TemporalHostMixin<int, String, String, void, void> {
  final List<int> observedSteps;
  _OrderProbeVM({required this.observedSteps}) {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, String, String, void, void> get temporalSpec =>
      TemporalSpec.all([
        TemporalSpec.leadsTo(
          'busyResolves',
          trigger: (s) => s.status.isBusy,
          target: (s) => s.status.isIdle,
          within: const Duration(seconds: 5),
          allowDispose: true,
        ),
        TemporalSpec.invariant(
          'orderObserver',
          holds: (s) {
            observedSteps.add(s.stepIndex);
            return true;
          },
        ),
        TemporalSpec.invariant(
          'noLeakedTimersOnDispose',
          when: (s) => s.widget?.isDisposed == true && s.asyncEnv != null,
          holds: (s) => s.asyncEnv!.activeTimers == 0,
        ),
      ]);

  void startBusy() => recordTemporal(
    (m) => m.onTransitionStatus(TemporalTransitionStatus.busy),
  );

  void dispose() => disposeTemporalMonitor();
}

final class _ThrowingAsyncVM
    with TemporalHostMixin<int, String, String, void, void> {
  bool forbidCreate = false;
  bool forbidCancel = false;

  _ThrowingAsyncVM() {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, String, String, void, void> get temporalSpec =>
      TemporalSpec.all([
        TemporalSpec.invariant(
          'noCreateWhileForbidden',
          when: (s) => forbidCreate && (s.label?.contains('create') ?? false),
          holds: (_) => false,
        ),
        TemporalSpec.invariant(
          'noCancelWhileForbidden',
          when: (s) => forbidCancel && (s.label?.contains('cancel') ?? false),
          holds: (_) => false,
        ),
      ]);

  void dispose() => disposeTemporalMonitor();
}

final class _InitThrowVM
    with TemporalHostMixin<int, String, String, void, void> {
  _InitThrowVM() {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, String, String, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        'forbidInitState',
        when: (s) => s.label == 'widget.initState',
        holds: (_) => false,
      );

  void dispose() => disposeTemporalMonitor();
}

void main() {
  group('temporal_prop_flutter core observers (opted-in)', () {
    setUp(() => TemporalRegistry.enabled = true);
    tearDown(() => TemporalRegistry.enabled = false);

    testWidgets('microtask tracking distinguishes queued work at disposal', (
      tester,
    ) async {
      for (final drain in [false, true]) {
        final violations = await TemporalTestZone.capture(() async {
          final vm = _CounterWidgetVM();
          final observer =
              TemporalWidgetObserver<int, String, String, void, void>(host: vm)
                ..attach();
          TemporalAsyncZone.run<void, int, String, String, void, void>(vm, () {
            scheduleMicrotask(() {});
          });
          if (drain) await tester.pump();
          observer.detach();
          await tester.pump();
          vm.dispose();
        });
        if (drain) {
          expect(violations, isEmpty);
        } else {
          expect(
            violations,
            containsTemporalViolation(
              propertyName: 'noPendingMicrotasksOnDispose',
            ),
          );
        }
      }
    });

    testWidgets('periodic callbacks cancel the tracked timer', (tester) async {
      final vm = _CounterWidgetVM();
      TemporalAsyncZone.run<void, int, String, String, void, void>(vm, () {
        Timer.periodic(const Duration(seconds: 1), (timer) => timer.cancel());
      });
      await tester.pump(const Duration(seconds: 1));
      expect(
        TemporalRegistry.monitorOf<int, String, String, void, void>(
          vm,
        )!.trace.last.asyncEnv!.activeTimers,
        0,
      );
      vm.dispose();
    });

    testWidgets('microtasks publish positive and idle counts', (tester) async {
      final vm = _CounterWidgetVM();
      final monitor =
          TemporalRegistry.monitorOf<int, String, String, void, void>(vm)!;
      TemporalAsyncZone.run<void, int, String, String, void, void>(vm, () {
        scheduleMicrotask(() {});
      });
      expect(monitor.trace.last.asyncEnv?.pendingMicrotasks, 1);
      await tester.pump();
      expect(monitor.trace.last.asyncEnv?.pendingMicrotasks, 0);
      vm.dispose();
    });

    testWidgets('overlapping and nested zones aggregate resources once', (
      tester,
    ) async {
      final vm = _CounterWidgetVM();
      final monitor =
          TemporalRegistry.monitorOf<int, String, String, void, void>(vm)!;
      late Timer first;
      TemporalAsyncZone.run<void, int, String, String, void, void>(vm, () {
        first = Timer(const Duration(days: 1), () {});
      });
      TemporalAsyncZone.run<void, int, String, String, void, void>(vm, () {
        TemporalAsyncZone.run<void, int, String, String, void, void>(vm, () {
          final second = Timer(const Duration(days: 1), () {});
          expect(monitor.trace.last.asyncEnv!.activeTimers, 2);
          second.cancel();
        });
      });
      expect(monitor.trace.last.asyncEnv!.activeTimers, 1);
      first.cancel();
      expect(monitor.trace.last.asyncEnv!.activeTimers, 0);
      vm.dispose();
    });

    testWidgets('widget parameter clears to null', (tester) async {
      final vm = _CounterWidgetVM();
      Widget scope(Object? key) =>
          TemporalWidgetScope<int, String, String, void, void>(
            host: vm,
            paramKey: key,
            builder: (_) => const SizedBox(),
          );
      await tester.pumpWidget(scope('old'));
      await tester.pumpWidget(scope(null));
      expect(
        TemporalRegistry.monitorOf<int, String, String, void, void>(
          vm,
        )!.trace.last.widget!.paramKey,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      vm.dispose();
    });

    testWidgets(
      'Neon F1: TemporalAsyncZone ignores TemporalMonitor internal within '
      'timers and preserves step order',
      (tester) async {
        final observedSteps = <int>[];
        final vm = _OrderProbeVM(observedSteps: observedSteps);
        final violations = await TemporalTestZone.capture(() async {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: TemporalWidgetScope<int, String, String, void, void>(
                host: vm,
                builder: (_) => const SizedBox.shrink(),
              ),
            ),
          );
          TemporalAsyncZone.run<void, int, String, String, void, void>(vm, () {
            vm.startBusy();
          });
          await tester.pumpWidget(const SizedBox.shrink());
          vm.dispose();
        });
        expect(violations, isEmpty);
        for (var i = 1; i < observedSteps.length; i++) {
          expect(observedSteps[i], greaterThan(observedSteps[i - 1]));
        }
      },
    );

    testWidgets(
      'Neon F2: throwing publish rolls back counters and cancels underlying '
      'periodic timer',
      (tester) async {
        final vm = _ThrowingAsyncVM();
        late Timer timer;
        var ticks = 0;

        // 1. Creation publish throws: counter must roll back to 0.
        vm.forbidCreate = true;
        expect(
          () => TemporalAsyncZone.run<void, int, String, String, void, void>(
            vm,
            () {
              Timer(const Duration(seconds: 1), () {});
            },
          ),
          throwsA(isA<TemporalViolation>()),
        );
        vm.forbidCreate = false;

        // 2. Cancel publish throws: the periodic timer must still cancel.
        TemporalAsyncZone.run<void, int, String, String, void, void>(vm, () {
          timer = Timer.periodic(
            const Duration(milliseconds: 100),
            (_) => ticks++,
          );
        });
        vm.forbidCancel = true;
        expect(() => timer.cancel(), throwsA(isA<TemporalViolation>()));
        expect(timer.isActive, isFalse);
        await tester.pump(const Duration(milliseconds: 350));
        expect(ticks, 0);
        vm.dispose();
      },
    );

    testWidgets(
      'Neon F3: TemporalWidgetScope does not leak observer when attach() '
      'throws',
      (tester) async {
        final vm = _InitThrowVM();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<int, String, String, void, void>(
              host: vm,
              builder: (_) => const SizedBox.shrink(),
            ),
          ),
        );
        expect(tester.takeException(), isA<TemporalViolation>());

        // Unmount widget completely; lifecycle events must not reach the host.
        await tester.pumpWidget(const SizedBox.shrink());
        final monitor =
            TemporalRegistry.monitorOf<int, String, String, void, void>(vm)!;
        final stepsAfterUnmount = monitor.currentStepIndex;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        expect(monitor.currentStepIndex, stepsAfterUnmount);
        vm.dispose();
      },
    );
  });

  group('temporal_prop_flutter widget_test integration', () {
    setUp(() => TemporalRegistry.enabled = true);
    tearDown(() => TemporalRegistry.enabled = false);

    testWidgets('tracks full widget lifecycle and passes clean flow', (
      tester,
    ) async {
      final vm = _CounterWidgetVM();

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TemporalWidgetScope<int, String, String, void, void>(
            host: vm,
            paramKey: 'ep-1',
            builder: (_) => const Text('ep-1'),
          ),
        ),
      );
      await tester.pump();

      // Update paramKey (in-place hop)
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TemporalWidgetScope<int, String, String, void, void>(
            host: vm,
            paramKey: 'ep-2',
            builder: (_) => const Text('ep-2'),
          ),
        ),
      );
      await tester.pump();

      // Simulate app background -> foreground
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      // Unmount widget & dispose VM
      await tester.pumpWidget(const SizedBox.shrink());
      vm.dispose();

      final monitor =
          TemporalRegistry.monitorOf<int, String, String, void, void>(vm);
      expect(monitor, isNull); // detached on dispose
    });

    testWidgets('catches synchronous notification emitted during build phase', (
      tester,
    ) async {
      final violations = await TemporalTestZone.capture(() async {
        final vm = _CounterWidgetVM();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<int, String, String, void, void>(
              host: vm,
              builder: (_) {
                // Bug: synchronously emitting a notification inside build()!
                vm.emitNotification('navigate_now');
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        vm.dispose();
      });

      expect(
        violations,
        containsTemporalViolation(propertyName: 'noSyncNotifDuringBuild'),
      );
    });

    testWidgets(
      'FakeAsync deterministically triggers within: Duration timeout',
      (tester) async {
        final violations = await TemporalTestZone.capture(() async {
          final vm = _CounterWidgetVM(busyTimeout: const Duration(seconds: 5));
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: TemporalWidgetScope<int, String, String, void, void>(
                host: vm,
                builder: (_) => const SizedBox.shrink(),
              ),
            ),
          );

          vm.startBusy();
          // Virtual time advances 6 seconds instantly via FakeAsync!
          await tester.pump(const Duration(seconds: 6));
          vm.dispose();
        });

        expect(
          violations,
          containsTemporalViolation(
            propertyName: 'busyResolves',
            propertyKind: 'LeadsTo',
          ),
        );
      },
    );

    testWidgets('strong liveness fails when widget unmounts while busy', (
      tester,
    ) async {
      final violations = await TemporalTestZone.capture(() async {
        final vm = _CounterWidgetVM(strongLiveness: true);
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<int, String, String, void, void>(
              host: vm,
              disposeHostMonitorOnUnmount: true,
              builder: (_) => const SizedBox.shrink(),
            ),
          ),
        );

        vm.startBusy();
        // Unmount triggers dispose while still busy -> strong liveness fails!
        await tester.pumpWidget(const SizedBox.shrink());
      });

      expect(
        violations,
        containsTemporalViolation(propertyName: 'busyResolves'),
      );
    });

    testWidgets('TemporalAsyncZone catches leaked Timer at widget dispose', (
      tester,
    ) async {
      Timer? leaked;
      final violations = await TemporalTestZone.capture(() async {
        final vm = _CounterWidgetVM();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<int, String, String, void, void>(
              host: vm,
              builder: (_) => const SizedBox.shrink(),
            ),
          ),
        );

        TemporalAsyncZone.run<void, int, String, String, void, void>(vm, () {
          leaked = Timer.periodic(const Duration(seconds: 1), (_) {});
        });

        // Unmount without cancelling periodic timer -> caught!
        await tester.pumpWidget(const SizedBox.shrink());
        leaked?.cancel();
        vm.dispose();
      });

      expect(
        violations,
        containsTemporalViolation(propertyName: 'noLeakedTimersOnDispose'),
      );
    });
  });

  group('Wave 3 Neon Flutter hardening', () {
    setUp(() => TemporalRegistry.enabled = true);
    tearDown(() => TemporalRegistry.enabled = false);

    testWidgets(
      'H5: TemporalAsyncZone preserves inner TemporalTestZone.capture',
      (tester) async {
        final outer = _ThrowingAsyncVM()..forbidCreate = false;
        final inner = _ThrowingAsyncVM()..forbidCreate = true;

        await TemporalAsyncZone.run<
          Future<void>,
          int,
          String,
          String,
          void,
          void
        >(outer, () async {
          final captured = await TemporalTestZone.capture(() async {
            TemporalAsyncZone.run<void, int, String, String, void, void>(
              inner,
              () {
                final t = Timer(const Duration(seconds: 1), () {});
                t.cancel();
              },
            );
          });
          expect(
            captured,
            containsTemporalViolation(propertyName: 'noCreateWhileForbidden'),
          );
        });
        inner.dispose();
        outer.dispose();
      },
    );

    testWidgets(
      'H6: identity matching isolates nested equal hosts and scope swaps',
      (tester) async {
        final hostA = _EqualHost('A');
        final hostB = _EqualHost('B');
        expect(hostA == hostB, isTrue);

        TemporalAsyncZone.run<void, int, void, void, void, void>(hostA, () {
          TemporalAsyncZone.run<void, int, void, void, void, void>(hostB, () {
            final t = Timer(const Duration(seconds: 1), () {});
            t.cancel();
          });
        });

        final monA = TemporalRegistry.monitorOf<int, void, void, void, void>(
          hostA,
        )!;
        final monB = TemporalRegistry.monitorOf<int, void, void, void, void>(
          hostB,
        )!;
        expect(
          monA.trace.any((s) => (s.asyncEnv?.activeTimers ?? 0) == 1),
          isTrue,
        );
        expect(
          monB.trace.any((s) => (s.asyncEnv?.activeTimers ?? 0) == 1),
          isTrue,
        );

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<int, void, void, void, void>(
              host: hostA,
              builder: (_) => const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<int, void, void, void, void>(
              host: hostB,
              builder: (_) => const SizedBox.shrink(),
            ),
          ),
        );
        expect(monA.trace.last.widget?.isDisposed, isTrue);
        expect(monB.trace.any((s) => s.label == 'widget.initState'), isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
        hostA.dispose();
        hostB.dispose();
      },
    );

    testWidgets(
      'H7: detached observer ignores late lifecycle and build callbacks',
      (tester) async {
        final vm = _EqualHost('H7');
        final observer = TemporalWidgetObserver<int, void, void, void, void>(
          host: vm,
        )..attach();
        observer.detach();

        final mon = TemporalRegistry.monitorOf<int, void, void, void, void>(
          vm,
        )!;
        final stepsAtDetach = mon.currentStepIndex;

        observer.didChangeAppLifecycleState(AppLifecycleState.paused);
        observer.onBuildStart();
        observer.onBuildEnd();
        observer.onDidUpdateWidget('k2');
        observer.onRouteCovered();
        observer.onRouteRevealed();

        expect(mon.currentStepIndex, stepsAtDetach);
        expect(observer.snapshot.isDisposed, isTrue);
        vm.dispose();
      },
    );

    testWidgets(
      'M1: timer fire violation aborts callback; internal microtasks skipped',
      (tester) async {
        final vm = _TimerFireThrowVM();
        var callbackRan = false;
        Object? uncaught;

        runZonedGuarded(
          () {
            TemporalAsyncZone.run<void, int, void, void, void, void>(vm, () {
              Timer(const Duration(milliseconds: 10), () {
                callbackRan = true;
                throw StateError('must not mask violation');
              });
            });
          },
          (err, _) {
            uncaught = err;
          },
        );

        await tester.pump(const Duration(milliseconds: 20));
        expect(callbackRan, isFalse);
        expect(uncaught, isA<TemporalViolation>());
        vm.dispose();

        // scheduleMicrotask with internalTimerZoneKey is ignored.
        final skipHost = _EqualHost('micro-skip');
        final skipMon = TemporalRegistry.monitorOf<int, void, void, void, void>(
          skipHost,
        )!;
        var microRan = false;
        runZoned(
          () {
            TemporalAsyncZone.run<void, int, void, void, void, void>(
              skipHost,
              () {
                scheduleMicrotask(() {
                  microRan = true;
                });
              },
            );
          },
          zoneValues: const <Object?, Object?>{
            TemporalMonitor.internalTimerZoneKey: true,
          },
        );
        await tester.pump();
        expect(microRan, isTrue);
        expect(
          skipMon.trace.any((s) => s.label?.contains('microtask') ?? false),
          isFalse,
        );
        skipHost.dispose();
      },
    );

    testWidgets(
      'M2: throwing builder ends build, coalesces postFrame, disposes swap',
      (tester) async {
        // 1. Throwing builder still calls onBuildEnd.
        final buildErrHost = _EqualHost('build-err');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<int, void, void, void, void>(
              host: buildErrHost,
              builder: (_) => throw StateError('boom'),
            ),
          ),
        );
        expect(tester.takeException(), isA<StateError>());
        final errMon = TemporalRegistry.monitorOf<int, void, void, void, void>(
          buildErrHost,
        )!;
        expect(errMon.trace.any((s) => s.label == 'widget.buildStart'), isTrue);
        expect(errMon.trace.any((s) => s.label == 'widget.buildEnd'), isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
        buildErrHost.dispose();

        // 2. Two consecutive onBuildStart calls schedule only one postFrame.
        final coalescingHost = _EqualHost('coalesce');
        final coalesceObs = TemporalWidgetObserver<int, void, void, void, void>(
          host: coalescingHost,
        )..attach();
        coalesceObs.onBuildStart();
        coalesceObs.onBuildStart();
        SchedulerBinding.instance.scheduleFrame();
        await tester.pump();
        final coalesceMon =
            TemporalRegistry.monitorOf<int, void, void, void, void>(
              coalescingHost,
            )!;
        expect(
          coalesceMon.trace.where((s) => s.label == 'widget.postFrame').length,
          1,
        );
        coalesceObs.detach();
        coalescingHost.dispose();

        // 3. Throwing detach on host swap still disposes old and binds new.
        final badOld = _ThrowOnWidgetDisposeHost();
        final nextHost = _EqualHost('next');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<int, void, void, void, void>(
              host: badOld,
              disposeHostMonitorOnUnmount: true,
              builder: (_) => const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<int, void, void, void, void>(
              host: nextHost,
              disposeHostMonitorOnUnmount: true,
              builder: (_) => const SizedBox.shrink(),
            ),
          ),
        );
        expect(tester.takeException(), isA<TemporalViolation>());
        final badOldMon =
            TemporalRegistry.monitorOf<int, void, void, void, void>(badOld)!;
        expect(
          badOldMon.trace.any((s) => s.kind == TemporalStepKind.dispose),
          isTrue,
        );
        final nextMon = TemporalRegistry.monitorOf<int, void, void, void, void>(
          nextHost,
        )!;
        expect(nextMon.trace.any((s) => s.label == 'widget.initState'), isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'M4: example TemporalCounterApp updates UI and cancels timer on unmount',
      (tester) async {
        await tester.pumpWidget(const example_app.TemporalCounterApp());
        expect(find.text('Count: 0'), findsOneWidget);

        await tester.tap(find.byType(FloatingActionButton));
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.text('Count: 1'), findsOneWidget);

        await tester.tap(find.byType(FloatingActionButton));
        await tester.pump(const Duration(milliseconds: 10));
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  });

  group(
    'temporal_prop_flutter default opt-in & TemporalTestZone activation',
    () {
      testWidgets(
        'TemporalRegistry.enabled defaults to false outside TemporalTestZone '
        'and activates automatically inside TemporalTestZone',
        (tester) async {
          expect(TemporalRegistry.enabled, isFalse);

          final host = _EqualHost('optout');
          final navObserver = TemporalNavigatorObserver();
          var postFrameRan = false;
          late Zone asyncZoneResult;

          await tester.pumpWidget(
            MaterialApp(
              navigatorObservers: [navObserver],
              home: Builder(
                builder: (context) =>
                    TemporalWidgetScope<int, void, void, void, void>(
                      host: host,
                      navigatorObserver: navObserver,
                      disposeHostMonitorOnUnmount: true,
                      builder: (scopeContext) {
                        return Column(
                          children: [
                            ElevatedButton(
                              onPressed: () {
                                TemporalWidgetScope.schedulePostFrame(
                                  scopeContext,
                                  () {
                                    postFrameRan = true;
                                  },
                                );
                              },
                              child: const Text('PostFrame'),
                            ),
                            ElevatedButton(
                              onPressed: () {
                                final callerZone = Zone.current;
                                TemporalAsyncZone.run<
                                  void,
                                  int,
                                  void,
                                  void,
                                  void,
                                  void
                                >(host, () {
                                  asyncZoneResult = Zone.current;
                                });
                                expect(
                                  identical(asyncZoneResult, callerZone),
                                  isTrue,
                                );
                              },
                              child: const Text('CheckZone'),
                            ),
                            ElevatedButton(
                              onPressed: () {
                                showDialog<void>(
                                  context: context,
                                  builder: (_) => const SizedBox.shrink(),
                                );
                              },
                              child: const Text('OpenModal'),
                            ),
                          ],
                        );
                      },
                    ),
              ),
            ),
          );

          expect(
            TemporalRegistry.monitorOf<int, void, void, void, void>(host),
            isNull,
          );

          await tester.tap(find.text('PostFrame'));
          await tester.pump();
          expect(postFrameRan, isTrue);

          await tester.tap(find.text('CheckZone'));
          await tester.tap(find.text('OpenModal'));
          await tester.pump();
          expect(navObserver.activeModalCount, 0);

          await tester.pumpWidget(const SizedBox.shrink());
          expect(tester.takeException(), isNull);
          host.dispose();

          // Inside TemporalTestZone, monitoring activates automatically without
          // toggling TemporalRegistry.enabled globally.
          final violations = await TemporalTestZone.capture(() async {
            expect(TemporalRegistry.enabled, isTrue);
            final zoneHost = _EqualHost('auto-zone');
            await tester.pumpWidget(
              Directionality(
                textDirection: TextDirection.ltr,
                child: TemporalWidgetScope<int, void, void, void, void>(
                  host: zoneHost,
                  disposeHostMonitorOnUnmount: true,
                  builder: (_) => const SizedBox.shrink(),
                ),
              ),
            );
            final mon = TemporalRegistry.monitorOf<int, void, void, void, void>(
              zoneHost,
            );
            expect(mon, isNotNull);
            expect(
              mon!.trace.any((s) => s.label == 'widget.initState'),
              isTrue,
            );
            await tester.pumpWidget(const SizedBox.shrink());
            zoneHost.dispose();
          });
          expect(violations, isEmpty);
          expect(TemporalRegistry.enabled, isFalse);
        },
      );

      testWidgets(
        'TemporalWidgetObserver.attach is ignored after detach (disposed)',
        (tester) async {
          final previous = TemporalRegistry.enabled;
          TemporalRegistry.enabled = true;
          addTearDown(() => TemporalRegistry.enabled = previous);

          final host = _EqualHost('late-attach-observer');
          final observer = TemporalWidgetObserver<int, void, void, void, void>(
            host: host,
          );
          try {
            observer.attach();
            expect(observer.snapshot.isDisposed, isFalse);

            observer.detach();
            expect(observer.snapshot.isDisposed, isTrue);

            // Re-attaching a disposed observer must be a no-op so it never
            // re-registers with WidgetsBinding.
            observer.attach();
            expect(observer.snapshot.isDisposed, isTrue);
            final monitor =
                TemporalRegistry.monitorOf<int, void, void, void, void>(host)!;
            expect(
              monitor.trace.where((s) => s.label == 'widget.initState'),
              hasLength(1),
            );
          } finally {
            observer.detach();
            host.dispose();
          }
        },
      );

      test('TemporalAsyncZone cancelled and fired timers clear closures and '
          'allow tracked host GC while timer handle stays held', () async {
        final previous = TemporalRegistry.enabled;
        TemporalRegistry.enabled = true;
        addTearDown(() => TemporalRegistry.enabled = previous);

        final cancelled = _allocateTrackedAsyncTimer(cancelImmediately: true);
        final fired = _allocateTrackedAsyncTimer(cancelImmediately: false);
        try {
          // Wait for the zero-duration timer to fire.
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await DisposalLeakTracker.forceGc(cycles: 3);

          // Holding cancelled.timer and fired.timer must not retain hosts.
          expect(_isWeakTargetAlive(cancelled.hostRef), isFalse);
          expect(_isWeakTargetAlive(fired.hostRef), isFalse);
        } finally {
          cancelled.timer.cancel();
          fired.timer.cancel();
        }
      });
    },
  );
}

bool _isWeakTargetAlive(WeakReference<Object> ref) => ref.target != null;

({WeakReference<Object> hostRef, Timer timer}) _allocateTrackedAsyncTimer({
  required bool cancelImmediately,
}) {
  final host = _EqualHost(cancelImmediately ? 'cancel' : 'fire');
  late Timer timer;
  TemporalAsyncZone.run<void, int, void, void, void, void>(host, () {
    timer = Timer(
      cancelImmediately ? const Duration(hours: 1) : Duration.zero,
      () {},
    );
  });
  if (cancelImmediately) {
    timer.cancel();
  }
  host.dispose();
  return (hostRef: WeakReference<Object>(host), timer: timer);
}

final class _EqualHost with TemporalHostMixin<int, void, void, void, void> {
  final String tag;

  _EqualHost(this.tag) {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, void, void, void, void> get temporalSpec =>
      TemporalSpec.invariant('ok', holds: (_) => true);

  @override
  bool operator ==(Object other) => other is _EqualHost;

  @override
  int get hashCode => 1;

  void dispose() => disposeTemporalMonitor();
}

final class _TimerFireThrowVM
    with TemporalHostMixin<int, void, void, void, void> {
  _TimerFireThrowVM() {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, void, void, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        'noTimerFire',
        when: (s) => s.label == 'timer.fire',
        holds: (_) => false,
      );

  void dispose() => disposeTemporalMonitor();
}

final class _ThrowOnWidgetDisposeHost
    with TemporalHostMixin<int, void, void, void, void> {
  _ThrowOnWidgetDisposeHost() {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, void, void, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        'noWidgetDispose',
        when: (s) => s.label == 'widget.dispose',
        holds: (_) => false,
      );
}
