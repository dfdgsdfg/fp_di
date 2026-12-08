import 'dart:async';

import 'package:dangular_state_machine/view_model.dart';
import 'package:test/test.dart';

class TestVm extends CommandViewModel<int, String, Object> {
  TestVm({
    super.observers,
    super.transitionEmitter,
    super.notificationSink,
    super.derivedOverrides,
    super.transitionDerivedOverrides,
  }) : super(initialState: 0);

  late final flag = registerSignal<bool>(false);

  @override
  List<Command<int, dynamic>> get commands => [
    const Increment(),
    const Batch(),
  ];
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

final class BatchStep {}

class Batch extends ViewCommand<int, String, BatchStep> {
  const Batch();
  @override
  Type get eventType => BatchStep;
  @override
  void executeView(ViewCommandContext<int, String, BatchStep> context) {
    SignalBatch.run(() {
      context.emit(context.currentState + 10);
      context.emitTransition(TransitionStatus.busy);
    });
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
    Object? next,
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
  final _transition = SeededStateEmitter<TransitionStatus>(
    initialState: TransitionStatus.init,
  );
  final notices = <String>[];
  @override
  SeededStateSource<TransitionStatus> get transition => _transition;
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
  test('plain class extends CommandViewModel', () async {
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
    expect(states, [0, 3]);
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

  test(
    'registerSignal and SignalBatch commit atomically and dispose',
    () async {
      final vm = TestVm()..init();
      final combined = (
        vm.state.signal,
        vm.transition.signal,
        vm.flag.readOnly,
      ).zip.mapN((s, t, f) => '$s:${t.name}:$f');
      final log = <String>[];
      void record() => log.add(combined.value);
      combined.addListener(record);

      SignalBatch.run(() {
        vm.flag.value = true;
        vm.add(BatchStep());
      });
      expect(log, ['10:busy:true']);

      combined.removeListener(record);
      await vm.dispose();
      expect(vm.flag.isDisposed, isTrue);
      final lateSlot = vm.registerSignal<int>(1);
      expect(lateSlot.isDisposed, isTrue);
    },
  );

  test('shared channels survive child disposal and bubble', () async {
    final emitter = SeededStateEmitter<TransitionStatus>(
      initialState: TransitionStatus.init,
    );
    final sink = StreamController<String>.broadcast();
    final values = <String>[];
    final sub = sink.stream.listen(values.add);
    final vm = TestVm(transitionEmitter: emitter, notificationSink: sink.sink);
    vm.emitTransition(TransitionStatus.busy);
    vm.emitNotification('child');
    await Future<void>.delayed(Duration.zero);
    expect(emitter.value.isBusy, isTrue);
    expect(values, ['child']);
    await vm.dispose();
    emitter.emit(TransitionStatus.failure);
    sink.add('parent');
    await Future<void>.delayed(Duration.zero);
    expect(emitter.value.isFailure, isTrue);
    expect(values, ['child', 'parent']);
    emitter.close();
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

  test('V-T-VM-CORE-001: ViewModel facets, ViewCommand hooks, and supertype '
      'delegated ViewCommands', () async {
    final vm = _DelegatedScreenVm()..init();
    final TransitionReadable transitionReadable = vm;
    final NotificationReadable<String> notificationReadable = vm;
    expect(transitionReadable.isBusy, isFalse);

    final notices = <String>[];
    final sub = notificationReadable.notification.listen(notices.add);

    await vm.addCompletable(_ScreenLoadEvent(false));
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.value, const _ScreenState(1));
    expect(vm.hookLog, [
      'beforeView',
      'executeView',
      'afterSuccessView',
      'afterView',
    ]);
    expect(
      vm.capturedViewContexts.every(
        (c) => identical(c, vm.capturedViewContexts.first),
      ),
      isTrue,
    );
    expect(notices, ['loaded', 'after-done']);

    vm.hookLog.clear();
    vm.capturedViewContexts.clear();
    await vm.addCompletable(_ScreenLoadEvent(true));
    await Future<void>.delayed(Duration.zero);
    expect(vm.hookLog, [
      'beforeView',
      'executeView',
      'afterFailureView',
      'afterView',
    ]);
    expect(
      vm.capturedViewContexts.every(
        (c) => identical(c, vm.capturedViewContexts.first),
      ),
      isTrue,
    );
    expect(vm.transition.value, TransitionStatus.failure);

    await sub.cancel();
    await vm.dispose();
  });
}

sealed class _BaseViewState {
  const _BaseViewState(this.count);
  final int count;
}

final class _ScreenState extends _BaseViewState {
  const _ScreenState(super.count);
  @override
  bool operator ==(Object other) =>
      other is _ScreenState && other.count == count;
  @override
  int get hashCode => count.hashCode;
}

final class _ScreenLoadEvent {
  _ScreenLoadEvent(this.fail);
  final bool fail;
}

final class _AppViewContext
    implements ViewCommandContext<_BaseViewState, Object, _ScreenLoadEvent> {
  _AppViewContext(this.inner);
  final ViewCommandContext<_BaseViewState, Object, _ScreenLoadEvent> inner;
  @override
  _ScreenLoadEvent get event => inner.event;
  @override
  _BaseViewState get currentState => inner.currentState;
  @override
  _BaseViewState? get currentStateOrNull => inner.currentStateOrNull;
  @override
  bool get hasState => inner.hasState;
  @override
  CommandEmitter<_BaseViewState> get emit => inner.emit;
  @override
  CancelToken get cancelToken => inner.cancelToken;
  @override
  T? capability<T extends Object>() => inner.capability<T>();
  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      inner.reportError(error, stackTrace);
  @override
  TransitionStatus get currentTransition => inner.currentTransition;
  @override
  bool get isBusy => inner.isBusy;
  @override
  void emitTransition(TransitionStatus status) => inner.emitTransition(status);
  @override
  void emitNotification(Object notification) =>
      inner.emitNotification(notification);
}

final class _DelegatedViewCommand
    extends ViewCommand<_BaseViewState, Object, _ScreenLoadEvent> {
  _DelegatedViewCommand(this.log, this.contexts);
  final List<String> log;
  final List<_AppViewContext> contexts;

  @override
  _AppViewContext bindContext(CommandContext<dynamic, dynamic> context) =>
      _AppViewContext(super.bindContext(context));

  @override
  void beforeView(covariant _AppViewContext context) {
    log.add('beforeView');
    contexts.add(context);
    context.emitTransition(TransitionStatus.busy);
  }

  @override
  void executeView(covariant _AppViewContext context) {
    log.add('executeView');
    contexts.add(context);
    if (context.event.fail) throw StateError('boom');
    context.emit(_ScreenState(context.currentState.count + 1));
    context.emitNotification('loaded');
  }

  @override
  void afterSuccessView(covariant _AppViewContext context) {
    log.add('afterSuccessView');
    contexts.add(context);
    context.emitTransition(TransitionStatus.idle);
  }

  @override
  void afterFailureView(
    covariant _AppViewContext context,
    Object error,
    StackTrace stackTrace,
  ) {
    log.add('afterFailureView');
    contexts.add(context);
    context.emitTransition(TransitionStatus.failure);
  }

  @override
  void afterView(covariant _AppViewContext context) {
    log.add('afterView');
    contexts.add(context);
    if (!context.event.fail) context.emitNotification('after-done');
  }
}

final class _TranslatingChannels implements ViewChannels<Object> {
  _TranslatingChannels(this._host);
  final CommandViewModel<_ScreenState, String, _ScreenLoadEvent> _host;
  @override
  SeededStateSource<TransitionStatus> get transition => _host.transition;
  @override
  void emitTransition(TransitionStatus status) => _host.emitTransition(status);
  @override
  void emitNotification(Object notification) =>
      _host.emitNotification('$notification');
}

final class _DelegatedScreenVm
    extends CommandViewModel<_ScreenState, String, _ScreenLoadEvent> {
  _DelegatedScreenVm() : super(initialState: const _ScreenState(0)) {
    registerCapability<ViewChannels<Object>>(_TranslatingChannels(this));
  }

  final hookLog = <String>[];
  final capturedViewContexts = <_AppViewContext>[];

  @override
  List<Command<dynamic, dynamic>> get delegatedCommands => [
    _DelegatedViewCommand(hookLog, capturedViewContexts),
  ];
}

class _AsyncDisposeVm extends CommandViewModel<int, String, int> {
  _AsyncDisposeVm(this.cleanup) : super(initialState: 0);
  final Completer<void> cleanup;
  @override
  Future<void> onDispose() => cleanup.future;
}
