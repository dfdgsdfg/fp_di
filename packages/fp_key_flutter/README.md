# fp_key_flutter - Flutter LocalKey bridge for fp_key

**Congruent `IdentityKey` -> `LocalKey` projection and safe unwrapping. Excludes `GlobalKey` by type.**

`fp_key_flutter` projects pure-Dart [`fp_key`](https://pub.dev/packages/fp_key)
boundary keys (`IdentityKey`, `ValueIdentityKey`, `ObjectIdentityKey`,
`UniqueIdentityKey`, `ScopedIdentityKey`, `TypedIdentityKey`) onto Flutter
`LocalKey` slots on widgets, `Page`s, and `Navigator` entries while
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

| Input | Operation | Output / Guarantee |
|---|---|---|
| Any `IdentityKey` (`Root`, `Value`, `Object`, `Unique`, `Scoped`, `Typed`) | `.toLocalKey()` | Private `LocalKey` carrier satisfying `a == b <=> a.toLocalKey() == b.toLocalKey()` |
| `LocalKey` created by `.toLocalKey()` | `.tryToIdentityKey()` | Exact original `IdentityKey` (`k.toLocalKey().tryToIdentityKey() == k`) |
| External Flutter `LocalKey` (`ValueKey<T>`, `ObjectKey`, `UniqueKey`, custom `LocalKey`) | `.tryToIdentityKey()` | `null` (external Flutter keys are never fabricated into domain keys) |

- **`GlobalKey` excluded by type.** Only `LocalKey` exposes
  `.tryToIdentityKey()`. `GlobalKey` owns mutable framework `Element` and `State`
  handles rather than pure boundary identity.
- **Universal congruence.** Covariant `ValueIdentityKey<int>(1)` and
  `ValueIdentityKey<Object?>(1)` always project to equal `LocalKey`s, preventing
  accidental widget `State` resets.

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

- [`fp-key-flutter`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_key_flutter/skills/fp-key-flutter/SKILL.md) — `toLocalKey()` / `tryToIdentityKey()`, `LocalKey`-only boundary, and widget state preservation

```sh
dart run skills@ get
```

## Installation

```sh
flutter pub add fp_key_flutter
```
