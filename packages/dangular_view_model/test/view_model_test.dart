import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:test/test.dart';

class TestVm extends CommandViewModel<int, String, int> {
  TestVm({super.observers, super.transitionCell, super.notificationSink})
    : super(initialState: 0);
  @override
  List<Command<int, dynamic>> get commands => [const Increment()];
}

class Increment extends ViewCommand<int, String, int> {
  const Increment();
  @override
  Type get eventType => int;
  @override
  void executeView(ViewCommandContext<int, String, int> context) {
    expect(context.currentTransition, TransitionStatus.init);
    expect(context.hasState, isTrue);
    expect(context.currentStateOrNull, 0);
    context.emitTransition(TransitionStatus.busy);
    expect(context.isBusy, isTrue);
    context.emit(context.currentState + context.event);
    context.emitNotification('done');
    context.emitTransition(TransitionStatus.idle);
  }
}

class RecordingObserver implements ViewModelObserver {
  final calls = <Object?>[];
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) => calls.add('create');
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) =>
      calls.add(event);
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object next,
  ) => calls.add((previous, next));
  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) => calls.add(status);
  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) => calls.add(notification);
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) => calls.add('dispose');
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) => calls.add(error);
}

final class _CustomChannels implements ViewChannels<String> {
  final _transition = StateCell<TransitionStatus>(
    initialState: TransitionStatus.init,
  );
  final notices = <String>[];
  @override
  StateSource<TransitionStatus> get transition => _transition;
  @override
  void emitTransition(TransitionStatus status) => _transition.emit(status);
  @override
  void emitNotification(String notification) => notices.add(notification);
  void close() => _transition.close();
}

final class _ChannelHost extends CommandStateMachine<int, int> {
  _ChannelHost(this.channels) : super(initialState: 0) {
    registerCapability<ViewChannels<String>>(channels);
  }
  final _CustomChannels channels;
  @override
  List<Command<int, dynamic>> get commands => [const Increment()];
}

void main() {
  test("plain class extends CommandViewModel", () async {
    final vm = TestVm()..init();
    await vm.addCompletable(1);
    expect(vm.state.value, 1);
    await vm.dispose();
  });

  test('V-T-VM-CORE-001: commands, channels, observers and closure', () async {
    final observer = RecordingObserver();
    final vm = TestVm(observers: [observer]);
    expect(vm.transition.value.isInit, isTrue);
    expect(vm.isBusy, isFalse);
    expect(TransitionStatus.failure.isFailure, isTrue);
    expect(TransitionStatus.idle.isIdle, isTrue);
    final transitions = <TransitionStatus>[];
    final states = <int>[];
    final notices = <String>[];
    final stateDone = Completer<void>();
    final transitionDone = Completer<void>();
    final noticeDone = Completer<void>();
    final detach = vm.transition.listen(transitions.add);
    final stateSub = vm.state.stream.listen(
      states.add,
      onDone: stateDone.complete,
    );
    final transitionSub = vm.transition.stream.listen(
      (_) {},
      onDone: transitionDone.complete,
    );
    final noticeSub = vm.notification.listen(
      notices.add,
      onDone: noticeDone.complete,
    );
    vm.init();
    await vm.addCompletable(3);
    expect(vm.state.value, 3);
    expect(transitions, [TransitionStatus.busy, TransitionStatus.idle]);
    await Future<void>.delayed(Duration.zero);
    expect(states, [3]);
    expect(notices, ['done']);
    final lateNotices = <String>[];
    final lateSub = vm.notification.listen(lateNotices.add);
    await Future<void>.delayed(Duration.zero);
    expect(lateNotices, isEmpty);
    vm.emitNotification('later');
    await Future<void>.delayed(Duration.zero);
    expect(lateNotices, ['later']);
    expect(observer.calls, [
      'create',
      3,
      TransitionStatus.busy,
      (0, 3),
      'done',
      TransitionStatus.idle,
      'later',
    ]);
    await vm.dispose();
    await Future.wait([
      stateDone.future,
      transitionDone.future,
      noticeDone.future,
    ]);
    vm.emitNotification('ignored');
    vm.emitTransition(TransitionStatus.failure);
    await vm.addCompletable(8);
    expect(vm.transition.value, TransitionStatus.idle);
    expect(observer.calls.last, 'dispose');
    detach();
    await Future.wait([
      stateSub.cancel(),
      transitionSub.cancel(),
      noticeSub.cancel(),
      lateSub.cancel(),
    ]);
  });

  test('shared channels survive child disposal and bubble', () async {
    final cell = StateCell<TransitionStatus>(
      initialState: TransitionStatus.init,
    );
    final sink = StreamController<String>.broadcast();
    final values = <String>[];
    final sub = sink.stream.listen(values.add);
    final vm = TestVm(transitionCell: cell, notificationSink: sink.sink);
    vm.emitTransition(TransitionStatus.busy);
    vm.emitNotification('child');
    await Future<void>.delayed(Duration.zero);
    expect(cell.value.isBusy, isTrue);
    expect(values, ['child']);
    await vm.dispose();
    cell.emit(TransitionStatus.failure);
    sink.add('parent');
    await Future<void>.delayed(Duration.zero);
    expect(cell.value.isFailure, isTrue);
    expect(values, ['child', 'parent']);
    cell.close();
    await sink.close();
    await sub.cancel();
  });

  test('observer removal suppresses UI channel callbacks', () async {
    final observer = RecordingObserver();
    final vm = TestVm();
    vm.registerObserver(observer);
    vm.unregisterObserver(observer);
    vm.emitTransition(TransitionStatus.failure);
    vm.emitNotification('hidden');
    await vm.dispose();
    expect(observer.calls, ['create']);
  });

  test(
    'ViewCommand works with custom ViewChannels without CommandViewModel',
    () async {
      final channels = _CustomChannels();
      final host = _ChannelHost(channels)..init();
      await host.addCompletable(5);
      expect(host.state.value, 5);
      expect(channels.transition.value, TransitionStatus.idle);
      expect(channels.notices, ['done']);
      await host.dispose();
      channels.close();
    },
  );

  test(
    'registerObserver ignores late registration during async dispose',
    () async {
      final cleanup = Completer<void>();
      final vm = _AsyncDisposeVm(cleanup)..init();
      final observer = RecordingObserver();
      final disposing = vm.dispose();
      expect(vm.isDisposing, isTrue);
      vm.registerObserver(observer);
      cleanup.complete();
      await disposing;
      expect(observer.calls, isEmpty);
    },
  );
}

class _AsyncDisposeVm extends CommandViewModel<int, String, int> {
  _AsyncDisposeVm(this.cleanup) : super(initialState: 0);
  final Completer<void> cleanup;
  @override
  Future<void> onDispose() => cleanup.future;
}
