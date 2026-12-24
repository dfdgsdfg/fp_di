---
name: fp-di-architecture
description: >-
  Declare and compose Dependency pairs, Components, TypedIdentityKey/collection
  bindings, and immutable Modules with fp_di. Use when structuring dependency
  graphs, overriding fakes in tests, stripping platform-specific bindings, or
  exporting static DiShapeGraph diagrams.
---

# `fp_di` Architecture & Module Composition

Use this model when declaring dependencies and editing `Module` values.

## Core Algebra

- **`Dependency<T>`** is an unexecuted `(create, dispose)` pair. Creating or
  combining dependencies runs nothing until a `Scope` activates them.
- **Activation runs forward; release runs backward**:
  `(c2, d2) · (c1, d1) = (c2 ∘ c1, d1 ∘ d2)`.
- Use `Dependency<T>` (no reads), `Dependency1`..`Dependency8` (multi-input
  factories), or combinator chains:
  - `Dependency.require<T>()` — required read of a published key.
  - `Dependency.maybe<T>()` — optional read (`null` when no publisher exists).
  - `.map(..., dispose: ...)` — chain another creation/release step.
  - `.lazy()` — defer allocation until first `Lazy<T>.force()`.
  - `(d1, d2).zip.mapN(...)` — combine records of dependencies.
  - Selective combinators (`DiChoice`/`DiLeft`/`DiRight`, `select`, `branch`,
    `choose`, `when`, `orElse`) — conditional `Under`/`Over` branching
    (`conditionalRequires`, `conditionalCollectionKeys`) that executes and
    disposes only the selected branch.

## Components, Keys, and Collections

- `Component<T>` publishes a `Dependency<T>` under `TypedIdentityKey<T>()` (or a named key).
- `Component.value(value: ...)` wraps an existing instance; `Component.effect(...)`
  attaches lifecycle side effects without publishing a lookup key.
- Contribute to multi-bindings with `DiSetKey<T>` or `DiMapKey<T>`. Collection
  reads expand to plain reads of member keys so every key keeps one binding per
  scope.
- Prefer zero-cost opaque `extension type` wrappers for typed `DiMapKey` IDs
  when distinguishing key domains.

## Immutable `Module` Editing

Combine modules with `+` or `Module.all([...])`, then inspect or transform them
as plain values before constructing any `Scope`:

- **Shape inspection**: `module.publishes`, `module.requires` (must be provided
  by ancestor scopes), and `module.reads` (including optional reads).
- **Testing overrides**: Prefer `appModule.overriddenBy(testFakes)` over blind
  replacement so misspelled or absent target keys fail immediately.
- **Platform/variant pruning**: Use `module.withoutRequiring(keys: {const TypedIdentityKey<Camera>()})`
  to strip branches transitively, and assert `module.requiring(keys: ...)` in tests.
- **Targeted edits**: `replacing`, `without`, `where`, `wherePrefix`,
  `withoutPrefix`, and `under` / `scoped` (use `localOnly: true` to isolate
  multi-instance feature modules while sharing external ancestor keys).
- **Static tooling**: Import `package:fp_di/tooling.dart` to render `DiShapeGraph`
  JSON or Mermaid diagrams (including `conditionalRequire` and
  `conditionalCollection` edges) without starting a `Scope`.

## Non-Goals

`fp_di` manages dependency instantiation and disposal order, not mutable UI or
domain state. Pair `fp_di` with `fp_signal` or `fp_listenable` for reactive values.
