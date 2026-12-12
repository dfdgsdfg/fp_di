import 'dart:async';
import 'dart:collection';

/// Synchronous listener callback registered on a [CancelToken].
typedef CancelListener = void Function();

/// Extensible base cause describing why a [CancelToken] was cancelled.
abstract base class CancelReason {
  /// Creates a [CancelReason].
  const CancelReason();

  /// Creates a reason indicating the owning resource was disposed.
  const factory CancelReason.disposed() = DisposedCancelReason;

  /// Creates a reason indicating a deadline timer expired after [duration].
  const factory CancelReason.timedOut(Duration duration) = TimedOutCancelReason;

  /// Creates a reason for an external or caller-triggered cancellation.
  const factory CancelReason.external([Object? cause, String? message]) =
      ExternalCancelReason;

  /// Creates a combined reason produced when all branches of `all` cancel.
  const factory CancelReason.combined(List<CancelReason> causes) =
      CombinedCancelReason;
}

/// Cancellation triggered by owning resource disposal.
final class DisposedCancelReason extends CancelReason {
  /// Creates a disposal cancellation reason.
  const DisposedCancelReason();

  @override
  bool operator ==(Object other) => other is DisposedCancelReason;

  @override
  int get hashCode => (DisposedCancelReason).hashCode;

  @override
  String toString() => 'DisposedCancelReason()';
}

/// Cancellation triggered when a deadline [duration] elapsed.
final class TimedOutCancelReason extends CancelReason {
  /// Creates a timeout cancellation reason for [duration].
  const TimedOutCancelReason(this.duration);

  /// Configured timeout duration that elapsed.
  final Duration duration;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimedOutCancelReason && other.duration == duration;

  @override
  int get hashCode => Object.hash(TimedOutCancelReason, duration);

  @override
  String toString() => 'TimedOutCancelReason($duration)';
}

/// External or caller-initiated cancellation reason.
final class ExternalCancelReason extends CancelReason {
  /// Creates an external cancellation reason with [cause] and [message].
  const ExternalCancelReason([this.cause, this.message]);

  /// Optional underlying cause object.
  final Object? cause;

  /// Optional diagnostic message.
  final String? message;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExternalCancelReason &&
          other.cause == cause &&
          other.message == message;

  @override
  int get hashCode => Object.hash(ExternalCancelReason, cause, message);

  @override
  String toString() => 'ExternalCancelReason(cause: $cause, message: $message)';
}

/// Combined cancellation reason containing the constituent [causes] of `all`.
final class CombinedCancelReason extends CancelReason {
  /// Creates a combined cancellation reason wrapping [causes].
  const CombinedCancelReason(this.causes);

  /// Reasons contributed by each constituent branch.
  final List<CancelReason> causes;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! CombinedCancelReason ||
        other.causes.length != causes.length) {
      return false;
    }
    for (var i = 0; i < causes.length; i++) {
      if (other.causes[i] != causes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(causes);

  @override
  String toString() => 'CombinedCancelReason($causes)';
}

/// Exception thrown when a checkpoint observes a cancelled [CancelToken].
final class CancelledException implements Exception {
  /// Creates a cancellation exception carrying the winning [reason].
  const CancelledException(this.reason);

  /// Winning cancellation reason observed at the checkpoint.
  final CancelReason reason;

  @override
  String toString() => 'CancelledException($reason)';
}

/// Algebraic cooperative cancellation token forming a bounded distributive
/// lattice (`never` bottom, `cancelled` top, `any`/`|` join, `all`/`&` meet).
abstract interface class CancelToken {
  /// Bottom identity token that never cancels.
  static const CancelToken never = _NeverCancelToken();

  /// Top absorbing token that is already cancelled with [reason].
  static CancelToken cancelled([CancelReason? reason]) => reason == null
      ? const _CancelledToken(ExternalCancelReason())
      : _CancelledToken(reason);

  /// Join combinator cancelling synchronously when any input token cancels.
  static CancelToken any(Iterable<CancelToken> tokens) {
    final nonNever = <CancelToken>[];
    for (final token in tokens) {
      if (token is! _NeverCancelToken) nonNever.add(token);
    }
    if (nonNever.isEmpty) return never;
    if (nonNever.length == 1) {
      final only = nonNever.single;
      final onlyReason = only.reason;
      return onlyReason != null ? cancelled(onlyReason) : only;
    }

    final flat = <CancelToken>[];
    void visit(CancelToken token) {
      if (token is _NeverCancelToken) return;
      if (token is _AnyCancelToken && token._latchedReason == null) {
        final children = token._tokens;
        if (children != null) {
          for (final child in children) {
            visit(child);
          }
          return;
        }
      }
      if (!flat.any((existing) => identical(existing, token))) {
        flat.add(token);
      }
    }

    for (final token in nonNever) {
      visit(token);
    }
    if (flat.isEmpty) return never;
    for (final token in flat) {
      final currentReason = token.reason;
      if (currentReason != null) {
        return cancelled(currentReason);
      }
    }
    if (flat.length == 1) return flat.single;
    return _AnyCancelToken(List<CancelToken>.unmodifiable(flat));
  }

  /// Meet combinator cancelling once every input token cancels.
  static CancelToken all(Iterable<CancelToken> tokens) {
    final nonCancelled = <CancelToken>[];
    var sawCancelled = false;
    CancelReason? lastCancelledReason;

    for (final token in tokens) {
      if (token is _NeverCancelToken) return never;
      if (token is _CancelledToken) {
        sawCancelled = true;
        lastCancelledReason = token.reason;
        continue;
      }
      nonCancelled.add(token);
    }
    if (nonCancelled.isEmpty) {
      return sawCancelled ? cancelled(lastCancelledReason) : cancelled();
    }
    if (nonCancelled.length == 1) {
      final single = nonCancelled.single;
      final singleReason = single.reason;
      return singleReason != null ? cancelled(singleReason) : single;
    }

    final flat = <CancelToken>[];
    void visit(CancelToken token) {
      if (token is _AllCancelToken && token._latchedReason == null) {
        final children = token._tokens;
        if (children != null) {
          for (final child in children) {
            visit(child);
          }
          return;
        }
      }
      if (!flat.any((existing) => identical(existing, token))) {
        flat.add(token);
      }
    }

    for (final token in nonCancelled) {
      visit(token);
    }

    if (flat.isEmpty) {
      return sawCancelled ? cancelled(lastCancelledReason) : cancelled();
    }
    if (flat.length == 1) {
      final single = flat.single;
      final singleReason = single.reason;
      return singleReason != null ? cancelled(singleReason) : single;
    }

    final reasons = <CancelReason>[];
    for (final token in flat) {
      final currentReason = token.reason;
      if (currentReason == null) {
        return _AllCancelToken(List<CancelToken>.unmodifiable(flat));
      }
      reasons.add(currentReason);
    }
    return cancelled(
      CombinedCancelReason(List<CancelReason>.unmodifiable(reasons)),
    );
  }

  /// Deadline token that arms a timer while observed and expires after
  /// [duration].
  ///
  /// The internal `Timer` binds to the first observing `Zone` so `FakeAsync`
  /// tests advance deadlines deterministically; once latched, pending
  /// [whenCancelled] waiters resolve independently in their respective zones.
  static CancelToken timeout(Duration duration) {
    if (duration <= Duration.zero) {
      return cancelled(TimedOutCancelReason(duration));
    }
    return _TimeoutCancelToken(duration);
  }

  /// Leaf token cancelling when [trigger] completes or fails.
  ///
  /// Attachment of the continuation callback to [trigger] binds to the
  /// construction `Zone`; once latched, pending [whenCancelled] waiters resolve
  /// independently in their respective zones.
  static CancelToken fromFuture(Future<void> trigger, {CancelReason? reason}) =>
      _FutureCancelToken(trigger, reason);

  /// Whether cancellation has been triggered.
  bool get isCancelled;

  /// Reason recorded on cancellation, or `null` while active.
  CancelReason? get reason;

  /// Future completing with the winning [CancelReason] once cancelled.
  Future<CancelReason> get whenCancelled;

  /// Registers [onCancel] and returns a callback that detaches it.
  CancelListener addListener(CancelListener onCancel);
}

/// Lattice operators and checkpoint helpers on [CancelToken].
extension CancelTokenAlgebra on CancelToken {
  /// Join (`this || other`): cancels as soon as either token cancels.
  CancelToken operator |(CancelToken other) =>
      CancelToken.any(<CancelToken>[this, other]);

  /// Meet (`this && other`): cancels once both tokens are cancelled.
  CancelToken operator &(CancelToken other) =>
      CancelToken.all(<CancelToken>[this, other]);

  /// Throws [CancelledException] synchronously if this token is cancelled.
  void throwIfCancelled() {
    final current = reason;
    if (current != null) throw CancelledException(current);
  }
}

void _dispatchCancelListeners(LinkedHashSet<CancelListener> listeners) {
  if (listeners.isEmpty) return;
  final snapshot = List<CancelListener>.of(listeners);
  listeners.clear();
  Object? firstError;
  StackTrace? firstStack;
  for (final listener in snapshot) {
    try {
      listener();
    } catch (error, stack) {
      firstError ??= error;
      firstStack ??= stack;
    }
  }
  if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
}

void _noop() {}

final class _NeverCancelToken implements CancelToken {
  const _NeverCancelToken();

  static final Future<CancelReason> _neverFuture =
      Completer<CancelReason>().future;

  @override
  bool get isCancelled => false;

  @override
  CancelReason? get reason => null;

  @override
  Future<CancelReason> get whenCancelled => _neverFuture;

  @override
  CancelListener addListener(CancelListener onCancel) => _noop;
}

final class _CancelledToken implements CancelToken {
  const _CancelledToken(this._reason);

  final CancelReason _reason;

  @override
  bool get isCancelled => true;

  @override
  CancelReason? get reason => _reason;

  @override
  Future<CancelReason> get whenCancelled => Future<CancelReason>.value(_reason);

  @override
  CancelListener addListener(CancelListener onCancel) {
    onCancel();
    return _noop;
  }
}

abstract base class _LatchingCancelToken implements CancelToken {
  LinkedHashSet<CancelListener>? _listeners;
  // One completer per awaiting Zone keeps a dead Zone from stalling live Zones.
  Map<Zone, Completer<CancelReason>>? _waiters;
  CancelReason? _latchedReason;

  bool get hasListeners => _listeners != null && _listeners!.isNotEmpty;
  bool get hasWaiters => _waiters != null && _waiters!.isNotEmpty;

  @override
  bool get isCancelled => reason != null;

  @override
  CancelReason? get reason => _latchedReason ?? pollReason();

  CancelReason? pollReason() => null;
  void ensureAttached();
  void maybeDetach();
  void detachUpstreams();

  @override
  Future<CancelReason> get whenCancelled {
    final current = reason;
    if (current != null) return Future<CancelReason>.value(current);
    final waiter = (_waiters ??= <Zone, Completer<CancelReason>>{}).putIfAbsent(
      Zone.current,
      Completer<CancelReason>.new,
    );
    ensureAttached();
    final latched = _latchedReason;
    if (latched != null && !waiter.isCompleted) {
      waiter.complete(latched);
    }
    return waiter.future;
  }

  @override
  CancelListener addListener(CancelListener onCancel) {
    if (reason != null) {
      onCancel();
      return _noop;
    }
    // Give each registration an independent identity so detaching one copy
    // preserves other registrations of the same callback.
    void wrapper() => onCancel();
    (_listeners ??= LinkedHashSet<CancelListener>.identity()).add(wrapper);
    ensureAttached();
    if (_latchedReason != null) {
      final current = _listeners;
      if (current != null && current.remove(wrapper)) {
        if (current.isEmpty) _listeners = null;
        onCancel();
        return _noop;
      }
    }
    return () {
      final current = _listeners;
      if (current != null && current.remove(wrapper) && current.isEmpty) {
        _listeners = null;
        maybeDetach();
      }
    };
  }

  void latch(CancelReason cancelReason) {
    if (_latchedReason != null) return;
    _latchedReason = cancelReason;
    detachUpstreams();
    final waiters = _waiters?.values.toList(growable: false);
    _waiters = null;
    if (waiters != null) {
      for (final waiter in waiters) {
        if (!waiter.isCompleted) {
          waiter.complete(cancelReason);
        }
      }
    }
    final listeners = _listeners;
    _listeners = null;
    if (listeners != null && listeners.isNotEmpty) {
      _dispatchCancelListeners(listeners);
    }
  }
}

final class _AnyCancelToken extends _LatchingCancelToken {
  _AnyCancelToken(List<CancelToken> tokens) : _tokens = tokens;

  List<CancelToken>? _tokens;
  List<CancelListener>? _detaches;

  @override
  CancelReason? pollReason() {
    final tokens = _tokens;
    if (tokens == null) return null;
    for (final token in tokens) {
      final childReason = token.reason;
      if (childReason != null) {
        latch(childReason);
        return _latchedReason;
      }
    }
    return null;
  }

  @override
  void ensureAttached() {
    if (_latchedReason != null || _detaches != null) return;
    final tokens = _tokens;
    if (tokens == null) return;
    final detaches = <CancelListener>[];
    _detaches = detaches;
    for (final token in tokens) {
      detaches.add(
        token.addListener(() {
          if (_latchedReason == null) {
            latch(token.reason ?? const ExternalCancelReason());
          }
        }),
      );
      if (_latchedReason != null) break;
    }
  }

  @override
  void maybeDetach() {
    if (_latchedReason != null || hasListeners || hasWaiters) {
      return;
    }
    final detaches = _detaches;
    _detaches = null;
    if (detaches != null) {
      for (final detach in detaches) {
        detach();
      }
    }
  }

  @override
  void detachUpstreams() {
    final detaches = _detaches;
    _detaches = null;
    _tokens = null;
    if (detaches != null) {
      for (final detach in detaches) {
        detach();
      }
    }
  }
}

final class _AllCancelToken extends _LatchingCancelToken {
  _AllCancelToken(List<CancelToken> tokens) : _tokens = tokens;

  List<CancelToken>? _tokens;
  List<CancelListener>? _detaches;

  CombinedCancelReason? _checkAllCancelled(List<CancelToken> tokens) {
    final reasons = <CancelReason>[];
    for (final token in tokens) {
      final childReason = token.reason;
      if (childReason == null) return null;
      reasons.add(childReason);
    }
    return CombinedCancelReason(List<CancelReason>.unmodifiable(reasons));
  }

  @override
  CancelReason? pollReason() {
    final tokens = _tokens;
    if (tokens == null) return null;
    final combined = _checkAllCancelled(tokens);
    if (combined != null) {
      latch(combined);
      return _latchedReason;
    }
    return null;
  }

  void _onBranchCancelled() {
    if (_latchedReason != null) return;
    final tokens = _tokens;
    if (tokens == null) return;
    final combined = _checkAllCancelled(tokens);
    if (combined != null) {
      latch(combined);
    }
  }

  @override
  void ensureAttached() {
    if (_latchedReason != null || _detaches != null) return;
    final tokens = _tokens;
    if (tokens == null) return;
    final detaches = <CancelListener>[];
    _detaches = detaches;
    for (final token in tokens) {
      detaches.add(token.addListener(_onBranchCancelled));
      if (_latchedReason != null) break;
    }
  }

  @override
  void maybeDetach() {
    if (_latchedReason != null || hasListeners || hasWaiters) {
      return;
    }
    final detaches = _detaches;
    _detaches = null;
    if (detaches != null) {
      for (final detach in detaches) {
        detach();
      }
    }
  }

  @override
  void detachUpstreams() {
    final detaches = _detaches;
    _detaches = null;
    _tokens = null;
    if (detaches != null) {
      for (final detach in detaches) {
        detach();
      }
    }
  }
}

final class _TimeoutCancelToken extends _LatchingCancelToken {
  _TimeoutCancelToken(this._duration);

  final Duration _duration;
  Timer? _timer;

  @override
  void ensureAttached() {
    if (_latchedReason != null || _timer != null) return;
    _timer = Timer(_duration, () {
      _timer = null;
      latch(TimedOutCancelReason(_duration));
    });
  }

  @override
  void maybeDetach() {
    if (_latchedReason != null || hasListeners || hasWaiters) {
      return;
    }
    _timer?.cancel();
    _timer = null;
  }

  @override
  void detachUpstreams() {
    _timer?.cancel();
    _timer = null;
  }
}

final class _FutureCancelToken extends _LatchingCancelToken {
  _FutureCancelToken(Future<void> trigger, CancelReason? reason) {
    unawaited(
      trigger.then<void>(
        (_) => latch(reason ?? const ExternalCancelReason()),
        onError: (Object error, StackTrace _) =>
            latch(reason ?? ExternalCancelReason(error)),
      ),
    );
  }

  @override
  void ensureAttached() {}

  @override
  void maybeDetach() {}

  @override
  void detachUpstreams() {}
}
