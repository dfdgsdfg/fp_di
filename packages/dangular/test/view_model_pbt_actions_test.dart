import 'dart:async';

import 'package:dangular/dangular.dart';
import 'package:dangular/testing.dart';
import 'package:flutter_test/flutter_test.dart';

final class _VmPbtHarness {
  _VmPbtHarness() {
    vm = FakeViewModel<int, String, String>(initialState: 0)..init();
    observer =
        ViewModelTemporalObserver.attach<int, String, String, Never, Never>(
          vm,
          spec: TemporalSpec.all([
            TemporalSpec.invariant(
              'non-negative',
              holds: (s) => !s.hasState || s.state! >= 0,
            ),
          ]),
        );
    noticeSub = vm.notification.listen(notices.add);
  }

  late final FakeViewModel<int, String, String> vm;
  late final ViewModelTemporalObserver<int, String, String, Never, Never>
  observer;
  late final StreamSubscription<String> noticeSub;
  final notices = <String>[];
  int nextNotice = 0;

  Future<void> dispose() async {
    await noticeSub.cancel();
    observer.dispose();
    await vm.dispose();
  }
}

void main() {
  test('ViewModelPbtActions work with re-exported StateMachinePbtActions and '
      'ViewModelTemporalObserver from package:dangular/testing.dart', () async {
    final actions = <PbtAction<_VmPbtHarness>>[
      ViewModelPbtActions.emitTransition<_VmPbtHarness>(
        weight: 3,
        classification: 'transition',
        targetOf: (h) => h.vm,
        statusOf: (_, ctx) =>
            TransitionStatus.values[ctx.rng.nextInt(
              TransitionStatus.values.length,
            )],
        emit: (h, status) => h.vm.emitTransition(status),
      ),
      ViewModelPbtActions.emitNotification<_VmPbtHarness, String>(
        weight: 3,
        classification: 'notification',
        targetOf: (h) => h.vm,
        noticeOf: (h, _) => 'n-${h.nextNotice++}',
        emit: (h, notice) => h.vm.emitNotification(notice),
      ),
      ViewModelPbtActions.runListenableBatch<_VmPbtHarness>(
        weight: 3,
        classification: 'batch',
        guard: (h) => !h.vm.isDisposing && !h.vm.isDisposed,
        body: (h, _) {
          h.vm.emitTransition(TransitionStatus.busy);
          h.vm.emitState(h.vm.state.value + 1);
          h.vm.emitTransition(TransitionStatus.idle);
        },
      ),
      StateMachinePbtActions.pauseSubscription<_VmPbtHarness>(
        weight: 2,
        subscriptionOf: (h) => h.noticeSub,
      ),
      StateMachinePbtActions.resumeSubscription<_VmPbtHarness>(
        weight: 2,
        subscriptionOf: (h) => h.noticeSub,
      ),
      StateMachinePbtActions.dispose<_VmPbtHarness>(
        weight: 1,
        targetOf: (h) => h.vm,
      ),
    ];

    List<int> prefix(List<String> names) => [
      for (final name in names) actions.indexWhere((a) => a.name == name),
    ];

    final generator = TemporalGenerator<_VmPbtHarness>(
      name: 'ViewModelPbtActionsTest',
      create: (_, _) => _VmPbtHarness(),
      dispose: (h) => h.dispose(),
      actions: actions,
      initialPrefixes: [
        prefix([
          'emit_transition',
          'emit_notification',
          'run_listenable_batch',
          'pause_subscription',
          'resume_subscription',
          'dispose',
        ]),
      ],
    );

    final result = await runTemporalGenerator(
      generator,
      runs: 15,
      maxSteps: 10,
      seed: 123,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue);
    final stats = result.report!.actionStats;
    for (final action in actions) {
      expect(stats[action.name]?.executed, greaterThan(0), reason: action.name);
    }
    expect(
      result.report!.classifications.keys,
      containsAll(['transition', 'notification', 'batch']),
    );
  });
}
