import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:fp_signal/tooling.dart';
import 'package:test/test.dart';

final class _Binding extends Command<int, bool> {
  _Binding(this.source);
  final Stream<int> source;
  CommandContext<int, bool>? context;
  bool unawaitedBinding = false;
  @override
  Type get eventType => bool;
  @override
  Future<void> execute(CommandContext<int, bool> context) {
    this.context = context;
    if (unawaitedBinding) {
      unawaited(
        context.emit.onEach(source, onData: (data) => context.emit(data)),
      );
      return Future<void>.value();
    }
    if (context.event) {
      return context.emit.forEach(
        source,
        onData: (data) => data,
        onError: (error, stack) => -1,
      );
    }
    return context.emit.onEach(
      source,
      onData: (data) => context.emit(data * 2),
    );
  }
}

final class _Machine extends CommandStateMachine<int, bool> {
  _Machine(this.command, {super.parentCancelToken}) : super(initialState: 0) {
    on(command);
  }
  final _Binding command;
  final errors = <Object>[];
  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

void main() {
  test('command completion cancels an unawaited stream binding', () async {
    final source = StreamController<int>(sync: true);
    final command = _Binding(source.stream)..unawaitedBinding = true;
    final machine = _Machine(command);
    await machine.init();
    await machine.addCompletable(true);
    expect(source.hasListener, isFalse);
    expect(command.context!.emit.isDone, isTrue);
    command.context!.emit(42);
    expect(machine.state.value, 0);
    await machine.dispose();
    await source.close();
  });

  test(
    'V-T-SM-CORE-003: token cancellation is immediate and mutation safe',
    () {
      final parent = CancelSource();
      final child = CancelSource(parent: parent.token);
      final calls = <String>[];
      late VoidCallback remove;
      child.addListener(() {
        expect(child.isCancelled, isTrue);
        calls.add('first');
        remove();
        child.cancel();
        child.addListener(() => calls.add('immediate'));
      });
      remove = child.addListener(() => calls.add('second'));
      parent.cancel();
      parent.cancel();
      expect(calls, ['first', 'immediate', 'second']);
      expect(child.token, isNot(isA<CancelSource>()));
      child.dispose();
    },
  );

  test('detaching a child preserves an independent token', () {
    final parent = CancelSource();
    final child = CancelSource(parent: parent);
    child.dispose();
    child.dispose();
    parent.cancel();
    expect(child.isCancelled, isFalse);
    final lateChild = CancelSource(parent: parent);
    expect(lateChild.isCancelled, isTrue);
    lateChild.dispose();
  });

  test('a failing token listener does not skip other listeners', () {
    final errors = <Object>[];
    final token = CancelSource(
      onListenerError: (error, _) => errors.add(error),
    );
    var called = false;
    token.addListener(() => throw StateError('listener'));
    token.addListener(() {
      called = true;
    });
    token.cancel();
    expect(called, isTrue);
    expect(errors.single, isA<StateError>());
    token.cancel();
  });

  for (final forEach in [false, true]) {
    for (final parentCancels in [false, true]) {
      test('${forEach ? 'forEach' : 'onEach'} cancels on '
          '${parentCancels ? 'parent' : 'dispose'}', () async {
        var cancellations = 0;
        final source = StreamController<int>(
          sync: true,
          onCancel: () {
            cancellations++;
          },
        );
        final parent = CancelSource();
        final command = _Binding(source.stream);
        final machine = _Machine(command, parentCancelToken: parent.token);
        await machine.init();
        final finished = machine.addCompletable(forEach);
        source.add(3);
        expect(machine.state.value, forEach ? 3 : 6);
        Future<void>? disposed;
        if (parentCancels) {
          parent.cancel();
        } else {
          final result = machine.dispose();
          if (result is Future<void>) disposed = result;
        }
        expect(command.context!.cancelToken.isCancelled, isTrue);
        expect(command.context!.emit.isDone, isTrue);
        expect(cancellations, 1);
        command.context!.emit(99);
        source.add(9);
        await finished;
        expect(machine.state.value, forEach ? 3 : 6);
        if (disposed != null) await disposed;
        await machine.dispose();
        await source.close();
      });
    }
  }

  test(
    'stream error callbacks recover and unhandled errors reach the machine',
    () async {
      final source = StreamController<int>(sync: true);
      final command = _Binding(source.stream);
      final machine = _Machine(command);
      await machine.init();
      final finished = machine.addCompletable(true);
      source.addError(StateError('recover'));
      expect(machine.state.value, -1);
      await source.close();
      await finished;
      expect(command.context!.emit.isDone, isTrue);
      expect(machine.errors, isEmpty);
      await machine.dispose();

      final failedSource = StreamController<int>(sync: true);
      final failed = _Machine(_Binding(failedSource.stream));
      await failed.init();
      final settled = failed.addCompletable(false);
      failedSource.addError(StateError('unhandled'));
      await settled;
      expect(failed.errors.single, isA<StateError>());
      await failed.dispose();
      await failedSource.close();
    },
  );

  group('Algebraic CancelToken lattice', () {
    test('bounded distributive lattice identities and simplification', () {
      final a = CancelSource();
      final b = CancelSource();
      final c = CancelSource();
      final cancelledA = CancelToken.cancelled(
        const ExternalCancelReason('top', 'already cancelled'),
      );

      // Bottom identity & top absorption for join (| / any).
      expect(identical(a.token | CancelToken.never, a.token), isTrue);
      expect(identical(CancelToken.never | a.token, a.token), isTrue);
      expect(identical(a.token | a.token, a.token), isTrue);
      expect(CancelToken.any([]), same(CancelToken.never));
      expect((a.token | cancelledA).isCancelled, isTrue);
      expect((a.token | cancelledA).reason, cancelledA.reason);

      // Top identity & bottom absorption for meet (& / all).
      expect(identical(a.token & CancelToken.never, CancelToken.never), isTrue);
      expect(identical(CancelToken.never & a.token, CancelToken.never), isTrue);
      expect(identical(a.token & CancelToken.cancelled(), a.token), isTrue);
      expect(identical(CancelToken.cancelled() & a.token, a.token), isTrue);
      expect(identical(a.token & a.token, a.token), isTrue);
      expect(CancelToken.all([]).isCancelled, isTrue);

      // Nested flattening preserves algebraic identity when simplified.
      final nestedAny = (a.token | CancelToken.never) | b.token;
      expect(identical(nestedAny | a.token, nestedAny), isFalse);
      final flatAny = CancelToken.any([
        CancelToken.any([a.token, CancelToken.never]),
        b.token,
        a.token,
      ]);
      var flatCalls = 0;
      flatAny.addListener(() => flatCalls++);
      a.cancel(const ExternalCancelReason('first'));
      expect(flatAny.isCancelled, isTrue);
      expect(flatAny.reason, const ExternalCancelReason('first'));
      expect(flatCalls, 1);

      // Diamond deduplication: (c | b) & (c | other): when c cancels, meet
      // fires its listener strictly once.
      final diamondLeft = c.token | b.token;
      final d = CancelSource();
      final diamondRight = c.token | d.token;
      final diamond = diamondLeft & diamondRight;
      var diamondCalls = 0;
      diamond.addListener(() => diamondCalls++);
      expect(diamond.isCancelled, isFalse);
      c.cancel(const ExternalCancelReason('shared'));
      expect(diamond.isCancelled, isTrue);
      expect(diamondCalls, 1);
      expect(
        diamond.reason,
        const CombinedCancelReason([
          ExternalCancelReason('shared'),
          ExternalCancelReason('shared'),
        ]),
      );
    });

    test('meet (& / all) combines constituent reasons and lazy-detaches', () {
      final a = CancelSource();
      final b = CancelSource();
      final both = a.token & b.token;
      var fired = 0;
      final detach = both.addListener(() => fired++);
      detach();
      // Poll works even with zero active listeners.
      a.cancel(const ExternalCancelReason('a'));
      expect(both.isCancelled, isFalse);
      expect(fired, 0);

      b.cancel(const ExternalCancelReason('b'));
      expect(both.isCancelled, isTrue);
      expect(
        both.reason,
        const CombinedCancelReason([
          ExternalCancelReason('a'),
          ExternalCancelReason('b'),
        ]),
      );
      expect(fired, 0);
    });

    test('timeout and fromFuture leaves enforce lazy timer cleanup', () async {
      final immediate = CancelToken.timeout(Duration.zero);
      expect(immediate.isCancelled, isTrue);
      expect(immediate.reason, const TimedOutCancelReason(Duration.zero));

      // Long timeout joined with manual parent must cancel timer when parent
      // cancels early without hanging the test runner.
      final parent = CancelSource();
      final guarded =
          parent.token | CancelToken.timeout(const Duration(minutes: 5));
      var guardedCancelled = false;
      guarded.addListener(() => guardedCancelled = true);
      parent.cancel(const ExternalCancelReason('early'));
      expect(guardedCancelled, isTrue);
      expect(guarded.reason, const ExternalCancelReason('early'));

      // Observed short timeout triggers with TimedOutCancelReason.
      final shortTimeout = CancelToken.timeout(
        const Duration(milliseconds: 15),
      );
      final timedReason = await shortTimeout.whenCancelled;
      expect(
        timedReason,
        const TimedOutCancelReason(Duration(milliseconds: 15)),
      );

      // Unobserved timeout can have its listener attached and detached cleanly.
      final cancelledBeforeExpiry = CancelToken.timeout(
        const Duration(minutes: 5),
      );
      final detachTimer = cancelledBeforeExpiry.addListener(() {});
      detachTimer();
      expect(cancelledBeforeExpiry.isCancelled, isFalse);

      // fromFuture normal and error settlements.
      final c1 = Completer<void>();
      final f1 = CancelToken.fromFuture(
        c1.future,
        reason: const ExternalCancelReason('done'),
      );
      expect(f1.isCancelled, isFalse);
      c1.complete();
      expect(await f1.whenCancelled, const ExternalCancelReason('done'));

      final c2 = Completer<void>();
      final f2 = CancelToken.fromFuture(c2.future);
      c2.completeError(StateError('boom'));
      final errReason = await f2.whenCancelled;
      expect(errReason, isA<ExternalCancelReason>());
      expect((errReason as ExternalCancelReason).cause, isA<StateError>());
    });

    test(
      'fp_signal bridges propagate synchronously and stay latched',
      () async {
        final loggedOut = MutableSignal<bool>(false, debugLabel: 'loggedOut');
        final derivedOut = loggedOut.readOnly.map((v) => v);
        final trigger = cancelTokenWhen(
          derivedOut,
          reason: const SignalCancelReason('loggedOut'),
        );
        expect(trigger.isCancelled, isFalse);

        // Derived SignalBridge projections reflect token transitions.
        final boolSig = trigger.asSignal(debugLabel: 'boolCancel');
        final reasonSig = trigger.asReasonSignal(debugLabel: 'reasonCancel');
        expect(boolSig.identityKey, isNot(equals(reasonSig.identityKey)));
        expect(trigger.asSignal().identityKey, same(boolSig.identityKey));
        expect(
          trigger.asReasonSignal().identityKey,
          same(reasonSig.identityKey),
        );
        final derived = (
          boolSig,
          reasonSig,
        ).zip.mapN((cancelled, reason) => (cancelled, reason));
        final shape = SignalShapeGraph.of(derived);
        expect(shape.nodeCount, 3);
        expect(shape.hasDiamond, isFalse);
        final updates = <(bool, CancelReason?)>[];
        void listener() => updates.add(derived.value);
        derived.addListener(listener);
        expect(derived.value, (false, null));

        // Detach/reattach test before latch.
        var listenerCalls = 0;
        final detachTrigger = trigger.addListener(() => listenerCalls++);
        detachTrigger();
        expect(listenerCalls, 0);

        trigger.addListener(() => listenerCalls++);
        loggedOut.value = true;
        expect(trigger.isCancelled, isTrue);
        expect(trigger.reason, const SignalCancelReason('loggedOut'));
        expect(listenerCalls, 1);
        expect(updates, [(true, const SignalCancelReason('loggedOut'))]);

        // Latch is one-shot even if signal flips back to false.
        loggedOut.value = false;
        expect(trigger.isCancelled, isTrue);
        expect(updates, hasLength(1));

        // ConstantSignal fast paths for terminal tokens.
        expect(CancelToken.never.asSignal(), isA<ConstantSignal<bool>>());
        expect(CancelToken.cancelled().asSignal(), isA<ConstantSignal<bool>>());
        expect(
          CancelToken.cancelled(
            const DisposedCancelReason(),
          ).asReasonSignal().value,
          const DisposedCancelReason(),
        );

        // cancelTokenWhen / toCancelToken already-true starts cancelled and
        // unlabeled ReadOnlySignal falls back to SignalCancelReason(null).
        final alreadyTrue = MutableSignal<bool>(true, debugLabel: 'preTrue');
        final immediateTrigger = cancelTokenWhen(alreadyTrue);
        expect(immediateTrigger.isCancelled, isTrue);
        expect(immediateTrigger.reason, const SignalCancelReason('preTrue'));
        expect(
          alreadyTrue.readOnly.toCancelToken().reason,
          const SignalCancelReason(),
        );

        derived.removeListener(listener);

        // End-to-end SM cancellation driven by Signal<bool>.
        final smSignal = MutableSignal<bool>(false, debugLabel: 'sessionEnd');
        final source = StreamController<int>(sync: true);
        final machine = _Machine(
          _Binding(source.stream),
          parentCancelToken: smSignal.toCancelToken(),
        );
        await machine.init();
        final done = machine.addCompletable(false);
        expect(source.hasListener, isTrue);
        smSignal.value = true;
        expect(source.hasListener, isFalse);
        await done;
        await machine.dispose();
        await source.close();
      },
    );
  });

  group('CancelGroup cross-command propagation', () {
    test(
      'cancels active, queued, and debounced peers cleanly across generations',
      () async {
        final authGroup = CancelGroup('auth');
        final searchGroup = CancelGroup('search');
        final profileStarted = Completer<void>();
        final profileGate = Completer<void>();
        final observer = _GroupObserver();

        final machine = _GroupMachine(
          authGroup: authGroup,
          searchGroup: searchGroup,
          profileStarted: profileStarted,
          profileGate: profileGate,
          observers: [observer],
        );
        await machine.init();

        // Start FetchProfile (sequential) + queued item + debounced Search.
        final p1 = machine.addCompletable(const _FetchProfile(1));
        final p2 = machine.addCompletable(const _FetchProfile(2));
        final s1 = machine.addCompletable(const _DebouncedSearch('q'));
        await profileStarted.future;
        expect(machine.startedProfiles, [1]);

        // Logout command declares DispatchPolicy.cancelsGroups([authGroup]).
        const logoutEvent = _Logout();
        await machine.addCompletable(logoutEvent);

        await p1;
        await p2;
        expect(machine.startedProfiles, [1]);
        expect(observer.cancels, hasLength(1));
        expect(observer.cancels.single.$1, const _FetchProfile(1));
        expect(
          observer.cancels.single.$2,
          GroupCancelReason(authGroup, logoutEvent),
        );
        expect(machine.state.value, 'logged_out');

        // Cancellation leaves search group untouched; cancel searchGroup now.
        machine.cancelGroup(searchGroup);
        await s1;
        expect(machine.searchRan, isEmpty);

        // Fresh generation after authGroup cancellation loads new profiles.
        profileGate.complete();
        await machine.addCompletable(const _FetchProfile(3));
        expect(machine.startedProfiles, [1, 3]);

        await machine.dispose();
      },
    );

    test(
      'mutual cross-command cancellation excludes caller across generations',
      () async {
        final searchGroup = CancelGroup('mutual');
        final gateA = Completer<void>();
        final gateB = Completer<void>();
        final observer = _GroupObserver();
        final machine = _MutualMachine(
          group: searchGroup,
          gateA: gateA,
          gateB: gateB,
          observers: [observer],
        );
        await machine.init();

        final a1 = machine.addCompletable(const _ModeA());
        await Future<void>.delayed(Duration.zero);
        final b1 = machine.addCompletable(const _ModeB());
        await Future<void>.delayed(Duration.zero);

        expect(observer.cancels, hasLength(1));
        expect(observer.cancels.single.$1, const _ModeA());
        expect(
          observer.cancels.single.$2,
          GroupCancelReason(searchGroup, const _ModeB()),
        );
        expect(machine.modeACancelled, isTrue);
        expect(machine.modeBCancelled, isFalse);

        // Dispatching ModeA cancels active ModeB without cancelling itself.
        final gateA2 = Completer<void>();
        machine.nextGateA = gateA2;
        final a2 = machine.addCompletable(const _ModeA());
        await Future<void>.delayed(Duration.zero);
        expect(machine.modeBCancelled, isTrue);

        gateA.complete();
        gateB.complete();
        gateA2.complete();
        await Future.wait([a1, b1, a2]);
        expect(machine.state.value, 'mode_a');
        await machine.dispose();
      },
    );
  });

  group('Core contract alignment (G-SM-CORE-001 / 002 / 004)', () {
    test(
      'CancelGroup preserves unique identity across identical labels',
      () async {
        final first = CancelGroup('shared');
        final second = CancelGroup('shared');
        final anonA = CancelGroup();
        final anonB = CancelGroup();
        expect(anonA.toString(), startsWith('CancelGroup#'));
        expect(anonB.toString(), startsWith('CancelGroup#'));
        expect(anonA.toString(), isNot(equals(anonB.toString())));
        expect(identical(first, second), isFalse);
        expect(first == second, isFalse);

        final cancelled = <String>[];
        final machine = _DualGroupIdentityMachine(first, second, cancelled);
        await machine.init();
        final jobA = machine.addCompletable(const _GroupAEvent());
        final jobB = machine.addCompletable(const _GroupBEvent());
        await Future<void>.delayed(Duration.zero);
        machine.cancelGroup(first);
        await jobA;
        expect(cancelled, ['a']);
        await machine.dispose();
        await jobB;
      },
    );

    test(
      'cancelTokenWhen isolates listener errors and per-Zone whenCancelled',
      () async {
        final trigger = MutableSignal<bool>(false);
        final token = trigger.toCancelToken();

        var secondRan = false;
        token.addListener(() => throw StateError('boom'));
        token.addListener(() {
          secondRan = true;
        });

        CancelReason? z1Reason;
        CancelReason? z2Reason;
        late Future<void> f1;
        late Future<void> f2;
        runZonedGuarded(() {
          f1 = token.whenCancelled.then((r) => z1Reason = r);
        }, (_, _) {});
        runZonedGuarded(() {
          f2 = token.whenCancelled.then((r) => z2Reason = r);
        }, (_, _) {});

        final uncaught = <Object>[];
        runZonedGuarded(() {
          trigger.value = true;
        }, (error, _) => uncaught.add(error));

        expect(secondRan, isTrue);
        expect(uncaught.single, isA<StateError>());
        await Future.wait([f1, f2]);
        expect(z1Reason, isA<SignalCancelReason>());
        expect(z2Reason, isA<SignalCancelReason>());
      },
    );

    test(
      'parentCancelToken separates cancellation from disposal and stops timers',
      () async {
        final parent = CancelSource();
        final preCancelled = CancelToken.cancelled(
          const ExternalCancelReason(),
        );
        var disposerRan = 0;
        var onDisposeRan = 0;
        final machinePre = _LifecycleProbeMachine(
          parentCancelToken: preCancelled,
          onDisposerRun: () => disposerRan++,
          onDisposeHook: () => onDisposeRan++,
        );
        expect(disposerRan, 0);
        expect(onDisposeRan, 0);
        expect(machinePre.isDisposed, isFalse);
        expect(machinePre.init(), isNull);
        await machinePre.addCompletable(1);
        expect(machinePre.state.value, 0);
        await machinePre.dispose();
        expect(disposerRan, 1);
        expect(onDisposeRan, 1);
        expect(machinePre.isDisposed, isTrue);

        var ticks = 0;
        final periodicMachine = _PeriodicProbeMachine(
          parentCancelToken: parent.token,
          onTick: () => ticks++,
        );
        await periodicMachine.init();
        periodicMachine.startPeriodicEvent(const Duration(milliseconds: 5));
        parent.cancel();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(ticks, 0);
        await periodicMachine.dispose();
      },
    );

    test(
      'SignalBatch commits before StateMachineObserver and TemporalMonitor',
      () async {
        final changes = <(int?, int)>[];
        final monitorStates = <int>[];
        final machine = _SyncBatchMachine(observers: [_ChangeSpy(changes)]);
        await machine.init();
        final temporal =
            StateMachineTemporalObserver.attach<int, Never, int, Never, Never>(
              machine,
              spec: StateMachineTemporalSpecs.invariant<int, int>(
                'even_committed_only',
                holds: (snap) {
                  if (snap.state != null &&
                      (monitorStates.isEmpty ||
                          monitorStates.last != snap.state)) {
                    monitorStates.add(snap.state!);
                  }
                  return (snap.state ?? 0).isEven;
                },
              ),
            );

        SignalBatch.run(() {
          machine.add(1);
          expect(changes, isEmpty);
          machine.add(2);
          expect(changes, isEmpty);
        });
        expect(changes, [(0, 2)]);
        expect(monitorStates, [0, 2]);

        expect(
          () => SignalBatch.run(() async {
            machine.add(3);
          }),
          throwsArgumentError,
        );
        expect(changes, [(0, 2)]);
        expect(monitorStates, [0, 2]);

        temporal.dispose();
        await machine.dispose();
      },
    );
  });
}

final class _GroupAEvent {
  const _GroupAEvent();
}

final class _GroupBEvent {
  const _GroupBEvent();
}

final class _WaitGroupCmd<Ev> extends Command<int, Ev> {
  _WaitGroupCmd(this.tag, this.cancelled);
  final String tag;
  final List<String> cancelled;
  @override
  Type get eventType => Ev;
  @override
  Future<void> execute(CommandContext<int, Ev> context) {
    final completer = Completer<void>();
    context.cancelToken.addListener(() {
      cancelled.add(tag);
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }
}

final class _DualGroupIdentityMachine extends CommandStateMachine<int, Object> {
  _DualGroupIdentityMachine(
    CancelGroup groupA,
    CancelGroup groupB,
    List<String> cancelled,
  ) : super(initialState: 0) {
    on(
      _WaitGroupCmd<_GroupAEvent>('a', cancelled),
      dispatch: DispatchPolicy.cancelGroups([groupA]),
    );
    on(
      _WaitGroupCmd<_GroupBEvent>('b', cancelled),
      dispatch: DispatchPolicy.cancelGroups([groupB]),
    );
  }
}

final class _LifecycleProbeMachine extends CommandStateMachine<int, int> {
  _LifecycleProbeMachine({
    super.parentCancelToken,
    required this.onDisposerRun,
    required this.onDisposeHook,
  }) : super(initialState: 0) {
    registerDisposer(onDisposerRun);
    on(_InlineSetCommand());
  }

  final void Function() onDisposerRun;
  final void Function() onDisposeHook;

  @override
  void onDispose() => onDisposeHook();
}

final class _PeriodicProbeMachine extends CommandStateMachine<int, int>
    with PeriodicEventMixin<int, int> {
  _PeriodicProbeMachine({super.parentCancelToken, required this.onTick})
    : super(initialState: 0) {
    on(_InlineSetCommand());
  }

  final void Function() onTick;

  @override
  int periodicEvent() {
    onTick();
    return 1;
  }
}

final class _InlineSetCommand extends Command<int, int> {
  @override
  Type get eventType => int;
  @override
  CommandPolicy get policy => const CommandPolicy.inline();
  @override
  void execute(CommandContext<int, int> context) => context.emit(context.event);
}

final class _SyncBatchMachine extends CommandStateMachine<int, int> {
  _SyncBatchMachine({super.observers}) : super(initialState: 0) {
    on(_InlineSetCommand());
  }
}

final class _ChangeSpy implements StateMachineObserver {
  _ChangeSpy(this.changes);
  final List<(int?, int)> changes;

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) => changes.add((previous as int?, next as int));
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
}

final class _FetchProfile {
  const _FetchProfile(this.id);
  final int id;
  @override
  bool operator ==(Object other) => other is _FetchProfile && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

final class _Logout {
  const _Logout();
}

final class _DebouncedSearch {
  const _DebouncedSearch(this.query);
  final String query;
}

final class _FetchProfileCommand extends Command<String, _FetchProfile> {
  _FetchProfileCommand(this.started, this.gate, this.startedIds);
  final Completer<void> started;
  final Completer<void> gate;
  final List<int> startedIds;
  @override
  Type get eventType => _FetchProfile;
  @override
  CommandPolicy get policy => const CommandPolicy.sequential();
  @override
  Future<void> execute(CommandContext<String, _FetchProfile> context) async {
    startedIds.add(context.event.id);
    if (!started.isCompleted) started.complete();
    await gate.future;
    context.emit('profile_${context.event.id}');
  }
}

final class _LogoutCommand extends Command<String, _Logout> {
  @override
  Type get eventType => _Logout;
  @override
  void execute(CommandContext<String, _Logout> context) {
    context.emit('logged_out');
  }
}

final class _DebouncedSearchCommand extends Command<String, _DebouncedSearch> {
  _DebouncedSearchCommand(this.ran);
  final List<String> ran;
  @override
  Type get eventType => _DebouncedSearch;
  @override
  CommandPolicy get policy =>
      const CommandPolicy.debounceRestartable(Duration(milliseconds: 30));
  @override
  void execute(CommandContext<String, _DebouncedSearch> context) {
    ran.add(context.event.query);
    context.emit(context.event.query);
  }
}

final class _GroupMachine extends CommandStateMachine<String, Object> {
  _GroupMachine({
    required CancelGroup authGroup,
    required CancelGroup searchGroup,
    required Completer<void> profileStarted,
    required Completer<void> profileGate,
    super.observers,
  }) : super(initialState: 'init') {
    on(
      _FetchProfileCommand(profileStarted, profileGate, startedProfiles),
      dispatch: DispatchPolicy.cancelGroups([authGroup]),
    );
    on(_LogoutCommand(), dispatch: DispatchPolicy.cancelsGroups([authGroup]));
    on(
      _DebouncedSearchCommand(searchRan),
      dispatch: DispatchPolicy.cancelGroups([searchGroup]),
    );
  }

  final startedProfiles = <int>[];
  final searchRan = <String>[];
}

final class _ModeA {
  const _ModeA();
}

final class _ModeB {
  const _ModeB();
}

final class _ModeACommand extends Command<String, _ModeA> {
  _ModeACommand(this.machine);
  final _MutualMachine machine;
  @override
  Type get eventType => _ModeA;
  @override
  CommandPolicy get policy => const CommandPolicy.concurrent();
  @override
  Future<void> execute(CommandContext<String, _ModeA> context) async {
    context.cancelToken.addListener(() => machine.modeACancelled = true);
    final gate = machine.nextGateA ?? machine.gateA;
    await gate.future;
    context.emit('mode_a');
  }
}

final class _ModeBCommand extends Command<String, _ModeB> {
  _ModeBCommand(this.machine);
  final _MutualMachine machine;
  @override
  Type get eventType => _ModeB;
  @override
  CommandPolicy get policy => const CommandPolicy.concurrent();
  @override
  Future<void> execute(CommandContext<String, _ModeB> context) async {
    context.cancelToken.addListener(() => machine.modeBCancelled = true);
    await machine.gateB.future;
    context.emit('mode_b');
  }
}

final class _MutualMachine extends CommandStateMachine<String, Object> {
  _MutualMachine({
    required CancelGroup group,
    required this.gateA,
    required this.gateB,
    super.observers,
  }) : super(initialState: 'idle') {
    on(
      _ModeACommand(this),
      dispatch:
          DispatchPolicy.cancelGroups([group]) +
          DispatchPolicy.cancelsGroups([group]),
    );
    on(
      _ModeBCommand(this),
      dispatch:
          DispatchPolicy.cancelGroups([group]) +
          DispatchPolicy.cancelsGroups([group]),
    );
  }

  final Completer<void> gateA;
  final Completer<void> gateB;
  Completer<void>? nextGateA;
  bool modeACancelled = false;
  bool modeBCancelled = false;
}

final class _GroupObserver implements CommandObserver {
  final cancels = <(Object?, CancelReason)>[];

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
  ) {}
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
  ) => cancels.add((event, reason));
}
