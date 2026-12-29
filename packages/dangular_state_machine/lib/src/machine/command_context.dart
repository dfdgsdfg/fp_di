part of 'command_state_machine.dart';

final class _Context<S, E> implements CommandContext<S, Object?> {
  _Context(
    this.machine,
    this.event,
    this.cancelToken, {
    void Function(S)? emitFn,
    this.inEnsureCleanup = false,
  }) {
    emitter = _Emitter(cancelToken, emitFn ?? machine._emit);
  }
  final CommandStateMachine<S, E> machine;
  final bool inEnsureCleanup;
  late final _Emitter<S> emitter;
  @override
  final Object? event;
  @override
  final CancelToken cancelToken;
  @override
  CommandEmitter<S> get emit => emitter;
  @override
  S get currentState => machine.state.value;
  @override
  S? get currentStateOrNull => machine.state.valueOrNull;
  @override
  bool get hasState => machine.state.hasValue;
  @override
  T? capability<T extends Object>() => inEnsureCleanup
      ? machine._capabilityForCleanup<T>()
      : machine.capability<T>();
  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      machine._reportError(error, stackTrace ?? StackTrace.current);
}

final class _Emitter<S> implements CommandEmitter<S> {
  _Emitter(this.token, this.emit);

  final CancelToken token;
  final void Function(S) emit;
  List<void Function()>? _bindings;
  VoidCallback? _detach;
  bool _done = false;
  @override
  bool get isDone => _done || token.isCancelled;
  @override
  void call(S nextState) {
    if (!isDone) emit(nextState);
  }

  void finish() {
    if (_done) return;
    _done = true;
    final detach = _detach;
    _detach = null;
    detach?.call();
    final bindings = _bindings;
    _bindings = null;
    if (bindings != null && bindings.isNotEmpty) {
      for (final cancel in List<void Function()>.of(bindings)) {
        cancel();
      }
    }
  }

  @override
  Future<void> onEach<T>(
    Stream<T> stream, {
    required void Function(T data) onData,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    if (isDone) return Future<void>.value();
    _detach ??= token.addListener(finish);
    if (isDone) return Future<void>.value();
    final done = Completer<void>();
    StreamSubscription<T>? subscription;
    var stopped = false;
    void stop([Object? error, StackTrace? stack]) {
      if (stopped) return;
      stopped = true;
      final cancellation = subscription?.cancel();
      if (cancellation != null) {
        unawaited(cancellation.then<void>((_) {}, onError: (Object _) {}));
      }
      if (error == null) {
        done.complete();
      } else {
        done.completeError(error, stack);
      }
    }

    (_bindings ??= <void Function()>[]).add(stop);
    try {
      subscription = stream.listen(
        (data) {
          if (isDone || stopped) return;
          try {
            onData(data);
          } catch (error, stack) {
            stop(error, stack);
          }
        },
        onError: (Object error, StackTrace stack) {
          if (isDone || stopped) return;
          if (onError == null) {
            stop(error, stack);
            return;
          }
          try {
            onError(error, stack);
          } catch (error, stack) {
            stop(error, stack);
          }
        },
        onDone: stop,
      );
      if (stopped) unawaited(subscription.cancel());
    } catch (error, stack) {
      stop(error, stack);
    }
    return done.future.whenComplete(() => _bindings?.remove(stop));
  }

  @override
  Future<void> forEach<T>(
    Stream<T> stream, {
    required S Function(T data) onData,
    S Function(Object error, StackTrace stackTrace)? onError,
  }) => onEach<T>(
    stream,
    onData: (data) => call(onData(data)),
    onError: onError == null
        ? null
        : (error, stack) => call(onError(error, stack)),
  );
}
