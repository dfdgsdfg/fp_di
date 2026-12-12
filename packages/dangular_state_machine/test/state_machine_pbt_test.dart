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
  final EventPolicy policy;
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
    on(const _Run(_Inline, EventPolicy.inline()));
    on(const _Run(_Sequential, EventPolicy.sequential()));
    on(const _Run(_Restartable, EventPolicy.restartable()));
    on(const _Run(_Droppable, EventPolicy.droppable()));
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
      final parent = CancelTokenController();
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
}
