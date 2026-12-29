import 'dart:async';

import 'package:fp_di/contract.dart';
import 'package:temporal_prop/temporal_prop.dart';

Future<void> _yieldTurn<H>(
  H host,
  FutureOr<void> Function(H host)? flush,
) async {
  if (flush != null) {
    await flush(host);
    return;
  }
  await Future<void>.delayed(Duration.zero);
}

Future<void> _guardVoidFuture<H>(
  H host,
  Future<Object?> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) => future.then<void>(
  (_) {},
  onError: (Object error, StackTrace stack) {
    if (error is TemporalViolation) {
      Error.throwWithStackTrace(error, stack);
    }
    onError?.call(host, error, stack);
  },
);

void _handleAsyncFailure<H>(
  H host,
  Future<Object?> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  unawaited(_guardVoidFuture<H>(host, future, onError));
}

Future<void> _observeFuture<H>(
  H host,
  Future<Object?> future, {
  required bool awaitCompletion,
  void Function(H host, Future<void> pending)? onPending,
  void Function(H host, Object error, StackTrace stack)? onError,
  void Function(H host)? onAfter,
}) async {
  if (awaitCompletion) {
    try {
      await future;
    } on Object catch (error, stack) {
      if (error is TemporalViolation || onError == null) rethrow;
      onError(host, error, stack);
    }
    onAfter?.call(host);
    return;
  }
  if (onPending != null) {
    onPending(host, _guardVoidFuture<H>(host, future, onError));
  } else {
    _handleAsyncFailure<H>(host, future, onError);
  }
  onAfter?.call(host);
}

/// Reusable one-operation [PbtAction] builders for [Scope], [ComponentNode],
/// [DisposeHold], and [Lazy] harnesses under [TemporalGenerator].
///
/// {@category Observation}
abstract final class ScopePbtActions {
  /// Builds an atomic action calling `initialize()` once on a [Scope].
  static PbtAction<H> initialize<H>({
    String name = 'initialize',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    bool allowInvalid = false,
    bool awaitCompletion = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowInvalid &&
          (scope.isInitialized ||
              scope.isDisposed ||
              scope.state.phase != ScopePhase.declared)) {
        return false;
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      try {
        await _observeFuture<H>(
          host,
          scope.initialize(),
          awaitCompletion: awaitCompletion,
          onPending: onPending,
          onError: onError,
          onAfter: onAfter,
        );
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
      }
    },
  );

  /// Builds an atomic action creating a child [Scope] from a parent [Scope].
  static PbtAction<H> createChild<H>({
    String name = 'create_child',
    int weight = 1,
    required Scope? Function(H host) parentOf,
    Module? Function(H host, PbtContext ctx)? moduleOf,
    bool allowInvalid = false,
    bool Function(H host)? guard,
    void Function(H host, Scope child)? onCreated,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final parent = parentOf(host);
      if (parent == null) return false;
      if (!allowInvalid && parent.isDisposed) return false;
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final parent = parentOf(host)!;
      try {
        final child = parent.child(module: moduleOf?.call(host, ctx));
        onCreated?.call(host, child);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `dispose()` on a target [Scope].
  static PbtAction<H> dispose<H>({
    String name = 'dispose',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    bool ignoreHolds = false,
    bool allowRepeat = false,
    bool awaitCompletion = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowRepeat) {
        final phase = scope.state.phase;
        if (phase == ScopePhase.disposed) return false;
        if (!ignoreHolds && phase == ScopePhase.disposing) return false;
        if (!ignoreHolds && scope.isDisposed) return false;
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      try {
        await _observeFuture<H>(
          host,
          scope.dispose(ignoreHolds: ignoreHolds),
          awaitCompletion: awaitCompletion,
          onPending: onPending,
          onError: onError,
          onAfter: onAfter,
        );
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
      }
    },
  );

  /// Builds an atomic action calling `dispose(ignoreHolds: true)` on a [Scope].
  static PbtAction<H> disposeIgnoreHolds<H>({
    String name = 'dispose_ignore_holds',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    bool allowRepeat = false,
    bool awaitCompletion = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => dispose<H>(
    name: name,
    weight: weight,
    scopeOf: scopeOf,
    ignoreHolds: true,
    allowRepeat: allowRepeat,
    awaitCompletion: awaitCompletion,
    guard: guard,
    onPending: onPending,
    onError: onError,
    classification: classification,
    onAfter: onAfter,
  );

  /// Builds an atomic action calling `dispose()` on a single [ComponentNode].
  static PbtAction<H> disposeNode<H, T>({
    String name = 'dispose_node',
    int weight = 1,
    required ComponentNode<T>? Function(H host) nodeOf,
    bool allowRepeat = false,
    bool awaitCompletion = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final node = nodeOf(host);
      if (node == null) return false;
      if (!allowRepeat && node.state.phase == NodePhase.disposed) return false;
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final node = nodeOf(host)!;
      try {
        await _observeFuture<H>(
          host,
          node.dispose(),
          awaitCompletion: awaitCompletion,
          onPending: onPending,
          onError: onError,
          onAfter: onAfter,
        );
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
      }
    },
  );

  /// Builds an atomic action calling `disposeHold()` on a [Scope].
  static PbtAction<H> openHold<H>({
    String name = 'open_hold',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    String? Function(H host, PbtContext ctx)? labelOf,
    bool allowAfterRequest = false,
    bool Function(H host)? guard,
    void Function(H host, DisposeHold hold)? onCreated,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowAfterRequest && scope.isDisposed) return false;
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      try {
        final hold = scope.disposeHold(debugLabel: labelOf?.call(host, ctx));
        onCreated?.call(host, hold);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `close()` on an open [DisposeHold].
  ///
  /// [holdOf] is invoked in both the action guard and `run`, so it MUST be
  /// side-effect free; remove the closed hold in [onAfter].
  static PbtAction<H> closeHold<H>({
    String name = 'close_hold',
    int weight = 1,
    required DisposeHold? Function(H host) holdOf,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => holdOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      try {
        holdOf(host)!.close();
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action triggering `force()` on a [Lazy] resource.
  static PbtAction<H> forceLazy<H, A>({
    String name = 'force_lazy',
    int weight = 1,
    required Lazy<A>? Function(H host) lazyOf,
    bool awaitCompletion = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, A value)? onValue,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => lazyOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final lazy = lazyOf(host)!;
      if (awaitCompletion) {
        try {
          final value = await lazy.force();
          onValue?.call(host, value);
        } on Object catch (error, stack) {
          if (error is TemporalViolation || onError == null) rethrow;
          onError(host, error, stack);
          return;
        }
        onAfter?.call(host);
        return;
      }
      try {
        final future = lazy.force().then<void>((value) {
          onValue?.call(host, value);
        });
        await _observeFuture<H>(
          host,
          future,
          awaitCompletion: false,
          onPending: onPending,
          onError: onError,
          onAfter: onAfter,
        );
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
      }
    },
  );

  /// Builds a non-mutating action reading `get()` or `maybeGet()` on [Scope].
  static PbtAction<H> lookup<H, T>({
    String name = 'lookup',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    TypedIdentityKey<T>? key,
    bool optional = false,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, T? value)? onValue,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowDisposed) {
        final phase = scope.state.phase;
        if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
          return false;
        }
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      try {
        final value = optional
            ? scope.maybeGet<T>(key: key)
            : scope.get<T>(key: key);
        onValue?.call(host, value);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action awaiting `getWhenAvailable()` on a [Scope].
  static PbtAction<H> getWhenAvailable<H, T>({
    String name = 'get_when_available',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    TypedIdentityKey<T>? key,
    bool allowDisposed = false,
    bool awaitCompletion = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, T value)? onValue,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowDisposed) {
        final phase = scope.state.phase;
        if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
          return false;
        }
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      if (awaitCompletion) {
        try {
          final value = await scope.getWhenAvailable<T>(key: key);
          onValue?.call(host, value);
        } on Object catch (error, stack) {
          if (error is TemporalViolation || onError == null) rethrow;
          onError(host, error, stack);
          return;
        }
        onAfter?.call(host);
        return;
      }
      try {
        final future = scope.getWhenAvailable<T>(key: key).then<void>((value) {
          onValue?.call(host, value);
        });
        await _observeFuture<H>(
          host,
          future,
          awaitCompletion: false,
          onPending: onPending,
          onError: onError,
          onAfter: onAfter,
        );
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
      }
    },
  );

  /// Builds an atomic action awaiting `whenActive` on a [ComponentNode].
  static PbtAction<H> awaitNodeActive<H, T>({
    String name = 'await_node_active',
    int weight = 1,
    required ComponentNode<T>? Function(H host) nodeOf,
    bool allowDisposed = false,
    bool awaitCompletion = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, T value)? onValue,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = nodeOf(host);
      if (target == null) return false;
      if (!allowDisposed && target.state.phase == NodePhase.disposed) {
        return false;
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final target = nodeOf(host)!;
      if (awaitCompletion) {
        try {
          final value = await target.whenActive;
          onValue?.call(host, value);
        } on Object catch (error, stack) {
          if (error is TemporalViolation || onError == null) rethrow;
          onError(host, error, stack);
          return;
        }
        onAfter?.call(host);
        return;
      }
      try {
        final future = target.whenActive.then<void>((value) {
          onValue?.call(host, value);
        });
        await _observeFuture<H>(
          host,
          future,
          awaitCompletion: false,
          onPending: onPending,
          onError: onError,
          onAfter: onAfter,
        );
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
      }
    },
  );

  /// Builds a non-mutating action calling `findNode()` on a [Scope].
  static PbtAction<H> findNode<H, T>({
    String name = 'find_node',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    TypedIdentityKey<T>? key,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, ComponentNode<T>? node)? onNode,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowDisposed) {
        final phase = scope.state.phase;
        if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
          return false;
        }
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      try {
        final found = scope.findNode<T>(key: key);
        onNode?.call(host, found);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds a non-mutating action calling `node()` on a [Scope].
  static PbtAction<H> node<H, T>({
    String name = 'node',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    required TypedIdentityKey<T> key,
    bool allowUninitialized = false,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, ComponentNode<T> node)? onNode,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowUninitialized && !scope.isInitialized) return false;
      if (!allowDisposed) {
        final phase = scope.state.phase;
        if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
          return false;
        }
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      try {
        final member = scope.node<T>(key: key);
        onNode?.call(host, member);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds a non-mutating action reading `value` from a [ComponentNode].
  static PbtAction<H> readNodeValue<H, T>({
    String name = 'read_node_value',
    int weight = 1,
    required ComponentNode<T>? Function(H host) nodeOf,
    bool allowInactive = false,
    bool Function(H host)? guard,
    void Function(H host, T value)? onValue,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = nodeOf(host);
      if (target == null) return false;
      if (!allowInactive && !target.isActive) return false;
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final target = nodeOf(host)!;
      try {
        final value = target.value;
        onValue?.call(host, value);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds a non-mutating diagnostic action calling `describe()` on [Scope].
  static PbtAction<H> describe<H>({
    String name = 'describe',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, String description)? onDescription,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowDisposed) {
        final phase = scope.state.phase;
        if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
          return false;
        }
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      try {
        final text = scope.describe();
        onDescription?.call(host, text);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action attaching a new subscription on [Scope.errors].
  static PbtAction<H> listenErrors<H>({
    String name = 'listen_errors',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    void Function(H host, DiException exception)? onException,
    bool cancelOnError = false,
    bool Function(H host)? guard,
    void Function(H host, StreamSubscription<DiException> subscription)?
    onCreated,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => scopeOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      final sub = scope.errors.listen(
        (exception) => onException?.call(host, exception),
        cancelOnError: cancelOnError,
      );
      onCreated?.call(host, sub);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action pausing an active [Scope.errors] subscription.
  static PbtAction<H> pauseErrors<H>({
    String name = 'pause_errors',
    int weight = 1,
    required StreamSubscription<DiException>? Function(H host) subscriptionOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      // ignore: cancel_subscriptions
      final sub = subscriptionOf(host);
      return sub != null && !sub.isPaused && (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      subscriptionOf(host)?.pause();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action resuming a paused [Scope.errors] subscription.
  static PbtAction<H> resumeErrors<H>({
    String name = 'resume_errors',
    int weight = 1,
    required StreamSubscription<DiException>? Function(H host) subscriptionOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      // ignore: cancel_subscriptions
      final sub = subscriptionOf(host);
      return sub != null && sub.isPaused && (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      subscriptionOf(host)?.resume();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action cancelling a [Scope.errors] subscription.
  static PbtAction<H> cancelErrors<H>({
    String name = 'cancel_errors',
    int weight = 1,
    required StreamSubscription<DiException>? Function(H host) subscriptionOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        subscriptionOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final sub = subscriptionOf(host);
      if (sub != null) {
        unawaited(sub.cancel());
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action cancelling one external [CancelController].
  static PbtAction<H> cancelController<H>({
    String name = 'cancel_controller',
    int weight = 1,
    required CancelController? Function(H host) controllerOf,
    CancelReason Function(H host, PbtContext ctx)? reasonOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final controller = controllerOf(host);
      return controller != null &&
          !controller.isCancelled &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      controllerOf(host)!.cancel(reasonOf?.call(host, ctx));
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action attaching a state listener on a [Scope].
  static PbtAction<H> addListener<H>({
    String name = 'add_listener',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    required void Function() Function(H host) listenerOf,
    bool allowAfterDispose = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowAfterDispose) {
        final phase = scope.state.phase;
        if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
          return false;
        }
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      try {
        scopeOf(host)!.addListener(listenerOf(host));
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action attaching a state listener that throws during
  /// transition notifications.
  static PbtAction<H> addThrowingListener<H>({
    String name = 'add_throwing_listener',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    Object Function(H host, PbtContext ctx)? buildError,
    bool oneShot = true,
    bool allowAfterDispose = false,
    bool Function(H host)? guard,
    void Function(H host, void Function() listener)? onAttached,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowAfterDispose) {
        final phase = scope.state.phase;
        if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
          return false;
        }
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      final error =
          buildError?.call(host, ctx) ??
          StateError('pbt_throwing_listener:$name');
      var fired = false;
      void listener() {
        if (oneShot && fired) return;
        fired = true;
        Error.throwWithStackTrace(error, StackTrace.current);
      }

      try {
        scope.addListener(listener);
      } on Object catch (err, stack) {
        if (err is TemporalViolation || onError == null) rethrow;
        onError(host, err, stack);
        return;
      }
      onAttached?.call(host, listener);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action attaching a state listener that executes
  /// [onTrigger] inside transition notifications.
  static PbtAction<H> addReentrantListener<H>({
    String name = 'add_reentrant_listener',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    required void Function(H host, Scope scope) onTrigger,
    bool oneShot = true,
    bool allowAfterDispose = false,
    bool Function(H host)? guard,
    void Function(H host, void Function() listener)? onAttached,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final scope = scopeOf(host);
      if (scope == null) return false;
      if (!allowAfterDispose) {
        final phase = scope.state.phase;
        if (phase == ScopePhase.disposing || phase == ScopePhase.disposed) {
          return false;
        }
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final scope = scopeOf(host)!;
      var fired = false;
      void listener() {
        if (oneShot && fired) return;
        fired = true;
        try {
          onTrigger(host, scope);
        } on Object catch (error, stack) {
          if (error is TemporalViolation || onError == null) rethrow;
          onError(host, error, stack);
        }
      }

      try {
        scope.addListener(listener);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAttached?.call(host, listener);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action removing a registered state listener from [Scope].
  static PbtAction<H> removeListener<H>({
    String name = 'remove_listener',
    int weight = 1,
    required Scope? Function(H host) scopeOf,
    required void Function() Function(H host) listenerOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => scopeOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      scopeOf(host)!.removeListener(listenerOf(host));
      onAfter?.call(host);
    },
  );
}

/// Reusable [PbtAction] builders for [AsyncFuzzController] scheduling,
/// virtual time advancement, and one-shot test hook arming in DI temporal PBT
/// harnesses.
///
/// {@category Observation}
abstract final class DiFuzzPbtActions {
  /// Builds an atomic action completing one random pending fuzz task.
  static PbtAction<H> completeOne<H>({
    String name = 'complete_one_fuzz',
    int weight = 3,
    required AsyncFuzzController Function(H host) fuzzOf,
    double errorProbability = 0.2,
    bool Function(H host)? guard,
    bool yieldMicrotask = true,
    FutureOr<void> Function(H host)? flush,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => fuzzOf(host).hasPending && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      await fuzzOf(
        host,
      ).completeRandom(ctx.rng, errorProbability: errorProbability);
      onAfter?.call(host);
      if (yieldMicrotask && flush != null) {
        await flush(host);
      }
    },
  );

  /// Builds an atomic action completing one pending fuzz task successfully.
  static PbtAction<H> succeedOne<H>({
    String name = 'succeed_one_fuzz',
    int weight = 2,
    required AsyncFuzzController Function(H host) fuzzOf,
    bool Function(H host)? guard,
    bool yieldMicrotask = true,
    FutureOr<void> Function(H host)? flush,
    String? classification,
    void Function(H host)? onAfter,
  }) => completeOne<H>(
    name: name,
    weight: weight,
    fuzzOf: fuzzOf,
    errorProbability: 0.0,
    guard: guard,
    yieldMicrotask: yieldMicrotask,
    flush: flush,
    classification: classification,
    onAfter: onAfter,
  );

  /// Builds an atomic action completing one pending fuzz task as an error.
  static PbtAction<H> failOne<H>({
    String name = 'fail_one_fuzz',
    int weight = 1,
    required AsyncFuzzController Function(H host) fuzzOf,
    bool Function(H host)? guard,
    bool yieldMicrotask = true,
    FutureOr<void> Function(H host)? flush,
    String? classification,
    void Function(H host)? onAfter,
  }) => completeOne<H>(
    name: name,
    weight: weight,
    fuzzOf: fuzzOf,
    errorProbability: 1.0,
    guard: guard,
    yieldMicrotask: yieldMicrotask,
    flush: flush,
    classification: classification,
    onAfter: onAfter,
  );

  /// Builds an atomic action completing the pending fuzz task selected by
  /// [selectIndex].
  static PbtAction<H> completeAt<H>({
    required String name,
    int weight = 1,
    required AsyncFuzzController Function(H host) fuzzOf,
    required int? Function(H host, List<String> pendingLabels) selectIndex,
    bool asError = false,
    bool Function(H host, String label, PbtContext ctx)? asErrorOf,
    bool Function(H host)? guard,
    bool yieldMicrotask = true,
    FutureOr<void> Function(H host)? flush,
    String? classification,
    void Function(H host, String label)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final fuzz = fuzzOf(host);
      return fuzz.hasPending &&
          selectIndex(host, fuzz.pendingLabels) != null &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      final fuzz = fuzzOf(host);
      final labels = fuzz.pendingLabels;
      final index = selectIndex(host, labels);
      if (index == null || labels.isEmpty) return;
      final clamped = index % labels.length;
      final label = labels[clamped];
      final fail = asErrorOf?.call(host, label, ctx) ?? asError;
      if (classification != null) ctx.classify(classification);
      await fuzz.completeAt(clamped, asError: fail);
      onAfter?.call(host, label);
      if (yieldMicrotask && flush != null) {
        await flush(host);
      }
    },
  );

  /// Builds an atomic action completing the oldest pending fuzz task.
  static PbtAction<H> completeOldest<H>({
    String name = 'complete_oldest_fuzz',
    int weight = 2,
    required AsyncFuzzController Function(H host) fuzzOf,
    bool asError = false,
    bool Function(H host, String label, PbtContext ctx)? asErrorOf,
    bool Function(H host)? guard,
    bool yieldMicrotask = true,
    FutureOr<void> Function(H host)? flush,
    String? classification,
    void Function(H host, String label)? onAfter,
  }) => completeAt<H>(
    name: name,
    weight: weight,
    fuzzOf: fuzzOf,
    selectIndex: (_, labels) => labels.isEmpty ? null : 0,
    asError: asError,
    asErrorOf: asErrorOf,
    guard: guard,
    yieldMicrotask: yieldMicrotask,
    flush: flush,
    classification: classification,
    onAfter: onAfter,
  );

  /// Builds an atomic action completing the newest pending fuzz task.
  static PbtAction<H> completeNewest<H>({
    String name = 'complete_newest_fuzz',
    int weight = 2,
    required AsyncFuzzController Function(H host) fuzzOf,
    bool asError = false,
    bool Function(H host, String label, PbtContext ctx)? asErrorOf,
    bool Function(H host)? guard,
    bool yieldMicrotask = true,
    FutureOr<void> Function(H host)? flush,
    String? classification,
    void Function(H host, String label)? onAfter,
  }) => completeAt<H>(
    name: name,
    weight: weight,
    fuzzOf: fuzzOf,
    selectIndex: (_, labels) => labels.isEmpty ? null : labels.length - 1,
    asError: asError,
    asErrorOf: asErrorOf,
    guard: guard,
    yieldMicrotask: yieldMicrotask,
    flush: flush,
    classification: classification,
    onAfter: onAfter,
  );

  /// Builds an atomic action completing a pending fuzz task whose label
  /// satisfies [matchesLabel].
  static PbtAction<H> completeByLabel<H>({
    required String name,
    int weight = 1,
    required AsyncFuzzController Function(H host) fuzzOf,
    required bool Function(String label) matchesLabel,
    bool asError = false,
    bool Function(H host, String label, PbtContext ctx)? asErrorOf,
    bool pickRandomMatch = false,
    bool Function(H host)? guard,
    bool yieldMicrotask = true,
    FutureOr<void> Function(H host)? flush,
    String? classification,
    void Function(H host, String label)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        fuzzOf(host).pendingLabels.any(matchesLabel) &&
        (guard?.call(host) ?? true),
    run: (host, ctx) async {
      final fuzz = fuzzOf(host);
      final labels = fuzz.pendingLabels;
      final matches = <int>[
        for (var i = 0; i < labels.length; i++)
          if (matchesLabel(labels[i])) i,
      ];
      if (matches.isEmpty) return;
      final idx = pickRandomMatch
          ? matches[ctx.rng.nextInt(matches.length)]
          : matches.first;
      final label = labels[idx];
      final fail = asErrorOf?.call(host, label, ctx) ?? asError;
      if (classification != null) ctx.classify(classification);
      await fuzz.completeAt(idx, asError: fail);
      onAfter?.call(host, label);
      if (yieldMicrotask && flush != null) {
        await flush(host);
      }
    },
  );

  /// Builds an action draining pending fuzz tasks across microtask turns.
  static PbtAction<H> completeAllPending<H>({
    String name = 'drain_fuzz',
    int weight = 1,
    required AsyncFuzzController Function(H host) fuzzOf,
    double errorProbability = 0.2,
    bool Function(H host)? guard,
    int maxTurns = 60,
    FutureOr<void> Function(H host)? flush,
    FutureOr<void> Function(H host)? onBeforeDrain,
    FutureOr<void> Function(H host)? onAfterDrain,
    String? classification,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      if (onBeforeDrain != null) {
        await onBeforeDrain(host);
      }
      final fuzz = fuzzOf(host);
      for (var turn = 0; turn < maxTurns; turn++) {
        var drainedAny = false;
        var inner = 0;
        while (fuzz.hasPending && inner < 400) {
          await fuzz.completeRandom(
            ctx.rng,
            errorProbability: errorProbability,
          );
          drainedAny = true;
          inner++;
        }
        if (flush != null) {
          await flush(host);
        } else {
          await _yieldTurn<H>(host, null);
        }
        if (!fuzz.hasPending && !drainedAny) break;
      }
      if (onAfterDrain != null) {
        await onAfterDrain(host);
      }
    },
  );

  /// Builds an atomic action yielding one microtask turn without completing
  /// any pending fuzz task.
  static PbtAction<H> yieldMicrotask<H>({
    String name = 'yield_microtask',
    int weight = 1,
    FutureOr<void> Function(H host)? flush,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      await _yieldTurn<H>(host, flush);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action advancing a virtual or fake clock by [durationOf].
  static PbtAction<H> elapseTime<H>({
    String name = 'elapse_time',
    int weight = 1,
    required Duration Function(H host, PbtContext ctx) durationOf,
    required FutureOr<void> Function(H host, Duration duration) elapse,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, Duration duration)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final duration = durationOf(host, ctx);
      await elapse(host, duration);
      onAfter?.call(host, duration);
    },
  );

  /// Builds an atomic action arming a one-shot test hook without firing it.
  static PbtAction<H> armToggle<H, M>({
    required String name,
    int weight = 1,
    required M Function(H host, PbtContext ctx) modeOf,
    required void Function(H host, M mode) apply,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, M mode)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final mode = modeOf(host, ctx);
      apply(host, mode);
      onAfter?.call(host, mode);
    },
  );
}
