---
type: log
title: "Boundary Identity Key Kernel — Decision Log"
description: "Accepted architectural decisions for fp_key and fp_key_flutter."
tags: [key, identity, flutter, log]
---

# Boundary Identity Key Kernel — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-22] decision | Separate IdentityKey equality species in pure Dart and restrict Flutter bridging to LocalKey

- Context: Boundary reconciliation across `fp_di`, `dangular_state_machine`, `dangular_router`, `dangular_overlay`, and Flutter widgets relied on ad-hoc keys with conflicting equality rules (`const` structural `DiKey` vs non-`const` nominal `CancelGroup`/`ExecutionLane` vs raw `String` route/overlay IDs).
- Decision: Introduce zero-dependency `packages/fp_key/` (`IdentityKey` ADT separating `RootIdentityKey`, `ValueIdentityKey<V>`, `ObjectIdentityKey`, `UniqueIdentityKey`, `ScopedIdentityKey`, and `TypedIdentityKey<T>`), add Flutter `LocalKey` extensions in `packages/fp_key_flutter/` explicitly excluding `GlobalKey`, bridge `DiKey<T>` in `dangular_fp_di`, and base `CancelGroup` and `ExecutionLane` on `UniqueIdentityKey`.
- Consequences: `fp_di` keeps its zero-dep pub.dev boundary intact, nominal vs structural identity bugs remain structurally impossible, and all `IdentityKey`s project cleanly onto Flutter `LocalKey`s without symbol collisions.
- References: [spec.md](spec.md), [workspace algebraic architecture](../../algebra/spec.md).

## [2026-12-22] decision | Adopt fp_key and fp_key_flutter directly inside fp_di, fp_path, fp_signal, and their Flutter adapters

- Context: Having `IdentityKey` bridged only via `dangular_fp_di` left `fp_di`, `fp_path`, and `fp_signal`/`fp_listenable` unable to expose uniform boundary keys without importing `dangular_*`, even though `fp_di` and `fp_signal` already depend on pure-Dart kernel packages (`fp_cancel`, `temporal_prop_core`).
- Decision: Depend on `fp_key` directly in `fp_di`, `fp_path`, and `fp_signal`, and on `fp_key_flutter` in `fp_di_flutter` and `fp_listenable`; remove the redundant `DiKeyIdentityBridge` in `dangular_fp_di`; and implement native `identityKey` getters on `DiKeyBase`, `RouteablePath`, `Signal`, and `SignalShapeNode`.
- Consequences: Every foundational pure-Dart and Flutter boundary exposes a single uniform `IdentityKey` / `LocalKey` contract without duplicate bridges; `fp_path` trades zero-dependency status for one pure-Dart `fp_key` dependency, and `fp_key`/`fp_key_flutter` become release prerequisites on `pub.dev` ahead of `fp_di`, `fp_signal`, and their Flutter adapters.
- References: [spec.md](spec.md), [path spec](../../path/core/spec.md).

## [2026-12-22] decision | Drop legacy scattered key abstractions and use fp_key directly across DI, Signal, Router, and Overlay

- Context: Keeping legacy key types (`DiKeyBase`, `DiKey<T>`, `DiKeyLocalKeyBridge`, raw `Object` `SignalBridge.sourceIdentity`, `String` `AppRoute.key`/`pageIdentity` with `'s$gen#'` prefixing, and `String` `OverlayRoute.id`) alongside `.identityKey` translation getters duplicated boundary concepts and retained string-delimiter parsing.
- Decision: Make `TypedIdentityKey<T>` a `base class` with default/named `const` constructors and `mapType<R>`, drop `DiKeyBase`/`DiKey<T>`/`DiKeyLocalKeyBridge` in `fp_di` and `fp_di_flutter` (subclassing `TypedIdentityKey` for `DiCollectionKey`/`DiMapEntryKey` and `UniqueIdentityKey` for internal set contributions), type `SignalBridge.sourceIdentity` as `UniqueIdentityKey`, and replace `AppRoute.key`, `RouterState.pageIdentityAt`, `PopRouterEvent.forPage`, and `OverlayRoute.key`/pop events with `IdentityKey` (`hasPrefix`/`stripPrefix`/`toLocalKey`) directly.
- Consequences: Zero key-translation layers remain across the workspace; all DI, path, signal, state-machine, router, overlay, and Flutter `LocalKey` boundaries share one unified `fp_key` algebra.
- References: [spec.md](spec.md), [lifecycle spec](../../di/lifecycle/spec.md), [router spec](../../router/core/spec.md), [overlay spec](../../router/overlay/spec.md).

## [2026-12-22] decision | Prepare fp_key and fp_key_flutter 0.1.0 release with bundled Agent Skills and extension-type guidance

- Context: Direct adoption of `fp_key` across `fp_di`, `fp_path`, `fp_signal`, `fp_di_flutter`, and `fp_listenable` made `fp_key` and `fp_key_flutter` `0.1.0` pub.dev release prerequisites ahead of dependent packages, and `packages/fp_key/` and `packages/fp_key_flutter/` needed `README.md`, `CHANGELOG.md`, `LICENSE`, `topics`, bundled Agent Skills, example tests, and CI/release workflows.
- Decision: Add `README.md`, `CHANGELOG.md`, `LICENSE`, pubspec `topics`, `fp-key-identity` and `fp-key-flutter` Agent Skills, `fp_key_flutter/test/example_test.dart`, `.github/workflows/publish_fp_key.yml`, and `.github/workflows/publish_fp_key_flutter.yml`; integrate `fp_key` and `fp_key_flutter` into `.github/workflows/ci.yml` (`checks` and `minimum-sdk`); and synchronize `specs/` references to `TypedIdentityKey<T>` and `IdentityKey`.
- Consequences: `fp_key` passes `dart pub publish --dry-run` with clean metadata, CI tests both packages against minimum and current SDKs, and package skills and specs reflect `extension type` key conventions without legacy `DiKey` wording.
- References: [spec.md](spec.md), [root README](../../../README.md), [CI](../../../.github/workflows/ci.yml).

## [2026-12-22] decision | Add O(n) IdentityKey.fromSegments factory in fp_key 0.1.1

- Context: Multi-segment key builders (`RouteablePath.identityKey`) chained `key = key / seg` inside loops, causing O(n^2) list copying across segments and query slots.
- Decision: Add `factory IdentityKey.fromSegments(Iterable<IdentityKey> segments)` on `IdentityKey` (`fp_key 0.1.1`) to flatten nested `ScopedIdentityKey`s and skip `RootIdentityKey` in a single O(n) allocation pass.
- Consequences: Consumers such as `fp_path` assemble arbitrarily nested scoped keys in O(n) while keeping canonical monoid equivalence with `/`.
- References: [spec.md](spec.md), [path spec](../../path/core/spec.md).

## [2026-12-22] decision | Use private _IdentityLocalKey carrier with toLocalKey() and nullable tryToIdentityKey() in fp_key_flutter 0.2.0

- Context: Direct `ValueIdentityKey<V>` -> `ValueKey<V>` projection violated equivalence because `ValueIdentityKey<int>(1) == ValueIdentityKey<Object?>(1)` while `ValueKey<int>(1) != ValueKey<Object?>(1)`, calling `toIdentityKey()` on an upcast `LocalKey` erased `T`, and synthesizing `ValueIdentityKey<LocalKey>` from external Flutter keys leaked Flutter types into the pure-Dart key domain.
- Decision: Replace `ValueKey<V>` / `ObjectKey` direct projection and remove `ValueKeyIdentityBridge<T>` in `fp_key_flutter 0.2.0`, using a private `_IdentityLocalKey` wrapper for `toLocalKey()` and returning `IdentityKey?` from `LocalKey.tryToIdentityKey()` (`null` for external Flutter `LocalKey`s).
- Consequences: `a == b <=> a.toLocalKey() == b.toLocalKey()` and `k.toLocalKey().tryToIdentityKey() == k` hold for all `IdentityKey` variants, external Flutter keys never enter the domain key algebra, and `ValueIdentityKey<int>(1).toLocalKey()` no longer equals raw `ValueKey<int>(1)`.
- References: [spec.md](spec.md), [requirements.md](requirements.md).
