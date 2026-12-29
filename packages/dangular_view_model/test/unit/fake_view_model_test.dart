import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/recording_observer.dart' show RecordingObserver;

void main() {
  test('V-T-VM-CORE-002: imperative channels and event recording', () async {
    final observer = RecordingObserver();
    final vm = FakeViewModel<int, String, String>(
      initialState: 1,
      observers: [observer],
    );
    final states = <int>[];
    final statuses = <TransitionStatus>[];
    final notices = <String>[];
    final detachState = vm.state.listen(states.add);
    final detachTransition = vm.transition.listen(statuses.add);
    final done = Completer<void>();
    final sub = vm.notification.listen(notices.add, onDone: done.complete);
    vm.init();
    expect(vm.isInitialized, isTrue);
    vm.emitState(2);
    vm.emitTransition(TransitionStatus.busy);
    vm.emitNotification('hello');
    expect(states, [2]);
    expect(statuses, [TransitionStatus.busy]);
    expect(vm.isBusy, isTrue);
    vm.add('first');
    await vm.addCompletable('second');
    await Future<void>.delayed(Duration.zero);
    expect(vm.events, ['first', 'second']);
    expect(notices, ['hello']);
    expect(observer.calls, [
      'create',
      (1, 2),
      TransitionStatus.busy,
      'hello',
      'first',
      'second',
    ]);
    await vm.dispose();
    await done.future;
    vm.emitState(9);
    vm.emitTransition(TransitionStatus.failure);
    vm.emitNotification('ignored');
    vm.add('ignored');
    expect(vm.isDisposed, isTrue);
    expect(vm.state.value, 2);
    expect(vm.events, ['first', 'second']);
    expect(observer.calls.last, 'dispose');
    detachState();
    detachTransition();
    await sub.cancel();
  });

  test('fake supports absent initial state and late listeners', () async {
    final vm = FakeViewModel<int, String, void>();
    expect(vm.state.hasValue, isFalse);
    expect(vm.state.valueOrNull, isNull);
    vm.emitNotification('past');
    final values = <String>[];
    final sub = vm.notification.listen(values.add);
    await Future<void>.delayed(Duration.zero);
    expect(values, isEmpty);
    await vm.dispose();
    await sub.cancel();
  });

  test(
    'fake supports selector overrides and nullable state observers',
    () async {
      final observer = RecordingObserver();
      final selector = StateSelector<int?, String>(
        (s) => s.map((v) => 'real:$v'),
      );
      final override = Signals.constant('fake');
      final vm = FakeViewModel<int?, String, void>(
        observers: [observer],
        selectorOverrides: [selector.overrideWith(override)],
      );
      expect(vm.state.selectListenable(selector).value, 'fake');
      vm.emitState(null);
      vm.emitState(7);
      expect(observer.calls, ['create', (null, null), (null, 7)]);
      await vm.dispose();
    },
  );

  test(
    'dispose completes even with a paused notification subscriber (VM-H2)',
    () async {
      final vm = FakeViewModel<int, String, String>(initialState: 0)..init();
      final sub = vm.notification.listen((_) {})..pause();
      await vm.dispose().timeout(const Duration(seconds: 2));
      expect(vm.isDisposed, isTrue);
      await sub.cancel();
    },
  );

  test(
    'FakeViewModel commits observers atomically in ListenableBatch and settles '
    'wrapped/inactive CompletableEvents (C4)',
    () async {
      final observer = RecordingObserver();
      final vm = FakeViewModel<int, String, Object>(
        initialState: 0,
        observers: [observer],
      )..init();
      observer.calls.clear();

      ListenableBatch.run(() {
        vm.emitState(42);
        vm.emitTransition(TransitionStatus.idle);
        expect(observer.calls, isEmpty);
      });
      expect(observer.calls, [(0, 42), TransitionStatus.idle]);

      observer.calls.clear();
      expect(
        () => ListenableBatch.run(() async {
          vm.emitState(99);
          vm.emitTransition(TransitionStatus.failure);
        }),
        throwsArgumentError,
      );
      expect(observer.calls, isEmpty);
      expect(vm.state.value, 42);

      await vm.dispose();
      final inner = _InnerCompletable();
      vm.add(_WrappedCompletable(inner));
      await inner.completer.future.timeout(const Duration(seconds: 1));
    },
  );

  test('FakeViewModel.add enforces init by default with requireInit opt-out '
      '(M11)', () async {
    final strictVm = FakeViewModel<int, String, String>(initialState: 0);
    expect(() => strictVm.add('before-init'), throwsStateError);
    strictVm.init();
    strictVm.add('after-init');
    expect(strictVm.events, ['after-init']);
    await strictVm.dispose();

    final lenientVm = FakeViewModel<int, String, String>(
      initialState: 0,
      requireInit: false,
    );
    lenientVm.add('allowed');
    expect(lenientVm.events, ['allowed']);
    await lenientVm.dispose();
  });
}

final class _InnerCompletable with CompletableEventMixin {}

final class _WrappedCompletable implements DelegatableEvent<Object> {
  const _WrappedCompletable(this.event);
  @override
  final Object event;
}
