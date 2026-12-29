import 'package:flutter/foundation.dart';
import 'package:fp_di/contract.dart';

/// The keys whose nodes the state of a `ScopeProvider` compares at each
/// transition of the runtime.
///
/// The library `fp_di_flutter` does not export this interface. A test of the
/// package reads it through the state of a `ScopeProvider`.
abstract interface class WatchedKeys {
  /// The keys that the provider compares now.
  @visibleForTesting
  Set<TypedIdentityKey<Object?>> get debugWatchedKeys;
}
