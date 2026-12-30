import 'dart:async';
import 'dart:math';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:dangular_view_model/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart'
    show
        AsyncFuzzController,
        PbtAction,
        TemporalGenerator,
        TemporalHostMixin,
        runTemporalGenerator;

PbtAction<_FourChannelHarness> _dispatchVmEvent(
  String name,
  String kind, {
  required int weight,
}) => PbtAction<_FourChannelHarness>.guided(
  name: name,
  weight: weight,
  guard: (h) => !h.vm.isDisposed,
  run: (h, _) async {
    h.pending.add(
      h.vm
          .addCompletable(_VmEvent(kind, h.nextId++))
          .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
    await Future<void>.delayed(Duration.zero);
  },
);

// ---------------------------------------------------------------------------
// Suite 1: CommandViewModel 4-channel TemporalGenerator PBT
// ---------------------------------------------------------------------------

final class _VmEvent with CompletableEventMixin {
  _VmEvent(this.kind, this.id);
  final String kind;
  final int id;
}

final class _VmCmd extends ViewCommand<int, String, _VmEvent> {
  _VmCmd(this.fuzz, this.group);
  final AsyncFuzzController fuzz;
  final CancelGroup group;

  @override
  Type get eventType => _VmEvent;

  @override
  TransitionStatus? get cancelledTransition => TransitionStatus.idle;

  @override
  Future<void> execute(ViewCommandContext<int, String, _VmEvent> ctx) async {
    final ev = ctx.event;
    if (ev.kind == 'batch') {
      ListenableBatch.run(() {
        ctx.emitTransition(TransitionStatus.busy);
        ctx.emit(ctx.currentState + 1);
        final flag = ctx.capability<BatchValueNotifier<bool>>()!;
        flag.value = !flag.value;
        ctx.emitNotification('batch:${ev.id}');
        ctx.emitTransition(TransitionStatus.idle);
      });
      return;
    }
    if (ev.kind == 'scoped') {
      final local = CancelSource();
      final scoped = ctx
          .withEvent<int>(ev.id)
          .withCapability<String>('local-cap')
          .focus<int>(get: (s) => s, set: (_, next) => next)
          .withCancel(local.token);
      local.cancel(const ExternalCancelReason('local-only'));
      // Must be gated without harming outer channels.
      scoped.emit(-999);
      scoped.emitTransition(TransitionStatus.failure);
      scoped.emitNotification('blocked');
      ctx.emitTransition(TransitionStatus.idle);
      ctx.emitNotification('scoped-ok:${ev.id}');
      local.dispose();
      return;
    }
    if (ev.kind == 'fail') {
      ctx.emitTransition(TransitionStatus.failure);
      throw StateError('vm-fail-${ev.id}');
    }
    ctx.emitTransition(TransitionStatus.busy);
    final task = fuzz.schedule<void>(
      'async:${ev.id}',
      () {},
      onError: () => StateError('async-err-${ev.id}'),
    );
    final race = Completer<void>();
    final detach = ctx.cancelToken.addListener(() {
      if (!race.isCompleted) race.complete();
    });
    unawaited(
      task.then(
        (_) {
          if (!race.isCompleted) race.complete();
        },
        onError: (Object error, StackTrace stack) {
          if (!race.isCompleted) race.completeError(error, stack);
        },
      ),
    );
    try {
      await race.future;
    } finally {
      detach();
    }
    if (ctx.cancelToken.isCancelled) return;
    ListenableBatch.run(() {
      ctx.emit(ctx.currentState + 1);
      ctx.emitNotification('done:${ev.id}');
      ctx.emitTransition(TransitionStatus.idle);
    });
  }

  @override
  void onError(
    ViewCommandContext<int, String, _VmEvent> ctx,
    Object error,
    StackTrace stackTrace,
  ) {
    ctx.emitTransition(TransitionStatus.failure);
  }
}

final class _FourChannelVm extends CommandViewModel<int, String, Object>
    implements ViewModelTemporalSpecifiable<int, String, Object, Never, Never> {
  _FourChannelVm(this.fuzz, this.group) : super(initialState: 0) {
    registerCapability<BatchValueNotifier<bool>>(flag);
    on(_VmCmd(fuzz, group), dispatch: DispatchPolicy.cancelGroups([group]));
  }

  final AsyncFuzzController fuzz;
  final CancelGroup group;
  late final flag = registerNotifier<bool>(false);

  @override
  TemporalSpec<int, String, Object, Never, Never> get temporalSpec =>
      TemporalSpec.all([
        TemporalSpec.invariant(
          'state-non-negative',
          holds: (s) => !s.hasState || s.state! >= 0,
        ),
        TemporalSpec.never(
          'no-blocked-notification',
          (s) => s.notification == 'blocked',
        ),
        TemporalSpec.leadsTo(
          'busy-settles',
          trigger: (s) => s.status == TemporalTransitionStatus.busy,
          target: (s) => s.status != TemporalTransitionStatus.busy,
          allowDispose: true,
        ),
      ]);
}

final class _FourChannelHarness {
  _FourChannelHarness(this.fuzz) {
    group = CancelGroup('vm_g');
    vm = _FourChannelVm(fuzz, group)..init();
    observer =
        ViewModelTemporalObserver.attachHost<int, String, Object, Never, Never>(
          vm,
        )!;
    // Attach a paused subscriber to prove dispose() never deadlocks on it.
    pausedSub = vm.notification.listen((_) {});
    pausedSub.pause();
    awaitForSub = vm.notification.listen((n) {
      seenNotifications.add(n);
    });
  }

  final AsyncFuzzController fuzz;
  late final CancelGroup group;
  late final _FourChannelVm vm;
  late final ViewModelTemporalObserver<int, String, Object, Never, Never>
  observer;
  late final StreamSubscription<String> pausedSub;
  late final StreamSubscription<String> awaitForSub;
  final seenNotifications = <String>[];
  final pending = <Future<void>>[];
  int nextId = 0;
  bool disposed = false;

  Future<void> yieldOnce() => Future<void>.delayed(Duration.zero);

  void _drainFuzz() {
    final rng = Random(0);
    var guard = 0;
    while (fuzz.hasPending && guard < 200) {
      fuzz.completeRandom(rng);
      guard++;
    }
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    await Future<void>.sync(vm.dispose).timeout(const Duration(seconds: 2));
    _drainFuzz();
    await Future.wait(pending).timeout(const Duration(seconds: 2));
    observer.dispose();
    await awaitForSub.cancel();
    // Paused subscription must not block dispose.
    unawaited(pausedSub.cancel());
  }
}

// ---------------------------------------------------------------------------
// Suite 2: Differential CommandViewModel vs FakeViewModel helpers
// ---------------------------------------------------------------------------

final class _DiffWrap implements DelegatableEvent<_DiffInner> {
  _DiffWrap(this.inner);
  final _DiffInner inner;
  @override
  _DiffInner get event => inner;
}

final class _DiffInner with CompletableEventMixin {
  _DiffInner(this.tag);
  final String tag;
}

final class _DiffCmd extends ViewCommand<int, String, _DiffInner> {
  @override
  Type get eventType => _DiffInner;
  @override
  void execute(ViewCommandContext<int, String, _DiffInner> ctx) {}
}

final class _DiffBatchEvent {
  const _DiffBatchEvent(this.next, this.status, {this.rollback = false});
  final int next;
  final TransitionStatus status;
  final bool rollback;
}

final class _DiffBatchCmd extends ViewCommand<int, String, _DiffBatchEvent> {
  @override
  Type get eventType => _DiffBatchEvent;
  @override
  void execute(ViewCommandContext<int, String, _DiffBatchEvent> ctx) {
    if (ctx.event.rollback) {
      try {
        ListenableBatch.run(() async {
          ctx.emit(ctx.event.next);
          ctx.emitTransition(ctx.event.status);
        });
      } on ArgumentError {
        /* Expected async batch rejection rollback. */
      }
      return;
    }
    ListenableBatch.run(() {
      ctx.emit(ctx.event.next);
      ctx.emitTransition(ctx.event.status);
    });
  }
}

final class _DiffCommandVm extends CommandViewModel<int, String, Object> {
  _DiffCommandVm({super.observers}) : super(initialState: 0) {
    on(_DiffCmd());
    on(_DiffBatchCmd());
  }
}

final class _OrderObserver implements ViewModelObserver {
  final log = <String>[];
  final snapshots = <(int?, TransitionStatus)>[];

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) => log.add('create');
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) =>
      log.add('ev:${event.runtimeType}');
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {
    log.add('chg:$previous->$next');
    snapshots.add((
      next as int?,
      (sm as ViewModel<dynamic, dynamic, dynamic>).transition.value,
    ));
  }

  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) {
    log.add('tr:${status.name}');
    snapshots.add((vm.state.valueOrNull, status));
  }

  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) => log.add('nt:$notification');
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) => log.add('dispose');
}

// ---------------------------------------------------------------------------
// Suite 3: ViewModelSupervisor TemporalGenerator PBT
// ---------------------------------------------------------------------------

enum _SupKey { a, b, c }

final class _ChildVm extends CommandViewModel<int, String, Object> {
  _ChildVm(
    this.id, {
    required this.failOnInit,
    required this.initFuzz,
    required this.disposeDelay,
    super.parentCancelToken,
  }) : super(initialState: id) {
    on(_ChildEmitCmd());
  }

  final int id;
  final bool failOnInit;
  final AsyncFuzzController? initFuzz;
  final Completer<void>? disposeDelay;

  @override
  FutureOr<void> onInit() async {
    final fuzz = initFuzz;
    if (fuzz != null) {
      await fuzz.schedule<void>('child-init:$id', () {
        if (failOnInit) throw StateError('child-init-fail-$id');
      }, onError: () => StateError('child-init-fuzz-fail-$id'));
      return;
    }
    if (failOnInit) throw StateError('child-init-fail-$id');
  }

  @override
  Future<void> onDispose() async {
    final gate = disposeDelay;
    if (gate != null) await gate.future;
  }
}

final class _ChildEmitEvent with CompletableEventMixin {
  _ChildEmitEvent(this.value, this.status, this.notice);
  final int value;
  final TransitionStatus status;
  final String notice;
}

final class _ChildEmitCmd extends ViewCommand<int, String, _ChildEmitEvent> {
  @override
  Type get eventType => _ChildEmitEvent;
  @override
  void execute(ViewCommandContext<int, String, _ChildEmitEvent> ctx) {
    ctx.emit(ctx.event.value);
    ctx.emitTransition(ctx.event.status);
    ctx.emitNotification(ctx.event.notice);
  }
}

final class _VmSupObserver implements ViewModelObserver {
  _VmSupObserver(this.onIdleCheck, this.isDisposingFlag);
  final void Function() onIdleCheck;
  final bool Function() isDisposingFlag;
  bool callbackDuringDisposing = false;

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {
    if (isDisposingFlag()) callbackDuringDisposing = true;
  }

  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) {
    if (isDisposingFlag()) callbackDuringDisposing = true;
    if (status == TransitionStatus.idle) onIdleCheck();
  }

  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) {
    if (isDisposingFlag()) callbackDuringDisposing = true;
  }

  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
}

final class _VmSupSnapshot {
  const _VmSupSnapshot({
    required this.generation,
    required this.prevGeneration,
    required this.idleBeforeOldDisposed,
    required this.callbackDuringDisposing,
    required this.staleNoticeSeen,
    required this.busyStuckAfterCancel,
  });

  final int generation;
  final int prevGeneration;
  final bool idleBeforeOldDisposed;
  final bool callbackDuringDisposing;
  final bool staleNoticeSeen;
  final bool busyStuckAfterCancel;
}

final class _TrackingVmSupervisor
    extends ViewModelSupervisor<_SupKey, int, String, Object> {
  _TrackingVmSupervisor.fromSignal({
    required this.onRetired,
    required super.keySignal,
    required super.plan,
    required super.create,
    super.disposeBeforeCreate,
    super.parentCancelToken,
    super.observers,
  }) : super.fromSignal();

  final void Function(_ChildVm child) onRetired;

  @override
  void onActiveMachineChanged(
    StateMachine<int, Object>? previous,
    StateMachine<int, Object>? incoming,
  ) {
    super.onActiveMachineChanged(previous, incoming);
    if (previous is _ChildVm) {
      onRetired(previous);
    }
  }
}

final class _VmSupPbtHarness
    with TemporalHostMixin<_VmSupSnapshot, String, String, String, String> {
  _VmSupPbtHarness({
    required this.disposeBeforeCreate,
    required this.initFuzz,
  }) {
    plan = SupervisorPlan<_SupKey>(
      initial: _SupKey.a,
      transitions: {
        _SupKey.a: {_SupKey.b},
        _SupKey.b: {_SupKey.c, _SupKey.a},
        _SupKey.c: {_SupKey.a},
      },
    );
    keySource = StateMachinePlanKeySource<_SupKey>(plan: plan);
    observer = _VmSupObserver(() {
      if (!disposeBeforeCreate && retiredOutgoing.any((c) => !c.isDisposed)) {
        idleBeforeOldDisposed = true;
      }
    }, () => supervisor.isDisposing);
    supervisor = _TrackingVmSupervisor.fromSignal(
      onRetired: retiredOutgoing.add,
      keySignal: keySource.keySignal,
      plan: plan,
      disposeBeforeCreate: disposeBeforeCreate,
      parentCancelToken: parentCancel.token,
      observers: [observer],
      create: (key, token) {
        final id = ++nextChildId;
        final child = _ChildVm(
          id,
          failOnInit: failNextInit,
          initFuzz: useAsyncInitFuzz ? initFuzz : null,
          disposeDelay: null,
          parentCancelToken: token,
        );
        failNextInit = false;
        allChildren.add(child);
        return child;
      },
    );
    noticeSub = supervisor.notification.listen((n) {
      final active = supervisor.activeMachine;
      if (active is _ChildVm && n.startsWith('child:')) {
        final id = int.tryParse(n.substring('child:'.length));
        if (id != null && id != active.id) {
          staleNoticeSeen = true;
        }
      }
    });
    initTemporalMonitor(initialState: _snap(), hasInitialState: true);
  }

  final bool disposeBeforeCreate;
  final AsyncFuzzController initFuzz;
  final parentCancel = CancelSource();
  late final SupervisorPlan<_SupKey> plan;
  late final StateMachinePlanKeySource<_SupKey> keySource;
  late final _VmSupObserver observer;
  late final ViewModelSupervisor<_SupKey, int, String, Object> supervisor;
  late final StreamSubscription<String> noticeSub;
  final allChildren = <_ChildVm>[];
  final retiredOutgoing = <_ChildVm>{};
  int nextChildId = 0;
  int prevGeneration = 0;
  int currentGeneration = 0;
  bool failNextInit = false;
  bool useAsyncInitFuzz = false;
  bool idleBeforeOldDisposed = false;
  bool staleNoticeSeen = false;
  bool busyStuckAfterCancel = false;
  bool disposed = false;

  @override
  TemporalSpec<_VmSupSnapshot, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'gen-monotone',
      holds: (s) =>
          !s.hasState || s.state!.generation >= s.state!.prevGeneration,
    ),
    TemporalSpec.invariant(
      'no-idle-before-old-dispose',
      holds: (s) => !s.hasState || !s.state!.idleBeforeOldDisposed,
    ),
    TemporalSpec.invariant(
      'no-callback-during-disposing',
      holds: (s) => !s.hasState || !s.state!.callbackDuringDisposing,
    ),
    TemporalSpec.invariant(
      'no-stale-child-notice',
      holds: (s) => !s.hasState || !s.state!.staleNoticeSeen,
    ),
    TemporalSpec.invariant(
      'no-busy-stuck-after-cancel',
      holds: (s) => !s.hasState || !s.state!.busyStuckAfterCancel,
    ),
  ]);

  _VmSupSnapshot _snap() => _VmSupSnapshot(
    generation: currentGeneration,
    prevGeneration: prevGeneration,
    idleBeforeOldDisposed: idleBeforeOldDisposed,
    callbackDuringDisposing: observer.callbackDuringDisposing,
    staleNoticeSeen: staleNoticeSeen,
    busyStuckAfterCancel: busyStuckAfterCancel,
  );

  void drainInitFuzz() {
    final rng = Random(0);
    var guard = 0;
    while (initFuzz.hasPending && guard < 200) {
      initFuzz.completeRandom(rng);
      guard++;
    }
  }

  void record(String label) {
    if (disposed) return;
    prevGeneration = currentGeneration;
    currentGeneration = supervisor.generation;
    recordTemporal((m) => m.onStateChange(_snap(), label: label));
  }

  Future<void> ensureInit() async {
    if (!supervisor.isInitialized &&
        !supervisor.isDisposed &&
        !parentCancel.token.isCancelled) {
      try {
        await supervisor.init();
      } on StateError {
        // Recover cleanly when initial failNextInit triggers.
      }
      record('ensureInit');
    }
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    drainInitFuzz();
    await supervisor.dispose();
    keySource.dispose();
    parentCancel.dispose();
    await noticeSub.cancel();
    disposeTemporalMonitor();
  }
}

void main() {
  group('CommandViewModel 4-channel TemporalGenerator PBT', () {
    test(
      'passes safety/liveness with paused notification subscriber',
      () async {
        final generator = TemporalGenerator<_FourChannelHarness>(
          name: 'CommandViewModelFourChannelPbt',
          create: (_, fuzz) => _FourChannelHarness(fuzz),
          dispose: (h) => h.dispose(),
          actions: [
            _dispatchVmEvent('dispatch_batch', 'batch', weight: 3),
            _dispatchVmEvent('dispatch_async', 'async', weight: 3),
            _dispatchVmEvent('dispatch_scoped_algebra', 'scoped', weight: 2),
            _dispatchVmEvent('dispatch_fail', 'fail', weight: 2),
            PbtAction<_FourChannelHarness>.guided(
              name: 'cancel_group',
              weight: 2,
              guard: (h) => !h.vm.isDisposed,
              run: (h, _) => h.vm.cancelGroup(h.group),
            ),
            PbtAction<_FourChannelHarness>.guided(
              name: 'pause_notice_sub',
              weight: 1,
              guard: (h) => !h.disposed && !h.awaitForSub.isPaused,
              run: (h, _) => h.awaitForSub.pause(),
            ),
            PbtAction<_FourChannelHarness>.guided(
              name: 'resume_notice_sub',
              weight: 1,
              guard: (h) => !h.disposed && h.awaitForSub.isPaused,
              run: (h, _) => h.awaitForSub.resume(),
            ),
            PbtAction<_FourChannelHarness>.guided(
              name: 'complete_fuzz',
              weight: 4,
              guard: (h) => h.fuzz.hasPending,
              run: (h, ctx) async {
                unawaited(
                  h.fuzz.completeRandom(ctx.rng, errorProbability: 0.2),
                );
                await Future<void>.delayed(Duration.zero);
              },
            ),
            PbtAction<_FourChannelHarness>.guided(
              name: 'mid_flight_dispose',
              weight: 1,
              guard: (h) => !h.disposed,
              run: (h, _) => h.dispose(),
            ),
          ],
        );

        final result = await runTemporalGenerator(
          generator,
          runs: 40,
          maxSteps: 16,
          seed: 20261228,
          throwOnFailure: true,
          shrink: true,
        );
        expect(result.passed, isTrue, reason: '${result.failure}');
        final report = result.report!;
        expect(report.vacuousProperties, isEmpty);
        for (final entry in report.actionStats.entries) {
          expect(entry.value.executed, greaterThan(0), reason: entry.key);
        }
      },
    );
  });

  group('CommandViewModel vs FakeViewModel differential property test', () {
    test(
      '40 seeded traces match committed order, rollback, and settlement',
      () async {
        for (var seed = 0; seed < 40; seed++) {
          final rng = Random(seed);
          final realObs = _OrderObserver();
          final fakeObs = _OrderObserver();
          final realVm = _DiffCommandVm(observers: [realObs]);
          await realVm.init();
          final fakeVm = FakeViewModel<int, String, Object>(
            observers: [fakeObs],
          )..init();
          final realInners = <_DiffInner>[];
          final fakeInners = <_DiffInner>[];

          for (var step = 0; step < 12; step++) {
            final op = rng.nextInt(5);
            switch (op) {
              case 0:
                final next = rng.nextInt(50);
                final status = TransitionStatus
                    .values[rng.nextInt(TransitionStatus.values.length)];
                realVm.add(_DiffBatchEvent(next, status));
                ListenableBatch.run(() {
                  fakeVm.emitState(next);
                  fakeVm.emitTransition(status);
                });
              case 1:
                // Rolled-back async batch must emit nothing on either VM.
                final beforeReal = realObs.log.length;
                final beforeFake = fakeObs.log.length;
                realVm.add(
                  const _DiffBatchEvent(
                    999,
                    TransitionStatus.failure,
                    rollback: true,
                  ),
                );
                try {
                  unawaited(
                    ListenableBatch.run(() async {
                      fakeVm.emitState(999);
                      fakeVm.emitTransition(TransitionStatus.failure);
                    }),
                  );
                } on ArgumentError {
                  /* Expected async batch rejection rollback. */
                }
                expect(
                  realObs.log.length,
                  realVm.isDisposed ? beforeReal : beforeReal + 1,
                );
                expect(fakeObs.log.length, beforeFake);
              case 2:
                final rInner = _DiffInner('w-$step');
                final fInner = _DiffInner('w-$step');
                realInners.add(rInner);
                fakeInners.add(fInner);
                realVm.add(_DiffWrap(rInner));
                fakeVm.add(_DiffWrap(fInner));
              case 3:
                realVm.emitNotification('n-$step');
                fakeVm.emitNotification('n-$step');
              default:
                if (step > 8 && rng.nextBool()) {
                  await realVm.dispose();
                  await fakeVm.dispose();
                }
            }
            await Future<void>.delayed(Duration.zero);
          }

          // Post-dispose wrapped CompletableEvent must settle on both VMs.
          await realVm.dispose();
          await fakeVm.dispose();
          final postR = _DiffInner('post');
          final postF = _DiffInner('post');
          realInners.add(postR);
          fakeInners.add(postF);
          await realVm.addCompletable(_DiffWrap(postR));
          await fakeVm.addCompletable(_DiffWrap(postF));

          expect(
            realInners.every((e) => e.completer.isCompleted),
            isTrue,
            reason: 'seed=$seed real inner unsettled',
          );
          expect(
            fakeInners.every((e) => e.completer.isCompleted),
            isTrue,
            reason: 'seed=$seed fake inner unsettled',
          );
          expect(realObs.snapshots, fakeObs.snapshots, reason: 'seed=$seed');
          expect(
            realObs.log.where((e) => e.startsWith('nt:')).toList(),
            fakeObs.log.where((e) => e.startsWith('nt:')).toList(),
            reason: 'seed=$seed notifications',
          );
        }
      },
    );
  });

  group('ViewModelSupervisor TemporalGenerator PBT', () {
    for (final mode in [false, true]) {
      test(
        'disposeBeforeCreate=$mode satisfies supervisor invariants',
        () async {
          final actions = <PbtAction<_VmSupPbtHarness>>[
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'supervisor_init',
              weight: 3,
              guard: (h) =>
                  !h.disposed &&
                  !h.parentCancel.token.isCancelled &&
                  !h.supervisor.isDisposed,
              run: (h, _) {
                unawaited(
                  h.supervisor.init().then<void>(
                    (_) {},
                    onError: (Object _, StackTrace _) {},
                  ),
                );
                h.record('supervisor_init');
              },
            ),
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'arm_fail_next_init',
              weight: 2,
              guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
              run: (h, _) {
                h.failNextInit = true;
                h.record('arm_fail_next_init');
              },
            ),
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'arm_async_init_fuzz',
              weight: 2,
              guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
              run: (h, _) {
                h.useAsyncInitFuzz = true;
                h.record('arm_async_init_fuzz');
              },
            ),
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'mutate_key_signal',
              weight: 3,
              guard: (h) =>
                  !h.disposed &&
                  !h.parentCancel.token.isCancelled &&
                  !h.keySource.isDisposed &&
                  (h.plan.transitions[h.keySource.currentKey]?.isNotEmpty ??
                      false),
              run: (h, ctx) {
                final targets = h.plan.transitions[h.keySource.currentKey]!
                    .toList(growable: false);
                h.keySource.tryTransitionTo(
                  targets[ctx.rng.nextInt(targets.length)],
                );
                h.record('mutate_key_signal');
              },
            ),
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'batch_coalesce_key_signal',
              weight: 2,
              guard: (h) =>
                  !h.disposed &&
                  !h.parentCancel.token.isCancelled &&
                  !h.keySource.isDisposed &&
                  h.keySource.currentKey == _SupKey.a,
              run: (h, _) {
                ListenableBatch.run(() {
                  h.keySource.tryTransitionTo(_SupKey.b);
                  h.keySource.tryTransitionTo(_SupKey.c);
                });
                h.record('batch_coalesce_key_signal');
              },
            ),
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'supervisor_resync',
              weight: 2,
              guard: (h) =>
                  !h.disposed &&
                  !h.parentCancel.token.isCancelled &&
                  !h.supervisor.isDisposed,
              run: (h, _) {
                unawaited(
                  h.supervisor.resync().then<void>(
                    (_) {},
                    onError: (Object _, StackTrace _) {},
                  ),
                );
                h.record('supervisor_resync');
              },
            ),
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'supervisor_reboot',
              weight: 2,
              guard: (h) =>
                  !h.disposed &&
                  !h.parentCancel.token.isCancelled &&
                  !h.supervisor.isDisposed,
              run: (h, _) {
                unawaited(
                  h.supervisor.reboot().then<void>(
                    (_) {},
                    onError: (Object _, StackTrace _) {},
                  ),
                );
                h.record('supervisor_reboot');
              },
            ),
            PbtAction.guided(
              name: 'emit_child_channels',
              weight: 2,
              guard: (h) =>
                  !h.disposed &&
                  !h.parentCancel.token.isCancelled &&
                  h.supervisor.activeMachine is _ChildVm,
              run: (h, ctx) async {
                final active = h.supervisor.activeMachine;
                if (active is _ChildVm && !active.isDisposed) {
                  await active.addCompletable(
                    _ChildEmitEvent(
                      ctx.rng.nextInt(100),
                      TransitionStatus.idle,
                      'child:${active.id}',
                    ),
                  );
                }
                h.record('emit_child_channels');
              },
            ),
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'cancel_parent',
              weight: 2,
              guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
              run: (h, _) {
                h.parentCancel.cancel(
                  const ExternalCancelReason('vm-sup-parent-cancel'),
                );
                h.record('cancel_parent');
              },
            ),
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'complete_init_fuzz',
              weight: 3,
              guard: (h) => h.initFuzz.hasPending,
              run: (h, ctx) async {
                unawaited(
                  h.initFuzz.completeRandom(ctx.rng, errorProbability: 0.2),
                );
                await Future<void>.delayed(Duration.zero);
                h.record('complete_init_fuzz');
              },
            ),
            PbtAction<_VmSupPbtHarness>.guided(
              name: 'drain_and_verify',
              weight: 2,
              guard: (h) => !h.disposed,
              run: (h, ctx) async {
                h.useAsyncInitFuzz = false;
                for (var turn = 0; turn < 40; turn++) {
                  var drained = false;
                  var inner = 0;
                  while (h.initFuzz.hasPending && inner < 400) {
                    await h.initFuzz.completeRandom(
                      ctx.rng,
                      errorProbability: 0.2,
                    );
                    drained = true;
                    inner++;
                  }
                  await Future<void>.delayed(Duration.zero);
                  if (!drained && !h.initFuzz.hasPending) break;
                }
                await h.supervisor.settled;
                if (h.parentCancel.token.isCancelled && h.supervisor.isBusy) {
                  h.busyStuckAfterCancel = true;
                }
                h.record('drain_and_verify');
              },
            ),
          ];
          List<int> prefix(List<String> names) => [
            for (final name in names) actions.indexWhere((a) => a.name == name),
          ];
          final generator = TemporalGenerator<_VmSupPbtHarness>(
            name: 'ViewModelSupervisorPbt_$mode',
            create: (_, fuzz) =>
                _VmSupPbtHarness(disposeBeforeCreate: mode, initFuzz: fuzz),
            dispose: (h) => h.dispose(),
            actions: actions,
            initialPrefixes: [
              prefix([
                'supervisor_init',
                'arm_async_init_fuzz',
                'mutate_key_signal',
                'complete_init_fuzz',
                'drain_and_verify',
              ]),
              prefix([
                'supervisor_init',
                'arm_async_init_fuzz',
                'mutate_key_signal',
                'cancel_parent',
                'drain_and_verify',
              ]),
              prefix([
                'supervisor_init',
                'batch_coalesce_key_signal',
                'supervisor_resync',
                'drain_and_verify',
              ]),
              prefix([
                'supervisor_init',
                'arm_fail_next_init',
                'supervisor_reboot',
                'supervisor_reboot',
                'drain_and_verify',
              ]),
            ],
          );

          final result = await runTemporalGenerator(
            generator,
            runs: 40,
            maxSteps: 14,
            seed: mode ? 20261230 : 20261229,
            throwOnFailure: true,
            shrink: true,
          );
          expect(result.passed, isTrue, reason: '${result.failure}');
          final report = result.report!;
          expect(report.vacuousProperties, isEmpty);
          for (final entry in report.actionStats.entries) {
            expect(entry.value.executed, greaterThan(0), reason: entry.key);
          }
        },
      );
    }
  });

  group('ViewCommandContextAlgebra randomized algebraic laws', () {
    test(
      'lens, identity, preservation, and local cancel gating hold',
      () async {
        final rng = Random(20261228);
        for (var i = 0; i < 30; i++) {
          final initial = (count: rng.nextInt(50), tag: 't$i');
          final vm = _AlgebraViewVm(initial);
          await vm.init();
          final notices = <String>[];
          final sub = vm.notification.listen(notices.add);
          final a = rng.nextInt(100);
          final b = rng.nextInt(100);

          await vm.addCompletable(_AlgebraEvent(a, b, 'ev$i'));
          await Future<void>.delayed(Duration.zero);

          expect(vm.state.value, (count: b, tag: 't$i'));
          expect(vm.transition.value, TransitionStatus.idle);
          expect(notices, ['outer-ok']);
          expect(vm.identityPreserved, isTrue);
          expect(vm.seenEvent, 'ev$i');
          expect(vm.seenCap, 'cap-$i');

          await sub.cancel();
          await vm.dispose();
        }
      },
    );
  });
}

typedef _PairState = ({int count, String tag});

final class _AlgebraEvent with CompletableEventMixin {
  _AlgebraEvent(this.a, this.b, this.label);
  final int a;
  final int b;
  final String label;
}

final class _AlgebraViewVm
    extends CommandViewModel<_PairState, String, Object> {
  _AlgebraViewVm(_PairState initial) : super(initialState: initial) {
    on(_AlgebraViewCmd(this));
  }

  bool identityPreserved = false;
  String? seenEvent;
  String? seenCap;
}

final class _AlgebraViewCmd
    extends ViewCommand<_PairState, String, _AlgebraEvent> {
  _AlgebraViewCmd(this.host);
  final _AlgebraViewVm host;

  @override
  Type get eventType => _AlgebraEvent;

  @override
  void execute(ViewCommandContext<_PairState, String, _AlgebraEvent> ctx) {
    host.identityPreserved = identical(ctx.withCancel(CancelToken.never), ctx);

    _PairState setCount(_PairState s, int next) => (count: next, tag: s.tag);
    final original = ctx.currentState;
    // Lens laws: GetPut, PutGet, PutPut.
    expect(setCount(original, original.count), original);
    expect(setCount(original, ctx.event.a).count, ctx.event.a);
    expect(
      setCount(setCount(original, ctx.event.a), ctx.event.b),
      setCount(original, ctx.event.b),
    );

    final projected = ctx
        .withEvent<String>(ctx.event.label)
        .withCapability<String>('cap-${ctx.event.label.substring(2)}')
        .focus<int>(get: (s) => s.count, set: setCount);
    host.seenEvent = projected.event;
    host.seenCap = projected.capability<String>();

    projected.emit(ctx.event.b);

    final local = CancelSource();
    final scoped = projected.withCancel(local.token);
    local.cancel(const ExternalCancelReason('local-stop'));
    scoped.emit(-1);
    scoped.emitTransition(TransitionStatus.failure);
    scoped.emitNotification('dropped');
    local.dispose();

    ctx.emitTransition(TransitionStatus.idle);
    ctx.emitNotification('outer-ok');
  }
}
