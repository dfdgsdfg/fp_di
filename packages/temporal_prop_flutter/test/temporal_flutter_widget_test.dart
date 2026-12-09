import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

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
      TemporalSpec.build((spec) {
        spec.invariant(
          'noSyncNotifDuringBuild',
          when: (s) => s.widget?.isBuilding == true,
          holds: (s) => s.notification == null,
        );
        spec.invariant(
          'noLeakedTimersOnDispose',
          when: (s) => s.widget?.isDisposed == true && s.asyncEnv != null,
          holds: (s) => s.asyncEnv!.activeTimers == 0,
        );
        spec.invariant(
          'noPendingMicrotasksOnDispose',
          when: (s) => s.widget?.isDisposed == true && s.asyncEnv != null,
          holds: (s) => s.asyncEnv!.pendingMicrotasks == 0,
        );
        spec.leadsTo(
          'busyResolves',
          trigger: (s) => s.status.isBusy,
          target: (s) => s.status.isIdle,
          within: busyTimeout,
          allowDispose: !strongLiveness,
        );
      }, debugLabel: 'CounterWidgetVM');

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
      TemporalSpec.build((spec) {
        spec.leadsTo(
          'busyResolves',
          trigger: (s) => s.status.isBusy,
          target: (s) => s.status.isIdle,
          within: const Duration(seconds: 5),
          allowDispose: true,
        );
        spec.invariant(
          'orderObserver',
          holds: (s) {
            observedSteps.add(s.stepIndex);
            return true;
          },
        );
        spec.invariant(
          'noLeakedTimersOnDispose',
          when: (s) => s.widget?.isDisposed == true && s.asyncEnv != null,
          holds: (s) => s.asyncEnv!.activeTimers == 0,
        );
      });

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
      TemporalSpec.build((spec) {
        spec.invariant(
          'noCreateWhileForbidden',
          when: (s) => forbidCreate && (s.label?.contains('create') ?? false),
          holds: (_) => false,
        );
        spec.invariant(
          'noCancelWhileForbidden',
          when: (s) => forbidCancel && (s.label?.contains('cancel') ?? false),
          holds: (_) => false,
        );
      });

  void dispose() => disposeTemporalMonitor();
}

final class _InitThrowVM
    with TemporalHostMixin<int, String, String, void, void> {
  _InitThrowVM() {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, String, String, void, void> get temporalSpec =>
      TemporalSpec.build((spec) {
        spec.invariant(
          'forbidInitState',
          when: (s) => s.label == 'widget.initState',
          holds: (_) => false,
        );
      });

  void dispose() => disposeTemporalMonitor();
}

void main() {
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
    final monitor = TemporalRegistry.monitorOf<int, String, String, void, void>(
      vm,
    )!;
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
    final monitor = TemporalRegistry.monitorOf<int, String, String, void, void>(
      vm,
    )!;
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

      // 2. Cancel publish throws: underlying periodic timer must still cancel.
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
    'Neon F3: TemporalWidgetScope does not leak observer when attach() throws',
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

  group('temporal_prop_flutter widget_test integration', () {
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
}
