---
type: requirement
title: "Algebraic ValueListenable Composition — Requirements"
description: "Flutter ValueListenable adapter over pure-Dart Signal composition, safe memoization, automatic lifecycle, and glitch-free propagation."
tags: [runtime, listenable, algebra, flutter]
id_prefix: "RT-VL"
---

# Algebraic ValueListenable Composition — Requirements

[Design](spec.md) · [Known gaps](gap.md) · [Decision log](log.md)

## Problem Statement

Manual listener wiring and ad-hoc derived wrappers leak upstream subscriptions when disposal is missed.
They also recompute uncached derivations on repeated reads or unrelated updates and suffer diamond glitches when multiple derived paths recombine.

Flutter `ValueListenable<T>` **MUST** adapt the pure-Dart synchronous time-axis core in [Signal algebra](../core/requirements.md) as first-class algebraic expressions with zero duplicated propagation logic, shared coalescing batching (`ListenableBatch` -> `SignalBatch`, a synchronous deferred batch that flushes staged writes on return or throw without rollback), bidirectional `Signal<T>` bridging, automatic attach/detach lifecycle management, and widget selection.

## Scope

- Flutter `ValueListenable<T>` adapter layer extending the pure-Dart `fp_signal` core: derived `*ValueListenable` combinators inheriting `fp_signal` base classes and `BatchValueNotifier<T>` extending `MutableSignal<T>` while implementing `ValueNotifier<T>` and `BatchValueNotifiable<T>`.
- Pure algebraic composition over `ValueListenable<T>`: constant unit, functor transformation, multi-input tuple product (arity 2 through 8), record-spread mapping, equality deduplication, and Selective Applicative conditional branching (`SignalChoice`, `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, `OrElseValueListenable`, `.select`, `.branch`, `.choose`, `.when`, `.orElse`) delegating to [`R-UC-RT-SG-007`](../core/requirements.md#r-uc-rt-sg-007).
- Built-in `BatchValueNotifier<T>` exposing a non-writable native `ValueListenable<T>` `readOnly` view that also implements `Signal<T>`.
- An extensible batch-participant contract (`BatchValueNotifiable<T>`) extending `BatchSignalNotifiable<T>` and delegating `ListenableBatch.run` / `ListenableBatch.schedule` to `SignalBatch` so pure-Dart signals and Flutter listenables share one coalescing batch coordinator.
- Bidirectional zero-duplication bridges between `Signal<T>` and `ValueListenable<T>` (`asValueListenable()` and `asSignal()`) preserving identity, `readOnly` encapsulation, and shared-root diamond deduplication.
- Inherited reference-counted attach/detach lifecycle, version-aware memoization, and topological diamond glitch-freedom from [Signal algebra](../core/requirements.md), plus transparent `asSignal()` adaptation of plain external Flutter `ValueListenable<T>` sources.
- Static dependency-graph shape inspection (`ValueShapeGraph`) over `SignalShapeGraph` without activating listeners or unwrapping `readOnly` views.
- Declarative widget-injected view observation (`ValueListenableSelector` and `ValueListenableBuilder`) and property-tested algebraic law verification.
- Adapter overhead and widget-selector rebuild scaling verification over [R-UC-RT-SG-006](../core/requirements.md#r-uc-rt-sg-006).

## Out of Scope

- Asynchronous stream operators such as debounce, throttle, take, or async flat-mapping.
- Ambient global read tracking or hook-style view subscriptions.
- Mutable reactive collection types such as observable lists, maps, or sets.
- Dependency injection scope activation and rollback protocols (owned by [Runtime lifecycle](../../di/lifecycle/requirements.md)).

## User Stories

- <a id="r-us-rt-vl-001"></a>**R-US-RT-VL-001** — As a Flutter developer, I want to compose `ValueListenable<T>` values and pure-Dart `Signal<T>` sources using shared algebraic operators and read-only derived types, so that UI state adapts pure domain signals cleanly matching `fp_di`.
- <a id="r-us-rt-vl-002"></a>**R-US-RT-VL-002** — As a Flutter developer, I want derived `ValueListenable` expressions to share `fp_signal`'s memoization, diamond glitch-freedom, unified batching, and automatic subscription cleanup, so that UI rebuilds stay minimal and forgotten disposals cannot leak memory.
- <a id="r-us-rt-vl-003"></a>**R-US-RT-VL-003** — As an infrastructure maintainer, I want to inspect static dependency shapes without running listeners and verify algebraic laws via property tests, so that derived graphs stay predictable and diagnosable.

## Use Cases

- <a id="r-uc-rt-vl-001"></a>**R-UC-RT-VL-001** — Pure value construction and algebraic laws
  - Actor: library consumer
  - Trigger: constructing or combining derived observable expressions
  - Main flow:
    - Building or combining derived expressions **MUST NOT** allocate upstream subscriptions or invoke transform functions eagerly, and calling `asValueListenable()` or `asSignal()` on compatible or already-bridged instances **MUST** return cached views or unwrap direct bridges cleanly without extra notification hops.
    - For pure, referentially transparent transforms, composition **MUST** satisfy functor identity, functor composition, product associativity, unit elimination, and idempotent equality deduplication.
  - Alternative flows:
    - Reordering inputs through product combinators **MUST** preserve element order in the resulting tuple or spread transform.
  - Postconditions:
    - Derived declarations remain inert pure values until observed or read.

- <a id="r-uc-rt-vl-002"></a>**R-UC-RT-VL-002** — Automatic attach/detach lifecycle and source-notifier disposal
  - Actor: listener owner or mutable source notifier owner
  - Trigger: adding the first listener, removing the last listener, or disposing a source notifier
  - Main flow:
    - A derived expression **MUST** attach to its upstream sources only when its first listener registers, cascading upward through the dependency graph.
    - Removing the last listener **MUST** detach from all upstream sources automatically, returning upstream listener counts to zero.
    - Mutable source notifiers **MUST** expose a non-writable native read-only view and support explicit disposal that ignores subsequent writes and listener registrations.
  - Alternative flows:
    - Adding a listener again after full detachment **MUST** re-attach cleanly and resume synchronized updates.
    - Removing a listener after source disposal **MUST** be a safe no-op.
  - Postconditions:
    - Unobserved derived expressions retain zero active upstream subscriptions.

- <a id="r-uc-rt-vl-003"></a>**R-UC-RT-VL-003** — Safe memoization across attached and detached reads
  - Actor: reactive reader or downstream observer
  - Trigger: reading a derived value or updating an upstream source
  - Main flow:
    - While attached, repeated direct reads between upstream updates **MUST** return the cached result without re-evaluating the transform.
    - Equal recomputed outputs **MUST** retain the prior cached instance, keep the version unchanged, and suppress downstream notification.
    - While detached, repeated reads when upstream versions or input snapshots have not changed **MUST** return the cached result without retaining live upstream subscriptions.
  - Alternative flows:
    - When a mutable source notifier has no active listeners or attached dependents, writes **MUST** skip custom equality checks.
    - If a transform throws during evaluation, the exception **MUST** propagate without corrupting the prior valid cache or leaving internal flags dirty; if no valid cached value exists yet, the node **MUST** remain uninitialized and retry on the next read.
  - Postconditions:
    - Redundant recomputations and equal-value rebuilds are suppressed safely.

- <a id="r-uc-rt-vl-004"></a>**R-UC-RT-VL-004** — Topological diamond glitch-freedom and extensible coalescing batching
  - Actor: multi-source coordinator, upstream updater, or host batch participant
  - Trigger: an upstream change fanning through a diamond graph or multiple writes inside a coalescing batch
  - Main flow:
    - When one source reaches a downstream combination through multiple intermediate paths, the downstream node **MUST** evaluate and notify at most once per upstream change.
    - Inside a coalescing batch before flush begins, reads on a mutable source notifier **MUST** return its latest staged value, attached derived nodes **MUST** return their last committed cached snapshot, and detached derived reads **MUST** evaluate current staged inputs without committing staged results into their version-stamped cache.
    - Batched writes across built-in source notifiers and custom batch-participant observables **MUST** commit every scheduled rank-0 source before any rank-0 notification, and then flush each active derived node and listener at most once.
    - Reading an attached derived node during an active flush when an upstream version has advanced **MUST** return a freshly evaluated value, re-entrant writes **MUST** enqueue for the next flush wave, and a nested batch inside an active flush **MUST** hold its writes until that inner batch ends before merging them into the outer scheduler's next flush wave.
    - External host observables **MAY** implement the public batch-participant contract to customize staging, coalescing, and flush behavior while participating natively in coalescing batches, version-stamped memoization, and diamond glitch-freedom.
    - Plain external synchronous Flutter observables **MUST** adapt transparently via `asSignal()` and deduplicate by instance identity so diamonds over external `ValueListenable` sources are also glitch-free.
    - Cross-package compositions mixing pure-Dart `Signal<T>` sources and Flutter `ValueListenable<T>` nodes **MUST** share a single batch coordinator (`ListenableBatch` -> `SignalBatch`) so `ListenableBatch.run` and `SignalBatch.run` coalesce updates without torn intermediate snapshots.
  - Alternative flows:
    - If an exception is thrown inside a nested or outermost batch, batch depth **MUST** still restore cleanly and pending updates **MUST** flush once without rollback. The callback exception **MUST** propagate even if a listener throws during that flush.
    - A batch callback that returns a `Future` **MUST** be rejected with an `ArgumentError`, and the outermost batch **MUST** discard its staged writes instead of committing them.
    - If an exception is thrown during a flush or consecutive re-entrant flush waves exceed the bounded wave limit, the scheduler **MUST** raise an error on cycle exhaustion and reset flush state and pending queues cleanly so subsequent updates recover. Staged values that did not commit **MUST** be discarded, so they do not resurrect in a later batch.
  - Postconditions:
    - No active observer ever observes a torn intermediate combination across batched or diamond updates, and transient staged reads during a batch never poison detached caches.

- <a id="r-uc-rt-vl-005"></a>**R-UC-RT-VL-005** — Static dependency-graph shape inspection
  - Actor: maintainer, test suite, or diagnostic tool
  - Trigger: inspecting a derived expression's static structure
  - Main flow:
    - Every derived expression **MUST** expose its immutable upstream structure so tooling can compute root sources, graph depth, node count, diamond presence, and structured graph exports.
    - Root source inspection **MUST** preserve read-only view encapsulation and **MUST NOT** unwrap read-only views into writable source notifiers; when both a writable notifier and its read-only view (or a bridged `Signal<T>` view) appear in the same graph, static counts and exports **MUST** treat them as one underlying source node.
  - Alternative flows:
    - Cyclic constructions **MUST** be unrepresentable by immutable construction or rejected cleanly by shape inspection.
  - Postconditions:
    - Shape inspection runs with zero listener attachments and zero transform evaluations.

- <a id="r-uc-rt-vl-006"></a>**R-UC-RT-VL-006** — Widget-injected view observation and host integration
  - Actor: widget subtree or external host facade
  - Trigger: widget mount, source replacement, selector change, slice change, widget unmount, or host emitter read-only forwarding
  - Main flow:
    - Every built-in source notifier, read-only view, custom batch participant, and derived observable **MUST** work directly with Flutter's standard synchronous listenable builders while preserving static child reuse.
    - An inline selector widget **MUST** accept an injected observable source, project a selected slice, rebuild only when that slice changes, update listeners if the injected source swaps, re-evaluate the selected slice immediately when either the source or selector updates so reused widgets never render stale data, and detach synchronously on unmount.
  - Alternative flows:
    - A host application facade **MAY** either expose a source notifier's non-writable read-only view or implement the public batch-participant contract directly so consumers participate natively in batching and diamond deduplication without unsafe write access.
  - Postconditions:
    - Unmounted widgets retain no live listeners, static children do not rebuild needlessly, and host abstractions keep write encapsulation.

- <a id="r-uc-rt-vl-007"></a>**R-UC-RT-VL-007** — Selective Applicative conditional branching over `ValueListenable<T>`
  - Actor: Flutter developer
  - Trigger: constructing, observing, reading, or updating a conditional branch over `ValueListenable<T>` or bridged `Signal<T>` sources (`SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, `OrElseValueListenable`, `.select`, `.branch`, `.choose`, `.when`, `.orElse`)
  - Main flow:
    - Selective `ValueListenable` classes **MUST** extend their `fp_signal` `base class` counterparts and implement `SignalValueListenable<TOut>` with zero duplicated scheduling or ref-counting logic, inheriting [`R-UC-RT-SG-007`](../core/requirements.md#r-uc-rt-sg-007).
    - While attached, inactive Flutter `ValueListenable` branches (including plain `ValueNotifier` or `TextEditingController` inputs adapted via `.asSignal()`) **MUST** hold zero listeners from the selective node until selected, and branch switches inside `ListenableBatch.run` or `SignalBatch.run` **MUST** remain glitch-free.
    - `ValueShapeGraph.of` **MUST** report every declared branch as a static over-approximation while preserving original external `ValueListenable` sources and un-unwrapped `readOnly` views with zero listener attachments.
    - Re-exporting `SignalChoice`, `SignalLeft`, and `SignalRight` from `package:fp_listenable/fp_listenable.dart` **MUST** allow Flutter callers to construct selective choice expressions without a separate `fp_signal` import.
  - Alternative flows:
    - Disambiguating chaining extensions on `SignalValueListenable<SignalChoice<TLeft, TRight>>`, `SignalValueListenable<bool>`, and `SignalValueListenable<T?>` **MUST** resolve `.select`, `.branch`, `.choose`, `.when`, and `.orElse` cleanly when both `fp_signal` and `fp_listenable` are imported.
  - Postconditions:
    - Flutter widgets wired to selective observables rebuild only on active-branch updates or branch switches that change the output value, and inactive external listenables hold zero listeners.

## Verification

- <a id="v-t-rt-vl-001"></a>**V-T-RT-VL-001** `[test]` Given generated observable DAGs (arity 2 through 8) and random write sequences, when algebraic law checks run, then functor identity, functor composition, product associativity, unit elimination, and idempotent deduplication hold across all generated histories. Covers: `R-US-RT-VL-001`, `R-UC-RT-VL-001`.
- <a id="v-t-rt-vl-002"></a>**V-T-RT-VL-002** `[test]` Given derived graphs over built-in source notifiers (and their `readOnly` views), bridged `Signal<T>` views, and external observables, when built, listened to, detached, re-attached, and disposed, then zero upstream listeners attach at construction, first listener cascades attach upward, last listener removal cascades detach to zero, re-attach succeeds, `readOnly` views reject casts to writable or batch-participant types (`MutableSignal`, `BatchValueNotifier`, `BatchSignalNotifiable`, `BatchValueNotifiable`), and disposed notifiers ignore writes and late listener adds while keeping removals safe. Covers: `R-US-RT-VL-002`, `R-UC-RT-VL-002`.
- <a id="v-t-rt-vl-003"></a>**V-T-RT-VL-003** `[test]` Given attached and detached derived graphs (including multi-hop detached chains) with pure and throwing transforms plus custom equality predicates, when reads and writes repeat (including an initial-read transform throw), then cached values prevent duplicate evaluations, equal outputs retain prior instances and suppress notifications, unobserved writes skip custom equality, and transform exceptions leave prior caches intact or uninitialized for retry. Covers: `R-US-RT-VL-002`, `R-UC-RT-VL-003`.
- <a id="v-t-rt-vl-004"></a>**V-T-RT-VL-004** `[test]` Given multi-branch diamond graphs over built-in notifiers, custom batch-participant implementations, pure-Dart `Signal<T>` sources, and plain external `ValueListenable` sources plus nested coalescing batches (`ListenableBatch.run` and `SignalBatch.run`, including batch-time reads, transient write-and-revert sequences, mid-flush reads, re-entrant writes, nested re-entrant batches, mid-flush detachments, unbounded wave cycles, and thrown exceptions), when sources update, then staged values are readable inside the batch without poisoning detached caches, attached nodes keep committed snapshots until flush, rank-0 sources commit before derived recomputation, each active node evaluates and notifies at most once per wave, and batch/scheduler state recovers cleanly after exceptions or cycle errors. Covers: `R-US-RT-VL-002`, `R-UC-RT-VL-004`.
- <a id="v-t-rt-vl-005"></a>**V-T-RT-VL-005** `[test]` Given composed observable graphs (including graphs combining a writable notifier, its read-only view, and bridged `Signal<T>` views) with side-effect counters on transforms and mock source listeners, when static shape inspection and exports execute, then roots, depth, node count, and diamond flags match (treating a notifier and its views as one underlying node) while zero listeners attach, zero transforms execute, and read-only views stay encapsulated. Covers: `R-US-RT-VL-003`, `R-UC-RT-VL-005`.
- <a id="v-t-rt-vl-006"></a>**V-T-RT-VL-006** `[test]` Given Flutter widgets wired via standard listenable builders and inline selector widgets over built-in source notifiers, read-only views, bridged pure-Dart `Signal<T>` views, custom batch participants, and derived observables, when unrelated slices update, when the injected source swaps, when the selector updates on the same source, and when widgets unmount, then only matching slices rebuild, reused widgets immediately reflect the new selector, static child instances stay identical, and listeners detach synchronously on unmount. Covers: `R-US-RT-VL-002`, `R-UC-RT-VL-006`.
- <a id="v-t-rt-vl-007"></a>**V-T-RT-VL-007** `[test]` Given randomly generated derived DAGs over mixed writable, read-only, custom batch-participant, external, and constant sources with stateful command histories, when interleaved writes, nested coalescing batches, listener attach/detach, mid-flush pulls, re-entrant waves, source disposals, and static shape inspections execute, then every attached and detached read matches the pure reference model, evaluations and notifications occur at most once per wave, and unobserved listener counts stay zero. Covers: `R-US-RT-VL-001`, `R-US-RT-VL-002`, `R-UC-RT-VL-002`, `R-UC-RT-VL-003`, `R-UC-RT-VL-004`, `R-UC-RT-VL-005`.
- <a id="v-t-rt-vl-008"></a>**V-T-RT-VL-008** `[test]` Given the bounded finite-state TLA+ model of the shared push-pull scheduler, attach/detach lifecycle, detached memoization, and flush exception cleanup (shared with [V-T-RT-SG-007](../core/requirements.md#v-t-rt-sg-007)), when TLC explores all conforming, progress, witness, and fault-injected scenarios, then every safety invariant and fair progress property holds while every witness triggers and every negative control violates its expected property. Covers: `R-US-RT-VL-002`, `R-UC-RT-VL-002`, `R-UC-RT-VL-003`, `R-UC-RT-VL-004`.
- <a id="v-t-rt-vl-009"></a>**V-T-RT-VL-009** `[test]` Given equivalent pure-Dart `fp_signal` and Flutter `fp_listenable` chains and 50-layer diamonds plus a 100-row `ValueListenableSelector` widget tree, when adapter cost tests run in `test/cost_test.dart`, then `fp_listenable` preserves linear and near-linear scaling ([R-UC-RT-SG-006](../core/requirements.md#r-uc-rt-sg-006)) within generous bounds and single-row updates trigger only one extra selector rebuild per update. Covers: `R-US-RT-VL-002`, `R-UC-RT-VL-004`, `R-UC-RT-VL-006`.
- <a id="v-l-rt-vl-001"></a>**V-L-RT-VL-001** `[lint]` Given the spec topic and `fp_listenable` package, when strict spec validation, vocabulary checks, and static analysis run, then validation passes with zero warnings and `dart analyze` reports zero issues. Covers: `R-US-RT-VL-001`, `R-US-RT-VL-003`, `R-UC-RT-VL-005`.
- <a id="v-t-rt-vl-010"></a>**V-T-RT-VL-010** `[test]` Given `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, and `OrElseValueListenable` graphs over `BatchValueNotifier`, `readOnly` views, plain Flutter `ValueNotifier` or `TextEditingController` branches, and bridged `Signal<T>` inputs, when Selective Applicative laws (including distributivity), active-branch-only listener attachment and detachment, batched `ListenableBatch.run` branch switches, Flutter widget rebuild checks, and `ValueShapeGraph.of` inspection run over [`V-T-RT-SG-009`](../core/requirements.md#v-t-rt-sg-009), then Selective laws hold, inactive Flutter listenable branches retain zero listeners, batched switches trigger at most one widget rebuild, and `ValueShapeGraph.of` reports every static branch without attaching listeners. Covers: `R-US-RT-VL-001`, `R-US-RT-VL-002`, `R-US-RT-VL-003`, `R-UC-RT-VL-007`.
