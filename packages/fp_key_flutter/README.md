# fp_key_flutter - Flutter LocalKey bridge for fp_key

**Bidirectional `IdentityKey` ↔ `LocalKey` projection. Excludes `GlobalKey` by type.**

`fp_key_flutter` connects pure-Dart [`fp_key`](https://pub.dev/packages/fp_key)
boundary keys (`IdentityKey`, `ValueIdentityKey`, `ObjectIdentityKey`,
`UniqueIdentityKey`, `ScopedIdentityKey`, `TypedIdentityKey`) directly to
Flutter `LocalKey` slots on widgets, `Page`s, and `Navigator` entries while
re-exporting `package:fp_key/fp_key.dart`.

```dart
import 'package:flutter/material.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';

extension type const TabItemKey._(IdentityKey _raw) implements IdentityKey {
  factory TabItemKey(String section, int index) => TabItemKey._(
    const ValueIdentityKey<String>('tab') /
        ValueIdentityKey<String>(section) /
        ValueIdentityKey<int>(index),
  );
}

Widget buildTab(TabItemKey tabKey) => ListTile(
  key: tabKey.toLocalKey(),
  title: Text('$tabKey'),
);
```

## Mapping & guarantees

| `IdentityKey` | Flutter `LocalKey` | Round-trip via `.toIdentityKey()` |
|---|---|---|
| `ValueIdentityKey<V>` | `ValueKey<V>` (preserves `<V>`) | `ValueIdentityKey<V>` |
| `ObjectIdentityKey(LocalKey k)` | Unwrapped `k` directly | `ObjectIdentityKey(k)` (for `UniqueKey`) / custom `LocalKey` |
| `ObjectIdentityKey(obj)` | `ObjectKey(obj)` | `ObjectIdentityKey(obj)` |
| `UniqueIdentityKey` | `ObjectKey(token)` | `UniqueIdentityKey` (identical instance) |
| `RootIdentityKey` / `ScopedIdentityKey` / `TypedIdentityKey` | `ValueKey<IdentityKey>` | Exact original `IdentityKey` |

- **`GlobalKey` excluded by type.** Only `LocalKey` exposes `.toIdentityKey()`.
  `GlobalKey` owns mutable framework `Element` and `State` handles rather than
  pure boundary identity.
- **Generic `ValueKey<T>` parity.** Calling `.toIdentityKey()` on a statically
  typed `ValueKey<T>` returns `ValueIdentityKey<T>` preserving `T`.

## Examples

Each file in [`example/`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_key_flutter/example)
is a Flutter app run inside widget tests:

| Example | Shows |
|---|---|
| [`main.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_key_flutter/example/main.dart) | Zero-cost `extension type TabItemKey` keyed onto `StatefulWidget` items with `.toLocalKey()` |

```sh
flutter test packages/fp_key_flutter/test
```

## Learn more

- **Core key kernel**: [`fp_key`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_key)
- **Specification**: [`specs/key/core/spec.md`](https://github.com/dfdgsdfg/fp_di/blob/main/specs/key/core/spec.md)

## Agent Skills

`fp_key_flutter` ships a Dart `package:skills`-compliant Agent Skill under
`skills/`:

- [`fp-key-flutter`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_key_flutter/skills/fp-key-flutter/SKILL.md) — `toLocalKey()` / `toIdentityKey()` round-trips, `LocalKey`-only boundary, and widget state preservation

```sh
dart run skills@ get
```

## Installation

```sh
flutter pub add fp_key_flutter
```
