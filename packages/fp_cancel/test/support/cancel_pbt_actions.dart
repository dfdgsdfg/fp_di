import 'dart:async';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Callback invoked when a synchronous or asynchronous atomic action observes
/// an expected non-[TemporalViolation] error.
typedef CancelActionErrorHandler<H> =
    void Function(H host, Object error, StackTrace stack);

/// Reusable one-operation [PbtAction] builders covering every public stateful
/// and lifecycle API of `fp_cancel` under [TemporalGenerator]:
///
/// - [CancelSource] / [CancelController]: [createSource], [cancel], [dispose]
/// - [CancelToken] algebra & factories: [composeAny], [composeAll],
///   [createTimeout], [createFromFuture], [completeFutureTrigger],
///   [pollStatus], [addListener], [detachListener], [awaitWhenCancelled]
/// - [CancelTokenBase]: [completeCustomToken], [pollCustomToken]
/// - [CancelScope]: [enterScope], [enterChildScope], [enterWithController],
///   [enterWithTimeout], [cancelScope], [runScopeTask], [exitScope]
/// - [CancelTask]: [startTaskRun], [startTaskWithCancel],
///   [startTaskWithScopedCancel], [startTaskWithTimeout], [startTaskOnCancel],
///   [startTaskZip2], [startTaskAll], [settlePendingTask]
/// - Event-loop / timer interleaving: [yieldTurn]
abstract final class CancelPbtActions {
  // ---------------------------------------------------------------------------
  // CancelSource / CancelController
  // ---------------------------------------------------------------------------

  /// Builds an atomic action that constructs a [CancelSource] (optionally
  /// linked to a parent [CancelToken]).
  static PbtAction<H> createSource<H, I>({
    String name = 'createSource',
    int weight = 1,
    required Gen<I> input,
    required CancelToken? Function(H host, I value) parentOf,
    CancelErrorHandler? Function(H host, I value)? onListenerErrorOf,
    required void Function(H host, I value, CancelSource source) onCreated,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final source = CancelSource(
        parent: parentOf(host, value),
        onListenerError: onListenerErrorOf?.call(host, value),
      );
      onCreated(host, value, source);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `cancel([reason])` once on a
  /// [CancelController].
  static PbtAction<H> cancel<H, I>({
    String name = 'cancel',
    int weight = 1,
    required Gen<I> input,
    required CancelController? Function(H host, I value) controllerOf,
    CancelReason? Function(H host, I value)? reasonOf,
    bool Function(H host)? guard,
    String? Function(H host, I value)? classifyOf,
    void Function(H host, I value, CancelController controller)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final controller = controllerOf(host, value);
      if (controller == null) return;
      final label = classifyOf?.call(host, value);
      if (label != null) ctx.classify(label);
      controller.cancel(reasonOf?.call(host, value));
      onAfter?.call(host, value, controller);
    },
  );

  /// Builds an atomic action calling `dispose()` once on a [CancelController].
  static PbtAction<H> dispose<H, I>({
    String name = 'dispose',
    int weight = 1,
    required Gen<I> input,
    required CancelController? Function(H host, I value) controllerOf,
    bool Function(H host)? guard,
    String? Function(H host, I value)? classifyOf,
    void Function(H host, I value, CancelController controller)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final controller = controllerOf(host, value);
      if (controller == null) return;
      final label = classifyOf?.call(host, value);
      if (label != null) ctx.classify(label);
      controller.dispose();
      onAfter?.call(host, value, controller);
    },
  );

  // ---------------------------------------------------------------------------
  // CancelToken algebra & factories
  // ---------------------------------------------------------------------------

  /// Builds an atomic action composing a join token via [CancelToken.any] or
  /// the `|` operator.
  static PbtAction<H> composeAny<H, I>({
    String name = 'composeAny',
    int weight = 1,
    required Gen<I> input,
    required List<CancelToken> Function(H host, I value) tokensOf,
    bool Function(H host, I value)? useOperator,
    CancelErrorHandler? Function(H host, I value)? onListenerErrorOf,
    required void Function(
      H host,
      I value,
      List<CancelToken> inputs,
      CancelToken token,
    )
    onCreated,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final inputs = tokensOf(host, value);
      if (classification != null) ctx.classify(classification);
      final errorHandler = onListenerErrorOf?.call(host, value);
      final token =
          (useOperator?.call(host, value) ?? false) &&
              inputs.length == 2 &&
              errorHandler == null
          ? (inputs[0] | inputs[1])
          : CancelToken.any(inputs, onListenerError: errorHandler);
      onCreated(host, value, inputs, token);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action composing a meet token via [CancelToken.all] or
  /// the `&` operator.
  static PbtAction<H> composeAll<H, I>({
    String name = 'composeAll',
    int weight = 1,
    required Gen<I> input,
    required List<CancelToken> Function(H host, I value) tokensOf,
    bool Function(H host, I value)? useOperator,
    CancelErrorHandler? Function(H host, I value)? onListenerErrorOf,
    required void Function(
      H host,
      I value,
      List<CancelToken> inputs,
      CancelToken token,
    )
    onCreated,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final inputs = tokensOf(host, value);
      if (classification != null) ctx.classify(classification);
      final errorHandler = onListenerErrorOf?.call(host, value);
      final token =
          (useOperator?.call(host, value) ?? false) &&
              inputs.length == 2 &&
              errorHandler == null
          ? (inputs[0] & inputs[1])
          : CancelToken.all(inputs, onListenerError: errorHandler);
      onCreated(host, value, inputs, token);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action constructing a [CancelToken.timeout].
  static PbtAction<H> createTimeout<H, I>({
    String name = 'createTimeout',
    int weight = 1,
    required Gen<I> input,
    required Duration Function(H host, I value) durationOf,
    CancelErrorHandler? Function(H host, I value)? onListenerErrorOf,
    required void Function(
      H host,
      I value,
      Duration duration,
      CancelToken token,
    )
    onCreated,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final duration = durationOf(host, value);
      final token = CancelToken.timeout(
        duration,
        onListenerError: onListenerErrorOf?.call(host, value),
      );
      onCreated(host, value, duration, token);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action constructing a [CancelToken.fromFuture] paired
  /// with a fresh [Completer<void>].
  static PbtAction<H> createFromFuture<H, I>({
    String name = 'createFromFuture',
    int weight = 1,
    required Gen<I> input,
    CancelReason? Function(H host, I value)? reasonOf,
    CancelErrorHandler? Function(H host, I value)? onListenerErrorOf,
    required void Function(
      H host,
      I value,
      Completer<void> trigger,
      CancelToken token,
    )
    onCreated,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final trigger = Completer<void>();
      final token = CancelToken.fromFuture(
        trigger.future,
        reason: reasonOf?.call(host, value),
        onListenerError: onListenerErrorOf?.call(host, value),
      );
      onCreated(host, value, trigger, token);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action settling a pending `fromFuture` [Completer<void>]
  /// either normally or with an error.
  static PbtAction<H> completeFutureTrigger<H, I>({
    String name = 'completeFutureTrigger',
    int weight = 1,
    required Gen<I> input,
    required Completer<void>? Function(H host, I value) triggerOf,
    bool Function(H host, I value)? failWithError,
    Object Function(H host, I value)? errorOf,
    bool Function(H host)? guard,
    String? Function(H host, I value)? classifyOf,
    void Function(H host, I value, bool failed)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) async {
      final trigger = triggerOf(host, value);
      if (trigger == null || trigger.isCompleted) return;
      final shouldFail = failWithError?.call(host, value) ?? false;
      final label = classifyOf?.call(host, value);
      if (label != null) ctx.classify(label);
      if (shouldFail) {
        trigger.completeError(
          errorOf?.call(host, value) ?? StateError('future-trigger-error'),
        );
      } else {
        trigger.complete();
      }
      await Future<void>.delayed(Duration.zero);
      onAfter?.call(host, value, shouldFail);
    },
  );

  // ---------------------------------------------------------------------------
  // CancelToken observation & subscription
  // ---------------------------------------------------------------------------

  /// Builds an atomic action polling `isCancelled`, `reason`, and
  /// `throwIfCancelled()` on a [CancelToken].
  static PbtAction<H> pollStatus<H, I>({
    String name = 'pollStatus',
    int weight = 1,
    required Gen<I> input,
    required CancelToken? Function(H host, I value) tokenOf,
    bool Function(H host)? guard,
    String? classification,
    required void Function(
      H host,
      I value,
      CancelToken token,
      bool isCancelled,
      CancelReason? reason,
      CancelledException? thrown,
    )
    onPolled,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final token = tokenOf(host, value);
      if (token == null) return;
      if (classification != null) ctx.classify(classification);
      final cancelled = token.isCancelled;
      final reason = token.reason;
      CancelledException? thrown;
      try {
        token.throwIfCancelled();
      } on CancelledException catch (e) {
        thrown = e;
      }
      onPolled(host, value, token, cancelled, reason, thrown);
    },
  );

  /// Builds an atomic action calling `addListener(callback)` once on a
  /// [CancelToken].
  static PbtAction<H> addListener<H, I>({
    String name = 'addListener',
    int weight = 1,
    required Gen<I> input,
    required CancelToken? Function(H host, I value) tokenOf,
    required CancelListener Function(H host, I value, CancelToken token)
    callbackOf,
    required void Function(
      H host,
      I value,
      CancelToken token,
      CancelListener detach,
    )
    onAttached,
    bool Function(H host)? guard,
    String? Function(H host, I value)? classifyOf,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final token = tokenOf(host, value);
      if (token == null) return;
      final label = classifyOf?.call(host, value);
      if (label != null) ctx.classify(label);
      final callback = callbackOf(host, value, token);
      final detach = token.addListener(callback);
      onAttached(host, value, token, detach);
    },
  );

  /// Builds an atomic action invoking a previously obtained [CancelListener]
  /// detach handle.
  static PbtAction<H> detachListener<H, I>({
    String name = 'detachListener',
    int weight = 1,
    required Gen<I> input,
    required CancelListener? Function(H host, I value) detachOf,
    bool Function(H host)? guard,
    String? Function(H host, I value)? classifyOf,
    void Function(H host, I value)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final detach = detachOf(host, value);
      if (detach == null) return;
      final label = classifyOf?.call(host, value);
      if (label != null) ctx.classify(label);
      detach();
      onAfter?.call(host, value);
    },
  );

  /// Builds an atomic action subscribing a `whenCancelled` waiter on a
  /// [CancelToken].
  static PbtAction<H> awaitWhenCancelled<H, I>({
    String name = 'awaitWhenCancelled',
    int weight = 1,
    required Gen<I> input,
    required CancelToken? Function(H host, I value) tokenOf,
    required void Function(
      H host,
      I value,
      CancelToken token,
      Future<CancelReason> future,
    )
    onSubscribed,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final token = tokenOf(host, value);
      if (token == null) return;
      if (classification != null) ctx.classify(classification);
      final future = token.whenCancelled;
      onSubscribed(host, value, token, future);
    },
  );

  // ---------------------------------------------------------------------------
  // CancelTokenBase
  // ---------------------------------------------------------------------------

  /// Builds an atomic action calling `completeCancel(reason)` on a custom
  /// [CancelTokenBase] subclass.
  static PbtAction<H> completeCustomToken<H, I>({
    String name = 'completeCustomToken',
    int weight = 1,
    required Gen<I> input,
    required CancelTokenBase? Function(H host, I value) tokenOf,
    required CancelReason Function(H host, I value) reasonOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, I value, CancelTokenBase token)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final token = tokenOf(host, value);
      if (token == null) return;
      if (classification != null) ctx.classify(classification);
      token.completeCancel(reasonOf(host, value));
      onAfter?.call(host, value, token);
    },
  );

  /// Builds an atomic action polling observer flags and cancellation status on
  /// a [CancelTokenBase].
  static PbtAction<H> pollCustomToken<H>({
    String name = 'pollCustomToken',
    int weight = 1,
    required CancelTokenBase? Function(H host) tokenOf,
    bool Function(H host)? guard,
    String? classification,
    required void Function(
      H host,
      CancelTokenBase token, {
      required bool isCancelled,
      required CancelReason? reason,
      required bool hasListeners,
      required bool hasWaiters,
      required bool hasObservers,
    })
    onPolled,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      final token = tokenOf(host);
      if (token == null) return;
      if (classification != null) ctx.classify(classification);
      onPolled(
        host,
        token,
        isCancelled: token.isCancelled,
        reason: token.reason,
        hasListeners: token.hasListeners,
        hasWaiters: token.hasWaiters,
        hasObservers: token.hasObservers,
      );
    },
  );

  // ---------------------------------------------------------------------------
  // CancelScope
  // ---------------------------------------------------------------------------

  /// Builds an atomic action entering an async [CancelScope.run].
  static PbtAction<H> enterScope<H, I>({
    String name = 'enterScope',
    int weight = 1,
    required Gen<I> input,
    CancelToken? Function(H host, I value)? parentOf,
    Duration? Function(H host, I value)? timeoutOf,
    CancelReason? Function(H host, I value)? exitReasonOf,
    CancelErrorHandler? Function(H host, I value)? onListenerErrorOf,
    required Future<void> Function(H host, I value, CancelScope scope) body,
    required void Function(H host, I value, Future<void> completion) onStarted,
    bool Function(H host)? guard,
    String? Function(H host, I value)? classifyOf,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final label = classifyOf?.call(host, value);
      if (label != null) ctx.classify(label);
      final future = Future<void>.sync(
        () => CancelScope.run<void>(
          (scope) => body(host, value, scope),
          parent: parentOf?.call(host, value),
          timeout: timeoutOf?.call(host, value),
          exitReason: exitReasonOf?.call(host, value),
          onListenerError: onListenerErrorOf?.call(host, value),
        ),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action entering a nested [CancelScope.child].
  static PbtAction<H> enterChildScope<H, I>({
    String name = 'enterChildScope',
    int weight = 1,
    required Gen<I> input,
    required CancelScope? Function(H host, I value) parentScopeOf,
    Duration? Function(H host, I value)? timeoutOf,
    CancelReason? Function(H host, I value)? exitReasonOf,
    CancelErrorHandler? Function(H host, I value)? onListenerErrorOf,
    required Future<void> Function(H host, I value, CancelScope childScope)
    body,
    required void Function(H host, I value, Future<void> completion) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final parentScope = parentScopeOf(host, value);
      if (parentScope == null) return;
      if (classification != null) ctx.classify(classification);
      final future = Future<void>.sync(
        () => parentScope.child<void>(
          (childScope) => body(host, value, childScope),
          timeout: timeoutOf?.call(host, value),
          exitReason: exitReasonOf?.call(host, value),
          onListenerError: onListenerErrorOf?.call(host, value),
        ),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action entering [CancelScope.withController].
  static PbtAction<H> enterWithController<H, I>({
    String name = 'enterWithController',
    int weight = 1,
    required Gen<I> input,
    required CancelController Function(H host, I value) controllerOf,
    CancelReason? Function(H host, I value)? exitReasonOf,
    required Future<void> Function(H host, I value, CancelScope scope) body,
    required void Function(H host, I value, Future<void> completion) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final controller = controllerOf(host, value);
      final future = Future<void>.sync(
        () => CancelScope.withController<void>(
          controller,
          (scope) => body(host, value, scope),
          exitReason: exitReasonOf?.call(host, value),
        ),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action entering [CancelScope.withTimeout].
  static PbtAction<H> enterWithTimeout<H, I>({
    String name = 'enterWithTimeout',
    int weight = 1,
    required Gen<I> input,
    required Duration Function(H host, I value) durationOf,
    CancelToken? Function(H host, I value)? parentOf,
    CancelErrorHandler? Function(H host, I value)? onListenerErrorOf,
    required Future<void> Function(H host, I value, CancelToken token) body,
    required void Function(H host, I value, Future<void> completion) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final future = Future<void>.sync(
        () => CancelScope.withTimeout<void>(
          durationOf(host, value),
          (token) => body(host, value, token),
          parent: parentOf?.call(host, value),
          onListenerError: onListenerErrorOf?.call(host, value),
        ),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action calling `scope.cancel([reason])` on an active
  /// [CancelScope].
  static PbtAction<H> cancelScope<H, I>({
    String name = 'cancelScope',
    int weight = 1,
    required Gen<I> input,
    required CancelScope? Function(H host, I value) scopeOf,
    CancelReason? Function(H host, I value)? reasonOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, I value, CancelScope scope)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final scope = scopeOf(host, value);
      if (scope == null) return;
      if (classification != null) ctx.classify(classification);
      scope.cancel(reasonOf?.call(host, value));
      onAfter?.call(host, value, scope);
    },
  );

  /// Builds an atomic action executing `scope.runTask(task)` on an active
  /// [CancelScope].
  static PbtAction<H> runScopeTask<H, I, R>({
    String name = 'runScopeTask',
    int weight = 1,
    required Gen<I> input,
    required CancelScope? Function(H host, I value) scopeOf,
    required CancelTask<R> Function(H host, I value) taskOf,
    required void Function(H host, I value, Future<R> result) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      final scope = scopeOf(host, value);
      if (scope == null) return;
      if (classification != null) ctx.classify(classification);
      final task = taskOf(host, value);
      final future = Future<R>.sync(() => scope.runTask<R>(task));
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action settling an active scope's body [Completer<void>]
  /// (normal return or thrown error) so `CancelScope` closes cleanly.
  static PbtAction<H> exitScope<H, I>({
    String name = 'exitScope',
    int weight = 1,
    required Gen<I> input,
    required Completer<void>? Function(H host, I value) bodyCompleterOf,
    bool Function(H host, I value)? throwOnExit,
    Object Function(H host, I value)? errorOf,
    bool Function(H host)? guard,
    String? Function(H host, I value)? classifyOf,
    FutureOr<void> Function(H host, I value, bool threw)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) async {
      final completer = bodyCompleterOf(host, value);
      if (completer == null || completer.isCompleted) return;
      final shouldThrow = throwOnExit?.call(host, value) ?? false;
      final label = classifyOf?.call(host, value);
      if (label != null) ctx.classify(label);
      if (shouldThrow) {
        completer.completeError(
          errorOf?.call(host, value) ?? StateError('scope-body-error'),
        );
      } else {
        completer.complete();
      }
      await Future<void>.delayed(Duration.zero);
      await onAfter?.call(host, value, shouldThrow);
    },
  );

  // ---------------------------------------------------------------------------
  // CancelTask<T>
  // ---------------------------------------------------------------------------

  /// Builds an atomic action starting `task.run(token)`.
  static PbtAction<H> startTaskRun<H, I, R>({
    String name = 'startTaskRun',
    int weight = 1,
    required Gen<I> input,
    required CancelTask<R> Function(H host, I value) taskOf,
    CancelToken? Function(H host, I value)? tokenOf,
    required void Function(H host, I value, Future<R> result) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final task = taskOf(host, value);
      final token = tokenOf?.call(host, value);
      final future = Future<R>.sync(() => task.run(token));
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action starting `task.withCancel(extra).run(outer)`.
  static PbtAction<H> startTaskWithCancel<H, I, R>({
    String name = 'startTaskWithCancel',
    int weight = 1,
    required Gen<I> input,
    required CancelTask<R> Function(H host, I value) taskOf,
    required CancelToken Function(H host, I value) extraTokenOf,
    CancelToken? Function(H host, I value)? outerTokenOf,
    required void Function(H host, I value, Future<R> result) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final task = taskOf(host, value).withCancel(extraTokenOf(host, value));
      final future = Future<R>.sync(
        () => task.run(outerTokenOf?.call(host, value)),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action starting
  /// `task.withScopedCancel(buildToken).run(outer)`.
  static PbtAction<H> startTaskWithScopedCancel<H, I, R>({
    String name = 'startTaskWithScopedCancel',
    int weight = 1,
    required Gen<I> input,
    required CancelTask<R> Function(H host, I value) taskOf,
    required CancelToken Function(CancelToken parent) Function(H host, I value)
    buildTokenOf,
    CancelToken? Function(H host, I value)? outerTokenOf,
    required void Function(H host, I value, Future<R> result) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final task = taskOf(
        host,
        value,
      ).withScopedCancel(buildTokenOf(host, value));
      final future = Future<R>.sync(
        () => task.run(outerTokenOf?.call(host, value)),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action starting `task.withTimeout(duration).run(outer)`.
  static PbtAction<H> startTaskWithTimeout<H, I, R>({
    String name = 'startTaskWithTimeout',
    int weight = 1,
    required Gen<I> input,
    required CancelTask<R> Function(H host, I value) taskOf,
    required Duration Function(H host, I value) durationOf,
    CancelToken? Function(H host, I value)? outerTokenOf,
    required void Function(H host, I value, Future<R> result) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final task = taskOf(host, value).withTimeout(durationOf(host, value));
      final future = Future<R>.sync(
        () => task.run(outerTokenOf?.call(host, value)),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action starting `task.onCancel(recover).run(outer)`.
  static PbtAction<H> startTaskOnCancel<H, I, R>({
    String name = 'startTaskOnCancel',
    int weight = 1,
    required Gen<I> input,
    required CancelTask<R> Function(H host, I value) taskOf,
    required FutureOr<R> Function(CancelToken token, CancelReason reason)
    Function(H host, I value)
    recoverOf,
    CancelToken? Function(H host, I value)? outerTokenOf,
    required void Function(H host, I value, Future<R> result) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final task = taskOf(host, value).onCancel(recoverOf(host, value));
      final future = Future<R>.sync(
        () => task.run(outerTokenOf?.call(host, value)),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action starting
  /// `CancelTask.zip2(first, second, cancelSiblingOnError: ...).run(token)`.
  static PbtAction<H> startTaskZip2<H, I, A, B>({
    String name = 'startTaskZip2',
    int weight = 1,
    required Gen<I> input,
    required (CancelTask<A>, CancelTask<B>) Function(H host, I value) tasksOf,
    bool Function(H host, I value)? cancelSiblingOnErrorOf,
    CancelToken? Function(H host, I value)? tokenOf,
    required void Function(H host, I value, Future<(A, B)> result) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final (first, second) = tasksOf(host, value);
      final task = CancelTask.zip2<A, B>(
        first,
        second,
        cancelSiblingOnError: cancelSiblingOnErrorOf?.call(host, value) ?? true,
      );
      final future = Future<(A, B)>.sync(
        () => task.run(tokenOf?.call(host, value)),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action starting
  /// `CancelTask.all(tasks, cancelSiblingOnError: ...).run(token)`.
  static PbtAction<H> startTaskAll<H, I, R>({
    String name = 'startTaskAll',
    int weight = 1,
    required Gen<I> input,
    required List<CancelTask<R>> Function(H host, I value) tasksOf,
    bool Function(H host, I value)? cancelSiblingOnErrorOf,
    CancelToken? Function(H host, I value)? tokenOf,
    required void Function(H host, I value, Future<List<R>> result) onStarted,
    bool Function(H host)? guard,
    String? classification,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) {
      if (classification != null) ctx.classify(classification);
      final task = CancelTask.all<R>(
        tasksOf(host, value),
        cancelSiblingOnError: cancelSiblingOnErrorOf?.call(host, value) ?? true,
      );
      final future = Future<List<R>>.sync(
        () => task.run(tokenOf?.call(host, value)),
      );
      onStarted(host, value, future);
    },
  );

  /// Builds an atomic action settling an in-flight task step [Completer]
  /// (either with a value or with an error).
  static PbtAction<H> settlePendingTask<H, I, R>({
    String name = 'settlePendingTask',
    int weight = 1,
    required Gen<I> input,
    required Completer<R>? Function(H host, I value) completerOf,
    required R Function(H host, I value) resultOf,
    bool Function(H host, I value)? failWithError,
    Object Function(H host, I value)? errorOf,
    bool Function(H host)? guard,
    String? Function(H host, I value)? classifyOf,
    FutureOr<void> Function(H host, I value, bool failed)? onAfter,
  }) => PbtAction.withInput<H, I>(
    name: name,
    weight: weight,
    input: input,
    guard: guard,
    run: (host, value, ctx) async {
      final completer = completerOf(host, value);
      if (completer == null || completer.isCompleted) return;
      final shouldFail = failWithError?.call(host, value) ?? false;
      final label = classifyOf?.call(host, value);
      if (label != null) ctx.classify(label);
      if (shouldFail) {
        completer.completeError(
          errorOf?.call(host, value) ?? StateError('task-step-error'),
        );
      } else {
        completer.complete(resultOf(host, value));
      }
      await Future<void>.delayed(Duration.zero);
      await onAfter?.call(host, value, shouldFail);
    },
  );

  // ---------------------------------------------------------------------------
  // Event-loop / Timer turn
  // ---------------------------------------------------------------------------

  /// Builds an atomic action advancing the event loop / timer queue by [delay].
  static PbtAction<H> yieldTurn<H>({
    String name = 'yieldTurn',
    int weight = 1,
    Duration delay = Duration.zero,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      await Future<void>.delayed(delay);
      onAfter?.call(host);
    },
  );
}
