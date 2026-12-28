import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

typedef _PageState = ({int count, _FilterState filter});
typedef _FilterState = ({String query, bool active});

abstract interface class _BaseCap {
  String get tag;
}

final class _LocalCap implements _BaseCap {
  const _LocalCap(this.tag);
  @override
  final String tag;
}

final class _MachineCap {
  const _MachineCap(this.id);
  final int id;
}

final class _OuterEvent {
  const _OuterEvent(this.raw);
  final String raw;
}

final class _FilterEvent {
  const _FilterEvent(this.query);
  final String query;
}

final class _CustomContext<S, E> implements CommandContext<S, E> {
  _CustomContext(this.inner, this.trace);
  final CommandContext<S, E> inner;
  final List<String> trace;

  @override
  E get event => inner.event;
  @override
  S get currentState => inner.currentState;
  @override
  S? get currentStateOrNull => inner.currentStateOrNull;
  @override
  bool get hasState => inner.hasState;
  @override
  CommandEmitter<S> get emit => inner.emit;
  @override
  CancelToken get cancelToken => inner.cancelToken;
  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      inner.reportError(error, stackTrace);
  @override
  T? capability<T extends Object>() => inner.capability<T>();
}

final class _UpdateFilterCommand extends Command<_FilterState, _FilterEvent> {
  _UpdateFilterCommand(this.log, {this.throwOnExecute = false});
  final List<String> log;
  final bool throwOnExecute;
  final seenContexts = <Object>[];

  @override
  _CustomContext<_FilterState, _FilterEvent> bindContext(
    CommandContext<dynamic, dynamic> context,
  ) {
    final bound = super.bindContext(context);
    return _CustomContext<_FilterState, _FilterEvent>(bound, log);
  }

  @override
  void before(_CustomContext<_FilterState, _FilterEvent> context) {
    seenContexts.add(context);
    context.trace.add('before:${context.event.query}');
  }

  @override
  void execute(_CustomContext<_FilterState, _FilterEvent> context) {
    seenContexts.add(context);
    if (throwOnExecute) throw StateError('filter-boom');
    context.update(
      (current) => (query: context.event.query, active: !current.active),
    );
    context.trace.add('execute:${context.currentState.query}');
  }

  @override
  void onError(
    _CustomContext<_FilterState, _FilterEvent> context,
    Object error,
    StackTrace stackTrace,
  ) {
    seenContexts.add(context);
    context.trace.add('onError:$error');
  }

  @override
  void after(_CustomContext<_FilterState, _FilterEvent> context) {
    seenContexts.add(context);
    context.trace.add('after');
  }
}

final class _ScopedStreamCmd extends Command<int, String> {
  _ScopedStreamCmd({
    required this.stream,
    required this.localCancel,
    this.unawaitedBind = false,
  });

  final Stream<int> stream;
  final CancelSource localCancel;
  final bool unawaitedBind;
  late CommandContext<int, String> outerContext;
  late CommandContext<int, String> scopedContext;
  Completer<void> done = Completer<void>();

  @override
  Future<void> execute(CommandContext<int, String> context) async {
    outerContext = context;
    scopedContext = context.withCancel(localCancel.token);
    if (unawaitedBind) {
      unawaited(scopedContext.emit.forEach<int>(stream, onData: (v) => v));
      return;
    }
    await scopedContext.emit.onEach<int>(
      stream,
      onData: (v) => scopedContext.emit(v * 10),
    );
    if (!done.isCompleted) done.complete();
  }
}

final class _CapabilityFocusCmd extends Command<_PageState, int> {
  final seen = <String>[];

  @override
  void execute(CommandContext<_PageState, int> context) {
    const override = _LocalCap('local-tag');
    final withCap = context
        .withEvent('replaced')
        .withCapability<_LocalCap>(override);
    seen.add(withCap.event);
    seen.add(withCap.read((c) => c.capability<_BaseCap>()!.tag));
    seen.add(withCap.read((c) => c.capability<_LocalCap>()!.tag));
    seen.add('${withCap.read((c) => c.capability<_MachineCap>()!.id)}');
    seen.add('${withCap.read((c) => c.capability<Object>())}');

    // Emulate sibling update occurring right before focused emit.
    context.emit((count: 99, filter: context.currentState.filter));

    final focused = withCap.focus<_FilterState>(
      get: (s) => s.filter,
      set: (latestOuter, nextFilter) =>
          (count: latestOuter.count, filter: nextFilter),
    );
    expect(focused.hasState, isTrue);
    expect(focused.currentStateOrNull, (query: 'init', active: false));
    focused.update((f) => (query: 'v${context.event}', active: true));
  }
}

final class _DelayCommand extends Command<int, int> {
  _DelayCommand(this.reasons);

  final List<CancelReason?> reasons;
  var attempts = 0;

  @override
  Future<void> execute(CommandContext<int, int> context) async {
    final attempt = ++attempts;
    await Future<void>.delayed(Duration(milliseconds: context.event));
    reasons.add(context.cancelToken.reason);
    context.emit(attempt * 10);
  }
}

final class _TaskCommand<E, Out> extends Command<int, E> {
  _TaskCommand(this.buildTask, this.onResult, {this.trace});

  final CancelTask<Out> Function(E event) buildTask;
  final void Function(CommandContext<int, E> context, Out output) onResult;
  final List<String>? trace;

  @override
  FutureOr<void> execute(CommandContext<int, E> context) {
    final result = buildTask(context.event).run(context.cancelToken);
    if (result is Future<Out>) {
      return result.then((value) => onResult(context, value));
    }
    onResult(context, result);
  }

  @override
  void after(CommandContext<int, E> context) => trace?.add('after');
}

final class _RecordingObserver implements CommandObserver {
  final starts = <Object?>[];
  final completes = <Object?>[];
  final cancels = <(Object?, CancelReason)>[];
  final errors = <Object>[];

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
  ) => starts.add(event);
  @override
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => completes.add(event);
  @override
  void onCommandError(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stackTrace,
  ) => errors.add(error);
  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) => cancels.add((event, reason));
}

final class _TaskMachine extends CommandStateMachine<int, Object> {
  _TaskMachine({
    required this.stepGate,
    required this.slowGate,
    super.parentCancelToken,
    super.observers,
  }) : super(initialState: 0) {
    // Sync inline CancelTask preserves synchronous fast path.
    on(
      _TaskCommand<int, int>(
        (n) => CancelTask.value(
          n,
        ).map((v) => v * 2).tap((_, _) => trace.add('sync-done')),
        (ctx, v) => ctx.update((s) => s + v),
      ),
    );

    // Multi-step async CancelTask short-circuits on outer cancel.
    on(
      _TaskCommand<String, int>(
        (ev) =>
            CancelTask<String>((token) async {
              trace.add('step1:$ev');
              await stepGate.future;
              return '$ev-next';
            }).andThen((token, value) {
              trace.add('step2:$value');
              return value.length;
            }),
        (ctx, len) => ctx.emit(len),
        trace: trace,
      ),
    );

    // Local timeout with onCancel recovery; outer cancel bypasses recovery.
    on(
      _TaskCommand<double, int>(
        (_) =>
            CancelTask<int>((token) async {
              await slowGate.future;
              return 100;
            }).withTimeout(const Duration(milliseconds: 15)).onCancel((
              _,
              reason,
            ) {
              trace.add('recovered:${reason.runtimeType}');
              return -7;
            }),
        (ctx, v) => ctx.update((s) => s + v),
      ),
    );

    // Unrecovered local timeout surfaces CancelledException.
    on(
      _TaskCommand<bool, bool>(
        (_) => CancelTask<bool>((token) async {
          await Completer<void>().future;
          return true;
        }).withTimeout(const Duration(milliseconds: 15)),
        (ctx, _) {},
      ),
    );
  }

  final Completer<void> stepGate;
  final Completer<void> slowGate;
  final trace = <String>[];
  final unhandledErrors = <Object>[];

  @override
  void onError(Object error, StackTrace stackTrace) =>
      unhandledErrors.add(error);
}

void main() {
  group('V-T-SM-CORE-007 CommandContextAlgebra (Reader & Lens)', () {
    test(
      'withCancel narrows emit/onEach without cancelling outer run',
      () async {
        final stream = StreamController<int>(sync: true);
        final localCancel = CancelSource();
        final cmd = _ScopedStreamCmd(
          stream: stream.stream,
          localCancel: localCancel,
        );
        final machine = _IntStringMachine(cmd)..init();

        final settled = machine.addCompletable('go');
        expect(
          identical(
            cmd.outerContext.withCancel(CancelToken.never),
            cmd.outerContext,
          ),
          isTrue,
        );
        expect(cmd.scopedContext.emit.isDone, isFalse);
        stream.add(2);
        expect(machine.state.value, 20);

        // Local cancel closes stream subscription & scoped emit synchronously
        // while outer command context stays active.
        localCancel.cancel(const ExternalCancelReason('local-stop'));
        expect(cmd.scopedContext.cancelToken.isCancelled, isTrue);
        expect(cmd.scopedContext.emit.isDone, isTrue);
        expect(stream.hasListener, isFalse);
        expect(cmd.outerContext.cancelToken.isCancelled, isFalse);
        expect(cmd.outerContext.emit.isDone, isFalse);
        cmd.scopedContext.emit(999);
        expect(machine.state.value, 20);
        await cmd.done.future;
        await settled;

        // Unawaited scoped binding detaches cleanly when command completes.
        final stream2 = StreamController<int>(sync: true);
        final localCancel2 = CancelSource();
        final cmd2 = _ScopedStreamCmd(
          stream: stream2.stream,
          localCancel: localCancel2,
          unawaitedBind: true,
        );
        final m2 = _IntStringMachine(cmd2)..init();
        await m2.addCompletable('quick');
        expect(stream2.hasListener, isFalse);

        await machine.dispose();
        await m2.dispose();
        await stream.close();
        await stream2.close();
      },
    );

    test(
      'scoped onEach cancels upstream subscription on sync cancel inside listen '
      '(F-04)',
      () async {
        var cancelled = false;
        final controller = StreamController<int>(
          sync: true,
          onCancel: () => cancelled = true,
        );
        controller.onListen = () => controller.add(1);
        final localCancel = CancelSource();
        final done = Completer<void>();
        final cmd = _SyncCancelOnListenCmd(
          controller.stream,
          localCancel,
          done,
        );
        final machine = _IntStringMachine(cmd)..init();

        await machine.addCompletable('go');
        await done.future.timeout(const Duration(seconds: 2));
        expect(localCancel.token.isCancelled, isTrue);
        expect(cancelled, isTrue);
        expect(controller.hasListener, isFalse);

        await machine.dispose();
        await controller.close();
      },
    );

    test(
      'withEvent, withCapability, update, read, and focus lenses work cleanly',
      () async {
        final cmd = _CapabilityFocusCmd();
        final machine =
            _PageMachine(
                initialState: (
                  count: 1,
                  filter: (query: 'init', active: false),
                ),
              )
              ..registerCapability(_MachineCap(7))
              ..on(cmd)
              ..init();

        await machine.addCompletable(5);
        expect(cmd.seen, ['replaced', 'local-tag', 'local-tag', '7', 'null']);
        expect(machine.state.value, (
          count: 99,
          filter: (query: 'v5', active: true),
        ));

        // update and focused emit are both no-ops when unseeded.
        final unseeded = _UnseededMachine()..init();
        await unseeded.addCompletable('check');
        expect(unseeded.updateResult, isFalse);
        expect(unseeded.focusedThrew, isFalse);
        expect(unseeded.state.hasValue, isFalse);

        await machine.dispose();
        await unseeded.dispose();
      },
    );
  });

  group('V-T-SM-CORE-007 CommandAlgebra (Profunctor & Lens lifting)', () {
    test(
      'contramapEvent and focusState preserve bindContext and sibling state',
      () async {
        final log = <String>[];
        final inner = _UpdateFilterCommand(log);
        final lifted = inner
            .contramapEvent<_OuterEvent>((e) => _FilterEvent(e.raw))
            .focusState<_PageState>(
              get: (page) => page.filter,
              set: (page, nextFilter) =>
                  (count: page.count, filter: nextFilter),
            )
            .withPolicy(const EventPolicy.restartable());

        final machine =
            _PageMachine(
                initialState: (
                  count: 10,
                  filter: (query: 'old', active: false),
                ),
              )
              ..on(lifted)
              ..init();

        await machine.addCompletable(const _OuterEvent('new'));
        expect(machine.state.value, (
          count: 10,
          filter: (query: 'new', active: true),
        ));
        expect(log, ['before:new', 'execute:new', 'after']);
        expect(inner.seenContexts.toSet(), hasLength(1));

        final failingInner = _UpdateFilterCommand(log, throwOnExecute: true);
        final failingMachine =
            _PageMachine(
                initialState: (
                  count: 20,
                  filter: (query: 'old', active: false),
                ),
              )
              ..on(
                failingInner.focusState<_PageState>(
                  get: (p) => p.filter,
                  set: (p, f) => (count: p.count, filter: f),
                ),
              )
              ..init();
        await failingMachine.addCompletable(const _FilterEvent('err'));
        expect(log.last, 'after');
        expect(failingInner.seenContexts.toSet(), hasLength(1));

        await machine.dispose();
        await failingMachine.dispose();
      },
    );

    test(
      'withTimeout allocates a fresh lazy deadline token per command run',
      () async {
        final reasons = <CancelReason?>[];
        final cmd = _DelayCommand(
          reasons,
        ).withTimeout(const Duration(milliseconds: 25));
        final errors = <Object>[];
        final machine = _IntMachine(cmd, errors)..init();

        // Run 1 exceeds 25ms -> scoped token times out and drops stale emit.
        await machine.addCompletable(60);
        expect(reasons, [
          const TimedOutCancelReason(Duration(milliseconds: 25)),
        ]);
        expect(errors, isEmpty);
        expect(machine.state.value, 0);

        // Run 2 finishes in 5ms -> fresh timeout succeeds cleanly.
        await machine.addCompletable(5);
        expect(reasons, [
          const TimedOutCancelReason(Duration(milliseconds: 25)),
          null,
        ]);
        expect(errors, isEmpty);
        expect(machine.state.value, 20);

        await machine.dispose();
      },
    );

    test('Option A: command-level withTimeout expiring in async before skips '
        'execute, fires onCommandCancel, and runs after', () async {
      final log = <String>[];
      final observer = _RecordingObserver();
      final errors = <Object>[];
      final cmd = _BeforeTimeoutCommand(
        log,
      ).withTimeout(const Duration(milliseconds: 20));
      final machine = _IntMachine(cmd, errors, observers: [observer])..init();

      await machine.addCompletable(60);
      expect(log, ['before', 'after']);
      expect(observer.cancels, [
        (60, const TimedOutCancelReason(Duration(milliseconds: 20))),
      ]);
      expect(observer.errors, isEmpty);
      expect(observer.completes, isEmpty);
      expect(errors, isEmpty);
      expect(machine.state.value, 0);

      await machine.dispose();
    });

    test('Option A: command-level withTimeout routes CancelledException as '
        'cancel across focusState and contramapEvent', () async {
      final log = <String>[];
      final observer = _RecordingObserver();
      final errors = <Object>[];
      final lifted = _ThrowingCancelCommand(log)
          .withTimeout(const Duration(milliseconds: 20))
          .focusState<_PageState>(
            get: (p) => p.filter,
            set: (p, f) => (count: p.count, filter: f),
          )
          .contramapEvent<_OuterEvent>((e) => e.raw);
      final machine = _OptionAPageMachine(lifted, errors, [observer])..init();

      await machine.addCompletable(const _OuterEvent('go'));
      expect(log, ['execute', 'after']);
      expect(observer.cancels.single.$2, isA<TimedOutCancelReason>());
      expect(observer.errors, isEmpty);
      expect(observer.completes, isEmpty);
      expect(errors, isEmpty);

      await machine.dispose();
    });

    test('Option A: sub-step CancelTask.withTimeout reports unrecovered error '
        'with live outer emit', () async {
      final observer = _RecordingObserver();
      final errors = <Object>[];
      final cmd = _SubStepTimeoutCommand();
      final machine = _IntMachine(cmd, errors, observers: [observer])..init();

      await machine.addCompletable(1);
      expect(observer.cancels, isEmpty);
      expect(observer.errors.single, isA<CancelledException>());
      expect(errors.single, isA<CancelledException>());
      expect(machine.state.value, 42);

      await machine.dispose();
    });
  });

  group('V-T-SM-CORE-007 CancelTask<T> & CancelScope integration', () {
    test('throwIfCancelled throws CancelledException synchronously', () {
      final ctrl = CancelSource();
      ctrl.token.throwIfCancelled();
      ctrl.cancel(const ExternalCancelReason('halt'));
      expect(
        () => ctrl.token.throwIfCancelled(),
        throwsA(
          isA<CancelledException>().having(
            (e) => e.reason,
            'reason',
            const ExternalCancelReason('halt'),
          ),
        ),
      );
    });

    test('synchronous CancelTask preserves inline fast path without hops', () {
      final gate = Completer<void>();
      final machine = _TaskMachine(stepGate: gate, slowGate: gate)..init();
      machine.add(5);
      expect(machine.state.value, 10);
      expect(machine.trace, ['sync-done']);
      machine.dispose();
    });

    test(
      'cooperative cancellation short-circuits steps and skips error hooks',
      () async {
        final parent = CancelSource();
        final observer = _RecordingObserver();
        final stepGate = Completer<void>();
        final slowGate = Completer<void>();
        final machine = _TaskMachine(
          stepGate: stepGate,
          slowGate: slowGate,
          parentCancelToken: parent.token,
          observers: [observer],
        )..init();

        final f1 = machine.addCompletable('hello');
        expect(machine.trace, ['step1:hello']);
        parent.cancel(const ExternalCancelReason('user-abort'));
        stepGate.complete();
        await f1;
        await Future<void>.delayed(Duration.zero);

        expect(machine.trace, ['step1:hello', 'after']);
        expect(observer.cancels, [
          ('hello', const ExternalCancelReason('user-abort')),
        ]);
        expect(observer.errors, isEmpty);
        expect(machine.unhandledErrors, isEmpty);
        await machine.dispose();

        // Outer cancel also bypasses local onCancel recovery when both race.
        final parent2 = CancelSource();
        final gate2 = Completer<void>();
        final slowGate2 = Completer<void>();
        final m2 = _TaskMachine(
          stepGate: gate2,
          slowGate: slowGate2,
          parentCancelToken: parent2.token,
        )..init();
        final f2 = m2.addCompletable(1.0);
        parent2.cancel(const ExternalCancelReason('outer-wins'));
        slowGate2.complete();
        await f2;
        expect(m2.trace, isEmpty);
        expect(m2.state.value, 0);
        await m2.dispose();
      },
    );

    test(
      'onCancel recovers local timeout while unrecovered reports error',
      () async {
        final observer = _RecordingObserver();
        final stepGate = Completer<void>();
        final slowGate = Completer<void>();
        final machine = _TaskMachine(
          stepGate: stepGate,
          slowGate: slowGate,
          observers: [observer],
        )..init();

        // Local timeout caught by onCancel recovers with -7.
        await machine.addCompletable(1.0);
        expect(machine.trace, ['recovered:TimedOutCancelReason']);
        expect(machine.state.value, -7);
        expect(observer.errors, isEmpty);

        // Unrecovered local timeout surfaces CancelledException.
        await machine.addCompletable(true);
        expect(observer.errors.single, isA<CancelledException>());
        expect(machine.unhandledErrors.single, isA<CancelledException>());

        slowGate.complete();
        stepGate.complete();
        await machine.dispose();
      },
    );

    test(
      'CancelTask.zip2/all support sync path, flatMap, and cancel siblings',
      () async {
        // Sync fast path + of + flatMap + zip2.
        final syncMachine = _IntMachine(
          _TaskCommand<int, int>(
            (n) => CancelTask.value('v$n').flatMap(
              (s) => CancelTask.zip2(
                CancelTask.of(() => s.length),
                CancelTask.value(s.codeUnits.first),
              ).map((pair) => pair.$1 + pair.$2),
            ),
            (ctx, total) => ctx.emit(total),
          ),
          [],
        )..init();
        syncMachine.add(42);
        expect(syncMachine.state.value, 3 + 'v'.codeUnitAt(0));
        await syncMachine.dispose();

        // Sibling cancellation on failure with zero unhandled zone errors.
        final siblingCancelled = Completer<CancelReason?>();
        final failingBranch = CancelTask<int>((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          throw StateError('branch-1-failed');
        });
        final slowBranch = CancelTask<int>((token) async {
          final completer = Completer<int>();
          token.addListener(() {
            if (!siblingCancelled.isCompleted) {
              siblingCancelled.complete(token.reason);
            }
            if (!completer.isCompleted) {
              completer.completeError(CancelledException(token.reason!));
            }
          });
          return completer.future;
        });

        final observer = _RecordingObserver();
        final errors = <Object>[];
        final bothMachine = _IntMachine(
          _TaskCommand<int, (int, int)>(
            (_) => CancelTask.zip2(failingBranch, slowBranch),
            (ctx, _) {},
          ),
          errors,
          observers: [observer],
        )..init();

        await bothMachine.addCompletable(1);
        final reason = await siblingCancelled.future;
        expect(reason, isA<ExternalCancelReason>());
        expect(observer.errors.single, isA<StateError>());
        expect(errors.single, isA<StateError>());
        await bothMachine.dispose();
      },
    );
  });
}

final class _IntStringMachine extends CommandStateMachine<int, String> {
  _IntStringMachine(Command<int, String> cmd) : super(initialState: 0) {
    on(cmd);
  }
}

final class _PageMachine extends CommandStateMachine<_PageState, Object> {
  _PageMachine({required super.initialState});
}

final class _UnseededMachine extends CommandStateMachine<int, String> {
  _UnseededMachine() {
    on(_ProbeUnseededCommand(this));
  }
  bool updateResult = true;
  bool focusedThrew = false;
}

final class _ProbeUnseededCommand extends Command<int, String> {
  _ProbeUnseededCommand(this.machine);
  final _UnseededMachine machine;

  @override
  void execute(CommandContext<int, String> context) {
    machine.updateResult = context.update((s) => s + 1);
    final focused = context.focus<int>(get: (s) => s, set: (_, next) => next);
    try {
      focused.emit(5);
    } on StateError {
      machine.focusedThrew = true;
    }
  }
}

final class _IntMachine extends CommandStateMachine<int, int> {
  _IntMachine(Command<int, int> cmd, this.errors, {super.observers})
    : super(initialState: 0) {
    on(cmd);
  }
  final List<Object> errors;

  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

final class _SyncCancelOnListenCmd extends Command<int, String> {
  _SyncCancelOnListenCmd(this.stream, this.localCancel, this.done);
  final Stream<int> stream;
  final CancelSource localCancel;
  final Completer<void> done;

  @override
  Future<void> execute(CommandContext<int, String> context) async {
    await context
        .withCancel(localCancel.token)
        .emit
        .onEach<int>(
          stream,
          onData: (_) => localCancel.cancel(const ExternalCancelReason('sync')),
        );
    if (!done.isCompleted) done.complete();
  }
}

final class _BeforeTimeoutCommand extends Command<int, int> {
  _BeforeTimeoutCommand(this.log);
  final List<String> log;

  @override
  Future<void> before(CommandContext<int, int> context) async {
    log.add('before');
    await Future<void>.delayed(Duration(milliseconds: context.event));
  }

  @override
  void execute(CommandContext<int, int> context) {
    log.add('execute');
    context.emit(99);
  }

  @override
  void onError(
    CommandContext<int, int> context,
    Object error,
    StackTrace stackTrace,
  ) => log.add('onError');

  @override
  void after(CommandContext<int, int> context) => log.add('after');
}

final class _ThrowingCancelCommand extends Command<_FilterState, String> {
  _ThrowingCancelCommand(this.log);
  final List<String> log;

  @override
  Future<void> execute(CommandContext<_FilterState, String> context) async {
    log.add('execute');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    context.cancelToken.throwIfCancelled();
  }

  @override
  void onError(
    CommandContext<_FilterState, String> context,
    Object error,
    StackTrace stackTrace,
  ) => log.add('onError');

  @override
  void after(CommandContext<_FilterState, String> context) => log.add('after');
}

final class _OptionAPageMachine
    extends CommandStateMachine<_PageState, _OuterEvent> {
  _OptionAPageMachine(
    Command<_PageState, _OuterEvent> cmd,
    this.errors,
    List<StateMachineObserver> observers,
  ) : super(
        initialState: (count: 1, filter: (query: 'init', active: false)),
        observers: observers,
      ) {
    on(cmd);
  }
  final List<Object> errors;

  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

final class _SubStepTimeoutCommand extends Command<int, int> {
  @override
  Future<void> execute(CommandContext<int, int> context) async {
    await CancelTask<void>((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }).withTimeout(const Duration(milliseconds: 15)).run(context.cancelToken);
  }

  @override
  void onError(
    CommandContext<int, int> context,
    Object error,
    StackTrace stackTrace,
  ) {
    // Outer emit must remain live when a sub-step times out.
    context.emit(42);
  }
}
