import 'dart:async';

import 'package:dangular_state_machine/view_model.dart';
import 'package:dangular_temporal_flutter/dangular_temporal_flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';

final class _PlainVm extends CommandViewModel<int, String, String> {
  _PlainVm() : super(initialState: 0);

  @override
  List<Command<int, dynamic>> get commands => [_Inc()];
}

final class _Inc extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) =>
      context.emit(context.currentState + 1);
}

TemporalSpec<int, String, String, int, bool> _zeroSpec() =>
    TemporalSpec.invariant('zero', holds: (s) => s.state == 0);

void main() {
  setUp(() => TemporalRegistry.enabled = true);
  tearDown(() => TemporalRegistry.enabled = false);

  test('V-T-BD-TMP-001: TemporalViewModelObserver monitors all VM channels and '
      'detaches on dispose', () async {
    await TemporalTestZone.capture(() async {
      final observer =
          TemporalViewModelObserver<int, String, String, int, bool>(
            spec: () => const TemporalSpec.empty(),
          );
      final vm = _PlainVm();
      observer.attachTo(vm);
      final monitor =
          TemporalRegistry.monitorOf<int, String, String, int, bool>(vm)!;
      await vm.init();
      await vm.addCompletable('increment');
      for (final status in TransitionStatus.values) {
        vm.emitTransition(status);
      }
      vm.emitNotification('done');
      expect(
        monitor.trace
            .where((s) => s.kind == TemporalStepKind.transitionStatus)
            .map((s) => s.status),
        TemporalTransitionStatus.values,
      );
      expect(monitor.trace.map((s) => s.kind), [
        TemporalStepKind.create,
        TemporalStepKind.event,
        TemporalStepKind.stateChange,
        ...List.filled(4, TemporalStepKind.transitionStatus),
        TemporalStepKind.notification,
      ]);
      expect(monitor.trace.last.notification, 'done');
      observer.detachFrom(vm, recordDispose: true);
      expect(monitor.trace.last.kind, TemporalStepKind.dispose);
      expect(
        TemporalRegistry.monitorOf<int, String, String, int, bool>(vm),
        isNull,
      );
      await vm.dispose();
    });
  });

  test(
    'V-T-BD-TMP-001: pending liveness fails on quiescence and dispose',
    () async {
      for (final quiescence in [true, false]) {
        final violations = await TemporalTestZone.capture(() async {
          final observer =
              TemporalViewModelObserver<int, String, String, int, bool>(
                spec: () => TemporalSpec.leadsTo(
                  'finish',
                  trigger: (s) => s.event == 'increment',
                  target: (s) => s.state == 99,
                ),
              );
          final vm = _PlainVm();
          observer.attachTo(vm);
          await vm.init();
          await vm.addCompletable('increment');
          if (quiescence) {
            TemporalRegistry.monitorOf<int, String, String, int, bool>(
              vm,
            )!.checkQuiescence();
          }
          await vm.dispose();
        });
        expect(violations, isNotEmpty);
      }
    },
  );

  test(
    'V-T-BD-TMP-002: TemporalViewModelObserver isolates TemporalViolation from '
    'domain failures',
    () async {
      final violations = await TemporalTestZone.capture(() async {
        final observer =
            TemporalViewModelObserver<int, String, String, int, bool>(
              spec: _zeroSpec,
            );
        final vm = _PlainVm();
        observer.attachTo(vm);
        final monitor =
            TemporalRegistry.monitorOf<int, String, String, int, bool>(vm)!;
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

      final surfaced = <Object>[];
      await runZonedGuarded(() async {
        final observer =
            TemporalViewModelObserver<int, String, String, int, bool>(
              spec: _zeroSpec,
            );
        final vm = _PlainVm();
        observer.attachTo(vm);
        await vm.init();
        await vm.addCompletable('increment');
        observer.detachFrom(vm);
        await vm.dispose();
      }, (error, _) => surfaced.add(error));
      expect(surfaced, isNotEmpty);
      expect(surfaced.every((e) => e is TemporalViolation), isTrue);
    },
  );
}
