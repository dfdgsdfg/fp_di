---
name: fp-key-identity
description: >-
  Choose and compose boundary IdentityKey variants (ValueIdentityKey,
  ObjectIdentityKey, UniqueIdentityKey, ScopedIdentityKey, TypedIdentityKey),
  hierarchical / scoping, and zero-cost extension type domain keys with
  fp_key in pure Dart. Use when designing DI keys, route/overlay identities,
  nominal lanes, or prefix-scoped caches without string delimiters.
---

# `fp_key` Boundary Identity Keys

Use explicit equality species and free-monoid `/` scoping instead of raw
`String` identifiers or string prefix parsing.

## Choosing the Right `IdentityKey` Species

- **`ValueIdentityKey<V>`**: Structural `==` on `value` (supports `const`). Use
  for route segment names, slot IDs, or indices; project with `.mapValue<R>` to
  retain reified `<V>`.
- **`ObjectIdentityKey`**: Reference `identical` on arbitrary object handles.
- **`UniqueIdentityKey`**: Nominal allocation identity via non-`const`
  constructor (`JobLane('sync') != JobLane('sync')`). Subclass (`final class` /
  `base class`) for cancel groups, execution lanes, and reactive node tokens.
- **`TypedIdentityKey<T>`**: Phantom type slot preserving exact `runtimeType`
  (`TypedIdentityKey<int>() != TypedIdentityKey<num>()`). Derive qualified
  typed handles without erasing `<T>` via `namespace.typed<T>()`,
  `typedKey.scoped(qualifier)`, and `typedKey.under(prefix)`. Subclass as
  `final`/`base class` when building domain collections (such as `DiSetKey<T>`).
- Never rely on cross-species equality: all six `IdentityKey` variants are
  pairwise disjoint under `==`.

## Free-Monoid `/` Scoping & Prefix Stripping

- Compose nested scopes with `/`: `IdentityKey.root` is the two-sided unit, and
  `ScopedIdentityKey` flattens associatively (`(a / b) / c == a / (b / c)`).
- When assembling a multi-segment key from a loop or list (`n >= 2`), prefer
  `IdentityKey.fromSegments(segments)` for O(n) single-pass allocation instead
  of repeated `key = key / segment`.
- Test prefixes with `key.hasPrefix(prefix)` and peel prefixes with
  `key.stripPrefix(prefix)` (returns `IdentityKey.root` on exact match, `null`
  when absent) instead of encoding `'s$gen#'` string delimiters.

## Zero-Cost `extension type` Domain Keys & Erasure Rules

- Prefer `extension type const MyKey._(IdentityKey _raw) implements IdentityKey`
  for domain wrappers over `ValueIdentityKey` or `ScopedIdentityKey`.
- For typed slots over an `extension type` wrapping a core scalar (`bool`,
  `int`, `double`, `num`, `String`, `BigInt`, `DateTime`, `Duration`, `Uri`,
  `Symbol`, `RegExp`, `Object`) or generic collection (`List<T>`, etc.), ALWAYS
  attach a non-root qualifier (`const TypedIdentityKey<ApiTimeout>.named('ApiTimeout')`)
  because Dart erases the extension type at runtime (`runtimeType` becomes the
  representation type).

## Contract Layer Isolation

- Import `package:fp_key/contract.dart` (or `package:fp_key/fp_key.dart`) in
  pure-Dart domain and contract layers; `fp_key` has zero runtime dependencies.
- Use `fp_key_flutter` only at Flutter widget/page boundaries to convert
  between `IdentityKey` and `LocalKey`.
