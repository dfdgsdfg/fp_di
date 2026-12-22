// Pure-Dart IdentityKey species, free-monoid scoping, and zero-cost
// `extension type` domain keys.
//
//   dart run packages/fp_key/example/basic.dart
import 'package:fp_key/fp_key.dart';

/// Zero-cost domain key for tenants using hierarchical `/` scoping.
extension type const TenantKey._(IdentityKey _raw) implements IdentityKey {
  /// Creates a tenant root key from [tenantId].
  factory TenantKey(String tenantId) => TenantKey._(
    const ValueIdentityKey<String>('tenant') /
        ValueIdentityKey<String>(tenantId),
  );

  /// Derives a scoped resource key under this tenant.
  IdentityKey resource(String name) => _raw / ValueIdentityKey<String>(name);
}

/// Zero-cost phantom-typed DI/cache key over [TypedIdentityKey].
extension type const ApiTimeout(Duration duration) implements Duration {
  /// Dedicated typed key preventing erasure collisions with plain [Duration].
  static const key = TypedIdentityKey<ApiTimeout>.named('ApiTimeout');
}

/// Nominal execution lane extending [UniqueIdentityKey] (unique per instance).
final class JobLane extends UniqueIdentityKey {
  /// Creates a fresh nominal [JobLane] with optional [debugLabel].
  JobLane([super.debugLabel]);
}

void main() {
  // 1. Hierarchical `/` free monoid with prefix inspection & stripping.
  final acme = TenantKey('acme');
  final billing = acme.resource('billing');
  print('acme: $acme');
  print('billing: $billing');
  print('hasPrefix(acme): ${billing.hasPrefix(acme)}');
  print('stripPrefix(acme): ${billing.stripPrefix(acme)}');
  print('identity unit: ${IdentityKey.root / billing == billing}');

  // 2. Phantom-typed keys keep exact Dart types distinct.
  const intKey = TypedIdentityKey<int>.named('count');
  const numKey = TypedIdentityKey<num>.named('count');
  print('ApiTimeout.key: ${ApiTimeout.key} (type=${ApiTimeout.key.valueType})');
  print('intKey == numKey: ${intKey == numKey}');

  // 3. Nominal keys stay distinct even with identical debug labels.
  final laneA = JobLane('sync');
  final laneB = JobLane('sync');
  print('laneA == laneB: ${laneA == laneB}');
  print('scoped nominal: ${acme / laneA}');
}
