# fp_key - Algebraic boundary identity keys for Dart

**Explicit equality species. Free-monoid scoping. Zero-dependency pure Dart.**

`fp_key` separates structural value keys, object reference handles, nominal
allocation tokens, canonical `/` path prefixes, and phantom type tags behind a
sealed `IdentityKey` ADT without Flutter dependencies.

```dart
import 'package:fp_key/fp_key.dart';

extension type const TenantKey._(IdentityKey _raw) implements IdentityKey {
  factory TenantKey(String id) => TenantKey._(
    const ValueIdentityKey<String>('tenant') / ValueIdentityKey<String>(id),
  );

  IdentityKey resource(String name) => _raw / ValueIdentityKey<String>(name);
}

extension type const ApiTimeout(Duration value) implements Duration {
  static const key = TypedIdentityKey<ApiTimeout>.named('ApiTimeout');
}

final class JobLane extends UniqueIdentityKey {
  JobLane([super.debugLabel]);
}

void main() {
  final billing = TenantKey('acme').resource('billing');
  assert(billing.hasPrefix(TenantKey('acme')));
  assert(billing.stripPrefix(TenantKey('acme')) == const ValueIdentityKey('billing'));
  assert(JobLane('sync') != JobLane('sync'));
  assert(const TypedIdentityKey<int>.named('count') != const TypedIdentityKey<num>.named('count'));
  print('apiTimeout=${ApiTimeout.key}');
}
```

The package has zero runtime dependencies (`dependencies: {}`) and does not
import Flutter.

## Primitives

| Variant | Equality | Role |
|---|---|---|
| `IdentityKey.root` (`RootIdentityKey`) | Type singleton | Two-sided identity element of `/` scoping (`segments == []`) |
| `ValueIdentityKey<V>` | Structural `==` on `value` | Value-keyed slots and `const` identifiers; exposes `mapValue<R>` |
| `ObjectIdentityKey` | Reference `identical` on `value` | Identity for mutable or arbitrary object handles |
| `UniqueIdentityKey` | Allocation `identical` (non-`const`) | Nominal tokens (`CancelGroup`, `ExecutionLane`, signal sources) |
| `ScopedIdentityKey` | Structural element-wise equality | Canonical flattened sequence of 2+ `IdentityKey` segments via `/` |
| `TypedIdentityKey<T>` | Exact `runtimeType` (`T`) + `key` | Phantom-typed DI and scope slots (`const TypedIdentityKey()`, `.named(...)`, `.typed<T>()`, `.scoped()`, `.under()`, `mapType<R>`) |

## Key guarantees

- **Pairwise disjoint equality species.** Value, object reference, nominal
  allocation, scoped path, root, and phantom-typed keys never compare equal
  across variants.
- **Canonical `/` free monoid & $O(n)$ batch construction.**
  `(IdentityKey, /, IdentityKey.root)` satisfies left/right identity, canonical
  flattening associativity (`(a / b) / c == a / (b / c)`), and exact prefix
  stripping (`(p / q).stripPrefix(p) == q`). Prefer
  `IdentityKey.fromSegments(segments)` when building a key from 3 or more
  segments in one pass. Mechanized in Lean 4 at
  [`IdentityKey.lean`](https://github.com/dfdgsdfg/fp_di/blob/main/verification/lean/Verification/Key/IdentityKey.lean).
- **Exact phantom types & erasure naming rule.** `TypedIdentityKey<T>` checks
  exact `runtimeType` (`TypedIdentityKey<int>() != TypedIdentityKey<num>()`).
  Derive qualified typed keys without losing `<T>` via `.typed<T>()`,
  `.scoped(qualifier)`, and `.under(prefix)` (`(a / b).typed<T>() == a.typed<T>().scoped(b)`).
  Because Dart erases `extension type`s at runtime, give scalar or erased
  collection `extension type` keys a non-root qualifier such as `.named(...)`.
- **Zero-cost `extension type` domain keys.** Wrap `IdentityKey`,
  `ValueIdentityKey`, or `TypedIdentityKey<T>` in `extension type const` for
  type-safe domain APIs with zero wrapper allocation.

## Examples

Each script in [`example/`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_key/example)
runs standalone on the Dart VM:

| Example | Shows |
|---|---|
| [`basic.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_key/example/basic.dart) | `TenantKey` hierarchical `/`, `hasPrefix`/`stripPrefix`, `TypedIdentityKey` over `extension type`, and nominal `UniqueIdentityKey` |

```sh
dart run --enable-asserts example/basic.dart
```

## Learn more

- **Core specification**: [`specs/key/core/spec.md`](https://github.com/dfdgsdfg/fp_di/blob/main/specs/key/core/spec.md)
- **Flutter adapter**: [`fp_key_flutter`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_key_flutter) bridges `IdentityKey` bidirectionally to Flutter `LocalKey`
- **Lean 4 proof**: [`IdentityKey.lean`](https://github.com/dfdgsdfg/fp_di/blob/main/verification/lean/Verification/Key/IdentityKey.lean)

## Agent Skills

`fp_key` ships a Dart `package:skills`-compliant Agent Skill under `skills/`:

- [`fp-key-identity`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_key/skills/fp-key-identity/SKILL.md) — choosing `IdentityKey` species, `/` free-monoid scoping, and zero-cost `extension type` keys

```sh
dart run skills@ get
```

## Installation

```sh
dart pub add fp_key
```
