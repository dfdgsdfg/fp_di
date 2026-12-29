import 'dart:async';

import '../../model/exception.dart';
import '../../model/lazy.dart';

/// The dispose function of one lease.
typedef DisposeFunction = FutureOr<void> Function();

/// A value paired with the function that disposes it. Internal to the runtime.
final class Lease<A> {
  /// Creates a lease of [value] that [dispose] releases.
  const Lease({required this.value, required this.dispose});

  /// The value of the lease.
  final A value;

  /// The function that releases [value].
  final DisposeFunction dispose;
}

/// Runs [create] and pairs its value with [dispose]. Only the runtime calls
/// it. Without [dispose], the lease disposes nothing.
FutureOr<Lease<A>> createLease<A>(
  FutureOr<A> Function() create,
  FutureOr<void> Function(A value)? dispose,
) {
  final result = create();
  if (result is Future<A>) {
    return result.then(
      (value) => Lease<A>(
        value: value,
        dispose: dispose == null ? _releaseNothing : () => dispose(value),
      ),
    );
  }
  return Lease<A>(
    value: result,
    dispose: dispose == null ? _releaseNothing : () => dispose(result),
  );
}

/// Runtime holder backing a [Lazy] value created by `Dependency.lazy`.
final class LazyHolder<A> implements Lazy<A> {
  /// Creates a holder whose first [force] invokes [create].
  LazyHolder(this._create, this._ownerDisposalRequested, this._ownerReleasing);

  Future<Lease<A>> Function()? _create;

  /// Whether the disposal of the owner was requested. A hold can delay the
  /// release long after the request.
  bool Function()? _ownerDisposalRequested;

  /// Whether the owning activation started releasing or was canceled, which
  /// aborts any in-flight acquisition settlement.
  bool Function()? _ownerReleasing;
  Lease<A>? _lease;

  /// The result that concurrent callers of [force] share while [_acquiring].
  /// After the acquisition settles it is stale, and no call reads it again:
  /// a call waits on a future of the zone that created it, and that zone can
  /// be dead by then.
  Future<A>? _pending;

  /// Whether an acquisition runs: it started and has not settled yet.
  bool _acquiring = false;
  bool _released = false;

  /// Rollback failures of a creation that settled after the release began.
  final List<DisposeFailure> _releaseFailures = <DisposeFailure>[];

  bool get _ownerClosed =>
      _released || (_ownerDisposalRequested?.call() ?? true);

  bool get _isReleasing => _released || (_ownerReleasing?.call() ?? true);

  @override
  bool get isCreated => _lease != null;

  @override
  Future<A> force() {
    if (_ownerClosed) {
      return Future<A>.error(const DisposedLazyException());
    }
    if (_acquiring) return _pending!;
    final lease = _lease;
    if (lease != null) return Future<A>.sync(() => lease.value);
    _acquiring = true;
    return _pending = _acquire();
  }

  Future<A> _acquire() async {
    final create = _create;
    if (create == null) throw const DisposedLazyException();
    final Lease<A> lease;
    try {
      lease = await create();
    } on Object catch (error) {
      _pending = null;
      _acquiring = false;
      // A creation in flight when the owner was released reports that to
      // the caller; its rollback failures go to the release instead.
      if (_isReleasing) {
        if (error is ActivationException) {
          _releaseFailures.addAll(error.rollbackFailures);
        } else if (error is ActivationCanceledException) {
          _releaseFailures.addAll(error.rollbackFailures);
        }
        throw const DisposedLazyException();
      }
      rethrow;
    }
    // Ownership stays here until [release], which awaits this settlement.
    _lease = lease;
    _create = null;
    _acquiring = false;
    if (_isReleasing) throw const DisposedLazyException();
    return lease.value;
  }

  /// Releases the acquired value and aggregates any dispose failure.
  Future<void> release() async {
    if (_released) return;
    _released = true;
    final pending = _pending;
    if (pending != null) {
      try {
        // An acquisition in flight settles first. A settled one has a stale
        // future, so the release takes one hop on a fresh future instead.
        await (_acquiring ? pending : Future<void>.sync(() {}));
      } on Object {
        // Reported to the caller of force; release below covers any lease.
      }
      _pending = null;
    }
    _create = null;
    _ownerDisposalRequested = null;
    _ownerReleasing = null;
    final disposeFailures = <DisposeFailure>[..._releaseFailures];
    _releaseFailures.clear();
    final lease = _lease;
    _lease = null;
    if (lease != null) {
      try {
        await lease.dispose();
      } on DisposeException catch (failure) {
        disposeFailures.addAll(failure.disposeFailures);
      } on Object catch (error, stackTrace) {
        disposeFailures.add(DisposeFailure('Lazy', error, stackTrace));
      }
    }
    // The owner's teardown aggregates these with its other releases.
    if (disposeFailures.isNotEmpty) throw DisposeException(disposeFailures);
  }
}

void _releaseNothing() {}

/// Runs every release callback in [releases], collecting all failures.
Future<List<DisposeFailure>> releaseLeases(
  String owner,
  Iterable<DisposeFunction> releases,
) async {
  final disposeFailures = <DisposeFailure>[];
  for (final release in releases) {
    try {
      await release();
    } on DisposeException catch (failure) {
      disposeFailures.addAll(failure.disposeFailures);
    } on Object catch (error, stackTrace) {
      disposeFailures.add(DisposeFailure(owner, error, stackTrace));
    }
  }
  return disposeFailures;
}
