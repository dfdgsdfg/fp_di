import 'dart:async';

/// Whether the activation that runs a `Dependency` is canceled.
///
/// The runtime cancels the token of an activation when the disposal of its
/// owner is requested, and when an active activation starts to deactivate.
/// The token changes from not canceled to canceled at most once.
/// [isCanceled] changes at that moment; [whenCanceled] listeners run later,
/// like any Dart future listener, and the runtime does not wait for them.
///
/// Read it with `Dependency.cancellation()`. A cooperative `create` stops its
/// work when the token is canceled; the runtime checks the token between steps
/// anyway, so a `create` that ignores it only delays its own settlement.
///
/// To call such a `create` outside the runtime, for example in a unit test,
/// pass [CancellationToken.none] or the token of a `CancellationController`.
///
/// {@category Dependency}
abstract interface class CancellationToken {
  /// A token that is never canceled.
  static final CancellationToken none = _NeverCanceled();

  /// Whether the activation is canceled.
  bool get isCanceled;

  /// Completes once when the activation is canceled. It never completes with
  /// an error, so it can be an abort trigger, such as the `abortTrigger` of a
  /// `package:http` `AbortableRequest`.
  Future<void> get whenCanceled;
}

final class _NeverCanceled implements CancellationToken {
  static final Future<void> _never = Completer<void>().future;

  @override
  bool get isCanceled => false;

  @override
  Future<void> get whenCanceled => _never;
}
