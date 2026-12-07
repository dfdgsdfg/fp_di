---
type: requirement
title: "State Machine Core — Requirements"
description: "Requirements for the pure-Dart OOP contract-first state machine engine (dangular_state_machine) with commands, policies, scheduling, cancellation, and capability mixins."
tags: [state-machine, command, concurrency, cancellation]
id_prefix: "SM-CORE"
---

# State Machine Core — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Monolithic state controllers accumulate dozens of unrelated event handlers, mix
business orchestration with view frameworks, leak timers or in-flight async
operations after disposal, and require repetitive `super.init()` /
`super.dispose()` ordering rules that break silently in subclasses.

The suite needs a zero-dependency pure-Dart OOP state machine core that exposes
minimal public interfaces first, isolates each event handler into a composable
command object, supports per-command concurrency policies and machine-wide
event scheduling, enforces hierarchical cooperative cancellation, and provides
safe mixin capabilities without Flutter or `rxdart` dependencies.

## Scope

- Contract-first OOP interfaces (`StateSource`, `EventSink`, `StateMachine`,
  `Command`, `CommandContext`, `CancelToken`, `StateMachineObserver`).
- Unified readable and observable state storage supporting synchronous reads,
  listener subscriptions, and stream projection without splitting Push versus
  Pull into separate base class hierarchies.
- Command dispatch by event type with per-command concurrency policies
  (`inline`, `concurrent`, `sequential`, `restartable`, `droppable`,
  `debounceSequential`, `debounceRestartable`, `debounceDroppable`), stream
  binding helpers (`onEach` / `forEach`), and reusable delegated commands with
  aspect hooks.
- Machine-wide event scheduling hook (`scheduleEvent`) and awaitable
  `CompletableEvent` completion semantics.
- Hierarchical cooperative cancellation (`parentCancelToken` -> machine ->
  per-command `CancelToken`) with automatic cancellation on disposal or
  supersession.
- Template Method lifecycle (`init()` / `dispose()` owned by the base class,
  subclasses override `onInit()` / `onDispose()`, and mixins register disposers
  so cleanup cannot be skipped).
- Composable capability mixins: shadow (un-emittable) state, external mediator
  channel, and periodic heartbeat events.

## Out of Scope

- UI-specific transition status (`busy` / `idle`), one-shot view notifications,
  or Flutter widget bindings (owned by [view model requirements](../view_model/requirements.md)).
- Dependency injection containers, code generation, `rxdart`, or Flutter SDK
  dependencies.

## User Stories

- <a id="r-us-sm-core-001"></a>**R-US-SM-CORE-001** — As a library or domain author, I want a pure-Dart contract-first state machine with zero external dependencies, so that I can build and fake domain state machines (routers, media engines, sessions) on the Dart VM.
- <a id="r-us-sm-core-002"></a>**R-US-SM-CORE-002** — As a feature maintainer, I want each event handler isolated as a composable command with explicit concurrency policies and cooperative cancellation, so that complex async flows stay testable and free of stale emissions.
- <a id="r-us-sm-core-003"></a>**R-US-SM-CORE-003** — As an author extending the base state machine, I want Template Method lifecycle hooks and composable capability mixins, so that subclasses cannot leak timers or skip disposal cleanup.

## Use Cases

- <a id="r-uc-sm-core-001"></a>**R-UC-SM-CORE-001** — Manage pure construction and Template Method lifecycle
  - Actor: host or DI resource creator
  - Trigger: constructing, initializing, and disposing a state machine
  - Preconditions: none
  - Main flow: Constructing a state machine **MUST NOT** execute async side effects or invoke `init()` automatically. Calling `init()` **MUST** be idempotent, register commands once (rejecting duplicate event types with `StateError`), and invoke `onInit()`. Calling `dispose()` **MUST** be idempotent, notify observers, cancel all active command tokens, run registered mixin disposers and `onDispose()`, and close state listeners.
  - Alternative flows: Disposing before `init()` completes **MUST** mark the machine disposed and ignore subsequent emissions or events safely.
  - Postcondition: Subclasses cannot accidentally bypass core disposal or leak registered mixin resources.

- <a id="r-uc-sm-core-002"></a>**R-UC-SM-CORE-002** — Dispatch commands under concurrency policies and cooperative cancellation
  - Actor: caller dispatching events
  - Trigger: calling `add(event)` or `addCompletable(event)`
  - Preconditions: state machine initialized and not disposed
  - Main flow: Events **MUST** route by concrete `eventType` to their registered command. `inline` commands **MUST** execute synchronously on the fast path when synchronous. Policy commands **MUST** enforce `concurrent`, `sequential`, `restartable` (cancelling the previous command's token), `droppable` (ignoring incoming events while busy), and `debounce*` policies. When a parent cancel token cancels, the machine disposes, or a `restartable` command is superseded, the command's `CancelToken` **MUST** cancel immediately and its command-bound emitter **MUST** stop delivering new states (`isDone == true`).
  - Alternative flows: A command throwing an uncaught error **MUST** route that error to observers and error callbacks rather than crashing the dispatcher silently, and **MUST** still complete any `CompletableEvent`.
  - Postcondition: Superseded or post-dispose commands cannot overwrite newer state.

- <a id="r-uc-sm-core-003"></a>**R-UC-SM-CORE-003** — Coordinate cross-event ordering with `scheduleEvent` and `CompletableEvent`
  - Actor: specialized state machine (such as a router) or awaiting caller
  - Trigger: calling `add(event)` or `addCompletable(event)` on a machine that overrides `scheduleEvent`
  - Preconditions: state machine defines a custom scheduler policy
  - Main flow: Both `add` and `addCompletable` **MUST** route through `scheduleEvent`. `addCompletable` **MUST** return a `Future<void>` that completes when the scheduled command finishes (or settles cleanly if dropped or disposed before execution).
  - Alternative flows: Machines without a custom `scheduleEvent` **MUST** execute `inline` commands immediately without adding unnecessary queue hops.
  - Postcondition: Callers awaiting `addCompletable` never hang forever when an event is dropped or the machine disposes.

- <a id="r-uc-sm-core-004"></a>**R-UC-SM-CORE-004** — Extend machines with capability mixins, delegated commands, and observers
  - Actor: domain author or mediator
  - Trigger: mixing in shadow state, external channel, or periodic heartbeat, or registering observers
  - Preconditions: host extends `CommandStateMachine`
  - Main flow: Shadow state updates **MUST NOT** notify state listeners. External channels **MUST** deliver inbound external events and outbound delegate notifications symmetrically and close on disposal. Periodic heartbeat mixins **MUST** invoke a fresh event factory per tick, short-circuit when disposed, and auto-cancel their timer on machine disposal without subclass `super.dispose()` boilerplate. Observers **MUST** receive `onCreate`, `onEvent`, `onChange`, `onError`, and `onDispose` hooks.
  - Alternative flows: Delegated commands **MAY** share action logic across machines and run `before` / `after` / `afterSuccess` / `afterFailure` aspect hooks.
  - Postcondition: Cross-cutting capabilities compose cleanly without bloating core generics.

## Verification

- <a id="v-t-sm-core-001"></a>**V-T-SM-CORE-001** `[test]` Given a `CommandStateMachine` subclass with registered disposers and mixins, when constructed, initialized twice, and disposed twice, then construction runs no `onInit`, `init()` and `dispose()` are idempotent, duplicate command registrations throw `StateError`, and all disposers run on disposal. Covers: R-US-SM-CORE-001, R-US-SM-CORE-003, R-UC-SM-CORE-001.
- <a id="v-t-sm-core-002"></a>**V-T-SM-CORE-002** `[test]` Given commands under `inline`, `concurrent`, `sequential`, `restartable`, `droppable`, and `debounce*` policies, when overlapping events arrive, then each policy enforces its exact execution/cancellation semantics and superseded commands cannot emit after cancellation. Covers: R-US-SM-CORE-002, R-UC-SM-CORE-002.
- <a id="v-t-sm-core-003"></a>**V-T-SM-CORE-003** `[test]` Given a hierarchical `parentCancelToken` (simulating session teardown) and stream-bound `onEach`/`forEach` commands, when the parent token cancels or the machine disposes mid-flight, then active command tokens cancel synchronously, subscriptions close, and late emissions become no-ops. Covers: R-US-SM-CORE-002, R-UC-SM-CORE-002.
- <a id="v-t-sm-core-004"></a>**V-T-SM-CORE-004** `[test]` Given a machine overriding `scheduleEvent` with a sequential/droppable queue and `addCompletable`, when events succeed, throw, drop, or are pending at disposal, then every returned `Future` settles cleanly without hanging. Covers: R-US-SM-CORE-001, R-UC-SM-CORE-003.
- <a id="v-t-sm-core-005"></a>**V-T-SM-CORE-005** `[test]` Given shadow state, external channel, periodic heartbeat, delegated command aspect hooks, and a recording observer, when events and ticks execute until disposal, then shadow updates trigger zero state notifications, external channels relay symmetrically, periodic timers stop on disposal, and observer hooks record the full lifecycle. Covers: R-US-SM-CORE-003, R-UC-SM-CORE-004.
- <a id="v-l-sm-core-001"></a>**V-L-SM-CORE-001** `[lint]` Given `packages/dangular_state_machine`, when boundary checks and `dart analyze` run, then the package declares zero runtime dependencies, imports no Flutter or `rxdart` library, and passes analysis cleanly. Covers: R-US-SM-CORE-001.
