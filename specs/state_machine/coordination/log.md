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

## [2026-12-14] decision | Distinguish recoverable failure (recover) from absorbing cancellation and guarantee uninterruptible cleanup (ensure)

- Context: Lifecycle reboot, VM reuse, and hardware resource workflows (such as media player decoder lifecycles) require error fallback/rollback when an upstream step fails, yet must never treat external cancellation (`CancelGroup` generation rotation or `dispose`) as a recoverable failure that triggers retries, and must finish asynchronous resource cleanup before `cancelAndAwaitGroups` starts the next generation.
- Decision: Add `CommandPlan.recover` (catching only `PlanOutcome.failed` while treating `PlanOutcome.cancelled` as an absorbing zero) and `CommandPlan.ensure` (running cleanup in an uninterruptible finalization window under `CancelToken.never` with `ancestorRunIds`, preserving the body's failed/cancelled outcome, and holding the settlement handle until cleanup completes).
- Consequences: Soft reboots and instance reuse combine failure fallback with overlap-free teardown/re-initialization under `cancelAndAwaitGroups`, retries never run after user cancellation, and `verification.dart` checks both absorbing cancellation and ensure-before-replacement automatically.
