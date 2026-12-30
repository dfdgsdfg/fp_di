import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:dangular_view_model/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../support/recording_observer.dart';

class TestVm extends CommandViewModel<int, String, Object> {
  TestVm({
    super.observers,
    super.transitionEmitter,
    super.notificationSink,
    super.selectorOverrides,
    super.transitionSelectorOverrides,
  }) : super(initialState: 0) {
    on(const Increment());
    on(const Batch());
  }

  late final flag = registerNotifier<bool>(false);
}

class Increment extends ViewCommand<int, String, int> {
  const Increment();
  @override
  Type get eventType => int;
  @override
  void execute(ViewCommandContext<int, String, int> context) {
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
  void execute(ViewCommandContext<int, String, BatchStep> context) {
    ListenableBatch.run(() {
      context.emit(context.currentState + 10);
      context.emitTransition(TransitionStatus.busy);
    });
  }
}

final class _CustomChannels implements ViewChannels<String> {
  final _transition = SeededListenableStateEmitter<TransitionStatus>(
    initialState: TransitionStatus.init,
  );
  final notices = <String>[];
  @override
  SeededListenableStateSource<TransitionStatus> get transition => _transition;
  @override
  void emitTransition(TransitionStatus status) => _transition.emit(status);
  @override
  void emitNotification(String notification) => notices.add(notification);
  void close() => _transition.close();
}

final class _ChannelHost extends CommandStateMachine<int, int> {
  _ChannelHost(this.channels) : super(initialState: 0) {
    registerCapability<ViewChannels<String>>(channels);
    on(const Increment());
  }
  final _CustomChannels channels;
}

final class _OverrideOnInitVm extends CommandViewModel<int, String, int> {
  _OverrideOnInitVm({
    super.initialState,
    super.selectorOverrides,
    super.transitionSelectorOverrides,
    this.initOverride,
    this.transitionInitOverride,
  });

  final Signal<int>? initOverride;
  final Signal<bool>? transitionInitOverride;

  static final doubledToken = StateSelector<int?, int>(
    (source) => source.map((v) => (v ?? 0) * 2),
  );

  static final busyToken = StateSelector<TransitionStatus, bool>(
    (source) => source.map((status) => status.isBusy),
  );

  @override
  void onInit() {
    if (initOverride != null) {
      overrideSelector(doubledToken, initOverride!);
    }
    if (transitionInitOverride != null) {
      overrideTransitionSelector(busyToken, transitionInitOverride!);
    }
  }
}

final class _BoundedVm extends CommandViewModel<int, String, String> {
  _BoundedVm() : super(initialState: 0) {
    on(_StepToOne());
  }
}

final class _StepToOne extends ViewCommand<int, String, String> {
  @override
  Type get eventType => String;
  @override
  void execute(ViewCommandContext<int, String, String> context) {
    context.emitTransition(TransitionStatus.busy);
    context.emit(1);
    context.emitTransition(TransitionStatus.idle);
    context.emitNotification('stepped');
  }
}

void main() {
  test('plain class extends CommandViewModel', () async {
    final vm = TestVm();
    await vm.init();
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
    final listenableTransitions = <TransitionStatus>[];
    final states = <int>[];
    final notices = <String>[];
    final stateDone = Completer<void>();
    final transitionDone = Completer<void>();
    final noticeDone = Completer<void>();
    final detach = vm.transition.listen(transitions.add);
    void onListenableTransition() =>
        listenableTransitions.add(vm.transition.listenable.value);
    vm.transition.listenable.addListener(onListenableTransition);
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
    await vm.init();
    await vm.addCompletable(3);
    expect(vm.state.value, 3);
    expect(transitions, [TransitionStatus.busy, TransitionStatus.idle]);
    expect(listenableTransitions, [
      TransitionStatus.busy,
      TransitionStatus.idle,
    ]);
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
    vm.transition.listenable.removeListener(onListenableTransition);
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
    'registerNotifier and ListenableBatch commit atomically and dispose',
    () async {
      final vm = TestVm();
      await vm.init();
      final combined = (
        vm.state.listenable,
        vm.transition.listenable,
        vm.flag.readOnly,
      ).zip.mapN((s, t, f) => '$s:${t.name}:$f');
      final log = <String>[];
      void record() => log.add(combined.value);
      combined.addListener(record);

      ListenableBatch.run(() {
        vm.flag.value = true;
        vm.add(BatchStep());
      });
      expect(log, ['10:busy:true']);

      combined.removeListener(record);
      await vm.dispose();
      expect(vm.flag.isDisposed, isTrue);
      final lateSlot = vm.registerNotifier<int>(1);
      expect(lateSlot.isDisposed, isTrue);
    },
  );

  test(
    'CommandViewModel transition/selector overrides initialize cleanly',
    () async {
      final vm = _OverrideOnInitVm(
        initialState: 2,
        selectorOverrides: [
          _OverrideOnInitVm.doubledToken.overrideWith(Signals.constant(50)),
        ],
        initOverride: Signals.constant(77),
        transitionInitOverride: Signals.constant(true),
      );
      await vm.init();
      expect(vm.state.selectBy(_OverrideOnInitVm.doubledToken).value, 77);
      expect(
        vm.transition.selectSeeded(_OverrideOnInitVm.busyToken).value,
        isTrue,
      );
      await vm.dispose();

      final ctorVm = _OverrideOnInitVm(
        initialState: 1,
        transitionSelectorOverrides: [
          _OverrideOnInitVm.busyToken.overrideWith(Signals.constant(true)),
        ],
      );
      expect(
        ctorVm.transition.selectSeeded(_OverrideOnInitVm.busyToken).value,
        isTrue,
      );
      await ctorVm.dispose();
    },
  );

  test('CommandViewModel verifies status and notification channels via '
      'ViewModelTemporalObserver + TemporalGenerator', () async {
    final spec = TemporalSpec<int, String, String, dynamic, dynamic>.all([
      TemporalSpec.invariant(
        'bounded-one',
        holds: (s) => s.hasState && s.state! >= 0 && s.state! <= 1,
      ),
      TemporalSpec.leadsTo(
        'settles-idle',
        trigger: (s) => s.event != null,
        target: (s) =>
            s.status == TemporalTransitionStatus.idle &&
            s.notification == 'stepped',
      ),
    ]);

    final generator =
        TemporalGenerator<
          (
            _BoundedVm,
            ViewModelTemporalObserver<int, String, String, dynamic, dynamic>,
          )
        >(
          name: 'BoundedVmTemporalPbt',
          create: (_, _) {
            final vm = _BoundedVm();
            final obs =
                ViewModelTemporalObserver.attach<
                  int,
                  String,
                  String,
                  dynamic,
                  dynamic
                >(vm, spec: spec);
            return (vm, obs);
          },
          actions: [
            PbtAction.guided(
              name: 'step',
              run: (pair, _) async {
                if (!pair.$1.isInitialized) {
                  await pair.$1.init();
                }
                await pair.$1.addCompletable('go');
              },
            ),
          ],
          dispose: (pair) async {
            pair.$2.dispose();
            await pair.$1.dispose();
          },
        );

    final result = await runTemporalGenerator(
      generator,
      runs: 10,
      maxSteps: 5,
      seed: 9,
    );
    expect(result.passed, isTrue, reason: '${result.failure}');
  });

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
      final host = _ChannelHost(channels);
      await host.init();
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
      final vm = _AsyncDisposeVm(cleanup);
      await vm.init();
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
    final vm = _DelegatedScreenVm();
    await vm.init();
    final TransitionReadable transitionReadable = vm;
    final NotificationReadable<String> notificationReadable = vm;
    expect(transitionReadable.isBusy, isFalse);

    final notices = <String>[];
    final sub = notificationReadable.notification.listen(notices.add);

    await vm.addCompletable(_ScreenLoadEvent(false));
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.value, const _ScreenState(1));
    expect(vm.hookLog, ['before', 'execute', 'after']);
    expect(vm.transition.value, TransitionStatus.idle);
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
    expect(vm.hookLog, ['before', 'execute', 'onError', 'after']);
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

  test('ViewCommandContextAlgebra preserves ViewCommandContext channels across '
      'projections and gates local cancel', () async {
    final vm = _ProjectedViewVm();
    await vm.init();
    final notices = <String>[];
    final sub = vm.notification.listen(notices.add);

    await vm.addCompletable(_ScreenLoadEvent(false));
    await Future<void>.delayed(Duration.zero);

    expect(vm.state.value, const _ScreenState(11));
    expect(vm.transition.value, TransitionStatus.idle);
    expect(notices, ['outer-before', 'focused', 'outer-after']);
    expect(vm.seenProjectionLog, ['ev:9', 'cap:local', 'busy:true']);

    await sub.cancel();
    await vm.dispose();
  });

  group('Core contract alignment (G-SM-CORE-001 / 002)', () {
    test(
      'pre-cancelled parentCancelToken keeps owned channels open until dispose',
      () async {
        final preCancelled = CancelToken.cancelled(
          const ExternalCancelReason(),
        );
        var disposerRan = 0;
        final vm = _ParentCancelProbeVm(
          parentCancelToken: preCancelled,
          onDisposerRun: () => disposerRan++,
        );
        expect(disposerRan, 0);
        expect(vm.isDisposed, isFalse);
        expect(vm.transition.value, TransitionStatus.init);
        vm.emitTransition(TransitionStatus.busy);
        vm.emitNotification('ignored');
        expect(vm.transition.value, TransitionStatus.init);
        await vm.dispose();
        expect(disposerRan, 1);
        expect(vm.isDisposed, isTrue);
      },
    );

    test('ListenableBatch commits state and transition atomically before '
        'observers', () async {
      final observer = _BatchSnapshotObserver();
      final vm = _BatchVm(observers: [observer]);
      await vm.init();
      final temporal =
          ViewModelTemporalObserver.attach<int, String, Object, Never, Never>(
            vm,
            spec: TemporalSpec<int, String, Object, Never, Never>.invariant(
              'state_and_transition_committed',
              holds: (snap) {
                if (snap.status == TemporalTransitionStatus.idle) {
                  return snap.state == 42;
                }
                return true;
              },
            ),
          );

      ListenableBatch.run(() {
        vm.emitBoth(42, TransitionStatus.idle);
        expect(observer.snapshots, isEmpty);
      });
      expect(observer.snapshots, [(42, TransitionStatus.idle)]);

      expect(
        () => ListenableBatch.run(() async {
          vm.emitBoth(99, TransitionStatus.failure);
        }),
        throwsArgumentError,
      );
      expect(observer.snapshots, [(42, TransitionStatus.idle)]);

      temporal.dispose();
      await vm.dispose();
    });

    test('dispose completes when notification subscriber is paused or inside '
        'await for (VM-H2)', () async {
      final vm = TestVm();
      await vm.init();
      final sub = vm.notification.listen((_) {})..pause();
      await Future<void>.sync(vm.dispose).timeout(const Duration(seconds: 2));
      expect(vm.isDisposed, isTrue);
      await sub.cancel();

      final vm2 = TestVm();
      await vm2.init();
      final disposedInsideAwaitFor = Completer<void>();
      unawaited(() async {
        await for (final n in vm2.notification) {
          if (n == 'logout') {
            await Future<void>.sync(
              vm2.dispose,
            ).timeout(const Duration(seconds: 2));
            disposedInsideAwaitFor.complete();
          }
        }
      }());
      await Future<void>.delayed(Duration.zero);
      vm2.emitNotification('logout');
      await disposedInsideAwaitFor.future.timeout(const Duration(seconds: 2));
      expect(vm2.isDisposed, isTrue);
    });

    test('ViewModelObserver exceptions route via reportError without breaking '
        'ListenableBatch, closed notificationSink is isolated, and dispose in '
        'onCreate skips listener wiring (F-09, VM-L7)', () async {
      final errors = <Object>[];
      final vm = _ErrorProbeVm(
        errors: errors,
        notificationSink: _ThrowingSink(),
        observers: [_ThrowingVmObserver(), _RecordingErrorsObserver(errors)],
        throwInOnError: true,
      );
      await vm.init();
      final combined = (
        vm.state.listenable,
        vm.transition.listenable,
      ).zip.mapN((s, t) => '$s:${t.name}');
      final seen = <String>[];
      void record() => seen.add(combined.value);
      combined.addListener(record);

      ListenableBatch.run(() {
        vm.emitBoth(1, TransitionStatus.idle);
      });
      expect(seen, ['1:idle']);
      vm.emitNotification('hello');
      expect(errors.whereType<StateError>(), isNotEmpty);
      combined.removeListener(record);
      await vm.dispose();

      final onCreateDispose = _ErrorProbeVm(
        errors: <Object>[],
        observers: [_DisposingOnCreateObserver()],
      );
      expect(onCreateDispose.isDisposed, isTrue);
    });

    test('ViewModelObserver works as abstract mixin class without shadowing '
        'StateMachineObserver overrides', () async {
      final observer = _MixedVmCommandObserver();
      final vm = _ErrorProbeVm(errors: <Object>[], observers: [observer]);
      await vm.init();
      vm.emitBoth(4, TransitionStatus.busy);
      vm.emitNotification('ping');
      vm.reportError(StateError('vm-err'));
      await vm.dispose();
      expect(observer.errors, hasLength(1));
      expect(observer.transitions, contains(TransitionStatus.busy));
      expect(observer.notifications, ['ping']);
      expect(observer.started, isNotEmpty);
    });

    test(
      'cancelledTransition resets busy safely, onCreate unregister is not '
      'resurrected, and ViewCommand runs in dispose ensure (M8/F-04/F-12)',
      () async {
        // 1. cancelledTransition resets owned busy -> idle on cancel.
        final group = CancelGroup('g');
        final resetVm = _CancelResetVm(group);
        await resetVm.init();
        final gate1 = Completer<void>();
        final f1 = resetVm.addCompletable(_StartBusyEv(gate1));
        await Future<void>.delayed(Duration.zero);
        expect(resetVm.isBusy, isTrue);
        resetVm.cancelGroup(group);
        gate1.complete();
        await f1;
        await Future<void>.delayed(Duration.zero);
        expect(resetVm.transition.value, TransitionStatus.idle);

        // 2. Newer busy supersedes epoch so cancelled after() keeps it.
        final gate2 = Completer<void>();
        final f2 = resetVm.addCompletable(_StartBusyEv(gate2));
        await Future<void>.delayed(Duration.zero);
        expect(resetVm.isBusy, isTrue);
        await resetVm.addCompletable(const _NewBusyEv());
        resetVm.cancelGroup(group);
        gate2.complete();
        await f2;
        await Future<void>.delayed(Duration.zero);
        expect(resetVm.isBusy, isTrue);
        await resetVm.dispose();

        // 3. ViewModelObserver unregistered inside onCreate is not resurrected.
        final unregObs = _SelfUnregisterVmObserver();
        final unregVm = _UnregTestVm(observers: [unregObs]);
        await unregVm.init();
        unregVm.emitTransition(TransitionStatus.busy);
        expect(unregObs.transitions, 0);
        await unregVm.dispose();

        // 4. ViewCommand dispatched inside dispose() CommandPlan.ensure runs
        //    without StateError on missing ViewChannels<N>.
        var cleanupRan = false;
        final disposeVm = _DisposeEnsureVm(() => cleanupRan = true);
        await disposeVm.init();
        final holdGate = Completer<void>();
        final planRun = disposeVm.runPlan(
          CommandPlan.awaitEffect<int, int, void>(
            (_) => holdGate.future,
          ).ensure(const CommandPlan<int, int>.dispatch(1)),
        );
        await Future<void>.delayed(Duration.zero);
        final disposing = disposeVm.dispose();
        holdGate.complete();
        expect(await planRun, PlanOutcome.cancelled);
        await disposing;
        expect(cleanupRan, isTrue);
      },
    );

    test('CommandViewModel supports CommandPolicy, CommandLane, composed '
        'DispatchPolicy, and ViewModelSupervisor forwarding', () async {
      final log = <String>[];
      final lane = CommandLane('vm.work');
      final activeGroup = CancelGroup('vm.active');
      final firstGate = Completer<void>();
      final firstStarted = Completer<void>();

      final supervisor = ViewModelSupervisor<String, int, String, Object>(
        plan: SupervisorPlan<String>.single('main'),
        create: (_, _) => _DispatchComposedVm(lane, activeGroup, log),
      );
      await supervisor.init();

      final first = supervisor.addCompletable(
        _VmLaneEvent('first', gate: firstGate, started: firstStarted),
      );
      await firstStarted.future;
      final second = supervisor.addCompletable(const _VmLaneEvent('second'));
      final reset = supervisor.addCompletable(const _VmCancelEvent());
      await Future<void>.delayed(Duration.zero);

      firstGate.complete();
      await Future.wait(<Future<void>>[first, second, reset]);

      expect(log, contains('start:first'));
      expect(log, contains('cancelled:first'));
      expect(log, contains('reset:done'));
      // Second was cancelled before execution started by cancelsGroups on reset
      // or ran serialized after first on the shared CommandLane.
      expect(log.indexOf('start:first') < log.indexOf('reset:done'), isTrue);
      await supervisor.dispose();
    });

    test('CommandViewModel inherits eventCancelToken and laneQueueBehavior '
        'hooks cleanly', () async {
      final gate = Completer<void>();
      final qCancel = CancelSource();
      addTearDown(qCancel.dispose);
      final log = <String>[];
      final lane = CommandLane('vm.queue.hooks');
      final vm = _HookViewModel(lane, log);
      await vm.init();
      addTearDown(vm.dispose);

      final f1 = vm.addCompletable(_VmHookEv('hold', gate: gate));
      final fDrop = vm.addCompletable(
        _VmHookEv('drop', behavior: LaneQueueBehavior.dropIfBusy),
      );
      final fStale = vm.addCompletable(_VmHookEv('stale'));
      final fLatest = vm.addCompletable(
        _VmHookEv('latest', behavior: LaneQueueBehavior.replaceQueued),
      );
      final fGuarded = vm.addCompletable(
        _VmHookEv('guarded', token: qCancel.token),
      );
      qCancel.cancel(const ExternalCancelReason('vm-cancel'));

      await Future.wait([fDrop, fStale, fGuarded]);
      gate.complete();
      await Future.wait([f1, fLatest]);

      expect(log, ['hold', 'latest']);
      expect(vm.unstarted, [
        ('drop', UnstartedEventReason.policyDropped),
        ('stale', UnstartedEventReason.policyDropped),
        ('guarded', UnstartedEventReason.cancelled),
      ]);
    });
  });
}

final class _MixedVmCommandObserver
    with StateMachineObserver, ViewModelObserver, CommandObserver {
  final List<Object> errors = [];
  final List<TransitionStatus> transitions = [];
  final List<Object> notifications = [];
  final List<Object?> started = [];

  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) => errors.add(error);

  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) => transitions.add(status);

  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) => notifications.add(notification);

  @override
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => started.add(event);
}

final class _ThrowingSink implements Sink<String> {
  @override
  void add(String data) => throw StateError('sink-closed');
  @override
  void close() {}
}

final class _ThrowingVmObserver implements ViewModelObserver {
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {}
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) => throw StateError('transition-obs-boom');
  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) => throw StateError('notification-obs-boom');
}

final class _RecordingErrorsObserver implements StateMachineObserver {
  _RecordingErrorsObserver(this.errors);
  final List<Object> errors;
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {}
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) => errors.add(error);
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
}

final class _DisposingOnCreateObserver implements StateMachineObserver {
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {
    unawaited(Future<void>.sync(sm.dispose));
  }

  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {}
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
}

final class _ErrorProbeVm extends CommandViewModel<int, String, Object> {
  _ErrorProbeVm({
    required this.errors,
    this.throwInOnError = false,
    super.observers,
    super.notificationSink,
  }) : super(initialState: 0) {
    if (!isDisposing && !isDisposed) {
      on(_EmitPairCommand());
    }
  }
  final List<Object> errors;
  final bool throwInOnError;

  void emitBoth(int stateValue, TransitionStatus status) =>
      add(_EmitPairEvent(stateValue, status));

  @override
  void onError(Object error, StackTrace stackTrace) {
    errors.add(error);
    if (throwInOnError) throw StateError('onError-rethrow');
  }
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
  @override
  bool resetBusyIfOwned([TransitionStatus status = TransitionStatus.idle]) =>
      inner.resetBusyIfOwned(status);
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
  void before(covariant _AppViewContext context) {
    log.add('before');
    contexts.add(context);
    context.emitTransition(TransitionStatus.busy);
  }

  @override
  void execute(covariant _AppViewContext context) {
    log.add('execute');
    contexts.add(context);
    if (context.event.fail) throw StateError('boom');
    context.emit(_ScreenState(context.currentState.count + 1));
    context.emitTransition(TransitionStatus.idle);
    context.emitNotification('loaded');
  }

  @override
  void onError(
    covariant _AppViewContext context,
    Object error,
    StackTrace stackTrace,
  ) {
    log.add('onError');
    contexts.add(context);
    context.emitTransition(TransitionStatus.failure);
  }

  @override
  void after(covariant _AppViewContext context) {
    log.add('after');
    contexts.add(context);
    if (!context.event.fail) context.emitNotification('after-done');
  }
}

final class _TranslatingChannels implements ViewChannels<Object> {
  _TranslatingChannels(this._host);
  final CommandViewModel<_ScreenState, String, _ScreenLoadEvent> _host;
  @override
  SeededListenableStateSource<TransitionStatus> get transition =>
      _host.transition;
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
    onDelegated(_DelegatedViewCommand(hookLog, capturedViewContexts));
  }

  final hookLog = <String>[];
  final capturedViewContexts = <_AppViewContext>[];
}

class _AsyncDisposeVm extends CommandViewModel<int, String, int> {
  _AsyncDisposeVm(this.cleanup) : super(initialState: 0);
  final Completer<void> cleanup;
  @override
  Future<void> onDispose() => cleanup.future;
}

final class _ParentCancelProbeVm extends CommandViewModel<int, String, int> {
  _ParentCancelProbeVm({
    super.parentCancelToken,
    required void Function() onDisposerRun,
  }) : super(initialState: 0) {
    registerDisposer(onDisposerRun);
  }
}

final class _EmitPairEvent {
  const _EmitPairEvent(this.stateValue, this.status);
  final int stateValue;
  final TransitionStatus status;
}

final class _BatchVm extends CommandViewModel<int, String, Object> {
  _BatchVm({super.observers}) : super(initialState: 0) {
    if (!isDisposing && !isDisposed) {
      on(_EmitPairCommand());
    }
  }

  void emitBoth(int stateValue, TransitionStatus status) {
    add(_EmitPairEvent(stateValue, status));
  }
}

final class _EmitPairCommand extends ViewCommand<int, String, _EmitPairEvent> {
  @override
  Type get eventType => _EmitPairEvent;
  @override
  void execute(ViewCommandContext<int, String, _EmitPairEvent> context) {
    context.emit(context.event.stateValue);
    context.emitTransition(context.event.status);
  }
}

final class _BatchSnapshotObserver implements ViewModelObserver {
  final snapshots = <(int, TransitionStatus)>[];

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {}
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) {
    snapshots.add((vm.state.value, status));
  }

  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) {}
}

final class _ProjectedViewVm
    extends CommandViewModel<_ScreenState, String, _ScreenLoadEvent> {
  _ProjectedViewVm() : super(initialState: const _ScreenState(1)) {
    on(_ProjectedViewCommand(seenProjectionLog));
  }
  final seenProjectionLog = <String>[];
}

final class _ProjectedViewCommand
    extends ViewCommand<_ScreenState, String, _ScreenLoadEvent> {
  _ProjectedViewCommand(this.log);
  final List<String> log;

  @override
  void execute(ViewCommandContext<_ScreenState, String, _ScreenLoadEvent> ctx) {
    final local = CancelSource();
    ctx.emitTransition(TransitionStatus.busy);
    ctx.emitNotification('outer-before');

    final projected = ctx
        .withEvent<int>(9)
        .withCapability<String>('local')
        .focus<int>(get: (s) => s.count, set: (_, next) => _ScreenState(next));
    log.add('ev:${projected.event}');
    log.add('cap:${projected.capability<String>()}');
    log.add('busy:${projected.isBusy}');
    projected.emit(projected.currentState + 10);
    projected.emitNotification('focused');

    final scoped = projected.withCancel(local.token);
    local.cancel(const ExternalCancelReason('local-stop'));
    scoped.emit(999);
    scoped.emitTransition(TransitionStatus.failure);
    scoped.emitNotification('dropped');

    ctx.emitTransition(TransitionStatus.idle);
    ctx.emitNotification('outer-after');
  }
}

final class _CancelResetVm
    extends CommandViewModel<int, String, _CancelResetEv> {
  _CancelResetVm(this.group) : super(initialState: 0) {
    on(_CancelResetCmd(), dispatch: DispatchPolicy.cancelGroups([group]));
    on(_NewBusyCmd());
  }
  final CancelGroup group;
}

sealed class _CancelResetEv {
  const _CancelResetEv();
}

final class _StartBusyEv extends _CancelResetEv {
  const _StartBusyEv(this.gate);
  final Completer<void> gate;
}

final class _NewBusyEv extends _CancelResetEv {
  const _NewBusyEv();
}

final class _CancelResetCmd extends ViewCommand<int, String, _StartBusyEv> {
  @override
  TransitionStatus? get cancelledTransition => TransitionStatus.idle;

  @override
  Future<void> execute(
    ViewCommandContext<int, String, _StartBusyEv> context,
  ) async {
    context.emitTransition(TransitionStatus.busy);
    await context.event.gate.future;
  }
}

final class _NewBusyCmd extends ViewCommand<int, String, _NewBusyEv> {
  @override
  void execute(ViewCommandContext<int, String, _NewBusyEv> context) {
    context.emitTransition(TransitionStatus.busy);
  }
}

final class _SelfUnregisterVmObserver
    with StateMachineObserver, ViewModelObserver {
  int transitions = 0;

  @override
  void onCreate(StateMachine<dynamic, dynamic> machine) {
    machine.unregisterObserver(this);
  }

  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) => transitions++;
}

final class _UnregTestVm extends CommandViewModel<int, String, int> {
  _UnregTestVm({super.observers}) : super(initialState: 0);
}

final class _DisposeEnsureViewCmd extends ViewCommand<int, String, int> {
  _DisposeEnsureViewCmd(this.onRan);
  final VoidCallback onRan;

  @override
  void execute(ViewCommandContext<int, String, int> context) => onRan();
}

final class _DisposeEnsureVm extends CommandViewModel<int, String, int> {
  _DisposeEnsureVm(this.onRan) : super(initialState: 0) {
    on(_DisposeEnsureViewCmd(onRan));
  }
  final VoidCallback onRan;
}

final class _VmLaneEvent {
  const _VmLaneEvent(this.label, {this.gate, this.started});
  final String label;
  final Completer<void>? gate;
  final Completer<void>? started;
}

final class _VmCancelEvent {
  const _VmCancelEvent();
}

final class _VmLaneCmd extends ViewCommand<int, String, _VmLaneEvent> {
  _VmLaneCmd(this.log);
  final List<String> log;

  @override
  CommandPolicy get policy => const CommandPolicy.concurrent();

  @override
  Future<void> execute(
    ViewCommandContext<int, String, _VmLaneEvent> ctx,
  ) async {
    ctx.event.started?.complete();
    log.add('start:${ctx.event.label}');
    await (ctx.event.gate?.future ?? Future<void>.value());
    if (ctx.cancelToken.isCancelled) {
      log.add('cancelled:${ctx.event.label}');
      return;
    }
    log.add('done:${ctx.event.label}');
  }
}

final class _VmCancelCmd extends ViewCommand<int, String, _VmCancelEvent> {
  _VmCancelCmd(this.log);
  final List<String> log;

  @override
  void execute(ViewCommandContext<int, String, _VmCancelEvent> ctx) {
    log.add('reset:done');
    ctx.emit(ctx.currentState + 1);
  }
}

final class _DispatchComposedVm extends CommandViewModel<int, String, Object> {
  _DispatchComposedVm(CommandLane lane, CancelGroup group, List<String> log)
    : super(initialState: 0) {
    on(
      _VmLaneCmd(log),
      dispatch:
          DispatchPolicy.onLane(lane) + DispatchPolicy.cancelGroups([group]),
    );
    on(_VmCancelCmd(log), dispatch: DispatchPolicy.cancelsGroups([group]));
  }
}

final class _VmHookEv with CompletableEventMixin {
  _VmHookEv(
    this.label, {
    this.gate,
    this.token,
    this.behavior = LaneQueueBehavior.enqueue,
  });

  final String label;
  final Completer<void>? gate;
  final CancelToken? token;
  final LaneQueueBehavior behavior;
}

final class _VmHookCmd extends ViewCommand<int, String, _VmHookEv> {
  _VmHookCmd(this.log);
  final List<String> log;

  @override
  Future<void> execute(ViewCommandContext<int, String, _VmHookEv> ctx) async {
    log.add(ctx.event.label);
    await ctx.event.gate?.future;
  }
}

final class _HookViewModel extends CommandViewModel<int, String, Object> {
  _HookViewModel(CommandLane lane, List<String> log) : super(initialState: 0) {
    on(_VmHookCmd(log), dispatch: DispatchPolicy.onLane(lane));
  }

  final unstarted = <(String, UnstartedEventReason)>[];

  @override
  CancelToken? eventCancelToken(Object event) =>
      event is _VmHookEv ? event.token : null;

  @override
  LaneQueueBehavior laneQueueBehavior(Object event) =>
      event is _VmHookEv ? event.behavior : LaneQueueBehavior.enqueue;

  @override
  void onUnstartedEventSettled(Object event, UnstartedEventReason reason) {
    if (event is _VmHookEv) unstarted.add((event.label, reason));
  }
}
