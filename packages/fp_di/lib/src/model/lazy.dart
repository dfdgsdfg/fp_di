import 'dart:async';

/// A value created on first use and owned by the component that made it.
///
/// Created by [Dependency.lazy]. A failed acquisition is reported to the caller
/// and not cached, so a later [force] retries; it never deactivates the owner.
///
/// {@category Dependency}
abstract interface class Lazy<A> {
  /// Whether the value is currently created.
  bool get isCreated;

  /// Creates the value on the first call; concurrent and later calls share that
  /// result.
  ///
  /// Throws `DisposedLazyException` after the disposal of the owner is
  /// requested. An acquisition in flight at the request continues, and the
  /// release of the owner awaits it; it throws `DisposedLazyException` when
  /// it settles after that release began.
  Future<A> force();
}
