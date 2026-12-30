import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/temporal.dart' show TemporalViolation;
import 'package:test/test.dart';

final class _Set extends Command<int, int> {
  @override
  Type get eventType => int;
  @override
  void execute(CommandContext<int, int> context) => context.emit(context.event);
}

final class _Machine extends CommandStateMachine<int, int> {
  _Machine({super.stateEmitter, bool duplicate = false}) {
    on(_Set());
    if (duplicate) on(_Set());
  }
  final calls = <String>[];
  Completer<void>? initialization;
  Completer<void>? cleanup;
  @override
  FutureOr<void> onInit() {
    calls.add('init');
    registerDisposer(() => calls.add('first'));
    registerDisposer(() async {
      calls.add('second');
      await cleanup?.future;
    });
    return initialization?.future;
  }

  @override
  void onDispose() => calls.add('dispose');
  void disposer(FutureOr<void> Function() callback) =>
      registerDisposer(callback);
}

final class _CustomMutableSource<S> implements MutableStateSource<S> {
  _CustomMutableSource(this._value);
  S _value;
  var _closed = false;
  final _listeners = <void Function(S)>[];
  @override
  S get value => _value;
  @override
  S? get valueOrNull => _value;
  @override
  bool get hasValue => true;
  @override
  Signal<S?> get signal => _signal.readOnly;
  late final MutableSignal<S?> _signal = MutableSignal<S?>(_value);
  @override
  Signal<R> selectBy<R>(StateSelector<S?, R> selector) =>
      selector.build(signal);
  @override
  void overrideSelector<R>(
    StateSelector<S?, R> selector,
    Signal<R> replacement,
  ) {}
  @override
  Stream<S> get stream => const Stream.empty();
  @override
  VoidCallback listen(void Function(S state) listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  @override
  void emit(S nextState) {
    _value = nextState;
    _signal.value = nextState;
    for (final listener in List<void Function(S)>.of(_listeners)) {
      listener(nextState);
    }
  }

  @override
  void close() {
    _closed = true;
    _listeners.clear();
    _signal.dispose();
  }
}

void main() {
  test('V-T-SM-CORE-001: pure construction and idempotent lifecycle', () async {
    final machine = _Machine();
    expect(machine.calls, isEmpty);
    expect(machine.isInitialized, isFalse);
    final firstInit = machine.init();
    final secondInit = machine.init();
    expect(machine.calls, ['init']);
    await firstInit;
    await secondInit;
    machine.add(4);
    expect(machine.state.value, 4);
    final first = machine.dispose();
    final second = machine.dispose();
    expect(machine.isDisposing, isTrue);
    await first;
    await second;
    expect(machine.calls, ['init', 'second', 'first', 'dispose']);
    expect(machine.isDisposed, isTrue);
    machine.add(9);
    await machine.addCompletable(10);
    expect(machine.state.value, 4);
  });

  test('duplicate concrete event types reject registration atomically', () {
    final duplicate = _Machine(duplicate: true);
    expect(duplicate.init, throwsStateError);
    expect(duplicate.isInitialized, isFalse);
    duplicate.dispose();

    final machine = _Machine()..init();
    expect(machine.calls, ['init']);
    machine.dispose();
  });

  test('dispose before asynchronous initialization completes', () async {
    final machine = _Machine()..initialization = Completer<void>();
    final initialized = machine.init();
    expect(machine.init(), same(initialized));
    await machine.dispose();
    machine.initialization!.complete();
    await initialized;
    machine.add(1);
    expect(machine.state.hasValue, isFalse);
  });

  test('all cleanup runs after a throwing disposer', () async {
    final machine = _Machine();
    await machine.init();
    machine.disposer(() => throw StateError('cleanup'));
    await machine.dispose();
    expect(machine.calls, ['init', 'second', 'first', 'dispose']);
  });

  test('dispose before init and reject events before init', () async {
    final machine = _Machine();
    expect(() => machine.add(1), throwsStateError);
    await machine.dispose();
    await machine.init();
    expect(machine.calls, ['dispose']);
    expect(machine.isInitialized, isFalse);
  });

  test(
    'StateEmitter supports reads, safe listener mutation, and lazy stream',
    () async {
      final emitter = StateEmitter<int>();
      expect(emitter.valueOrNull, isNull);
      expect(emitter.hasValue, isFalse);
      expect(() => emitter.value, throwsStateError);
      final calls = <String>[];
      late VoidCallback removeSecond;
      emitter.listen((value) {
        calls.add('first:$value');
        removeSecond();
        emitter.listen((value) => calls.add('late:$value'));
      });
      removeSecond = emitter.listen((value) => calls.add('second:$value'));
      final streamed = <int>[];
      final done = Completer<void>();
      emitter.stream.listen(streamed.add, onDone: done.complete);
      emitter.emit(1);
      expect(calls, ['first:1']);
      emitter.emit(2);
      expect(calls, ['first:1', 'first:2', 'late:2']);
      expect(emitter.value, 2);
      emitter.close();
      emitter.close();
      emitter.emit(3);
      await done.future;
      expect(streamed, [1, 2]);
      expect(emitter.value, 2);
      await StateEmitter<int>().stream.take(0).drain<void>();
      final closed = StateEmitter<int>(initialState: 9)..close();
      expect(await closed.stream.toList(), isEmpty);
    },
  );

  test('injected state emitter stays open after machine disposal', () async {
    final emitter = StateEmitter<int>(initialState: 1);
    final machine = _Machine(stateEmitter: emitter);
    await machine.dispose();
    emitter.emit(2);
    expect(emitter.value, 2);
    emitter.close();
  });

  test('CommandStateMachine accepts custom MutableStateSource', () async {
    final source = _CustomMutableSource<int>(10);
    final machine = _Machine(stateEmitter: source);
    await machine.init();
    await machine.addCompletable(42);
    expect(source.value, 42);
    expect(machine.state.value, 42);
    await machine.dispose();
    expect(source._closed, isFalse);
  });

  test('V-T-SM-CORE-001: narrow ISP facets substitute cleanly', () async {
    final machine = _Machine();
    final StateReadable<int> readable = machine;
    final EventSink<int> sink = machine;
    final LifecycleManageable lifecycle = machine;
    final ObserverManageable observable = machine;
    final observer = _LateObserver();
    observable.registerObserver(observer);
    await lifecycle.init();
    expect(lifecycle.isInitialized, isTrue);
    await sink.addCompletable(11);
    expect(readable.state.value, 11);
    observable.unregisterObserver(observer);
    await lifecycle.dispose();
    expect(lifecycle.isDisposed, isTrue);
  });

  test(
    'registerObserver ignores late registration during async dispose',
    () async {
      final cleanup = Completer<void>();
      final machine = _Machine()..cleanup = cleanup;
      await machine.init();
      final observer = _LateObserver();
      final disposing = machine.dispose();
      expect(machine.isDisposing, isTrue);
      machine.registerObserver(observer);
      cleanup.complete();
      await disposing;
      expect(observer.calls, isEmpty);
    },
  );

  test(
    'on and onDelegated reject registration after init or dispose',
    () async {
      final machine = _Machine();
      await machine.init();
      expect(() => machine.on(_Set()), throwsStateError);
      expect(() => machine.onDelegated(_Set()), throwsStateError);
      await machine.dispose();
      expect(() => machine.on(_Set()), throwsStateError);
      expect(() => machine.onDelegated(_Set()), throwsStateError);
    },
  );

  test(
    'failing non-void Future<bool> in hooks and disposers never hangs lane or '
    'dispose (SM-H1)',
    () async {
      final errors = <Object>[];
      final events = <String>[];
      final machine = _NonVoidHookMachine(errors, events);
      await machine.init();
      await machine.addCompletable(1).timeout(const Duration(seconds: 2));
      await machine.addCompletable(2).timeout(const Duration(seconds: 2));
      expect(events, ['exec:1', 'after:1', 'exec:2', 'after:2']);
      expect(machine.state.value, 2);
      expect(errors.whereType<StateError>(), hasLength(2));
      expect(errors.whereType<ArgumentError>(), isEmpty);
      await Future<void>.sync(
        machine.dispose,
      ).timeout(const Duration(seconds: 2));
      expect(machine.isDisposed, isTrue);
      expect(events.last, 'disposed');
      expect(errors.whereType<StateError>(), hasLength(3));
      expect(errors.whereType<ArgumentError>(), isEmpty);
    },
  );

  test('sync and async onInit failures reset isInitialized, report error, and '
      'allow retry (C3)', () async {
    final observer = _LateObserver();
    final machine = _FlakyInitMachine(failSync: true)
      ..registerObserver(observer);
    expect(machine.init, throwsStateError);
    expect(machine.isInitialized, isFalse);
    expect(observer.errors, hasLength(1));
    expect(() => machine.add(1), throwsStateError);

    machine.failSync = false;
    machine.failAsync = true;
    await expectLater(machine.init(), throwsStateError);
    expect(machine.isInitialized, isFalse);
    expect(observer.errors, hasLength(2));

    machine.failAsync = false;
    await machine.init();
    expect(machine.isInitialized, isTrue);
    await machine.addCompletable(7);
    expect(machine.state.value, 7);
    await machine.dispose();
  });

  test(
    'dispose inside onCommandStart aborts before bindContext and after (F-03)',
    () async {
      final trace = <String>[];
      final machine = _StartDisposeMachine(trace);
      machine.registerObserver(
        _StartDisposeObserver(() {
          trace.add('start-dispose');
          unawaited(Future<void>.sync(machine.dispose));
        }),
      );
      await machine.init();
      await machine.addCompletable(1);
      expect(trace, ['start-dispose']);
      expect(machine.isDisposed, isTrue);
    },
  );

  test('registration rejected after failed init, reportError suppressed after '
      'dispose, and TemporalViolation still runs after()/dispose() finish '
      '(L1/L3/L4/F-13/F-19)', () async {
    // L1: cannot register commands after slots compiled even if init failed.
    final flaky = _FlakyInitMachine(failSync: true);
    expect(flaky.init, throwsStateError);
    expect(flaky.isInitialized, isFalse);
    expect(() => flaky.on(_Set()), throwsStateError);
    await flaky.dispose();

    // L4: reportError after dispose does not invoke onError.
    var postDisposeErrors = 0;
    final errMachine = _PostDisposeErrorMachine(() => postDisposeErrors++);
    await errMachine.init();
    await errMachine.dispose();
    errMachine.reportError(StateError('late'));
    expect(postDisposeErrors, 0);

    // L3/F-13: sync TemporalViolation in execute still runs after() and
    // releases the sequential lane.
    final trace = <String>[];
    final violationMachine = _SyncViolationCmdMachine(trace);
    await violationMachine.init();
    expect(
      () => violationMachine.add('violate'),
      throwsA(isA<TemporalViolation>()),
    );
    expect(trace, ['execute:violate', 'after:violate']);
    await violationMachine.addCompletable('ok');
    expect(trace, [
      'execute:violate',
      'after:violate',
      'execute:ok',
      'after:ok',
    ]);
    await violationMachine.dispose();

    // F-19: sync TemporalViolation in disposer still completes dispose().
    final disposeViolationMachine = _DisposerViolationMachine();
    await disposeViolationMachine.init();
    expect(disposeViolationMachine.dispose, throwsA(isA<TemporalViolation>()));
    expect(disposeViolationMachine.isDisposed, isTrue);
  });
}

final class _PostDisposeErrorMachine extends CommandStateMachine<int, int> {
  _PostDisposeErrorMachine(this.onErr);
  final VoidCallback onErr;
  @override
  void onError(Object error, StackTrace stackTrace) => onErr();
}

final class _SyncViolationCmd extends Command<int, String> {
  _SyncViolationCmd(this.trace);
  final List<String> trace;
  @override
  CommandPolicy get policy => const CommandPolicy.sequential();
  @override
  void execute(CommandContext<int, String> context) {
    trace.add('execute:${context.event}');
    if (context.event == 'violate') {
      throw TemporalViolation(
        monitorName: 'm',
        propertyName: 'p',
        propertyKind: 'Always',
        formulaDescription: 'false',
        reason: 'boom',
        stepIndex: 0,
        formattedTrace: const [],
      );
    }
  }

  @override
  void after(CommandContext<int, String> context) =>
      trace.add('after:${context.event}');
}

final class _SyncViolationCmdMachine extends CommandStateMachine<int, String> {
  _SyncViolationCmdMachine(List<String> trace) : super(initialState: 0) {
    on(_SyncViolationCmd(trace));
  }
}

final class _DisposerViolationMachine extends CommandStateMachine<int, int> {
  _DisposerViolationMachine() {
    registerDisposer(() {
      throw TemporalViolation(
        monitorName: 'm',
        propertyName: 'p',
        propertyKind: 'Always',
        formulaDescription: 'false',
        reason: 'dispose-boom',
        stepIndex: 0,
        formattedTrace: const [],
      );
    });
  }
}

final class _FlakyInitMachine extends CommandStateMachine<int, int> {
  _FlakyInitMachine({this.failSync = false}) {
    on(_Set());
  }
  bool failSync;
  bool failAsync = false;
  @override
  FutureOr<void> onInit() {
    if (failSync) throw StateError('sync-init-boom');
    if (failAsync) return Future<void>.error(StateError('async-init-boom'));
  }
}

final class _StartDisposeCommand extends Command<int, int> {
  _StartDisposeCommand(this.trace);
  final List<String> trace;
  @override
  Type get eventType => int;
  @override
  CommandContext<int, int> bindContext(
    CommandContext<dynamic, dynamic> context,
  ) {
    trace.add('bind');
    return super.bindContext(context);
  }

  @override
  void execute(CommandContext<int, int> context) => trace.add('execute');
  @override
  void after(CommandContext<int, int> context) => trace.add('after');
}

final class _StartDisposeMachine extends CommandStateMachine<int, int> {
  _StartDisposeMachine(List<String> trace) {
    on(_StartDisposeCommand(trace));
  }
}

final class _StartDisposeObserver implements CommandObserver {
  _StartDisposeObserver(this.onStart);
  final void Function() onStart;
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
  ) => onStart();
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
  ) {}
}

final class _NonVoidHookCommand extends Command<int, int> {
  _NonVoidHookCommand(this.events);
  final List<String> events;
  @override
  Type get eventType => int;
  @override
  CommandPolicy get policy => const CommandPolicy.sequential();
  @override
  void execute(CommandContext<int, int> context) {
    events.add('exec:${context.event}');
    context.emit(context.event);
  }

  @override
  FutureOr<void> after(CommandContext<int, int> context) {
    events.add('after:${context.event}');
    // ignore: void_checks
    return Future<bool>.error(StateError('non-void-after-${context.event}'));
  }
}

final class _NonVoidHookMachine extends CommandStateMachine<int, int> {
  _NonVoidHookMachine(this.errors, this.events) {
    on(_NonVoidHookCommand(events));
    registerDisposer(() => Future<bool>.error(StateError('non-void-disposer')));
  }
  final List<Object> errors;
  final List<String> events;
  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
  @override
  void onDispose() => events.add('disposed');
}

final class _LateObserver implements StateMachineObserver {
  final calls = <String>[];
  final errors = <Object>[];
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) => calls.add('create');
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) => calls.add('dispose');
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
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
}
