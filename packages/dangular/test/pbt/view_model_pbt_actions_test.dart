import 'dart:async';

import 'package:dangular/dangular.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/integration_verification.dart';

final class _FakeVmPbtHarness {
  _FakeVmPbtHarness() {
    vm = FakeViewModel<int, String, String>(initialState: 0);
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
  final dynamicSubs = <StreamSubscription<String>>[];
  final notices = <String>[];
  final listenableListeners = <VoidCallback>[];
  int nextNotice = 0;
  int listenableHits = 0;
  int expectedErrors = 0;

  Future<void> dispose() async {
    for (final listener in listenableListeners) {
      vm.state.listenable.removeListener(listener);
    }
    listenableListeners.clear();
    await noticeSub.cancel();
    for (final sub in dynamicSubs) {
      await sub.cancel();
    }
    dynamicSubs.clear();
    observer.dispose();
    await vm.dispose();
  }
}

final class _VmEvent {
  const _VmEvent();
}

final class _VmIncCommand extends ViewCommand<int, String, _VmEvent> {
  @override
  Type get eventType => _VmEvent;

  @override
  void execute(ViewCommandContext<int, String, _VmEvent> context) {
    context.emitTransition(TransitionStatus.busy);
    context.emit(context.currentState + 1);
    context.emitNotification('tick-${context.currentState}');
    context.emitTransition(TransitionStatus.idle);
  }
}

final _isBusySelector = StateSelector<TransitionStatus, bool>(
  (source) => source.map((status) => status.isBusy),
);

final class _RealTestVm extends CommandViewModel<int, String, _VmEvent> {
  _RealTestVm() : super(initialState: 0) {
    on(_VmIncCommand());
    counter = registerNotifier<int>(0, debugLabel: 'counter');
  }

  late final BatchValueNotifier<int> counter;
}

final class _RealVmHarness {
  _RealVmHarness() {
    vm = _RealTestVm();
    overrideBusy = MutableSignal<bool>(false);
    temporalObserver =
        TemporalViewModelObserver<int, String, _VmEvent, Never, Never>(
          spec: () => TemporalSpec.invariant(
            'non-negative',
            holds: (s) => !s.hasState || s.state! >= 0,
          ),
        );
  }

  late final _RealTestVm vm;
  late final MutableSignal<bool> overrideBusy;
  late final TemporalViewModelObserver<int, String, _VmEvent, Never, Never>
  temporalObserver;
  final extraNotifiers = <BatchValueNotifier<int>>[];
  final dynamicSubs = <StreamSubscription<String>>[];
  final listeners = <VoidCallback>[];
  final observers = <StateMachineObserver>[];
  final notices = <String>[];
  int listenerHits = 0;
  int expectedErrors = 0;
  bool selectorOverridden = false;
  bool temporalAttached = false;

  Future<void> dispose() async {
    for (final listener in listeners) {
      vm.transition.listenable.removeListener(listener);
    }
    listeners.clear();
    if (temporalAttached) {
      temporalAttached = false;
      temporalObserver.detachFrom(vm);
    }
    await vm.dispose();
    for (final sub in dynamicSubs) {
      await sub.cancel();
    }
    dynamicSubs.clear();
    overrideBusy.dispose();
  }
}

void main() {
  test('ViewModelPbtActions work with FakeViewModel and re-exported '
      'StateMachinePbtActions from package:dangular/testing.dart', () async {
    final actions = <PbtAction<_FakeVmPbtHarness>>[
      StateMachinePbtActions.init<_FakeVmPbtHarness, int, String>(
        weight: 3,
        machineOf: (h) => h.vm,
      ),
      ViewModelPbtActions.emitState<_FakeVmPbtHarness, int>(
        weight: 3,
        classification: 'state',
        targetOf: (h) => h.vm,
        stateOf: (h, _) => h.vm.state.value + 1,
        emit: (h, state) => h.vm.emitState(state),
      ),
      ViewModelPbtActions.emitTransition<_FakeVmPbtHarness>(
        weight: 3,
        classification: 'transition',
        targetOf: (h) => h.vm,
        statusOf: (_, ctx) =>
            TransitionStatus.values[ctx.rng.nextInt(
              TransitionStatus.values.length,
            )],
        emit: (h, status) => h.vm.emitTransition(status),
      ),
      ViewModelPbtActions.emitNotification<_FakeVmPbtHarness, String>(
        weight: 3,
        classification: 'notification',
        targetOf: (h) => h.vm,
        noticeOf: (h, _) => 'n-${h.nextNotice++}',
        emit: (h, notice) => h.vm.emitNotification(notice),
      ),
      ViewModelPbtActions.runListenableBatch<_FakeVmPbtHarness>(
        weight: 3,
        classification: 'batch',
        guard: (h) => !h.vm.isDisposing && !h.vm.isDisposed,
        body: (h, _) {
          h.vm.emitTransition(TransitionStatus.busy);
          h.vm.emitState(h.vm.state.value + 1);
          h.vm.emitTransition(TransitionStatus.idle);
        },
        onError: (h, _, _) => h.expectedErrors++,
      ),
      ViewModelPbtActions.attachListenableListener<_FakeVmPbtHarness>(
        weight: 2,
        listenableOf: (h) => h.vm.state.listenable,
        onChanged: (h) => h.listenableHits++,
        onAttached: (h, listener) => h.listenableListeners.add(listener),
      ),
      ViewModelPbtActions.detachListenableListener<_FakeVmPbtHarness>(
        weight: 2,
        listenableOf: (h) => h.vm.state.listenable,
        guard: (h) => h.listenableListeners.isNotEmpty,
        selectListener: (h, _) => h.listenableListeners.isEmpty
            ? null
            : h.listenableListeners.removeLast(),
      ),
      ViewModelPbtActions.subscribeNotification<_FakeVmPbtHarness, String>(
        weight: 2,
        pauseOnData: true,
        sourceOf: (h) => h.vm,
        onData: (h, notice) => h.notices.add(notice),
        onSubscribed: (h, sub) => h.dynamicSubs.add(sub),
      ),
      StateMachinePbtActions.dispatch<_FakeVmPbtHarness, int, String>(
        name: 'dispatch_fake_vm',
        weight: 2,
        machineOf: (h) => h.vm,
        buildEvent: (_, _) => 'ev',
      ),
      StateMachinePbtActions.pauseSubscription<_FakeVmPbtHarness>(
        weight: 2,
        subscriptionOf: (h) => h.noticeSub,
      ),
      StateMachinePbtActions.resumeSubscription<_FakeVmPbtHarness>(
        weight: 2,
        subscriptionOf: (h) => h.noticeSub,
      ),
      StateMachinePbtActions.dispose<_FakeVmPbtHarness>(
        weight: 1,
        targetOf: (h) => h.vm,
      ),
    ];

    List<int> prefix(List<String> names) => [
      for (final name in names) actions.indexWhere((a) => a.name == name),
    ];

    final generator = TemporalGenerator<_FakeVmPbtHarness>(
      name: 'FakeViewModelPbtActionsTest',
      create: (_, _) => _FakeVmPbtHarness(),
      dispose: (h) => h.dispose(),
      actions: actions,
      initialPrefixes: [
        prefix([
          'init',
          'attach_listenable_listener',
          'subscribe_notification',
          'emit_state',
          'emit_transition',
          'emit_notification',
          'run_listenable_batch',
          'dispatch_fake_vm',
          'pause_subscription',
          'resume_subscription',
          'detach_listenable_listener',
          'dispose',
        ]),
      ],
    );

    final result = await runTemporalGenerator(
      generator,
      runs: 12,
      maxSteps: 14,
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
      containsAll(['state', 'transition', 'notification', 'batch']),
    );
  });

  test('ViewModelPbtActions cover mutateNotifier, overrideTransitionSelector, '
      'registerThrowingViewObserver, and paused notification disposal on '
      'CommandViewModel', () async {
    final actions = <PbtAction<_RealVmHarness>>[
      ViewModelPbtActions.overrideTransitionSelector<_RealVmHarness, bool>(
        weight: 2,
        targetOf: (h) => h.vm,
        guard: (h) => !h.selectorOverridden,
        selectorOf: (_, _) => _isBusySelector,
        replacementOf: (h, _) => h.overrideBusy,
        apply: (h, selector, replacement) {
          h.vm.overrideTransitionSelector(selector, replacement);
          h.selectorOverridden = true;
        },
        onError: (h, _, _) => h.expectedErrors++,
      ),
      StateMachinePbtActions.init<_RealVmHarness, int, _VmEvent>(
        weight: 3,
        machineOf: (h) => h.vm,
      ),
      ViewModelPbtActions.attachTemporalObserver<
        _RealVmHarness,
        int,
        String,
        _VmEvent,
        Never,
        Never
      >(
        weight: 2,
        observerOf: (h) => h.temporalObserver,
        machineOf: (h) => h.vm,
        guard: (h) => !h.temporalAttached,
        onAfter: (h) => h.temporalAttached = true,
      ),
      ViewModelPbtActions.registerNotifier<_RealVmHarness, int>(
        weight: 2,
        viewModelOf: (h) => h.vm,
        initialValueOf: (_, ctx) => ctx.rng.nextInt(10),
        onRegistered: (h, notifier) => h.extraNotifiers.add(notifier),
      ),
      ViewModelPbtActions.disposeNotifier<_RealVmHarness, int>(
        weight: 2,
        notifiersOf: (h) => h.extraNotifiers,
      ),
      ViewModelPbtActions.detachTemporalObserver<
        _RealVmHarness,
        int,
        String,
        _VmEvent,
        Never,
        Never
      >(
        weight: 2,
        observerOf: (h) => h.temporalObserver,
        machineOf: (h) => h.vm,
        guard: (h) => h.temporalAttached,
        onAfter: (h) => h.temporalAttached = false,
      ),
      ViewModelPbtActions.registerThrowingViewObserver<_RealVmHarness>(
        weight: 2,
        targetOf: (h) => h.vm,
        throwOnTransition: true,
        throwOnNotification: true,
        oneShot: true,
        onRegistered: (h, observer) => h.observers.add(observer),
      ),
      ViewModelPbtActions.subscribeNotification<_RealVmHarness, String>(
        weight: 2,
        pauseOnData: true,
        sourceOf: (h) => h.vm,
        onData: (h, notice) => h.notices.add(notice),
        onSubscribed: (h, sub) => h.dynamicSubs.add(sub),
      ),
      ViewModelPbtActions.mutateNotifier<_RealVmHarness, int>(
        weight: 2,
        notifierOf: (h) => h.vm.counter,
        nextValueOf: (h, _) => h.vm.counter.value + 1,
      ),
      ViewModelPbtActions.attachListenableListener<_RealVmHarness>(
        weight: 2,
        listenableOf: (h) => h.vm.transition.listenable,
        onChanged: (h) => h.listenerHits++,
        onAttached: (h, listener) => h.listeners.add(listener),
      ),
      StateMachinePbtActions.dispatch<_RealVmHarness, int, _VmEvent>(
        name: 'dispatch_real_vm',
        weight: 3,
        machineOf: (h) => h.vm,
        buildEvent: (_, _) => const _VmEvent(),
      ),
      ViewModelPbtActions.detachListenableListener<_RealVmHarness>(
        weight: 2,
        listenableOf: (h) => h.vm.transition.listenable,
        guard: (h) => h.listeners.isNotEmpty,
        selectListener: (h, _) =>
            h.listeners.isEmpty ? null : h.listeners.removeLast(),
      ),
      StateMachinePbtActions.dispose<_RealVmHarness>(
        weight: 1,
        targetOf: (h) => h.vm,
      ),
    ];

    List<int> prefix(List<String> names) => [
      for (final name in names) actions.indexWhere((a) => a.name == name),
    ];

    final generator = TemporalGenerator<_RealVmHarness>(
      name: 'RealViewModelPbtActionsTest',
      create: (_, _) => _RealVmHarness(),
      dispose: (h) => h.dispose(),
      actions: actions,
      initialPrefixes: [
        prefix([
          'override_transition_selector',
          'init',
          'attach_temporal_observer',
          'register_throwing_view_observer',
          'register_notifier',
          'subscribe_notification',
          'attach_listenable_listener',
          'mutate_notifier',
          'dispatch_real_vm',
          'dispose_notifier',
          'detach_temporal_observer',
          'detach_listenable_listener',
          'dispose',
        ]),
      ],
    );

    final result = await runTemporalGenerator(
      generator,
      runs: 10,
      maxSteps: 16,
      seed: 99,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue);
    final stats = result.report!.actionStats;
    for (final action in actions) {
      expect(stats[action.name]?.executed, greaterThan(0), reason: action.name);
    }
  });
}
