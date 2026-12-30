---
type: log
title: "State Machine Cross-Command Coordination — Decision Log"
description: "Accepted architectural decisions for cross-command concurrency, execution lanes, barrier snapshots, and derived temporal invariants in dangular_state_machine."
tags: [state-machine, view-model, concurrency, ordering, cancel, log]
---

# State Machine Cross-Command Coordination — Decision Log

[Requirements](requirements.md) · [Spec](spec.md)

Append accepted decisions only. Newest at the bottom.

## [2026-12-14] decision | Model cross-command ordering via ExecutionLane and composable CommandCoordination values

- Context: `EventPolicy` handles concurrency only within a single command type (`A, A, A -> A`), while `CancelGroup` propagates fire-and-forget cancellation (`cancelsGroups`) without awaiting cleanup or expressing cross-command serialization, wait-if-active, or drop-while-active policies. Extending `EventPolicy` or embedding imperative callbacks inside `Command.execute` would tangle stream throttling with multi-command orchestration and hide ordering metadata from `verification.dart`.
- Decision: Keep `EventPolicy` and `CancelGroup` unchanged and introduce pure-Dart `ExecutionLane` and immutable `CommandCoordination` (`lane`, `afterLanes`, `afterGroups`, `cancelAndAwaitGroups`, `dropWhileLanes`, `dropWhileGroups`, composable via `merge` / `+`) passed as an optional `coordination:` parameter on `CommandStateMachine.on` and `CommandStateMachine.onDelegated`.
- Consequences: Existing command registrations remain 100% source compatible, `CommandViewModel` inherits full coordination support from `CommandStateMachine`, uncontended `EventPolicy.inline` commands retain a zero-allocation synchronous fast path, and `verification.dart` can read registered metadata directly to synthesize `TemporalSpec` invariants.

## [2026-12-14] decision | Enforce single-lane ownership, admission snapshots, and static init() DAG validation

- Context: Cross-command locking and wait barriers risk deadlocks across multi-lane lock sets and livelock starvation when `afterLanes` or `afterGroups` continuously re-evaluate newly arriving events.
- Decision: Restrict each `CommandCoordination` to at most one held `ExecutionLane` (acquiring `lane` strictly after barriers clear), resolve `afterLanes`, `afterGroups`, and `cancelAndAwaitGroups` using an admission-time snapshot of currently active runs, cancel waiting jobs synchronously out of queues upon `CancelToken` cancellation, and validate static `afterLanes` acyclicity and self-lane wait exclusion in `CommandStateMachine.init()`.
- Consequences: Lock-ordering deadlocks and continuous-arrival barrier starvation become impossible by construction, distinct-lane `merge` conflicts fail fast with `ArgumentError`, cyclic lane graphs fail deterministically at `init()`, and callers requiring strict quiescence under steady bursts compose `dropWhileLanes` with `afterLanes`.

## [2026-12-14] decision | Model sequential post-init and overlay orchestration as pure-Dart CommandPlan AST with one-way dangular_overlay bridge

- Context: Post-`init` workflows often wait on an initial command, inspect updated state, optionally display a modal dialog or sheet via `dangular_overlay`, and dispatch follow-up commands. Scattering this sequence across UI state/notification listeners hides ordering invariants, leaks pending steps on cancellation, and requires manual wiring between overlays and command tokens.
- Decision: Add an immutable, pure-Dart `CommandPlan<S, E>` AST (`empty`, `dispatch`, `sequence`/`then`, `branch`, `guard`, `awaitEffect`) executed through `onPlan` and `runPlan` inside `dangular_state_machine` with `IOSQE_IO_LINK`-style short-circuiting, cancellation pruning, and ancestor-safe `ExecutionLane` re-entrancy, and provide `OverlayPlanSteps` (`show`, `schedule`) in `dangular_overlay` over `CommandPlan.awaitEffect`.
- Consequences: Post-`init` command and overlay sequences become visible, testable values integrated directly with `CommandCoordination` and `CancelGroup`, `dangular_state_machine` retains zero Flutter or `dangular_overlay` dependencies, and `verification.dart` verifies plan tail safety under `TemporalSpec`.

## [2026-12-14] decision | Adopt Selective-first CommandPlan.when and explicit three-axis algebraic laws

- Context: Expressing all state-driven branches solely through opaque `CommandPlan.branch` closures conceals candidate sub-plans from AST inspection, static tooling, and branch-coverage diagnostics when no dynamic payload binding is needed.
- Decision: Add the Selective static-branch constructor `CommandPlan.when(predicate, thenPlan: ..., elsePlan: ...)` alongside dynamic `branch`/`awaitEffect.next`, and document the combined three-axis algebra (Distributive Lattice cancellation, Bounded Partial Join-Semilattice plus DAG horizontal coordination, and Selective-first Interaction Tree with Left-Zero vertical orchestration).
- Consequences: Simple post-`init` decision trees expose both target branches visibly as data values while retaining full dynamic result binding when overlay or effect outputs enter follow-up event constructors, and all four core `CommandPlan` laws (monoid, Selective visibility, Left-Zero short-circuiting, cancellation distribution) stay testable in PBT.

## [2026-12-14] decision | Harden CommandPlan signatures, non-const ExecutionLane identity, assert-only coordination traces, and OverlayScheduler.cancel

- Context: Specification review of `SM-ORD` surfaced five implementation hazards: `const factory CommandPlan.awaitEffect` cannot declare an independent `<R>` type parameter in Dart; `const ExecutionLane([debugLabel])` canonicalizes same-label instances across unrelated modules; cross-lane nested `CommandPlan.dispatch` introduces `planLane -> childLane` lock-order edges; 6+2 `TemporalSnapshot` channels lacked internal lane/cleanup/plan timestamps for `buildCoordinationTemporalSpec`; and cancelling a queued `OverlayScheduler` step required pre-promotion removal to avoid 1-frame flicker.
- Decision: Change `CommandPlan.awaitEffect<R>` to a `static` generic method, make `ExecutionLane([debugLabel])` a non-const identity token with unmodifiable `CommandCoordination` sets, include statically known cross-lane plan dispatches in `init()` cycle detection alongside an explicit acyclic/lane-free rule for dynamic branches, introduce an `assert`-only `CoordinationTraceEvent` tap on `CommandStateMachine` for `buildCoordinationTemporalSpec`, and add `OverlayScheduler.cancel(entry)` in `dangular_overlay`.
- Consequences: All specified APIs compile cleanly in Dart, `ExecutionLane` identities never collide via `const` canonicalization, cross-lane AB-BA plan risks are explicitly prevented or bounded, temporal verification observes exact lock/cleanup/tail orderings at zero release cost, and cancelled queued overlays never flash on screen.

## [2026-12-14] decision | Distinguish recoverable failure (recover) from absorbing cancellation and guarantee uninterruptible cleanup (ensure)

- Context: Lifecycle reboot, VM reuse, and hardware resource workflows (such as media player decoder lifecycles) require error fallback/rollback when an upstream step fails, yet must never treat external cancellation (`CancelGroup` generation rotation or `dispose`) as a recoverable failure that triggers retries, and must finish asynchronous resource cleanup before `cancelAndAwaitGroups` starts the next generation.
- Decision: Add `CommandPlan.recover` (catching only `PlanOutcome.failed` while treating `PlanOutcome.cancelled` as an absorbing zero) and `CommandPlan.ensure` (running cleanup in an uninterruptible finalization window under `CancelToken.never` with `ancestorRunIds`, preserving the body's failed/cancelled outcome, and holding the settlement handle until cleanup completes).
- Consequences: Soft reboots and instance reuse combine failure fallback with overlap-free teardown/re-initialization under `cancelAndAwaitGroups`, retries never run after user cancellation, and `verification.dart` checks both absorbing cancellation and ensure-before-replacement automatically.

## [2026-12-14] decision | Attach coordination invariants directly on temporal_prop_core via dedicated _CoordinationCoordinator host monitor

- Context: Integrating `temporal_prop_core` as a first-class runtime contract across `fp_di`, `fp_signal`, and `dangular_state_machine` requires checking cross-command lane, barrier, `recover`, and `ensure` invariants automatically inside `TemporalTestZone` and live debug runs without inflating domain `TemporalSnapshot` schemas or coupling runtime code to `temporal_prop` harnesses. Moreover, `CommandPlan.recover` must never mask `TemporalViolation`, and `dispose()` teardown must settle active `ensure` cleanups before firing `TemporalMonitor.onDispose()`.
- Decision: Implement `buildCoordinationTemporalSpec` solely over zero-dependency `temporal_prop_core` inside runtime `coordination_spec.dart`, auto-attach a dedicated `TemporalMonitor<CoordinationTraceState, Never, CoordinationTraceEvent, Never, Never>` to the internal `_CoordinationCoordinator` host behind `assert(...)` plus `TemporalRegistry.enabled`, exclude `TemporalViolation` from `recover`/`ensure` domain error capture, and defer `onDispose()` plus `TemporalRegistry.detach` until active `ensure` cleanups finish.
- Consequences: Coordination invariants self-verify inside any `TemporalTestZone` alongside `fp_di` and `fp_signal` monitors with zero manual spec wiring, domain `TemporalSpec` state models stay clean, default debug hot paths incur zero trace allocation, and `CommandPlan.awaitEffect` uses a valid static generic factory with `CommandPlanContext.capability<T>()`.

## [2026-12-14] decision | Split coordination temporal contracts and observers across temporal.dart and testing.dart

- Context: Adopting the workspace three-barrel pattern in `dangular_state_machine` and `dangular_view_model` removes all `temporal_prop*` imports from core runtime barrels. Attaching `TemporalRegistry` monitors directly inside core `_CoordinationCoordinator` would re-introduce `temporal_prop_core/runtime.dart` into `dangular_state_machine.dart`.
- Decision: Keep `_CoordinationCoordinator` strictly pure Dart with a lightweight internal tap, export contract-only `CoordinationTraceState`, `CoordinationTraceEvent`, and `buildCoordinationTemporalSpec` via `package:dangular_state_machine/temporal.dart`, and export `CoordinationTemporalObserver` via `package:dangular_state_machine/testing.dart`.
- Consequences: `dangular_state_machine.dart` contains zero `temporal_prop*` references, release AOT incurs zero temporal overhead, and `testing.dart` plus `verification.dart` verify all six coordination safety invariants identically in `TemporalTestZone` and PBT.

## [2026-12-14] decision | Clarify onPlan static lane declaration, restartable-ensure ordering, nested finalizers, and drop classification

- Context: Algebraic review of the coordination contract found four edge cases: `onPlan` receives an `Ev -> CommandPlan` closure that `init()` cannot safely invoke without an event instance during static lane-cycle validation; `EventPolicy.restartable` needed an explicit cleanup-before-start rule for active `CommandPlan.ensure` windows; nested `ensure`/`recover` evaluation order lacked explicit LIFO rules; and `PlanDropBehavior` needed clear separation from machine cancellation and unregistered-event failures.
- Decision: Add optional `Iterable<ExecutionLane> childLanes = const []` to `onPlan` for static `init()` DAG validation without calling event closures, require `EventPolicy.restartable` to await active `ensure` finalization before starting the replacement, unwind nested `ensure` blocks innermost-first with local `recover` catching only inner cleanup errors, and restrict `PlanDropBehavior` strictly to `droppable` / `dropWhile*` drops.
- Consequences: Static DAG checks in `init()` stay pure and type-safe, `restartable` and `cancelAndAwaitGroups` share uniform overlap-free cleanup guarantees, and `PlanOutcome` remains unambiguous across drop, cancel, and error paths.
- References: [Coordination spec](spec.md), [Workspace algebraic architecture](../../algebra/spec.md#4-sm--vm-three-axis-concurrency--commandalgebra--commandplan-laws).

## [2026-12-29] decision | Settle cancelled awaitEffect on onCancel completion rather than awaiting uncooperative effect futures

- Context: `R-UC-SM-ORD-005` previously required `awaitEffect` cancellation to await effect settlement before marking a plan run settled. However, external effect futures may ignore cancellation and wedge `cancelAndAwaitGroups` or `dispose()`. The runtime and tests already settle immediately after synchronous `onCancel` and await only a `Future` returned by `onCancel`.
- Decision: Keep runtime settlement tied to `onCancel` completion. Invoke `onCancel` synchronously on cancellation and await its returned `Future` before settling. Require callers that need effect draining to return a draining `Future` from `onCancel`.
- Consequences: Uncooperative external futures cannot block `dispose()` or `cancelAndAwaitGroups` indefinitely, and callers needing strict drain ordering explicitly opt in by returning a `Future` from `onCancel`.
- References: [Coordination requirements](requirements.md#r-uc-sm-ord-005), [Coordination spec](spec.md).

## [2026-12-30] decision | Fold cancelGroups and cancelsGroups into DispatchPolicy and rename lane/policy types

- Context: Horizontal coordination split cancel-group membership (`cancelGroups`, `cancelsGroups`) across top-level parameters separate from `CommandCoordination` (`lane`, barriers, and busy drops), while `ExecutionLane` and `EventPolicy` obscured ownership boundaries.
- Decision: Rename `ExecutionLane` to `CommandLane`, `CommandCoordination` to `DispatchPolicy`, and `EventPolicy` to `CommandPolicy`; add `cancelGroups` and `cancelsGroups` fields and factories to `DispatchPolicy` (with full equality, `isNone`, `merge`, `hashCode`, `toString`, and `_freezeDispatch` coverage); and replace `cancelGroups:`, `cancelsGroups:`, and `coordination:` on `on`, `onDelegated`, `onPlan`, and `runPlan` with `DispatchPolicy dispatch = const DispatchPolicy.none()`.
- Consequences: Horizontal cross-command dispatch rules compose uniformly through one 7-set partial join-semilattice, also extended in `verification/lean/Verification/StateMachine/Coordination.lean`.
- References: [Coordination spec](spec.md), [Coordination requirements](requirements.md).

## [2026-12-30] decision | Add LaneQueueBehavior, eventCancelToken, and lane_queue_non_preemption invariant

- Context: Fixed-lane machines such as `RouterStateMachine` needed non-preemptive queue admission (`dropIfBusy`, `replaceQueued`) and per-event `CancelToken` propagation across barriers, debounce, lane queues, and execution without duplicating `_CoordinationScheduler`.
- Decision: Add `LaneQueueBehavior` (`enqueue`, `dropIfBusy`, `replaceQueued`) in `coordination/contract.dart`, integrate `eventCancelToken` and `laneQueueBehavior` into `_CoordinationScheduler` and `_PlanRunner` (with `ensure` cleanup protection), emit `CoordinationLaneQueueReplaced`, and add the eighth coordination safety invariant `lane_queue_non_preemption` (plus Lean `evictQueued` preservation theorems).
- Consequences: `RouterStateMachine` collapses onto one `commandLane`, `replaceQueued` cannot preempt active holders or `ensure` cleanup waiters, and temporal/PBT suites verify all eight invariants continuously.
- References: [Coordination spec](spec.md), [Coordination requirements](requirements.md#v-t-sm-ord-007).
