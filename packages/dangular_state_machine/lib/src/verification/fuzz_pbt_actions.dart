part of 'atomic_pbt_actions.dart';

/// Reusable [PbtAction] builders for [AsyncFuzzController] scheduling,
/// virtual time advancement, and one-shot test hook arming.
abstract final class FuzzPbtActions {
  /// Builds an atomic action completing one pending fuzz task at random.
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
      unawaited(
        fuzzOf(
          host,
        ).completeRandom(ctx.rng, errorProbability: errorProbability),
      );
      onAfter?.call(host);
      if (yieldMicrotask) {
        await _yieldTurn(host, flush);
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
      unawaited(fuzz.completeAt(clamped, asError: fail));
      onAfter?.call(host, label);
      if (yieldMicrotask) {
        await _yieldTurn(host, flush);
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
      unawaited(fuzz.completeAt(idx, asError: fail));
      onAfter?.call(host, label);
      if (yieldMicrotask) {
        await _yieldTurn(host, flush);
      }
    },
  );

  /// Builds an action draining pending fuzz tasks synchronously before each
  /// microtask yield.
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
          unawaited(
            fuzz.completeRandom(ctx.rng, errorProbability: errorProbability),
          );
          drainedAny = true;
          inner++;
        }
        await _yieldTurn(host, flush);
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
      await _yieldTurn(host, flush);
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

  /// Builds an atomic action adding one data event to a [StreamController].
  static PbtAction<H> addStreamData<H, T>({
    String name = 'add_stream_data',
    int weight = 2,
    required StreamController<T>? Function(H host) controllerOf,
    required T Function(H host, PbtContext ctx) buildData,
    bool allowClosed = false,
    bool yieldMicrotask = false,
    FutureOr<void> Function(H host)? flush,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, T value)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final controller = controllerOf(host);
      return controller != null &&
          (allowClosed || !controller.isClosed) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      final controller = controllerOf(host);
      if (controller == null) return;
      if (classification != null) ctx.classify(classification);
      final value = buildData(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => controller.add(value),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, value);
      if (yieldMicrotask) {
        await _yieldTurn(host, flush);
      }
    },
  );

  /// Builds an atomic action adding one error event to a [StreamController].
  static PbtAction<H> addStreamError<H, T>({
    String name = 'add_stream_error',
    int weight = 1,
    required StreamController<T>? Function(H host) controllerOf,
    Object Function(H host, PbtContext ctx)? buildError,
    bool allowClosed = false,
    bool yieldMicrotask = false,
    FutureOr<void> Function(H host)? flush,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, Object error)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final controller = controllerOf(host);
      return controller != null &&
          (allowClosed || !controller.isClosed) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      final controller = controllerOf(host);
      if (controller == null) return;
      if (classification != null) ctx.classify(classification);
      final error =
          buildError?.call(host, ctx) ?? StateError('pbt_stream_error:$name');
      final ok = _runWithOptionalError(
        host,
        () => controller.addError(error, StackTrace.current),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, error);
      if (yieldMicrotask) {
        await _yieldTurn(host, flush);
      }
    },
  );

  /// Builds an atomic action closing a [StreamController].
  static PbtAction<H> closeStream<H, T>({
    String name = 'close_stream',
    int weight = 1,
    required StreamController<T>? Function(H host) controllerOf,
    bool allowClosed = false,
    bool awaitClose = false,
    bool yieldMicrotask = false,
    FutureOr<void> Function(H host)? flush,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final controller = controllerOf(host);
      return controller != null &&
          (allowClosed || !controller.isClosed) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      final controller = controllerOf(host);
      if (controller == null) return;
      if (classification != null) ctx.classify(classification);
      Future<void> future;
      try {
        future = controller.close().then<void>((_) {});
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      if (awaitClose) {
        try {
          await future;
        } catch (error, stack) {
          if (error is TemporalViolation || onError == null) rethrow;
          onError(host, error, stack);
          return;
        }
      } else if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
      if (yieldMicrotask) {
        await _yieldTurn(host, flush);
      }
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
