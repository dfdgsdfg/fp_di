---
type: requirement
title: "Algebraic Signal Composition — Requirements"
description: "Pure-Dart synchronous time-axis type, algebraic composition, safe memoization, automatic lifecycle, and glitch-free propagation."
tags: [runtime, signal, algebra, dart]
id_prefix: "RT-SG"
---

# Algebraic Signal Composition — Requirements

[Design](spec.md) · [Known gaps](gap.md) · [Decision log](log.md)

## Problem Statement

Dart standard libraries provide synchronous pull sequences (`Iterable<T>`), single asynchronous values (`Future<T>`), and asynchronous event streams (`Stream<T>`), leaving synchronous time-varying values (`Time -> T`, synchronous read plus synchronous push notification) without a pure-Dart first-class type.
Manual listener wiring and ad-hoc derived wrappers leak upstream subscriptions when disposal is missed, recompute uncached derivations redundantly, and suffer diamond glitches when multiple derived paths recombine.

Pure-Dart synchronous time-varying observables **MUST** exist as a first-class algebraic abstraction (`Signal<T>`) independent of Flutter, with safe memoization, automatic attach/detach lifecycle management, glitch-free batched propagation, and extensible base types for platform adapters.

## Scope

- Pure-Dart synchronous time-axis interface (`Signal<T>`) with zero Flutter dependency and method signatures compatible with Flutter `ValueListenable<T>` (`value`, `addListener`, `removeListener`).
- Pure algebraic composition: constant unit, functor transformation, multi-input tuple product (arity 2 through 8), record-spread mapping, equality deduplication, and Selective Applicative conditional branching (`SignalChoice`, `SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`, `.select`, `.branch`, `.choose`, `.when`, `.orElse`) with static rank/shape over-approximation and dynamic active-branch-only subscriptions.
- Subclassable `base` derived classes and built-in mutable source signals (`MutableSignal<T>`) exposing a stable non-writable `readOnly` view, allowing platform adapters such as `fp_listenable` to inherit one engine without duplication.
- Extensible batch-participant contract (`BatchSignalNotifiable<T>`) and a synchronous deferred coalescing batch coordinator (`SignalBatch`) with commit-before-notify semantics. A batch flushes its staged writes on return or throw without rollback.
- Automatic reference-counted `0->1` / `1->0` upstream lifecycle with zero subscriptions allocated before first observation.
- Version-aware memoization across attached and detached reads, including multi-hop detached validation and non-poisoning reads inside active batches.
- Topological push-pull propagation with diamond glitch-freedom, mid-flush on-demand pulls, re-entrant next-wave promotion, bounded wave protection, and exception-safe flush recovery.
- Transparent adaptation and instance-identity deduplication of plain external `Signal<T>` implementations.
- Static dependency-graph shape inspection (`SignalShapeGraph`) without activating listeners or evaluating transforms.
- Bounded asymptotic scaling for listener fan-out, topological propagation, detached validation, and static graph inspection, backed by cost-bound tests in `test/cost_test.dart`.
- Property-tested algebraic laws, stateful model-based property verification, and TLA+ formal model verification of the scheduler.

## Out of Scope

- Flutter SDK types, `ValueListenable` / `ValueNotifier` bridges, and Flutter widget bindings (owned by [ValueListenable algebra](../listenable/requirements.md)).
- Asynchronous stream operators such as debounce, throttle, take, or async flat-mapping.
- Ambient global read tracking or unbounded monadic dynamic dependency creation (`flatMap`); static-DAG Selective Applicative branching over fixed upstream branches is in scope.
- Mutable reactive collection types such as observable lists, maps, or sets.
- Dependency injection scope activation and rollback protocols (owned by [Runtime lifecycle](../../di/lifecycle/requirements.md)).

## User Stories

- <a id="r-us-rt-sg-001"></a>**R-US-RT-SG-001** — As a Dart developer, I want to compose synchronous time-varying `Signal<T>` values algebraically in pure Dart matching `fp_di` conventions, so that domain state stays free of Flutter dependencies.
- <a id="r-us-rt-sg-002"></a>**R-US-RT-SG-002** — As a Dart developer, I want derived signals to memoize safely, avoid diamond glitches, and manage upstream subscriptions automatically, so that updates stay consistent and forgotten disposals cannot leak memory.
- <a id="r-us-rt-sg-003"></a>**R-US-RT-SG-003** — As an adapter author or maintainer, I want to extend pure-Dart base combinators and inspect static dependency shapes without running listeners, so that platform adapters share one formally verified engine with zero duplicated propagation logic.

## Use Cases

- <a id="r-uc-rt-sg-001"></a>**R-UC-RT-SG-001** — Pure signal construction, algebraic laws, and adapter subclassability
  - Actor: library consumer or platform adapter author
  - Trigger: constructing, combining, or subclassing derived signal expressions
  - Main flow:
    - Building or combining derived signal expressions **MUST NOT** allocate upstream subscriptions or invoke transform functions eagerly.
    - For pure, referentially transparent transforms, signal composition **MUST** satisfy functor identity, functor composition, product associativity, unit elimination, and idempotent equality deduplication.
    - Built-in derived signal types and mutable source signals **MUST** permit library-controlled extension (`base` classes) while preserving constructor and scheduler invariants so platform adapters can implement target interfaces directly without duplicating propagation code.
  - Alternative flows:
    - Reordering inputs through product combinators **MUST** preserve element order in the resulting tuple or spread transform.
  - Postconditions:
    - Derived declarations remain inert pure values until observed or read.

- <a id="r-uc-rt-sg-002"></a>**R-UC-RT-SG-002** — Automatic attach/detach lifecycle, `readOnly` encapsulation, and source disposal
  - Actor: listener owner or mutable source signal owner
  - Trigger: adding the first listener, removing the last listener, or disposing a source signal
  - Main flow:
    - A derived signal **MUST** attach to its upstream inputs only when its first listener registers, cascading upward through the dependency graph.
    - Removing the last listener **MUST** detach from all upstream inputs automatically, returning upstream listener counts to zero.
    - Built-in mutable source signals (`MutableSignal<T>`) **MUST** expose a stable non-writable `readOnly` view (rejecting casts to mutable or batch-participant interfaces) and support explicit disposal that ignores subsequent writes and listener registrations.
  - Alternative flows:
    - Adding a listener again after full detachment **MUST** re-attach cleanly and resume synchronized updates.
    - If an upstream attach or the first evaluation throws while the first listener registers, every upstream subscription that the registration added **MUST** be removed, the listener **MUST NOT** stay registered, and a later retry **MUST** start from a clean detached state.
    - Removing a listener after source disposal **MUST** be a safe no-op.
  - Postconditions:
    - Unobserved derived expressions retain zero active upstream subscriptions.

- <a id="r-uc-rt-sg-003"></a>**R-UC-RT-SG-003** — Safe memoization across attached and detached reads
  - Actor: reactive reader or downstream observer
  - Trigger: reading `.value` on a derived signal or updating an upstream source
  - Main flow:
    - While attached, repeated direct reads between upstream updates **MUST** return the cached result without re-evaluating the transform.
    - Equal recomputed outputs **MUST** retain the prior cached instance, keep the version unchanged, and suppress downstream notification.
    - While detached, repeated reads across single-hop and multi-hop chains when upstream versions or external input snapshots have not changed **MUST** return the cached result without retaining live upstream subscriptions.
  - Alternative flows:
    - When a mutable source signal has no active listeners or attached dependents, writes **MUST** skip custom equality checks.
    - If a transform throws during evaluation, the exception **MUST** propagate without corrupting the prior valid cache or leaving internal flags dirty; if no valid cached value exists yet, the node **MUST** remain uninitialized and retry on the next read.
  - Postconditions:
    - Redundant recomputations and equal-value notifications are suppressed safely.

- <a id="r-uc-rt-sg-004"></a>**R-UC-RT-SG-004** — Topological diamond glitch-freedom, extensible coalescing batching, and external signal adaptation
  - Actor: multi-source coordinator, upstream updater, or host batch participant
  - Trigger: an upstream change fanning through a diamond graph or multiple writes inside a coalescing batch
  - Main flow:
    - When one source reaches a downstream combination through multiple intermediate paths, the downstream node **MUST** evaluate and notify at most once per upstream change.
    - Inside a coalescing batch before flush begins, reads on a mutable source signal **MUST** return its latest staged value, attached derived nodes **MUST** return their last committed cached snapshot, and detached derived reads **MUST** evaluate current staged inputs without committing staged results into their version-stamped cache.
    - Batched writes across built-in mutable signals and custom batch-participant signals **MUST** commit all staged values of every source kind before firing any rank-0 notification, and before flushing each active derived node and listener at most once in ascending rank order.
    - Reading an attached derived node during an active flush after rank-0 commits when an upstream version has advanced **MUST** return a freshly evaluated value, re-entrant writes **MUST** enqueue for the next flush wave, and a nested batch inside an active flush **MUST** hold its writes until that inner batch ends before merging them into the outer scheduler's next flush wave.
    - External host observables **MAY** implement `BatchSignalNotifiable<T>` directly to customize staging, coalescing, and flush behavior while participating natively in coalescing batches, version-stamped memoization, and diamond glitch-freedom.
    - Plain external `Signal<T>` implementations **MUST** be adapted transparently and deduplicated by instance identity so diamonds over external signals remain glitch-free.
  - Alternative flows:
    - If an exception is thrown inside a nested or outermost batch, batch depth **MUST** restore cleanly and pending updates **MUST** flush once without rollback. The callback exception **MUST** propagate even if a listener throws during that flush.
    - A batch callback that returns a `Future` **MUST** be rejected with an `ArgumentError`, and the outermost batch **MUST** discard its staged writes instead of committing them.
    - If an exception is thrown during a flush or consecutive re-entrant flush waves exceed the bounded wave limit, the scheduler **MUST** raise an error on cycle exhaustion and reset active flush state and pending queues cleanly so subsequent updates recover. Staged values that did not commit **MUST** be discarded, so they do not resurrect in a later batch.
  - Postconditions:
    - No active observer ever observes a torn intermediate combination across batched or diamond updates, and transient staged reads during a batch never poison detached caches.

- <a id="r-uc-rt-sg-005"></a>**R-UC-RT-SG-005** — Static dependency-graph shape inspection
  - Actor: maintainer, test suite, or diagnostic tool
  - Trigger: inspecting a derived signal's static structure
  - Main flow:
    - Every derived signal **MUST** expose its immutable upstream structure so tooling can compute root sources, topological depth, node count, diamond presence, and structured graph exports.
    - Default labels of constant sources **MUST NOT** interpolate the constant value; they name its runtime type.
    - Root source inspection **MUST** preserve `readOnly` view encapsulation and **MUST NOT** unwrap `readOnly` views into writable mutable signals; when both a writable signal and its `readOnly` view appear in the same graph, static counts, diamond detection, and exports **MUST** treat them as one underlying source node.
  - Alternative flows:
    - Cyclic constructions **MUST** be unrepresentable by immutable construction or rejected cleanly by shape inspection.
  - Postconditions:
    - Shape inspection runs with zero listener attachments and zero transform evaluations.

- <a id="r-uc-rt-sg-006"></a>**R-UC-RT-SG-006** — Bound propagation, fan-out, detached-read, and shape-inspection cost
  - Actor: runtime or static graph tool
  - Trigger: propagating updates across deep chains, multi-layer diamonds, dense ranks, or wide fan-outs; reading detached diamond graphs; or running `SignalShapeGraph.of`
  - Main flow:
    - Listener registration and removal **SHOULD** cost constant time, and notifying `L` attached listeners **MUST** cost time linear in `L` (`O(L)`), avoiding quadratic membership scans on fan-out.
    - Flushing a wave across `V` active dirty nodes, `E` edges, and `R` dirty ranks **MUST** evaluate each active node at most once in ascending rank order (`O(V + E + R log R)` via min-heap rank scheduling), avoiding exponential diamond recursion or quadratic rank scans.
    - Mid-flush on-demand pulls and detached multi-hop validation across diamond graphs **MUST** deduplicate node visits per traversal epoch so each reachable node is checked at most once (`O(V + E)`).
    - A detached read inside a batch **MUST** compute each reachable detached node at most once for each outermost read, so a detached diamond of `D` layers costs `O(D)` evaluations instead of `O(2^D)`.
    - Static shape inspection (`SignalShapeGraph.of`) **MUST** memoize visited nodes so shared diamond DAGs run in `O(V + E)` time.
    - Detached reads, batch reads, attach, detach, mid-flush pulls, and shape inspection **MUST NOT** overflow the call stack on a chain of 10,000 hops.
  - Alternative flows:
    - A node with one active listener **MAY** store that listener inline with zero collection allocation and promote lazily on a second listener.
    - Benchmark statistics describe the recorded environment and workloads; they do not establish a machine-specific latency target.
  - Postconditions:
    - Deep chains, wide fan-outs, dense ranks, and deep diamonds scale linearly or near-linearly rather than quadratically or exponentially.

- <a id="r-uc-rt-sg-007"></a>**R-UC-RT-SG-007** — Selective Applicative conditional branching and active-branch-only subscriptions
  - Actor: library consumer or platform adapter author
  - Trigger: constructing, observing, reading, or updating a conditional branch over fixed upstream signals (`SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`, `.select`, `.branch`, `.choose`, `.when`, `.orElse`)
  - Main flow:
    - Constructing a selective signal **MUST NOT** attach upstream listeners or evaluate selector, condition, or branch transforms eagerly.
    - Static rank calculation and `SignalShapeGraph.of` **MUST** include the selector or condition and every declared branch as an over-approximation so topological rank stays fixed across runtime branch switches.
    - While attached, a selective signal **MUST** attach to its selector or condition and only to the currently selected active branch (attaching to no handler branch when `SelectSignal` observes `SignalRight`, when `IfSignal` resolves `.when` as false, or when `OrElseSignal` receives a non-null left value), keeping every inactive branch detached.
    - When a selector or condition changes the active branch during a flush, mid-flush pull, or initial `0 -> 1` attach inside `SignalBatch.run` (including transient write-and-revert or rejected asynchronous batches), the selective signal **MUST** attach to the new active branch before detaching the previous branch so shared ancestors stay continuously attached, re-validate its active branch slot against settled values during Phase 2 flush, evaluate the new branch against settled wave values without glitches, suppress downstream notification when the output is equal per `equals`/`==`, and notify downstream listeners at most once per wave.
    - Mid-flush pulls on an attached selective node **MUST** run in two stages (pulling the selector or condition first, then pulling only the chosen active branch), and **MUST NOT** pull an inactive branch even when another listener attaches that branch separately.
    - While detached, reading `.value` (both outside and inside `SignalBatch.run` batch memos) **MUST** validate and evaluate only the selector or condition and the currently selected branch, skipping inactive branch reads, recomputing when the active branch slot switches even if the target branch version did not change, and preserving non-poisoning batch reads inside `SignalBatch.run`.
    - For pure, referentially transparent transforms and handlers, selective combinators **MUST** satisfy Selective Applicative identity, short-circuiting on constant `SignalRight` or `SignalLeft`, selective distributivity, equivalence among `BranchSignal` / `IfSignal` / `OrElseSignal` / `.choose` / `.when` / `.orElse` and nested `SelectSignal`, selective associativity, and extensional equivalence to Applicative combination.
  - Alternative flows:
    - When a branch shares the same backing identity as the selector, condition, or previous branch, the runtime **MUST** deduplicate parent subscriptions and **MUST NOT** drop a still-needed subscription on a branch switch.
    - If attaching or evaluating the newly selected branch throws during initial attach or during a branch switch, the runtime **MUST** unwind any edges attached by that attempt, preserve the prior active branch subscription and cached value on a switch (or remain cleanly detached on initial attach), and propagate the exception.
    - Built-in selective classes (`SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`) **MUST** use `base class` modifiers so platform adapters can extend them without duplicating scheduling or ref-counting logic.
  - Postconditions:
    - Inactive branches hold zero subscriptions from the selective node, execute zero evaluations while unselected, and preserve fixed-rank diamond glitch-freedom and static shape inspection.

## Verification

- <a id="v-t-rt-sg-001"></a>**V-T-RT-SG-001** `[test]` Given generated signal DAGs (arity 2 through 8) and random write sequences, when algebraic law checks run on pure Dart VM, then functor identity, functor composition, product associativity, unit elimination, and idempotent deduplication hold across all generated histories. Covers: `R-US-RT-SG-001`, `R-UC-RT-SG-001`.
- <a id="v-t-rt-sg-002"></a>**V-T-RT-SG-002** `[test]` Given derived signal graphs over `MutableSignal` (and its `readOnly` view) plus plain external `Signal` inputs, when built, listened to, detached, re-attached, and disposed, then zero upstream listeners attach at construction, first listener cascades attach upward, last listener removal cascades detach to zero, a failed first attach removes every upstream subscription and a retry succeeds, re-attach succeeds, `readOnly` views reject casts to writable or batch-participant types, and disposed signals ignore writes and late listener adds while keeping removals safe. Covers: `R-US-RT-SG-002`, `R-UC-RT-SG-002`.
- <a id="v-t-rt-sg-003"></a>**V-T-RT-SG-003** `[test]` Given attached and detached derived signal graphs (including multi-hop detached chains) with pure and throwing transforms plus custom equality predicates, when reads and writes repeat (including an initial-read transform throw), then cached values prevent duplicate evaluations, equal outputs retain prior instances and suppress notifications, unobserved writes skip custom equality, and transform exceptions leave prior caches intact or uninitialized for retry. Covers: `R-US-RT-SG-002`, `R-UC-RT-SG-003`.
- <a id="v-t-rt-sg-004"></a>**V-T-RT-SG-004** `[test]` Given multi-branch diamond graphs over `MutableSignal`, custom `BatchSignalNotifiable` implementations, and plain external `Signal` instances plus nested coalescing batches (including batch-time reads, transient write-and-revert sequences, mid-flush reads, re-entrant writes, nested re-entrant batches, mid-flush detachments, unbounded wave cycles, and thrown exceptions), when sources update, then staged values are readable inside the batch without poisoning detached caches, attached nodes keep committed snapshots until flush, rank-0 writes of every source kind commit before Phase-1 notifications, each active node evaluates and notifies at most once per wave, a detached read inside a Phase-1 listener does not suppress an attached parent notification, scheduler state recovers cleanly after exceptions or cycle errors without resurrecting uncommitted staged values, a callback exception survives a listener exception, and an asynchronous callback is rejected without committing its staged writes. Covers: `R-US-RT-SG-002`, `R-UC-RT-SG-004`.
- <a id="v-t-rt-sg-005"></a>**V-T-RT-SG-005** `[test]` Given composed signal graphs (including graphs combining a `MutableSignal` and its `readOnly` view) with side-effect counters on transforms and source listeners, when static shape inspection and exports execute, then roots, depth, node count, and diamond flags match (treating a `MutableSignal` and its `readOnly` view as one underlying node) while zero listeners attach, zero transforms execute, unlabelled constants name their value type without interpolating the value, and `readOnly` views stay encapsulated. Covers: `R-US-RT-SG-003`, `R-UC-RT-SG-005`.
- <a id="v-t-rt-sg-006"></a>**V-T-RT-SG-006** `[test]` Given randomly generated derived signal DAGs over mixed mutable, `readOnly`, custom batch-participant, external `Signal`, and constant sources with stateful command histories, when interleaved writes, nested coalescing batches, listener attach/detach, mid-flush pulls, re-entrant waves, source disposals, and static shape inspections execute, then every attached and detached read matches the pure reference model, evaluations and notifications occur at most once per wave, and unobserved listener counts stay zero. Covers: `R-US-RT-SG-001`, `R-US-RT-SG-002`, `R-UC-RT-SG-002`, `R-UC-RT-SG-003`, `R-UC-RT-SG-004`, `R-UC-RT-SG-005`.
- <a id="v-t-rt-sg-007"></a>**V-T-RT-SG-007** `[test]` Given the bounded finite-state TLA+ model of the push-pull scheduler, Phase 1a/1b commit-before-notify, attach/detach lifecycle, detached multi-hop memoization, and flush exception cleanup, when TLC explores all conforming, progress, witness, and fault-injected scenarios, then every safety invariant and fair progress property holds while every witness triggers and every negative control violates its expected property. Covers: `R-US-RT-SG-002`, `R-US-RT-SG-003`, `R-UC-RT-SG-002`, `R-UC-RT-SG-003`, `R-UC-RT-SG-004`.
- <a id="v-t-rt-sg-008"></a>**V-T-RT-SG-008** `[test]` Given large chain, 10,000-hop deep chain, wide fan-out, dense-rank, multi-source batch, cached-read, static-shape, 12-layer detached batch diamond, and 100-layer attached and detached diamond fixtures, when sequential cost-bound tests run under `test_core.dart`, then every fixture completes within its generous upper bound separating linear or near-linear scaling from quadratic or exponential blowup without a stack overflow, the detached batch diamond computes each layer at most once, and the suite prints elapsed timings for reproducible measurement. Covers: `R-US-RT-SG-002`, `R-US-RT-SG-003`, `R-UC-RT-SG-006`.
- <a id="v-l-rt-sg-001"></a>**V-L-RT-SG-001** `[lint]` Given the `specs/signal/core` topic and pure-Dart `fp_signal` package, when strict spec validation, Flutter-independence dependency checks, vocabulary checks, and `dart analyze` run, then zero Flutter SDK imports exist in `fp_signal`, validation reports zero warnings, and static analysis reports zero issues. Covers: `R-US-RT-SG-001`, `R-US-RT-SG-003`, `R-UC-RT-SG-001`, `R-UC-RT-SG-005`.
- <a id="v-t-rt-sg-009"></a>**V-T-RT-SG-009** `[test]` Given pure and stateful `SelectSignal`, `BranchSignal`, `IfSignal`, and `OrElseSignal` graphs over `MutableSignal`, `readOnly` views, custom `BatchSignalNotifiable`, `ConstantSignal`, and external `Signal` inputs (including an externally attached inactive branch, attach inside `SignalBatch.run` with write-and-revert or async rejection, and short-circuiting detached batch reads), when Selective Applicative laws (including distributivity), attach/detach lifecycles, shared-ancestor branch switches, two-stage mid-flush pulls, batched switches, error-recovery switches, 10,000-hop selective chains, `SignalShapeGraph.of`, stateful PBT, and `Listenable` formal model scenarios run, then all Selective laws hold, inactive branches retain zero listeners and zero evaluations, shared ancestors do not transiently detach during a switch, batched and mid-flush switches remain glitch-free and reconcile reverted `SignalBatch.run` attaches cleanly, exceptions keep prior state intact, and static shape exports include every declared branch with zero listener attachments. Covers: `R-US-RT-SG-001`, `R-US-RT-SG-002`, `R-US-RT-SG-003`, `R-UC-RT-SG-007`.
