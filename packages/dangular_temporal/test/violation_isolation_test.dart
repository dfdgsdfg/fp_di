import 'dart:async';

import 'package:dangular_state_machine/view_model.dart';
import 'package:dangular_temporal/dangular_temporal.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

import 'temporal_observer_test.dart' show Vm;

TemporalSpec<int, String, String, int, bool> spec() =>
    TemporalSpec.invariant('zero', holds: (s) => s.state == 0);

void main() {
  setUp(() => TemporalRegistry.enabled = true);
  tearDown(() => TemporalRegistry.enabled = false);

  test(
    'explicit suppression keeps violations out of the failure channel',
    () async {
      final observer =
          TemporalViewModelObserver<int, String, String, int, bool>(
            spec: spec,
            surfaceUncaughtViolations: false,
          );
      final vm = Vm();
      observer.attachTo(vm);
      final monitor = temporalMonitorOf<int, String, String, int, bool>(vm)!;
      await vm.init();
      await vm.addCompletable('increment');
      expect(
        monitor.trace.where((s) => s.kind == TemporalStepKind.failure),
        isEmpty,
      );
      observer.detachFrom(vm);
      await vm.dispose();
    },
  );

  test('capture isolates safety violations from domain failures', () async {
    final violations = await TemporalTestZone.capture(() async {
      final observer =
          TemporalViewModelObserver<int, String, String, int, bool>(spec: spec);
      final vm = Vm();
      observer.attachTo(vm);
      final monitor = temporalMonitorOf<int, String, String, int, bool>(vm)!;
      final domain = StateError('domain');
      observer.onError(vm, domain, StackTrace.current);
      await vm.init();
      await vm.addCompletable('increment');
      expect(
        monitor.trace
            .where((s) => s.kind == TemporalStepKind.failure)
            .map((s) => s.failure),
        [domain],
      );
      await vm.dispose();
    });
    expect(violations, isNotEmpty);
  });

  for (final notification in [true, false]) {
    test(
      'VM ${notification ? 'notification' : 'transition'} violations surface '
      'outside capture',
      () async {
        final surfaced = <TemporalViolation>[];
        final observer =
            TemporalViewModelObserver<int, String, String, int, bool>(
              spec: () => TemporalSpec.invariant(
                'channel',
                holds: (s) =>
                    s.notification != 'bad' &&
                    s.status != TemporalTransitionStatus.failure,
              ),
              onViolation: surfaced.add,
            );
        final vm = Vm();
        observer.attachTo(vm);
        if (notification) {
          vm.emitNotification('bad');
        } else {
          vm.emitTransition(TransitionStatus.failure);
        }
        expect(surfaced, hasLength(1));
        expect(
          temporalMonitorOf<int, String, String, int, bool>(
            vm,
          )!.trace.where((s) => s.kind == TemporalStepKind.failure),
          isEmpty,
        );
        observer.detachFrom(vm);
        await vm.dispose();
      },
    );
  }

  for (final callback in [true, false]) {
    test(
      'outside capture surfaces via ${callback ? 'callback' : 'uncaught zone'}',
      () async {
        final surfaced = <Object>[];
        await runZonedGuarded(() async {
          final observer =
              TemporalViewModelObserver<int, String, String, int, bool>(
                spec: spec,
                onViolation: callback ? surfaced.add : null,
              );
          final vm = Vm();
          observer.attachTo(vm);
          final monitor = temporalMonitorOf<int, String, String, int, bool>(
            vm,
          )!;
          await vm.init();
          await vm.addCompletable('increment');
          expect(surfaced, isNotEmpty);
          expect(
            monitor.trace.where((s) => s.kind == TemporalStepKind.failure),
            isEmpty,
          );
          observer.detachFrom(vm);
          await vm.dispose();
        }, (error, stack) => surfaced.add(error));
        expect(surfaced.every((e) => e is TemporalViolation), isTrue);
      },
    );
  }

  test(
    'throwing managed session still surfaces caught observer violations',
    () async {
      final surfaced = <Object>[];
      await runZonedGuarded(() async {
        final result = await TemporalTestZone.runManaged(() async {
          final observer =
              TemporalViewModelObserver<int, String, String, int, bool>(
                spec: spec,
              );
          final vm = Vm();
          observer.attachTo(vm);
          await vm.init();
          await vm.addCompletable('increment');
          observer.detachFrom(vm);
          await vm.dispose();
        }, throwOnViolation: true);
        expect(result.session.violations, isNotEmpty);
        result.session.disposeAllMonitors();
      }, (error, stack) => surfaced.add(error));
      expect(surfaced, isNotEmpty);
    },
  );
}
