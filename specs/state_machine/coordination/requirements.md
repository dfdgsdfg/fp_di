---
type: requirement
title: "State Machine Cross-Command Coordination — Requirements"
description: "Requirements for two-axis compositional cross-command concurrency (ExecutionLane, CommandCoordination) and sequential orchestration (CommandPlan, OverlayPlanSteps) with derived temporal invariants in dangular_state_machine."
tags: [state-machine, view-model, concurrency, ordering, cancel, temporal]
id_prefix: "SM-ORD"
---

# State Machine Cross-Command Coordination — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

`EventPolicy` governs only events inside one command stream, such as throttling or replacing duplicates of the same event type. `CancelGroup` propagates synchronous cancellation across commands, yet `cancelsGroups` starts the replacement command immediately without awaiting active cleanup.

State machines and view models frequently require cross-command ordering rules across distinct event types. Examples include serializing heterogeneous commands, waiting for an active command before starting another, dropping an incoming event while another runs, or cancelling an active command and awaiting its cleanup before starting the next step.

Post-`init` workflows also require sequential orchestration, where a command reads the resulting state, optionally presents an overlay, and dispatches follow-up commands. Without declarative sequential and concurrency values, engineers scatter flags, locks, completer chains, and view listeners that leak or break cancellation across async boundaries.

## Scope

- Pure-Dart `ExecutionLane` identity primitive and immutable, composable `CommandCoordination` value (`lane`, `afterLanes`, `afterGroups`, `cancelAndAwaitGroups`, `dropWhileLanes`, `dropWhileGroups`, and algebraic `merge` / `+`) exported from `dangular_state_machine`.
- Backwards-compatible registration of `CommandCoordination` on `CommandStateMachine.on` and `CommandStateMachine.onDelegated`, automatically inherited by `CommandViewModel` in `dangular_view_model`.
- Deterministic admission and scheduling pipeline integrating `EventPolicy`, `CancelGroup`, `CommandCoordination`, `CancelToken`, and `CompletableEvent`, while keeping a zero-allocation synchronous fast path for uncontended `EventPolicy.inline` runs.
- Static `init()` validation rejecting self-lane wait barriers, static `afterLanes` cycles, and conflicting lane merges.
- Pure-Dart `CommandPlan<S, E>` immutable AST (`empty`, `dispatch`, `sequence`, `then`, `when`, `branch`, `guard`, `awaitEffect`, `recover`, `ensure`) executed via `CommandStateMachine.onPlan` and `CommandStateMachine.runPlan` with link short-circuiting, failure recovery, uninterruptible cleanup, and ancestor-safe lane re-entrancy.
- One-way overlay integration (`OverlayPlanSteps.show` and `OverlayPlanSteps.schedule`) in `dangular_overlay`, returning dismissed results to downstream `CommandPlan` branches and dismissing active overlays on plan cancellation.
- Pure contract-only coordination invariant synthesis (`buildCoordinationTemporalSpec` in `temporal.dart` over `temporal_prop_core/contract.dart`), observed externally via `CoordinationTemporalObserver` in `testing.dart` inside `TemporalTestZone` PBT and debug sessions while core SM barrels keep zero `temporal_prop*` imports.

## Out of Scope

- Distributed sagas across multiple processes or external persistence of in-flight plan state.
- Dynamic modification of `CommandCoordination` rules after `CommandStateMachine.init()` runs.
- Adding Flutter, `dangular_overlay`, `fp_di`, or `rxdart` dependencies to `dangular_state_machine`.

## User Stories

- <a id="r-us-sm-ord-001"></a>**R-US-SM-ORD-001** — As a state machine or ViewModel author, I want immutable `ExecutionLane` and `CommandCoordination` values that serialize, delay, or drop heterogeneous commands, so that cross-command ordering rules compose without shared mutable flags.
- <a id="r-us-sm-ord-002"></a>**R-US-SM-ORD-002** — As a state machine author, I want `cancelAndAwaitGroups`, immediate wait-queue cancellation, and static cycle rejection, so that cleanup finishes before replacement runs and waiting events never hang or deadlock.
- <a id="r-us-sm-ord-003"></a>**R-US-SM-ORD-003** — As a verification engineer, I want `dangular_state_machine/temporal.dart` to expose contract-only coordination `TemporalSpec` invariants over `temporal_prop_core/contract.dart` and `testing.dart` to attach `CoordinationTemporalObserver` externally, so that core barrels stay zero-temporal and lane exclusion plus cleanup-before-start rules verify cleanly under PBT.
- <a id="r-us-sm-ord-004"></a>**R-US-SM-ORD-004** — As a state machine or ViewModel author, I want to express post-`init` sequential commands, state-driven branches, failure recovery (`recover`), guaranteed cleanup (`ensure`), and overlay prompts as immutable `CommandPlan` values that compose with `CommandCoordination` for safe lifecycle reboot and reuse flows.

## Use Cases

- <a id="r-uc-sm-ord-001"></a>**R-UC-SM-ORD-001** — Serialize heterogeneous commands on a shared `ExecutionLane`
  - Actor: `CommandStateMachine` or `CommandViewModel` scheduler
  - Trigger: dispatching two or more distinct event types registered with the same `ExecutionLane`
  - Preconditions: commands register their `ExecutionLane` before `init()`
  - Main flow: When a command assigns a non-null `lane`, the scheduler **MUST** enforce FIFO mutual exclusion across all runs sharing that `lane`. At most one command on a given `ExecutionLane` **MUST** execute concurrently.
  - Alternative flows: When an `EventPolicy.inline` command uses `CommandCoordination.none()`, or targets an idle `lane` with no active barriers or target groups, the scheduler **MUST** execute synchronously without allocating a `Future` or timer.
  - Postcondition: Commands on a shared `ExecutionLane` never interleave, and uncontended `inline` commands keep zero async overhead.

- <a id="r-uc-sm-ord-002"></a>**R-UC-SM-ORD-002** — Compose `CommandCoordination` values and enforce `after*` and `dropWhile*` rules
  - Actor: `CommandStateMachine` author and runtime scheduler
  - Trigger: combining `CommandCoordination` values or dispatching an event with `afterLanes`, `afterGroups`, `dropWhileLanes`, or `dropWhileGroups`
  - Preconditions: registration happens before `init()` with valid coordination targets
  - Main flow: `CommandCoordination` **MUST** form an associative partial monoid under `merge` (`+`) with identity `CommandCoordination.none()`, taking unions of set targets and preserving a single `lane` (throwing `ArgumentError` if two distinct non-null lanes merge). At admission time (after debounce), the scheduler **MUST** drop an incoming event if any target in `dropWhileLanes` or `dropWhileGroups` has an active run, settling any `CompletableEvent` immediately. Otherwise, the scheduler **MUST** snapshot active runs in `afterLanes` and `afterGroups` and delay start until every snapshotted run settles.
  - Alternative flows: If no target in `afterLanes` or `afterGroups` has an active run at admission time, the command **MUST** proceed immediately without blocking. Later arrivals into those lanes or groups after the snapshot **MUST NOT** block already-waiting runs.
  - Postcondition: `after*` wait sets prevent starvation from steady traffic, and dropped `CompletableEvent` instances settle deterministically.

- <a id="r-uc-sm-ord-003"></a>**R-UC-SM-ORD-003** — Enforce `cancelAndAwaitGroups` cleanup-before-start and immediate wait cancellation
  - Actor: `CommandStateMachine` cancellation coordinator
  - Trigger: admitting a command with `cancelAndAwaitGroups`, or cancelling a waiting job via `dispose()`, `parentCancelToken`, `cancelGroups`, or `restartable`
  - Preconditions: target `CancelGroup`s contain active, queued, or debounced work, or a coordinated job resides in barrier or lane wait queues
  - Main flow: For `cancelAndAwaitGroups`, the scheduler **MUST** cancel active, queued, and debounced runs in each target group (excluding the starting command itself and rotating each group generation like `cancelsGroups`) and **MUST** snapshot and await settlement of those active runs before executing `before` or `execute`. When a job waiting on barriers or in a lane queue sees its `CancelToken` cancel, the scheduler **MUST** remove that job synchronously, **MUST NOT** run `before` or `execute`, and **MUST** settle any attached `CompletableEvent`.
  - Alternative flows: When `cancelAndAwaitGroups` targets idle groups, the scheduler **MUST** rotate their tokens without awaiting and proceed immediately. When `cancelsGroups` runs after barriers and lane acquisition succeed, it **MUST** keep existing fire-and-forget semantics.
  - Postcondition: Replacement commands never overlap prior cleanup (`after`), and cancelled waiting jobs release queues and callers immediately.

- <a id="r-uc-sm-ord-004"></a>**R-UC-SM-ORD-004** — Validate static coordination rules in `init()` and observe `temporal.dart` invariants via `testing.dart`
  - Actor: `CommandStateMachine.init()`, `dangular_state_machine/temporal.dart`, and `CoordinationTemporalObserver` in `testing.dart`
  - Trigger: calling `init()` on a machine with coordinated commands or attaching `CoordinationTemporalObserver` inside tests
  - Preconditions: commands are registered on the machine before `init()`
  - Main flow: During `init()`, the machine **MUST** throw `StateError` if any command specifies its own `lane` in `afterLanes` or if static `afterLanes` dependencies (plus known static cross-lane `CommandPlan` dispatches) form a directed cycle. `ExecutionLane` **MUST** preserve strict non-`const` object identity so same-label lanes across modules never merge accidentally. Contract-only `temporal.dart` **MUST** expose `buildCoordinationTemporalSpec` using strictly `temporal_prop_core/contract.dart`, and `testing.dart` **MUST** provide `CoordinationTemporalObserver` attaching a dedicated `TemporalMonitor<CoordinationTraceState, Never, CoordinationTraceEvent, Never, Never>` externally to pure-Dart coordination hooks without polluting domain `TemporalSnapshot` traces or core runtime barrels.
  - Alternative flows: Non-cyclic `afterGroups`, `dropWhileLanes`, and `dropWhileGroups` declarations **MAY** reference any group or lane without forming static lane-wait cycles. When no `CoordinationTemporalObserver` is attached, core runtime execution **MUST** allocate zero `CoordinationTraceEvent` objects or monitors.
  - Postcondition: Static lane-wait deadlocks fail deterministically at `init()`, core barrels stay zero-temporal, and `testing.dart` / `verification.dart` verify ordering invariants inside `TemporalTestZone`.

- <a id="r-uc-sm-ord-005"></a>**R-UC-SM-ORD-005** — Compose and execute `CommandPlan` sequential flows with short-circuiting and ancestor-safe lane re-entrancy
  - Actor: `CommandStateMachine` author and `CommandPlan` runner
  - Trigger: dispatching an event registered with `onPlan<Ev>` or invoking `runPlan(plan)`
  - Preconditions: the machine is active and registered child commands exist for planned `dispatch` steps
  - Main flow: `CommandPlan<S, E>` **MUST** provide immutable AST constructors (`empty`, `dispatch`, `sequence`, `when`, `branch`, `guard`, `recover`, `ensure`, and static generic `awaitEffect<R>`, plus `then`) forming an associative monoid under `then`/`sequence` with identity `empty`. Selective `CommandPlan.when` **MUST** hold both `thenPlan` and `elsePlan` as inspectable AST subtrees for static inspection and branch coverage without invoking closures. The runner **MUST** execute steps in order under a scoped `CancelToken` derived from parent tokens and group subscriptions. If any step cancels, fails with an unhandled error, or drops under `PlanDropBehavior.abort`, the runner **MUST** short-circuit and skip all remaining tail steps. Before invoking any `when`, `branch`, or `guard` predicate, the runner **MUST** check cancellation, and `CommandPlan.when` **MUST** execute only the selected branch (`thenPlan` or `elsePlan`). `CommandPlan.recover` **MUST** intercept `PlanOutcome.failed` by running its fallback plan under the active scoped `CancelToken`, **MUST NOT** intercept `PlanOutcome.cancelled` or `PlanOutcome.dropped`, and **MUST NOT** catch `TemporalViolation` (letting it bypass into the active error zone or observer boundary). `CommandPlan.ensure(cleanup)` **MUST** run `cleanup` unconditionally once execution enters its body (preserving original `failed` or `cancelled` outcomes on normal cleanup finish without absorbing `TemporalViolation` into `onError`), execute `cleanup` inside an uninterruptible finalization window (not aborted by cancelled session tokens), and hold the plan settlement handle until `cleanup` settles so `cancelAndAwaitGroups` replacements await cleanup completion. During `dispose()`, the machine **MUST** transition to `_disposing`, cancel active work, await pending `ensure` cleanups and disposers, and invoke `observer.onDispose` strictly after `_disposed` transitions so cleanup dispatches never trigger post-dispose violations. When a `dispatch` child step runs inside an ancestor plan holding an `ExecutionLane`, the scheduler **MUST** recognize the ancestor token and allow same-lane re-entrancy without self-deadlock or `dropWhileLanes` self-drop (while cross-lane child dispatches follow strict acyclic lane order).
  - Alternative flows: When `PlanDropBehavior.continuePlan` applies to a dropped `dispatch` step, the runner **MUST** advance to the next step while the plan token stays active. When a plan cancels during `awaitEffect`, the runner **MUST** invoke `onCancel` synchronously and await any `Future` returned by `onCancel` before marking the plan run settled. Callers requiring effect draining before settlement **MUST** return a `Future` from `onCancel`.
  - Postcondition: Multi-step post-`init` flows stay declarative values with deterministic cancellation pruning and deadlock-free lane re-entrancy.

- <a id="r-uc-sm-ord-006"></a>**R-UC-SM-ORD-006** — Bridge `dangular_overlay` prompts into `CommandPlan` without Flutter coupling in `dangular_state_machine`
  - Actor: Flutter ViewModel author using `dangular_overlay`
  - Trigger: executing a `CommandPlan` step built via `OverlayPlanSteps.show` or `OverlayPlanSteps.schedule`
  - Preconditions: an active `OverlayNavigator` or `OverlayScheduler` exists and receives an `OverlayRoute<R>` builder
  - Main flow: `OverlayPlanSteps` (exported by `dangular_overlay`) **MUST** translate `show` and `schedule` requests into pure-Dart `CommandPlan.awaitEffect<R?>` nodes, resolving an omitted `navigator` from `CommandPlanContext.capability<OverlayNavigator>()` (throwing `StateError` if absent). When executed, `OverlayPlanSteps` **MUST** present the built `OverlayRoute<R>`, pass the dismissed result `R?` to the continuation builder, and subscribe the enclosing `CommandPlanContext.cancelToken` to remove pending entries via `OverlayScheduler.cancel` cleanly before promotion or pop an already active route via `navigator`.
  - Alternative flows: If the plan cancels before an `OverlayScheduler` entry promotes to active display, `OverlayScheduler.cancel(entry)` **MUST** remove it synchronously from the pending queue without 1-frame popup flicker and leave downstream branches unexecuted.
  - Postcondition: Overlays sequence deterministically alongside state-machine commands while `dangular_state_machine` keeps zero Flutter or `dangular_overlay` dependencies.

## Verification

- <a id="v-t-sm-ord-001"></a>**V-T-SM-ORD-001** `[test]` Given distinct commands registered on the same `ExecutionLane`, when events interleave concurrently and when uncontended `inline` events dispatch synchronously, then shared-lane commands execute in strict FIFO mutual exclusion and uncontended `inline` runs complete synchronously without `Future` allocation. Covers: `R-US-SM-ORD-001`, `R-UC-SM-ORD-001`.
- <a id="v-t-sm-ord-002"></a>**V-T-SM-ORD-002** `[test]` Given `CommandCoordination` expressions composed via `+` and commands configured with `afterLanes`, `afterGroups`, `dropWhileLanes`, and `dropWhileGroups`, when tested for identity, associativity, conflicting-lane errors, idle fast pass, snapshot barriers under later traffic, and busy drops, then algebraic laws hold, snapshotted runs settle before dependents start without starvation, and dropped `CompletableEvent` instances settle immediately. Covers: `R-US-SM-ORD-001`, `R-UC-SM-ORD-002`.
- <a id="v-t-sm-ord-003"></a>**V-T-SM-ORD-003** `[test]` Given commands using `cancelAndAwaitGroups` and commands cancelled while waiting in barriers or lane queues via `dispose()`, `parentCancelToken`, `cancelGroup()`, `cancelsGroups`, or `restartable`, when executed with async `after` cleanup hooks, then active cleanup finishes before replacement `before`/`execute` begins, self-cancellation is excluded, waiting jobs never execute, and all `CompletableEvent` callers settle cleanly. Covers: `R-US-SM-ORD-002`, `R-UC-SM-ORD-003`.
- <a id="v-t-sm-ord-004"></a>**V-T-SM-ORD-004** `[test]` Given self-lane `afterLanes` registrations, cyclic `afterLanes` or static cross-lane plan graphs, conflicting lane merges, same-label `ExecutionLane` instances, and coordinated machines under core runtime execution and `CoordinationTemporalObserver` in `testing.dart` PBT, when `init()`, `merge`, and `checkProperties()` run, then `init()` throws `StateError` on self-waits and cycles, `merge` throws `ArgumentError` on distinct lanes, distinct `ExecutionLane('x')` instances remain isolated, zero temporal monitor allocations occur in core runs, and `CoordinationTemporalObserver` catches injected ordering defects inside `TemporalTestZone`. Covers: `R-US-SM-ORD-002`, `R-US-SM-ORD-003`, `R-UC-SM-ORD-004`.
- <a id="v-t-sm-ord-005"></a>**V-T-SM-ORD-005** `[test]` Given `CommandPlan` graphs using `empty`, `dispatch`, `sequence`/`then`, `when`, `branch`, `guard`, `awaitEffect`, `recover`, and `ensure` executed via `onPlan` and `runPlan`, when run under normal settlement, error short-circuiting, fallback recovery, `TemporalViolation` emission inside `recover`/`ensure`, `dispose()` during active `ensure` cleanup, cancellation distribution, `PlanDropBehavior` variants, mid-flight `CancelGroup` interruption, and same-lane nested `dispatch` calls, then monoid and Left-Zero laws hold, `recover` intercepts only `PlanOutcome.failed` without catching `TemporalViolation` or running after cancellation, `ensure` completes uninterruptible cleanup before `onDispose()` and `cancelAndAwaitGroups` replacements without swallowing `TemporalViolation`, static `when` exposes both subtrees cleanly, cancelled/failed tails never run, `onCancel` runs cleanly, and nested child dispatches complete without self-deadlock or self-drop. Covers: `R-US-SM-ORD-004`, `R-UC-SM-ORD-005`.
- <a id="v-t-sm-ord-006"></a>**V-T-SM-ORD-006** `[test]` Given `OverlayPlanSteps.show` and `OverlayPlanSteps.schedule` inside a `CommandPlan` (with explicit `navigator` and resolved via `capability<OverlayNavigator>()`) in `dangular_overlay` widget tests, when dismissed with typed results and when interrupted while pending in the scheduler queue or mid-display by `CancelGroup` or `dispose()`, then the next `branch` observes the overlay result, and cancellation removes pending entries via `OverlayScheduler.cancel` without promotion flicker or pops the active overlay and skips subsequent plan steps. Covers: `R-US-SM-ORD-004`, `R-UC-SM-ORD-006`.
- <a id="v-l-sm-ord-001"></a>**V-L-SM-ORD-001** `[lint]` Given `packages/dangular_state_machine/` with cross-command coordination and `CommandPlan` implemented, when `check_boundaries.dart`, `dart analyze`, and runtime barrel export checks execute, then core runtime barrels contain zero `temporal_prop*` imports, `temporal.dart` depends solely on `temporal_prop_core/contract.dart` with explicit `show`, `testing.dart` avoids `temporal_prop`, core packages exclude Flutter/`dangular_overlay`/`fp_di`/`rxdart`, and static analysis passes cleanly. Covers: `R-US-SM-ORD-001`, `R-US-SM-ORD-003`, `R-US-SM-ORD-004`.
