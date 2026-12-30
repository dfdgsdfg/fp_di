import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/temporal.dart' show TemporalViolation;
import 'package:test/test.dart';

enum _Phase { idle, loading, playing, error }

enum _Axis { online, offline }

sealed class _ChildEvent {
  const _ChildEvent();
}

final class _EmitValue extends _ChildEvent {
  const _EmitValue(this.value);
  final String value;
}

final class _CompletableEmit extends _ChildEvent
    with CompletableEventMixin
    implements CompletableEvent {
  _CompletableEmit(this.value);
  final String value;
}

final class _EmitCmd extends Command<String, _EmitValue> {
  @override
  void execute(CommandContext<String, _EmitValue> context) {
    context.emit(context.event.value);
  }
}

final class _CompletableEmitCmd extends Command<String, _CompletableEmit> {
  @override
  void execute(CommandContext<String, _CompletableEmit> context) {
    context.emit(context.event.value);
  }
}

final class _ScriptedMachine extends CommandStateMachine<String, _ChildEvent> {
  _ScriptedMachine({
    required this.keyLabel,
    required this.cancelTokenObserved,
    required this.eventsLog,
    this.initGate,
    this.failInit = false,
    this.disposeGate,
    super.parentCancelToken,
  }) : super(initialState: '$keyLabel:created') {
    on(_EmitCmd());
    on(_CompletableEmitCmd());
  }

  final String keyLabel;
  final CancelToken cancelTokenObserved;
  final List<String> eventsLog;
  final Completer<void>? initGate;
  final bool failInit;
  final Completer<void>? disposeGate;

  void forceEmitOutside(String value) {
    // Uses public command dispatch to simulate a child attempting late output.
    add(_EmitValue(value));
  }

  @override
  Future<void> onInit() async {
    eventsLog.add('$keyLabel:init_start');
    if (initGate != null) {
      await initGate!.future;
    }
    if (failInit) {
      eventsLog.add('$keyLabel:init_fail');
      throw StateError('$keyLabel init failure');
    }
    eventsLog.add('$keyLabel:init_done');
  }

  @override
  Future<void> onDispose() async {
    eventsLog.add('$keyLabel:dispose_start');
    if (disposeGate != null) {
      await disposeGate!.future;
    }
    eventsLog.add('$keyLabel:dispose_done');
  }
}

final class _RecordingObserver implements StateMachineObserver {
  final List<String> log = <String>[];
  final List<Object> errors = <Object>[];

  @override
  void onCreate(StateMachine<dynamic, dynamic> machine) {
    log.add('create');
  }

  @override
  void onEvent(StateMachine<dynamic, dynamic> machine, Object event) {
    log.add('event:$event');
  }

  @override
  void onChange(
    StateMachine<dynamic, dynamic> machine,
    Object? previous,
    Object? next,
  ) {
    log.add('change:$previous->$next');
  }

  @override
  void onError(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  ) {
    errors.add(error);
    log.add('error:$error');
  }

  @override
  void onDispose(StateMachine<dynamic, dynamic> machine) {
    log.add('dispose');
  }
}

void main() {
  group('V-T-SM-SUP-001 SupervisorPlan algebra & validation', () {
    test('single and complete construct valid immutable graphs', () {
      final single = SupervisorPlan.single(_Phase.idle);
      expect(single.initial, _Phase.idle);
      expect(single.nodes, {_Phase.idle});
      expect(single.targetsOf(_Phase.idle), isEmpty);
      expect(single.terminalNodes, {_Phase.idle});
      expect(single.reachableNodes, {_Phase.idle});
      expect(single.canTransition(_Phase.idle, _Phase.idle), isFalse);

      final complete = SupervisorPlan.complete(
        _Phase.values,
        initial: _Phase.idle,
      );
      expect(complete.nodes, _Phase.values.toSet());
      expect(complete.terminalNodes, isEmpty);
      expect(complete.canTransition(_Phase.idle, _Phase.loading), isTrue);
      expect(complete.canTransition(_Phase.idle, _Phase.idle), isFalse);

      final completeLoop = SupervisorPlan.complete(
        [_Phase.idle, _Phase.loading],
        initial: _Phase.idle,
        allowSelfLoops: true,
      );
      expect(completeLoop.canTransition(_Phase.idle, _Phase.idle), isTrue);
    });

    test('rejects missing initial, dangling target, and unreachable nodes', () {
      expect(
        () => SupervisorPlan<_Phase>(
          initial: _Phase.idle,
          transitions: {_Phase.loading: <_Phase>{}},
        ),
        throwsArgumentError,
      );

      expect(
        () => SupervisorPlan<_Phase>(
          initial: _Phase.idle,
          transitions: {
            _Phase.idle: {_Phase.loading},
          },
        ),
        throwsStateError,
      );

      expect(
        () => SupervisorPlan<_Phase>(
          initial: _Phase.idle,
          transitions: {_Phase.idle: <_Phase>{}, _Phase.error: <_Phase>{}},
        ),
        throwsStateError,
      );
    });

    test('union, restrict, product, toMermaid, and equality preserve laws', () {
      final p1 = SupervisorPlan<_Phase>(
        initial: _Phase.idle,
        transitions: {
          _Phase.idle: {_Phase.loading},
          _Phase.loading: {_Phase.playing},
          _Phase.playing: <_Phase>{},
        },
      );
      final p2 = SupervisorPlan<_Phase>(
        initial: _Phase.idle,
        transitions: {
          _Phase.idle: {_Phase.error},
          _Phase.error: {_Phase.idle},
        },
      );

      final combined = p1.union(p2);
      expect(combined.nodes, {
        _Phase.idle,
        _Phase.loading,
        _Phase.playing,
        _Phase.error,
      });
      expect(combined.canTransition(_Phase.idle, _Phase.loading), isTrue);
      expect(combined.canTransition(_Phase.idle, _Phase.error), isTrue);

      final mismatch = SupervisorPlan<_Phase>(
        initial: _Phase.loading,
        transitions: {_Phase.loading: <_Phase>{}},
      );
      expect(() => p1.union(mismatch), throwsArgumentError);

      final restricted = combined.restrict(
        (from, to) => to != _Phase.playing && to != _Phase.error,
      );
      expect(restricted.nodes, {_Phase.idle, _Phase.loading});
      expect(restricted.terminalNodes, {_Phase.loading});

      final axis = SupervisorPlan<_Axis>(
        initial: _Axis.online,
        transitions: {
          _Axis.online: {_Axis.offline},
          _Axis.offline: {_Axis.online},
        },
      );
      final prod = p1.product(axis);
      expect(prod.initial, (_Phase.idle, _Axis.online));
      expect(
        prod.canTransition(
          (_Phase.idle, _Axis.online),
          (_Phase.loading, _Axis.online),
        ),
        isTrue,
      );
      expect(
        prod.canTransition(
          (_Phase.idle, _Axis.online),
          (_Phase.idle, _Axis.offline),
        ),
        isTrue,
      );
      expect(prod.nodes.length, 6);

      final p1Copy = SupervisorPlan<_Phase>(
        initial: _Phase.idle,
        transitions: {
          _Phase.idle: {_Phase.loading},
          _Phase.loading: {_Phase.playing},
          _Phase.playing: <_Phase>{},
        },
      );
      expect(p1, p1Copy);
      expect(p1.hashCode, p1Copy.hashCode);

      final mermaid = p1.toMermaid();
      expect(mermaid, contains('stateDiagram-v2'));
      expect(mermaid, contains('[*] --> _Phase.idle'));
      expect(mermaid, contains('_Phase.idle --> _Phase.loading'));
    });
  });

  group('V-T-SM-SUP-002 StateMachineSupervisor lifecycle orchestration', () {
    final plan = SupervisorPlan<_Phase>(
      initial: _Phase.idle,
      transitions: {
        _Phase.idle: {_Phase.loading, _Phase.error},
        _Phase.loading: {_Phase.playing, _Phase.error},
        _Phase.playing: {_Phase.idle, _Phase.error},
        _Phase.error: {_Phase.idle},
      },
    );

    test(
      'init, idempotent transition, legal swap, reboot, and add delegation',
      () async {
        final log = <String>[];
        final created = <_ScriptedMachine>[];
        final observer = _RecordingObserver();

        final supervisor = StateMachineSupervisor<_Phase, String, _ChildEvent>(
          plan: plan,
          observers: [observer],
          create: (key, token) {
            final m = _ScriptedMachine(
              keyLabel: '${key.name}#${created.length}',
              cancelTokenObserved: token,
              eventsLog: log,
              parentCancelToken: token,
            );
            created.add(m);
            return m;
          },
        );

        expect(supervisor.isInitialized, isFalse);
        expect(supervisor.generation, 0);
        expect(supervisor.currentKey, _Phase.idle);

        await supervisor.init();
        expect(supervisor.isInitialized, isTrue);
        expect(supervisor.generation, 1);
        expect(supervisor.currentKey, _Phase.idle);
        expect(supervisor.state.value, 'idle#0:created');

        // Idempotent transition to current key is a no-op.
        await supervisor.transitionTo(_Phase.idle);
        expect(supervisor.generation, 1);
        expect(created.length, 1);

        // Commands dispatch to active child.
        final ev = _CompletableEmit('idle#0:worked');
        await supervisor.addCompletable(ev);
        expect(supervisor.state.value, 'idle#0:worked');

        // Illegal transition throws StateError and tryTransitionTo returns
        // false.
        await expectLater(
          supervisor.transitionTo(_Phase.playing),
          throwsStateError,
        );
        expect(await supervisor.tryTransitionTo(_Phase.playing), isFalse);
        expect(supervisor.generation, 1);

        // Legal transition swaps to new child and disposes prior child.
        expect(await supervisor.tryTransitionTo(_Phase.loading), isTrue);
        expect(supervisor.currentKey, _Phase.loading);
        expect(supervisor.generation, 2);
        expect(supervisor.state.value, 'loading#1:created');
        expect(created[0].isDisposed, isTrue);
        expect(created[0].cancelTokenObserved.isCancelled, isTrue);

        // reboot() forces a new generation on current key even without
        // self-loop.
        await supervisor.reboot();
        expect(supervisor.currentKey, _Phase.loading);
        expect(supervisor.generation, 3);
        expect(created.length, 3);
        expect(created[1].isDisposed, isTrue);

        await supervisor.dispose();
        expect(supervisor.isDisposed, isTrue);
        expect(created[2].isDisposed, isTrue);
        expect(observer.log, contains('dispose'));

        // Completable events sent after disposal resolve without hanging.
        final lateEvent = _CompletableEmit('late');
        await supervisor.addCompletable(lateEvent);
        expect(lateEvent.completer.isCompleted, isTrue);
      },
    );

    test(
      'atomic rollback keeps healthy child when disposeBeforeCreate is false',
      () async {
        final log = <String>[];
        final created = <_ScriptedMachine>[];
        final observer = _RecordingObserver();
        var failNext = false;

        final supervisor = StateMachineSupervisor<_Phase, String, _ChildEvent>(
          plan: plan,
          observers: [observer],
          create: (key, token) {
            final m = _ScriptedMachine(
              keyLabel: '${key.name}#${created.length}',
              cancelTokenObserved: token,
              eventsLog: log,
              failInit: failNext,
              parentCancelToken: token,
            );
            created.add(m);
            return m;
          },
        );

        await supervisor.init();
        supervisor.add(const _EmitValue('healthy_state'));
        expect(supervisor.state.value, 'healthy_state');

        failNext = true;
        await expectLater(
          supervisor.transitionTo(_Phase.loading),
          throwsStateError,
        );

        // Failed incoming child rolled back; prior healthy child stayed alive.
        expect(created[1].isDisposed, isTrue);
        expect(created[1].cancelTokenObserved.isCancelled, isTrue);
        expect(supervisor.currentKey, _Phase.idle);
        expect(supervisor.generation, 1);
        expect(supervisor.activeMachine, same(created[0]));
        expect(created[0].isDisposed, isFalse);
        expect(supervisor.state.value, 'healthy_state');
        expect(observer.errors, hasLength(1));

        await supervisor.dispose();
      },
    );

    test(
      'disposeBeforeCreate disposes old child strictly before creating new',
      () async {
        final log = <String>[];
        final disposeGate = Completer<void>();
        var callIndex = 0;

        final supervisor = StateMachineSupervisor<_Phase, String, _ChildEvent>(
          plan: plan,
          disposeBeforeCreate: true,
          create: (key, token) {
            final idx = callIndex++;
            log.add('create:${key.name}#$idx');
            return _ScriptedMachine(
              keyLabel: '${key.name}#$idx',
              cancelTokenObserved: token,
              eventsLog: log,
              disposeGate: idx == 0 ? disposeGate : null,
              failInit: idx == 1,
              parentCancelToken: token,
            );
          },
        );

        await supervisor.init();
        final pendingTransition = supervisor.transitionTo(_Phase.loading);
        await Future<void>.delayed(Duration.zero);

        // Old child started disposing, and new child has NOT been created yet.
        expect(log, contains('idle#0:dispose_start'));
        expect(log, isNot(contains('create:loading#1')));

        disposeGate.complete();
        await expectLater(pendingTransition, throwsStateError);

        // After failed incoming init under disposeBeforeCreate, active is null.
        expect(
          log.indexOf('idle#0:dispose_done'),
          lessThan(log.indexOf('create:loading#1')),
        );
        expect(supervisor.activeMachine, isNull);

        // Recovery reboot brings up a fresh machine cleanly.
        await supervisor.reboot();
        expect(supervisor.activeMachine, isNotNull);
        expect(supervisor.generation, 2);

        await supervisor.dispose();
      },
    );

    test(
      'concurrent transitions serialize cleanly and isolate stale children',
      () async {
        final log = <String>[];
        final loadingGate = Completer<void>();
        final playingGate = Completer<void>();
        final created = <_ScriptedMachine>[];

        final supervisor = StateMachineSupervisor<_Phase, String, _ChildEvent>(
          plan: plan,
          create: (key, token) {
            final m = _ScriptedMachine(
              keyLabel: '${key.name}#${created.length}',
              cancelTokenObserved: token,
              eventsLog: log,
              initGate: key == _Phase.loading
                  ? loadingGate
                  : (key == _Phase.playing ? playingGate : null),
              parentCancelToken: token,
            );
            created.add(m);
            return m;
          },
        );

        await supervisor.init();
        final f1 = supervisor.transitionTo(_Phase.loading);
        final f2 = supervisor.transitionTo(_Phase.playing);

        await Future<void>.delayed(Duration.zero);
        expect(created.length, 2); // loading queued, playing waiting behind f1

        loadingGate.complete();
        await Future<void>.delayed(Duration.zero);
        expect(created.length, 3); // playing now initializing

        playingGate.complete();
        await Future.wait([f1, f2]);
        await supervisor.settled;

        expect(supervisor.currentKey, _Phase.playing);
        expect(supervisor.generation, 3);
        expect(supervisor.state.value, 'playing#2:created');

        // Stale child emitting after replacement must NOT alter outer state.
        created[0].forceEmitOutside('stale_emission');
        created[1].forceEmitOutside('stale_emission_2');
        await Future<void>.delayed(Duration.zero);
        expect(supervisor.state.value, 'playing#2:created');

        await supervisor.dispose();
      },
    );

    test(
      'fromSignal follows signal updates and reports illegal transitions once',
      () async {
        final log = <String>[];
        final keySignal = MutableSignal<_Phase>(_Phase.idle);
        final observer = _RecordingObserver();
        final supervisor =
            StateMachineSupervisor<_Phase, String, _ChildEvent>.fromSignal(
              keySignal: keySignal.readOnly,
              plan: plan,
              observers: [observer],
              create: (key, token) => _ScriptedMachine(
                keyLabel: key.name,
                cancelTokenObserved: token,
                eventsLog: log,
                parentCancelToken: token,
              ),
            );

        await supervisor.init();
        expect(supervisor.currentKey, _Phase.idle);

        keySignal.value = _Phase.loading;
        await supervisor.settled;
        expect(supervisor.currentKey, _Phase.loading);
        expect(supervisor.generation, 2);

        // Illegal edge idle-skipping loading -> idle is reported cleanly once.
        keySignal.value = _Phase.idle;
        await supervisor.settled;
        expect(supervisor.currentKey, _Phase.loading);
        expect(observer.errors, hasLength(1));

        await supervisor.dispose();
        keySignal.value = _Phase.error;
        await Future<void>.delayed(Duration.zero);
        expect(supervisor.isDisposed, isTrue);
        keySignal.dispose();
      },
    );

    test('fromSignal boots on updated signal key even without direct edge from '
        'constructor key', () async {
      final keySignal = MutableSignal<_Phase>(_Phase.idle);
      final supervisor =
          StateMachineSupervisor<_Phase, String, _ChildEvent>.fromSignal(
            keySignal: keySignal.readOnly,
            plan: plan,
            create: (key, token) => _ScriptedMachine(
              keyLabel: key.name,
              cancelTokenObserved: token,
              eventsLog: <String>[],
              parentCancelToken: token,
            ),
          );

      // Update signal before init() to a node with no direct edge from idle.
      keySignal.value = _Phase.playing;
      await supervisor.init();

      expect(supervisor.currentKey, _Phase.playing);
      expect(supervisor.generation, 1);
      expect(supervisor.state.value, 'playing:created');

      await supervisor.dispose();
      keySignal.dispose();
    });

    test('parentCancelToken cancels child synchronously and dispose aborts '
        'in-flight init', () async {
      final parent = CancelSource();
      final log = <String>[];
      final loadingGate = Completer<void>();
      final created = <_ScriptedMachine>[];

      final supervisor = StateMachineSupervisor<_Phase, String, _ChildEvent>(
        plan: plan,
        parentCancelToken: parent.token,
        create: (key, token) {
          final m = _ScriptedMachine(
            keyLabel: '${key.name}#${created.length}',
            cancelTokenObserved: token,
            eventsLog: log,
            initGate: key == _Phase.loading ? loadingGate : null,
            parentCancelToken: token,
          );
          created.add(m);
          return m;
        },
      );

      await supervisor.init();
      expect(created[0].cancelTokenObserved.isCancelled, isFalse);

      parent.cancel(const ExternalCancelReason('parent stopped'));
      expect(created[0].cancelTokenObserved.isCancelled, isTrue);
      expect(await supervisor.tryTransitionTo(_Phase.loading), isFalse);
      await supervisor.dispose();
      parent.dispose();

      // Now test dispose() during async in-flight child init.
      final log2 = <String>[];
      final created2 = <_ScriptedMachine>[];
      final slowInitGate = Completer<void>();
      final sup2 = StateMachineSupervisor<_Phase, String, _ChildEvent>(
        plan: plan,
        create: (key, token) {
          final m = _ScriptedMachine(
            keyLabel: '${key.name}#${created2.length}',
            cancelTokenObserved: token,
            eventsLog: log2,
            initGate: key == _Phase.loading ? slowInitGate : null,
            parentCancelToken: token,
          );
          created2.add(m);
          return m;
        },
      );

      await sup2.init();
      final pendingSwap = sup2.transitionTo(_Phase.loading);
      await Future<void>.delayed(Duration.zero);

      final disposeFuture = sup2.dispose();
      slowInitGate.complete();

      await expectLater(pendingSwap, throwsStateError);
      await disposeFuture;
      expect(sup2.isDisposed, isTrue);
      expect(created2[0].isDisposed, isTrue);
      expect(created2[1].isDisposed, isTrue);
    });

    test('StateMachinePlanKeySource validates initialKey, guards transitions, '
        'and drives fromSignal cleanly', () async {
      final restrictedPlan = SupervisorPlan<_Phase>(
        initial: _Phase.idle,
        transitions: {
          _Phase.idle: {_Phase.loading},
          _Phase.loading: {_Phase.playing},
          _Phase.playing: <_Phase>{},
        },
      );

      expect(
        () => StateMachinePlanKeySource<_Phase>(
          plan: restrictedPlan,
          initialKey: _Phase.error,
        ),
        throwsArgumentError,
      );

      final keySource = StateMachinePlanKeySource<_Phase>(plan: restrictedPlan);
      final seen = <_Phase>[];
      keySource.keySignal.addListener(() => seen.add(keySource.currentKey));

      expect(keySource.currentKey, _Phase.idle);
      expect(keySource.canTransitionTo(_Phase.playing), isFalse);
      expect(keySource.tryTransitionTo(_Phase.playing), isFalse);
      expect(() => keySource.transitionTo(_Phase.playing), throwsStateError);

      final supervisor =
          StateMachineSupervisor<_Phase, String, _ChildEvent>.fromSignal(
            keySignal: keySource.keySignal,
            plan: restrictedPlan,
            create: (key, token) => _ScriptedMachine(
              keyLabel: key.name,
              cancelTokenObserved: token,
              eventsLog: <String>[],
              parentCancelToken: token,
            ),
          );

      await supervisor.init();
      expect(supervisor.currentKey, _Phase.idle);

      keySource.transitionTo(_Phase.loading);
      await supervisor.settled;
      expect(supervisor.currentKey, _Phase.loading);
      expect(keySource.tryTransitionTo(_Phase.playing), isTrue);
      await supervisor.settled;
      expect(supervisor.currentKey, _Phase.playing);
      expect(seen, [_Phase.loading, _Phase.playing]);

      await supervisor.dispose();
      keySource.dispose();
      expect(keySource.isDisposed, isTrue);
      expect(keySource.tryTransitionTo(_Phase.idle), isFalse);
      expect(() => keySource.transitionTo(_Phase.idle), throwsStateError);
    });

    test(
      'fromSignal re-attaches after failed init and reboot recovery (C2)',
      () async {
        final keySignal = MutableSignal<_Phase>(_Phase.idle);
        var failInit = true;
        final supervisor =
            StateMachineSupervisor<_Phase, String, _ChildEvent>.fromSignal(
              keySignal: keySignal.readOnly,
              plan: plan,
              create: (key, token) {
                final shouldFail = failInit;
                failInit = false;
                return _ScriptedMachine(
                  keyLabel: key.name,
                  cancelTokenObserved: token,
                  eventsLog: <String>[],
                  failInit: shouldFail,
                  parentCancelToken: token,
                );
              },
            );

        await expectLater(supervisor.init(), throwsStateError);
        await supervisor.reboot();
        expect(supervisor.isInitialized, isTrue);
        expect(supervisor.currentKey, _Phase.idle);

        keySignal.value = _Phase.loading;
        await supervisor.settled;
        expect(supervisor.currentKey, _Phase.loading);
        await supervisor.dispose();
        keySignal.dispose();
      },
    );

    test(
      'disposeBeforeCreate false disposes previous before committing incoming '
      'and survives throwing listener (C5, SM-M2, SM-L2, SM-L4, SM-L5, SM-M7)',
      () async {
        final log = <String>[];
        final created = <_ScriptedMachine>[];
        final zoneErrors = <Object>[];
        final oldDisposeGate = Completer<void>();
        final supervisor = _HookSupervisor(
          log: log,
          plan: plan,
          create: (key, token) {
            final m = _ScriptedMachine(
              keyLabel: '${key.name}#${created.length}',
              cancelTokenObserved: token,
              eventsLog: log,
              disposeGate: created.isEmpty ? oldDisposeGate : null,
              parentCancelToken: token,
            );
            created.add(m);
            return m;
          },
        );
        final lateObserver = _RecordingObserver();
        supervisor.registerObserver(lateObserver);
        expect(lateObserver.log, ['create']);

        await supervisor.init();
        supervisor.state.listen((_) => throw StateError('swap-listener-boom'));
        final swap = runZonedGuarded(
          () => supervisor.transitionTo(_Phase.loading),
          (error, _) => zoneErrors.add(error),
        );
        await Future<void>.delayed(Duration.zero);
        expect(log.contains('succeeded:loading'), isFalse);
        expect(created[0].cancelTokenObserved.isCancelled, isTrue);
        oldDisposeGate.complete();
        await swap;
        await supervisor.settled;
        expect(created[0].isDisposed, isTrue);
        expect(
          log.indexOf('dispose:idle#0'),
          lessThan(log.indexOf('succeeded:loading')),
        );

        // tryTransitionTo returns false when closed mid-swap (SM-L5).
        final disposeGate = Completer<void>();
        final midCloseSup = StateMachineSupervisor<_Phase, String, _ChildEvent>(
          plan: plan,
          disposeBeforeCreate: true,
          create: (key, token) => _ScriptedMachine(
            keyLabel: key.name,
            cancelTokenObserved: token,
            eventsLog: <String>[],
            disposeGate: key == _Phase.idle ? disposeGate : null,
            parentCancelToken: token,
          ),
        );
        await midCloseSup.init();
        final trying = midCloseSup.tryTransitionTo(_Phase.loading);
        await Future<void>.delayed(Duration.zero);
        final disposing = midCloseSup.dispose();
        disposeGate.complete();
        expect(await trying, isFalse);
        await disposing;

        // DelegatableEvent wrapping CompletableEvent settles when inactive.
        final inner = _CompletableChildEvent();
        midCloseSup.add(_DelegatedChildWrapper(inner));
        await inner.completer.future.timeout(const Duration(seconds: 1));

        // Throwing onSupervisorDisposeComplete still completes dispose().
        supervisor.throwOnDisposeComplete = true;
        await Future<void>.sync(
          supervisor.dispose,
        ).timeout(const Duration(seconds: 2));
        expect(supervisor.isDisposed, isTrue);
      },
    );

    test('resync recovers fromSignal supervisor after coalesced multi-hop key '
        'update (SM-M5)', () async {
      final multiHopPlan = SupervisorPlan<_Phase>(
        initial: _Phase.idle,
        transitions: {
          _Phase.idle: {_Phase.loading},
          _Phase.loading: {_Phase.playing},
          _Phase.playing: <_Phase>{},
        },
      );
      final keySource = StateMachinePlanKeySource<_Phase>(plan: multiHopPlan);
      final observer = _RecordingObserver();
      final supervisor =
          StateMachineSupervisor<_Phase, String, _ChildEvent>.fromSignal(
            keySignal: keySource.keySignal,
            plan: multiHopPlan,
            observers: [observer],
            create: (key, token) => _ScriptedMachine(
              keyLabel: key.name,
              cancelTokenObserved: token,
              eventsLog: <String>[],
              parentCancelToken: token,
            ),
          );
      await supervisor.init();
      SignalBatch.run(() {
        keySource.transitionTo(_Phase.loading);
        keySource.transitionTo(_Phase.playing);
      });
      await supervisor.settled;
      expect(supervisor.currentKey, _Phase.idle);
      expect(observer.errors, hasLength(1));

      await supervisor.resync();
      expect(supervisor.currentKey, _Phase.playing);
      expect(supervisor.state.value, 'playing:created');

      await supervisor.dispose();
      keySource.dispose();
    });

    test(
      'all 6 supervisor hooks isolate exceptions without leaking children or '
      'wedging dispose()',
      () async {
        final observer = _RecordingObserver();
        final eventsLog = <String>[];
        final created = <_ScriptedMachine>[];
        final sup = _HookSupervisor(
          log: <String>[],
          observers: [observer],
          disposeBeforeCreate: true,
          plan: plan,
          create: (key, token) {
            final child = _ScriptedMachine(
              keyLabel: key.name,
              cancelTokenObserved: token,
              eventsLog: eventsLog,
              parentCancelToken: token,
              failInit: key == _Phase.playing,
            );
            created.add(child);
            return child;
          },
        );
        sup.throwOnStarting = true;
        sup.throwOnActiveChanged = true;
        sup.throwOnSucceeded = true;
        sup.throwOnFailed = true;
        sup.throwOnDisposeStart = true;
        sup.throwOnDisposeComplete = true;

        await sup.init();
        expect(sup.currentKey, _Phase.idle);
        expect(sup.state.value, 'idle:created');

        // disposeBeforeCreate: true still disposes outgoing child when
        // onActiveMachineChanged(previous, null) throws.
        await sup.transitionTo(_Phase.loading);
        expect(created[0].isDisposed, isTrue);
        expect(sup.currentKey, _Phase.loading);

        // Original init failure is preserved when onTransitionFailed throws.
        await expectLater(sup.transitionTo(_Phase.playing), throwsStateError);

        await Future<void>.sync(
          sup.dispose,
        ).timeout(const Duration(seconds: 2));
        expect(sup.isDisposed, isTrue);
        expect(created[1].isDisposed, isTrue);
        expect(observer.errors.length, greaterThanOrEqualTo(5));

        // disposeBeforeCreate: false still emits incoming state and fires
        // onTransitionSucceeded when onActiveMachineChanged throws.
        final log2 = <String>[];
        final obs2 = _RecordingObserver();
        final sup2 = _HookSupervisor(
          log: log2,
          observers: [obs2],
          plan: plan,
          create: (key, token) => _ScriptedMachine(
            keyLabel: key.name,
            cancelTokenObserved: token,
            eventsLog: <String>[],
            parentCancelToken: token,
          ),
        )..throwOnActiveChanged = true;
        await sup2.init();
        expect(sup2.state.value, 'idle:created');
        expect(log2, ['succeeded:idle']);
        expect(obs2.errors, hasLength(1));
        await sup2.dispose();
      },
    );

    test('fromSignal does not boot on mid-init signal change after failed init '
        'and syncs on mid-reboot change (M7/F-11)', () async {
      final keySignal = MutableSignal<_Phase>(_Phase.idle);
      final failGate = Completer<void>();
      final rebootGate = Completer<void>();
      var failFirst = true;
      var gateReboot = true;
      final created = <_Phase>[];
      final sup =
          StateMachineSupervisor<_Phase, String, _ChildEvent>.fromSignal(
            keySignal: keySignal,
            plan: plan,
            create: (key, token) {
              created.add(key);
              final shouldFail = failFirst && key == _Phase.idle;
              if (shouldFail) {
                failFirst = false;
                return _ScriptedMachine(
                  keyLabel: key.name,
                  cancelTokenObserved: token,
                  eventsLog: <String>[],
                  initGate: failGate,
                  failInit: true,
                  parentCancelToken: token,
                );
              }
              final waitReboot = gateReboot && key == _Phase.loading;
              if (waitReboot) gateReboot = false;
              return _ScriptedMachine(
                keyLabel: key.name,
                cancelTokenObserved: token,
                eventsLog: <String>[],
                initGate: waitReboot ? rebootGate : null,
                parentCancelToken: token,
              );
            },
          );

      final initFuture = sup.init();
      await Future<void>.delayed(Duration.zero);
      // Signal moves while initial boot is failing.
      keySignal.value = _Phase.loading;
      failGate.complete();
      await expectLater(initFuture, throwsStateError);
      await sup.settled;
      expect(sup.isInitialized, isFalse);
      expect(sup.activeMachine, isNull);

      // Reboot reads latest signal value (loading); mutate signal to playing
      // while reboot's child init is suspended.
      final rebootFuture = sup.reboot();
      await Future<void>.delayed(Duration.zero);
      keySignal.value = _Phase.playing;
      rebootGate.complete();
      await rebootFuture;
      await sup.settled;
      expect(sup.isInitialized, isTrue);
      expect(sup.currentKey, _Phase.playing);

      // Further signal changes now drive transitions.
      keySignal.value = _Phase.idle;
      await Future<void>.delayed(Duration.zero);
      await sup.settled;
      expect(sup.currentKey, _Phase.idle);

      await sup.dispose();
    });

    test('supervisor rethrows TemporalViolation from observer instead of '
        'swallowing (L6/F-16)', () async {
      final sup = StateMachineSupervisor<_Phase, String, _ChildEvent>(
        plan: plan,
        create: (key, token) => _ScriptedMachine(
          keyLabel: key.name,
          cancelTokenObserved: token,
          eventsLog: <String>[],
          parentCancelToken: token,
        ),
      );
      await sup.init();
      expect(
        () => sup.registerObserver(_ThrowingTemporalViolationObserver()),
        throwsA(isA<TemporalViolation>()),
      );
      await sup.dispose();
    });

    test('onUnstartedEventSettled fires inactive strictly before '
        'CompletableEvent settlement across inactive windows and isolates '
        'errors', () async {
      final order = <String>[];
      final parent = CancelSource();
      addTearDown(parent.dispose);
      final observer = _RecordingObserver();
      final disposeGate = Completer<void>();
      final sup = _UnstartedSupervisor(
        order: order,
        observers: [observer],
        parentCancelToken: parent.token,
        disposeBeforeCreate: true,
        plan: plan,
        create: (key, token) => _ScriptedMachine(
          keyLabel: key.name,
          cancelTokenObserved: token,
          eventsLog: <String>[],
          parentCancelToken: token,
          disposeGate: key == _Phase.idle ? disposeGate : null,
        ),
      );

      // 1. Before init
      final preInit = _CompletableChildEvent();
      await sup.addCompletable(preInit);
      expect(preInit.completer.isCompleted, isTrue);
      expect(order, ['unstarted:inactive']);
      order.clear();

      // 2. Active child receives event without firing supervisor hook
      await sup.init();
      final activeEv = _CompletableChildEvent();
      await sup.addCompletable(activeEv);
      expect(order, isEmpty);

      // 3. During disposeBeforeCreate swap gap
      final swapping = sup.transitionTo(_Phase.loading);
      await Future<void>.delayed(Duration.zero);
      final gapEv = _CompletableChildEvent();
      await sup.addCompletable(gapEv);
      expect(order, ['unstarted:inactive']);
      order.clear();
      disposeGate.complete();
      await swapping;

      // 4. Parent cancelled + throwing hook still settles inner
      // DelegatableEvent.
      observer.errors.clear();
      sup.throwOnUnstarted = true;
      parent.cancel(const ExternalCancelReason('bye'));
      final inner = _CompletableChildEvent();
      await sup.addCompletable(_DelegatedChildWrapper(inner));
      expect(inner.completer.isCompleted, isTrue);
      expect(order, ['unstarted:inactive']);
      expect(observer.errors, hasLength(1));

      // 5. After dispose
      await sup.dispose();
      order.clear();
      final postDispose = _CompletableChildEvent();
      sup.add(postDispose);
      expect(postDispose.completer.isCompleted, isTrue);
      expect(order, ['unstarted:inactive']);
    });
  });
}

final class _ThrowingTemporalViolationObserver with StateMachineObserver {
  @override
  void onCreate(StateMachine<dynamic, dynamic> machine) {
    throw TemporalViolation(
      monitorName: 'sup',
      propertyName: 'p',
      propertyKind: 'Always',
      formulaDescription: 'false',
      reason: 'boom',
      stepIndex: 0,
      formattedTrace: const [],
    );
  }
}

final class _CompletableChildEvent extends _ChildEvent
    with CompletableEventMixin {
  _CompletableChildEvent();
}

final class _DelegatedChildWrapper extends _ChildEvent
    implements DelegatableEvent<_ChildEvent> {
  const _DelegatedChildWrapper(this.event);
  @override
  final _ChildEvent event;
}

final class _HookSupervisor
    extends StateMachineSupervisor<_Phase, String, _ChildEvent> {
  _HookSupervisor({
    required this.log,
    required super.plan,
    required super.create,
    super.disposeBeforeCreate,
    super.observers,
  });
  final List<String> log;
  bool throwOnStarting = false;
  bool throwOnActiveChanged = false;
  bool throwOnSucceeded = false;
  bool throwOnFailed = false;
  bool throwOnDisposeStart = false;
  bool throwOnDisposeComplete = false;

  @override
  void onTransitionStarting(_Phase target) {
    if (throwOnStarting) throw StateError('starting-boom');
  }

  @override
  void onActiveMachineChanged(
    StateMachine<String, _ChildEvent>? previous,
    StateMachine<String, _ChildEvent>? current,
  ) {
    if (throwOnActiveChanged) throw StateError('active-changed-boom');
  }

  @override
  void onTransitionSucceeded(_Phase key, int generation) {
    log.add('succeeded:${key.name}');
    if (throwOnSucceeded) throw StateError('succeeded-boom');
  }

  @override
  void onTransitionFailed(_Phase target, Object error, StackTrace stackTrace) {
    if (throwOnFailed) throw StateError('failed-boom');
  }

  @override
  void onSupervisorDisposeStart() {
    if (throwOnDisposeStart) throw StateError('dispose-start-boom');
  }

  @override
  void onSupervisorDisposeComplete() {
    if (throwOnDisposeComplete) throw StateError('dispose-complete-boom');
  }
}

final class _UnstartedSupervisor
    extends StateMachineSupervisor<_Phase, String, _ChildEvent> {
  _UnstartedSupervisor({
    required this.order,
    required super.plan,
    required super.create,
    super.disposeBeforeCreate,
    super.parentCancelToken,
    super.observers,
  });

  final List<String> order;
  bool throwOnUnstarted = false;

  @override
  void onUnstartedEventSettled(_ChildEvent event, UnstartedEventReason reason) {
    final Object candidate = event;
    final completable = candidate is CompletableEvent
        ? candidate
        : (candidate is DelegatableEvent && candidate.event is CompletableEvent
              ? candidate.event as CompletableEvent
              : null);
    expect(
      completable?.completer.isCompleted ?? false,
      isFalse,
      reason: 'supervisor hook must fire before completer settles',
    );
    order.add('unstarted:${reason.name}');
    if (throwOnUnstarted) throw StateError('sup-unstarted-boom');
  }
}
