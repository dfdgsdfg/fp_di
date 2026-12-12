import 'dart:async';

import '../../model/cancellation.dart';

/// Why the runtime canceled a token. Not part of the public API.
enum CancelReason {
  /// The disposal of the owner was requested.
  owner,

  /// The withdrawal of a publisher that the activation reads was requested.
  withdrawal,

  /// The active activation started to deactivate.
  deactivation,

  /// A step of the region failed; its rollback follows.
  failure,
}

/// A [CancellationToken] that its owner cancels, for code that calls a
/// cancelable function itself, such as a test.
///
/// The runtime cancels the tokens of activations on its own; a controller is
/// for the other side, like a `StreamController` for a stream.
///
/// {@category Dependency}
final class CancellationController {
  final CancellationSource _source = CancellationSource();

  /// The token to pass to the cancelable function.
  CancellationToken get token => _source.token;

  /// Whether [cancel] was called.
  bool get isCanceled => _source.isCanceled;

  /// Cancels [token]. Safe to call more than once.
  void cancel() => _source.cancel(CancelReason.owner);
}

final class _SourceCancellationToken implements CancellationToken {
  const _SourceCancellationToken(this._source);

  final CancellationSource _source;

  @override
  bool get isCanceled => _source.isCanceled;

  @override
  Future<void> get whenCanceled => _source.whenCanceled;
}

/// The runtime's side of a [CancellationToken]. Not part of the public API.
final class CancellationSource implements CancellationToken {
  /// Read-only view hiding mutation methods from downstream callers.
  late final CancellationToken token = _SourceCancellationToken(this);

  /// The completers of [whenCanceled] that wait for the cancellation, one for
  /// each zone that asked. A completer completes by a microtask of the zone
  /// that created it, so a listener of another zone cannot share it: that zone
  /// can be dead when the cancellation comes.
  Map<Zone, Completer<void>>? _waiters;
  bool _canceled = false;

  /// A token for a child region: canceled when [parent] is, or on its own.
  CancellationSource.child(CancellationToken parent) {
    if (parent.isCanceled) {
      cancel(CancelReason.owner);
    } else {
      unawaited(parent.whenCanceled.then((_) => cancel(CancelReason.owner)));
    }
  }

  /// A token for a root region.
  CancellationSource();

  /// The reason of the first cancellation, or null.
  CancelReason? reason;

  @override
  bool get isCanceled => _canceled;

  @override
  Future<void> get whenCanceled => _canceled
      ? Future<void>.sync(() {})
      : (_waiters ??= <Zone, Completer<void>>{})
            .putIfAbsent(Zone.current, Completer<void>.new)
            .future;

  /// Cancels the token for [why]. Safe to call more than once; the first
  /// reason stays.
  void cancel(CancelReason why) {
    if (_canceled) return;
    reason = why;
    _canceled = true;
    final waiters = _waiters?.values.toList();
    _waiters = null;
    if (waiters == null) return;
    for (final waiter in waiters) {
      waiter.complete();
    }
  }
}
