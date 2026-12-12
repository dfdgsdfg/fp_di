import 'dart:async';
import 'dart:collection';

import 'package:fp_signal/fp_signal.dart';

import '../state/contract.dart';

/// Immutable identity grouping related commands for cross-command cancellation.
final class CancelGroup {
  /// Creates a cancellation group with an optional [debugLabel].
  const CancelGroup([this.debugLabel]);

  /// Optional label shown in diagnostics and string representations.
  final String? debugLabel;

  @override
  String toString() =>
      debugLabel == null ? 'CancelGroup()' : 'CancelGroup($debugLabel)';
}

/// Sealed algebraic cause describing why a [CancelToken] was cancelled.
sealed class CancelReason {
  const CancelReason._();

  /// Creates a reason indicating the owning machine was disposed.
  const factory CancelReason.disposed() = DisposedCancelReason;

  /// Creates a reason indicating a `restartable` command was superseded.
  const factory CancelReason.superseded([Object? byEvent]) =
      SupersededCancelReason;

  /// Creates a reason indicating a deadline timer expired after [duration].
  const factory CancelReason.timedOut(Duration duration) = TimedOutCancelReason;

  /// Creates a reason indicating cancellation of [group].
  const factory CancelReason.groupCancelled(
    CancelGroup group, [
    Object? byEvent,
  ]) = GroupCancelReason;

  /// Creates a reason indicating a `Signal<bool>` trigger flipped `true`.
  const factory CancelReason.signalTriggered([String? label]) =
      SignalCancelReason;

  /// Creates a reason for an external or caller-triggered cancellation.
  const factory CancelReason.external([Object? cause, String? message]) =
      ExternalCancelReason;

  /// Creates a combined reason produced when all branches of `all` cancel.
  const factory CancelReason.combined(List<CancelReason> causes) =
      CombinedCancelReason;
}

/// Cancellation triggered by state machine disposal.
final class DisposedCancelReason extends CancelReason {
  /// Creates a disposal cancellation reason.
  const DisposedCancelReason() : super._();

  @override
  bool operator ==(Object other) => other is DisposedCancelReason;

  @override
  int get hashCode => (DisposedCancelReason).hashCode;

  @override
  String toString() => 'DisposedCancelReason()';
}

/// Cancellation when a `restartable` command supersedes an active run.
final class SupersededCancelReason extends CancelReason {
  /// Creates a supersession cancellation reason with optional [byEvent].
  const SupersededCancelReason([this.byEvent]) : super._();

  /// Incoming event that superseded the cancelled execution.
  final Object? byEvent;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SupersededCancelReason && other.byEvent == byEvent;

  @override
  int get hashCode => Object.hash(SupersededCancelReason, byEvent);

  @override
  String toString() => 'SupersededCancelReason($byEvent)';
}

/// Cancellation triggered when a deadline [duration] elapsed.
final class TimedOutCancelReason extends CancelReason {
  /// Creates a timeout cancellation reason for [duration].
  const TimedOutCancelReason(this.duration) : super._();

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

/// Cancellation propagated to every command subscribed to [group].
final class GroupCancelReason extends CancelReason {
  /// Creates a group cancellation reason for [group] and optional [byEvent].
  const GroupCancelReason(this.group, [this.byEvent]) : super._();

  /// Group whose generation was cancelled.
  final CancelGroup group;

  /// Optional triggering event that initiated group cancellation.
  final Object? byEvent;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GroupCancelReason &&
          other.group == group &&
          other.byEvent == byEvent;

  @override
  int get hashCode => Object.hash(GroupCancelReason, group, byEvent);

  @override
  String toString() => 'GroupCancelReason($group, $byEvent)';
}

/// Cancellation triggered when an observed `Signal<bool>` transitioned `true`.
final class SignalCancelReason extends CancelReason {
  /// Creates a signal cancellation reason with an optional [label].
  const SignalCancelReason([this.label]) : super._();

  /// Optional debug label of the triggering signal.
  final String? label;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SignalCancelReason && other.label == label;

  @override
  int get hashCode => Object.hash(SignalCancelReason, label);

  @override
  String toString() => 'SignalCancelReason($label)';
}

/// External or caller-initiated cancellation reason.
final class ExternalCancelReason extends CancelReason {
  /// Creates an external cancellation reason with [cause] and [message].
  const ExternalCancelReason([this.cause, this.message]) : super._();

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
  const CombinedCancelReason(this.causes) : super._();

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
  static CancelToken timeout(Duration duration) {
    if (duration <= Duration.zero) {
      return cancelled(TimedOutCancelReason(duration));
    }
    return _TimeoutCancelToken(duration);
  }

  /// Leaf token cancelling when [trigger] completes or fails.
  static CancelToken fromFuture(Future<void> trigger, {CancelReason? reason}) =>
      _FutureCancelToken(trigger, reason);

  /// First-hitting-time bridge cancelling when [predicate] becomes `true`.
  static CancelToken when(Signal<bool> predicate, {CancelReason? reason}) {
    final resolvedReason =
        reason ?? SignalCancelReason(_signalDebugLabel(predicate));
    if (predicate.value) return cancelled(resolvedReason);
    return _SignalCancelToken(predicate, resolvedReason);
  }

  /// Whether cancellation has been triggered.
  bool get isCancelled;

  /// Reason recorded on cancellation, or `null` while active.
  CancelReason? get reason;

  /// Future completing with the winning [CancelReason] once cancelled.
  Future<CancelReason> get whenCancelled;

  /// Registers [onCancel] and returns a callback that detaches it.
  VoidCallback addListener(VoidCallback onCancel);
}

/// Lattice operators and `fp_signal` projections on [CancelToken].
extension CancelTokenAlgebra on CancelToken {
  /// Join (`this || other`): cancels as soon as either token cancels.
  CancelToken operator |(CancelToken other) =>
      CancelToken.any(<CancelToken>[this, other]);

  /// Meet (`this && other`): cancels once both tokens are cancelled.
  CancelToken operator &(CancelToken other) =>
      CancelToken.all(<CancelToken>[this, other]);

  /// Exposes cancellation state as a synchronous reactive `Signal<bool>`.
  Signal<bool> asSignal({String? debugLabel}) {
    if (this is _NeverCancelToken) {
      return debugLabel == null
          ? const ConstantSignal<bool>(false)
          : ConstantSignal<bool>(false, debugLabel: debugLabel);
    }
    if (isCancelled) {
      return debugLabel == null
          ? const ConstantSignal<bool>(true)
          : ConstantSignal<bool>(true, debugLabel: debugLabel);
    }
    return _CancelTokenSignal<bool>(this, _readBool, debugLabel: debugLabel);
  }

  /// Exposes the winning [CancelReason] as a reactive `Signal<CancelReason?>`.
  Signal<CancelReason?> asReasonSignal({String? debugLabel}) {
    if (this is _NeverCancelToken) {
      return debugLabel == null
          ? const ConstantSignal<CancelReason?>(null)
          : ConstantSignal<CancelReason?>(null, debugLabel: debugLabel);
    }
    final current = reason;
    if (current != null) {
      return ConstantSignal<CancelReason?>(current, debugLabel: debugLabel);
    }
    return _CancelTokenSignal<CancelReason?>(
      this,
      _readReason,
      debugLabel: debugLabel,
    );
  }

  /// Throws [CancelledException] synchronously if this token is cancelled.
  void throwIfCancelled() {
    final current = reason;
    if (current != null) throw CancelledException(current);
  }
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

bool _readBool(CancelToken token) => token.isCancelled;
CancelReason? _readReason(CancelToken token) => token.reason;

String? _signalDebugLabel(Signal<bool> predicate) => switch (predicate) {
  final BatchSignalNotifiable<bool> signal => signal.debugLabel,
  final SignalBridge<bool> bridge => bridge.debugLabel,
  final ConstantSignal<bool> constant => constant.debugLabel,
  _ => null,
};

void _dispatchCancelListeners(LinkedHashSet<VoidCallback> listeners) {
  if (listeners.isEmpty) return;
  final snapshot = List<VoidCallback>.of(listeners);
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
  VoidCallback addListener(VoidCallback onCancel) => _noop;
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
  VoidCallback addListener(VoidCallback onCancel) {
    onCancel();
    return _noop;
  }
}

abstract base class _LatchingCancelToken implements CancelToken {
  final _listeners = LinkedHashSet<VoidCallback>.identity();
  Completer<CancelReason>? _whenCancelledCompleter;
  CancelReason? _latchedReason;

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
    _whenCancelledCompleter ??= Completer<CancelReason>();
    ensureAttached();
    return _whenCancelledCompleter!.future;
  }

  @override
  VoidCallback addListener(VoidCallback onCancel) {
    if (reason != null) {
      onCancel();
      return _noop;
    }
    // Give each registration an independent identity so detaching one copy
    // preserves other registrations of the same callback.
    void wrapper() => onCancel();
    _listeners.add(wrapper);
    ensureAttached();
    if (_latchedReason != null && _listeners.remove(wrapper)) {
      onCancel();
      return _noop;
    }
    return () {
      if (_listeners.remove(wrapper) && _listeners.isEmpty) {
        maybeDetach();
      }
    };
  }

  void latch(CancelReason cancelReason) {
    if (_latchedReason != null) return;
    _latchedReason = cancelReason;
    detachUpstreams();
    final completer = _whenCancelledCompleter;
    _whenCancelledCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(cancelReason);
    }
    _dispatchCancelListeners(_listeners);
  }
}

final class _AnyCancelToken extends _LatchingCancelToken {
  _AnyCancelToken(List<CancelToken> tokens) : _tokens = tokens;

  List<CancelToken>? _tokens;
  List<VoidCallback>? _detaches;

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
    final detaches = <VoidCallback>[];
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
    if (_latchedReason != null ||
        _listeners.isNotEmpty ||
        _whenCancelledCompleter != null) {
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
  List<VoidCallback>? _detaches;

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
    final detaches = <VoidCallback>[];
    _detaches = detaches;
    for (final token in tokens) {
      detaches.add(token.addListener(_onBranchCancelled));
      if (_latchedReason != null) break;
    }
  }

  @override
  void maybeDetach() {
    if (_latchedReason != null ||
        _listeners.isNotEmpty ||
        _whenCancelledCompleter != null) {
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
    if (_latchedReason != null ||
        _listeners.isNotEmpty ||
        _whenCancelledCompleter != null) {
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

final class _SignalCancelToken extends _LatchingCancelToken {
  _SignalCancelToken(Signal<bool> predicate, this._signalReason)
    : _predicate = predicate;

  Signal<bool>? _predicate;
  final CancelReason _signalReason;
  bool _attached = false;

  @override
  CancelReason? pollReason() {
    final predicate = _predicate;
    if (predicate == null) return null;
    if (predicate.value) {
      latch(_signalReason);
      return _latchedReason;
    }
    return null;
  }

  void _onSignalChanged() {
    if (_latchedReason != null) return;
    final predicate = _predicate;
    if (predicate != null && predicate.value) {
      latch(_signalReason);
    }
  }

  @override
  void ensureAttached() {
    if (_latchedReason != null || _attached) return;
    final predicate = _predicate;
    if (predicate == null) return;
    _attached = true;
    predicate.addListener(_onSignalChanged);
    if (predicate.value) {
      latch(_signalReason);
    }
  }

  @override
  void maybeDetach() {
    if (_latchedReason != null ||
        _listeners.isNotEmpty ||
        _whenCancelledCompleter != null ||
        !_attached) {
      return;
    }
    _predicate?.removeListener(_onSignalChanged);
    _attached = false;
  }

  @override
  void detachUpstreams() {
    if (_attached) {
      _predicate?.removeListener(_onSignalChanged);
      _attached = false;
    }
    _predicate = null;
  }
}

final class _CancelTokenSignal<T> implements SignalBridge<T> {
  _CancelTokenSignal(this._token, this._select, {this.debugLabel});

  final CancelToken _token;
  final T Function(CancelToken token) _select;
  final _listeners = <SignalListener>[];
  VoidCallback? _detach;

  @override
  final String? debugLabel;

  @override
  Object get sourceIdentity => _token;

  @override
  T get value => _select(_token);

  @override
  void addListener(SignalListener listener) {
    if (_token.isCancelled) return;
    _listeners.add(listener);
    _detach ??= _token.addListener(_onCancelled);
  }

  void _onCancelled() {
    _detach = null;
    if (_listeners.isEmpty) return;
    final snapshot = List<SignalListener>.of(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }

  @override
  void removeListener(SignalListener listener) {
    _listeners.remove(listener);
    if (_listeners.isEmpty && _detach != null) {
      final detach = _detach!;
      _detach = null;
      detach();
    }
  }
}
