import 'dart:async';
import 'dart:math';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

const _seed = 0x6b002;
const _guard = Duration(seconds: 2);

abstract class _Work with CompletableEventMixin {
  _Work(this.id, this.throws);
  final int id;
  final bool throws;
  final gate = Completer<void>();
  CancelToken? token;
}

class _Inline extends _Work {
  _Inline(super.id, super.throws);
}

class _Sequential extends _Work {
  _Sequential(super.id, super.throws);
}

class _Restartable extends _Work {
  _Restartable(super.id, super.throws);
}

class _Droppable extends _Work {
  _Droppable(super.id, super.throws);
}

class _Run extends Command<int, _Work> {
  const _Run(this.eventType, this.policy);
  @override
  final Type eventType;
  @override
  final CommandPolicy policy;
  @override
  Future<void> execute(CommandContext<int, _Work> context) async {
    final work = context.event;
    work.token = context.cancelToken;
    await work.gate.future;
    // Deliberately attempt an emission even after cancellation.
    context.emit(work.id);
    if (work.throws) throw StateError('generated failure ${work.id}');
  }
}

class _Observer implements StateMachineObserver {
  final lifecycle = <String>[];
  final errors = <Object>[];
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) => lifecycle.add('create');
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) => lifecycle.add('dispose');
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) => errors.add(error);
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {}
}

class _Machine extends CommandStateMachine<int, _Work> {
  _Machine(CancelToken parent, _Observer observer)
    : super(
        initialState: -1,
        parentCancelToken: parent,
        observers: [observer],
      ) {
    on(const _Run(_Inline, CommandPolicy.inline()));
    on(const _Run(_Sequential, CommandPolicy.sequential()));
    on(const _Run(_Restartable, CommandPolicy.restartable()));
    on(const _Run(_Droppable, CommandPolicy.droppable()));
  }
}

Future<void> _flush() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.value();
  }
}

void main() {
  for (var trial = 0; trial < 120; trial++) {
    final seed = _seed + trial;
    test('V-T-VR-QL-002 concurrency seed=$seed trial=$trial', () async {
      final random = Random(seed);
      final parent = CancelSource();
      final observer = _Observer();
      final machine = _Machine(parent.token, observer);
      await machine.init();
      final jobs = <_Work>[];
      final futures = <Future<void>>[];
      final violations = <String>[];
      var disposedSeen = false;
      final unlisten = machine.state.listen((id) {
        final job = jobs.singleWhere((job) => job.id == id);
        if (job.token!.isCancelled ||
            machine.isDisposed ||
            machine.isDisposing) {
          violations.add('stale emission id=$id');
        }
      });
      void dispatch(int kind, {bool throws = false}) {
        final id = jobs.length;
        final job = switch (kind) {
          0 => _Inline(id, throws),
          1 => _Sequential(id, throws),
          2 => _Restartable(id, throws),
          _ => _Droppable(id, throws),
        };
        jobs.add(job);
        futures.add(machine.addCompletable(job));
        futures.add(job.completer.future);
      }

      try {
        // Ensure every trial exercises throwing work and every policy.
        dispatch(0, throws: true);
        jobs.single.gate.complete();
        await _flush();
        expect(observer.errors, hasLength(1));
        final kinds = [0, 1, 2, 3]..shuffle(random);
        for (final kind in kinds) {
          dispatch(kind);
          dispatch(kind);
        }
        final cancelStep = 8 + random.nextInt(12);
        final disposeStep = 8 + random.nextInt(24);
        for (var step = 0; step < 36; step++) {
          if (step == cancelStep) {
            parent.cancel();
            // Cancellation must settle work while its gates remain suspended.
            await Future.wait(futures).timeout(_guard);
          }
          if (step == disposeStep) {
            await machine.dispose();
            await Future.wait(futures).timeout(_guard);
          }
          if (random.nextBool()) {
            dispatch(random.nextInt(4), throws: random.nextInt(4) == 0);
          } else {
            final suspended = jobs
                .where((job) => !job.gate.isCompleted)
                .toList();
            if (suspended.isNotEmpty) {
              suspended[random.nextInt(suspended.length)].gate.complete();
            }
          }
          await _flush();
          expect(violations, isEmpty, reason: 'step=$step');
          if (disposedSeen) expect(machine.isDisposed, isTrue);
          disposedSeen = disposedSeen || machine.isDisposed;
          expect(
            observer.lifecycle,
            machine.isDisposed ? ['create', 'dispose'] : ['create'],
          );
        }
        await machine.dispose();
        final frozen = machine.state.value;
        for (final job in jobs) {
          if (!job.gate.isCompleted) job.gate.complete();
        }
        await Future.wait(futures).timeout(_guard);
        await _flush();
        expect(machine.state.value, frozen);
        expect(violations, isEmpty);
        expect(machine.isDisposed, isTrue);
        await machine.dispose();
        expect(observer.lifecycle, ['create', 'dispose']);
        expect(jobs.every((job) => job.completer.isCompleted), isTrue);
      } finally {
        for (final job in jobs) {
          if (!job.gate.isCompleted) job.gate.complete();
        }
        await machine.dispose();
        unlisten();
        parent.dispose();
      }
    });
  }

  group('Extended concurrency PBT (debounce, CancelGroup, re-entrancy, '
      'timeout, non-void Future<bool> after)', () {
    for (var trial = 0; trial < 40; trial++) {
      final seed = 0x9c000 + trial;
      test('extended seed=$seed trial=$trial', () async {
        final random = Random(seed);
        final group = CancelGroup('ext_$trial');
        final parent = CancelSource();
        late final _ExtendedMachine machine;
        final observer = _ReentrantObserver(() => machine, random);
        machine = _ExtendedMachine(
          group: group,
          parentToken: parent.token,
          observer: observer,
        );
        await machine.init();
        final jobs = <_ExtWork>[];
        final futures = <Future<void>>[];
        final stale = <String>[];
        final unlisten = machine.state.listen((id) {
          if (id < 0 || id >= jobs.length) return;
          final job = jobs[id];
          if (job.token != null && job.token!.isCancelled) {
            stale.add('cancelled-emit:$id');
          }
          if (machine.isDisposed || machine.isDisposing) {
            stale.add('disposed-emit:$id');
          }
        });

        void dispatch(int kind) {
          final id = jobs.length;
          final failBool = random.nextInt(4) == 0;
          final job = switch (kind) {
            0 => _DebouncedWork(id, failBool),
            1 => _GroupedWork(id, failBool),
            2 => _SelfCancellingWork(id, failBool),
            3 => _TimeoutWork(id, failBool),
            _ => _BoolAfterWork(id, failBool),
          };
          jobs.add(job);
          futures.add(machine.addCompletable(job));
          futures.add(job.completer.future);
        }

        try {
          for (var k = 0; k < 5; k++) {
            dispatch(k);
          }
          for (var step = 0; step < 18; step++) {
            final op = random.nextInt(6);
            if (op < 5) {
              dispatch(op);
            } else {
              machine.cancelGroup(group);
            }
            if (random.nextBool()) {
              final open = jobs.where((j) => !j.gate.isCompleted).toList();
              if (open.isNotEmpty) {
                open[random.nextInt(open.length)].gate.complete();
              }
            }
            await Future<void>.delayed(Duration.zero);
          }
          for (final job in jobs) {
            if (!job.gate.isCompleted) job.gate.complete();
          }
          await Future.wait(futures).timeout(_guard);
          await Future<void>.delayed(const Duration(milliseconds: 5));
          await machine.dispose();
          expect(stale, isEmpty);
          expect(jobs.every((j) => j.completer.isCompleted), isTrue);
        } finally {
          for (final job in jobs) {
            if (!job.gate.isCompleted) job.gate.complete();
          }
          await machine.dispose();
          unlisten();
          parent.dispose();
        }
      });
    }
  });

  group('Unstarted event conservation law PBT', () {
    for (var trial = 0; trial < 60; trial++) {
      final seed = 0xb4000 + trial;
      test('conservation seed=$seed trial=$trial', () async {
        final random = Random(seed);
        final group = CancelGroup('cons_$trial');
        final lane = CommandLane('cons_lane_$trial');
        final parent = CancelSource();
        final startedIds = <int>{};
        final unstartedIds = <int>[];
        final orderingViolations = <String>[];
        final machine = _ConservationMachine(
          group: group,
          lane: lane,
          parentToken: parent.token,
          onStarted: startedIds.add,
          onUnstarted: (event, reason) {
            if (event.completer.isCompleted) {
              orderingViolations.add('completed-before-hook:${event.id}');
            }
            unstartedIds.add(event.id);
          },
        );
        await machine.init();
        final dispatched = <_ConsWork>[];
        final planChildIds = <int>{};
        final futures = <Future<void>>[];
        var nextId = 0;

        _ConsWork makeWork(int kind) {
          final id = nextId++;
          final work = switch (kind) {
            0 => _ConsInline(id),
            1 => _ConsSeq(id),
            2 => _ConsRestart(id),
            3 => _ConsDrop(id),
            4 => _ConsDebounce(id),
            _ => _ConsBarrier(id),
          };
          dispatched.add(work);
          return work;
        }

        try {
          for (var step = 0; step < 24; step++) {
            final op = random.nextInt(10);
            if (op < 6) {
              final work = makeWork(op);
              futures.add(machine.addCompletable(work));
              futures.add(work.completer.future);
            } else if (op == 6) {
              final planId = nextId++;
              final child = makeWork(random.nextInt(6));
              planChildIds.add(child.id);
              final planWork = _ConsPlan(planId, child);
              dispatched.add(planWork);
              futures.add(machine.addCompletable(planWork));
              futures.add(planWork.completer.future);
            } else if (op == 7) {
              machine.cancelGroup(group);
            } else if (op == 8) {
              final open = dispatched
                  .where((w) => !w.gate.isCompleted)
                  .toList();
              if (open.isNotEmpty) {
                open[random.nextInt(open.length)].gate.complete();
              }
            } else if (step > 16) {
              parent.cancel(const ExternalCancelReason('pbt-cancel'));
            }
            if (random.nextInt(3) == 0) {
              await Future<void>.delayed(Duration.zero);
            }
          }
          for (final work in dispatched) {
            if (!work.gate.isCompleted) work.gate.complete();
          }
          await machine.dispose();
          await Future.wait(futures).timeout(_guard);

          expect(orderingViolations, isEmpty);
          expect(
            unstartedIds.length,
            unstartedIds.toSet().length,
            reason: 'duplicate onUnstartedEventSettled call',
          );
          final unstartedSet = unstartedIds.toSet();
          final overlap = startedIds.intersection(unstartedSet);
          expect(overlap, isEmpty, reason: 'started and unstarted overlapped');
          final expectedIds = <int>{
            for (final work in dispatched)
              if (!planChildIds.contains(work.id)) work.id,
          };
          // A plan child may legitimately be unreached if the outer plan
          // cancelled before entering CommandPlan.dispatch.
          final observedIds = {...startedIds, ...unstartedSet};
          expect(observedIds.containsAll(expectedIds), isTrue);
          expect(
            dispatched.every(
              (w) => w.completer.isCompleted || !observedIds.contains(w.id),
            ),
            isTrue,
          );
        } finally {
          for (final work in dispatched) {
            if (!work.gate.isCompleted) work.gate.complete();
          }
          await machine.dispose();
          parent.dispose();
        }
      });
    }
  });
}

abstract class _ExtWork with CompletableEventMixin {
  _ExtWork(this.id, this.failBoolAfter);
  final int id;
  final bool failBoolAfter;
  final gate = Completer<void>();
  CancelToken? token;
}

final class _DebouncedWork extends _ExtWork {
  _DebouncedWork(super.id, super.failBoolAfter);
}

final class _GroupedWork extends _ExtWork {
  _GroupedWork(super.id, super.failBoolAfter);
}

final class _SelfCancellingWork extends _ExtWork {
  _SelfCancellingWork(super.id, super.failBoolAfter);
}

final class _TimeoutWork extends _ExtWork {
  _TimeoutWork(super.id, super.failBoolAfter);
}

final class _BoolAfterWork extends _ExtWork {
  _BoolAfterWork(super.id, super.failBoolAfter);
}

final class _ExtCmd<Ev extends _ExtWork> extends Command<int, Ev> {
  const _ExtCmd({this.policy = const CommandPolicy.concurrent()});
  @override
  final CommandPolicy policy;
  @override
  Type get eventType => Ev;

  @override
  Future<void> execute(CommandContext<int, Ev> context) async {
    final work = context.event;
    work.token = context.cancelToken;
    await work.gate.future;
    if (!context.cancelToken.isCancelled) {
      context.emit(work.id);
    }
  }

  @override
  FutureOr<void> after(CommandContext<int, Ev> context) {
    if (context.event.failBoolAfter) {
      // ignore: void_checks
      return Future<bool>.error(StateError('bool-after-${context.event.id}'));
    }
    // ignore: void_checks
    return Future<bool>.value(true);
  }
}

final class _ReentrantObserver implements CommandObserver {
  _ReentrantObserver(this.machineOf, this.random);
  final _ExtendedMachine Function() machineOf;
  final Random random;
  int _reentered = 0;

  void _maybeReenter() {
    if (_reentered >= 4) return;
    final m = machineOf();
    if (m.isDisposing || m.isDisposed || !m.isInitialized) return;
    if (random.nextInt(4) == 0) {
      _reentered++;
      final ev = _GroupedWork(-1 - _reentered, false)..gate.complete();
      m.add(ev);
    }
  }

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
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {}
  @override
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => _maybeReenter();
  @override
  void onCommandError(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) => _maybeReenter();
}

final class _ExtendedMachine extends CommandStateMachine<int, _ExtWork> {
  _ExtendedMachine({
    required CancelGroup group,
    required CancelToken parentToken,
    required CommandObserver observer,
  }) : super(
         initialState: -1,
         parentCancelToken: parentToken,
         observers: [observer],
       ) {
    on(
      const _ExtCmd<_DebouncedWork>(
        policy: CommandPolicy.debounceRestartable(Duration(milliseconds: 2)),
      ),
      dispatch: DispatchPolicy.cancelGroups([group]),
    );
    on(
      const _ExtCmd<_GroupedWork>(policy: CommandPolicy.restartable()),
      dispatch: DispatchPolicy.cancelGroups([group]),
    );
    on(
      const _ExtCmd<_SelfCancellingWork>(),
      dispatch:
          DispatchPolicy.cancelGroups([group]) +
          DispatchPolicy.cancelsGroups([group]),
    );
    on(
      const _ExtCmd<_TimeoutWork>().withTimeout(
        const Duration(milliseconds: 5),
      ),
    );
    on(const _ExtCmd<_BoolAfterWork>(policy: CommandPolicy.sequential()));
  }
}

abstract class _ConsWork with CompletableEventMixin {
  _ConsWork(this.id);
  final int id;
  final gate = Completer<void>();
}

final class _ConsInline extends _ConsWork {
  _ConsInline(super.id);
}

final class _ConsSeq extends _ConsWork {
  _ConsSeq(super.id);
}

final class _ConsRestart extends _ConsWork {
  _ConsRestart(super.id);
}

final class _ConsDrop extends _ConsWork {
  _ConsDrop(super.id);
}

final class _ConsDebounce extends _ConsWork {
  _ConsDebounce(super.id);
}

final class _ConsBarrier extends _ConsWork {
  _ConsBarrier(super.id);
}

final class _ConsPlan extends _ConsWork {
  _ConsPlan(super.id, this.child);
  final _ConsWork child;
}

final class _ConsCmd<Ev extends _ConsWork> extends Command<int, Ev> {
  const _ConsCmd(
    this.eventType, {
    required this.onStarted,
    this.policy = const CommandPolicy.concurrent(),
  });

  @override
  final Type eventType;
  @override
  final CommandPolicy policy;
  final void Function(int id) onStarted;

  @override
  CommandContext<int, Ev> bindContext(CommandContext<dynamic, dynamic> source) {
    final bound = super.bindContext(source);
    onStarted(bound.event.id);
    return bound;
  }

  @override
  FutureOr<void> execute(CommandContext<int, Ev> context) async {
    await context.event.gate.future;
    if (!context.cancelToken.isCancelled) {
      context.emit(context.event.id);
    }
  }
}

final class _ConservationMachine extends CommandStateMachine<int, _ConsWork> {
  _ConservationMachine({
    required CancelGroup group,
    required CommandLane lane,
    required CancelToken parentToken,
    required this.onStarted,
    required this.onUnstarted,
  }) : super(initialState: -1, parentCancelToken: parentToken) {
    on(_ConsCmd<_ConsInline>(_ConsInline, onStarted: onStarted));
    on(
      _ConsCmd<_ConsSeq>(
        _ConsSeq,
        policy: const CommandPolicy.sequential(),
        onStarted: onStarted,
      ),
      dispatch:
          DispatchPolicy.cancelGroups([group]) + DispatchPolicy.onLane(lane),
    );
    on(
      _ConsCmd<_ConsRestart>(
        _ConsRestart,
        policy: const CommandPolicy.restartable(),
        onStarted: onStarted,
      ),
      dispatch: DispatchPolicy.cancelGroups([group]),
    );
    on(
      _ConsCmd<_ConsDrop>(
        _ConsDrop,
        policy: const CommandPolicy.droppable(),
        onStarted: onStarted,
      ),
    );
    on(
      _ConsCmd<_ConsDebounce>(
        _ConsDebounce,
        policy: const CommandPolicy.debounceRestartable(
          Duration(milliseconds: 2),
        ),
        onStarted: onStarted,
      ),
      dispatch: DispatchPolicy.cancelGroups([group]),
    );
    on(
      _ConsCmd<_ConsBarrier>(_ConsBarrier, onStarted: onStarted),
      dispatch:
          DispatchPolicy.cancelGroups([group]) +
          DispatchPolicy.afterLanes([lane]),
    );
    onPlan<_ConsPlan>((plan) {
      onStarted(plan.id);
      return CommandPlan.dispatch(plan.child);
    }, dispatch: DispatchPolicy.cancelGroups([group]));
  }

  final void Function(int id) onStarted;
  final void Function(_ConsWork event, UnstartedEventReason reason) onUnstarted;

  @override
  void onUnstartedEventSettled(_ConsWork event, UnstartedEventReason reason) {
    onUnstarted(event, reason);
  }
}
