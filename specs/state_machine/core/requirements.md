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

The suite needs a pure-Dart OOP state machine core depending only on
`fp_signal` (`packages/fp_signal/`) that exposes minimal public interfaces
first, isolates each event handler into a composable command object, backs
`StateEmitter<S>` with synchronous `fp_signal` reactivity + batched updates +
asynchronous replay streams + lazy `StateDerived<S, R>` caching, enforces
hierarchical cooperative cancellation, hosts the pure-Dart ViewModel
sub-library (`view_model.dart`), and provides safe mixin capabilities without
Flutter or `rxdart` dependencies.

## Scope

- Contract-first OOP interfaces composing ISP facets (`StateReadable`,
  `EventSink`, `LifecycleManageable`, `ObservableStateMachine`, `StateMachine`,
  `StateSource`, `SeededStateSource`, `Command`, `CommandContext`, `CancelToken`,
  `StateMachineObserver`) plus mixin capability contracts (`ShadowStateAccess`,
  `ExternalEventSink`, `ExternalNotificationSource`,
  `ExternalNotificationEmitter`, `PeriodicEventControllable`). Core generics
  `<S, E>` remain unconstrained so routers, overlays, and unit tests stay
  ergonomic while host applications **MAY** enforce domain marker bounds in host
  subclasses.
- Unified readable and observable state storage (`StateEmitter<S>`,
  `SeededStateEmitter<S>`) backed by `fp_signal` (`Signal`, `MutableSignal`,
  `BatchSignalNotifiable`, `SignalBatch`) with synchronous reads, unobserved
  equality skip, atomic two-phase batching (`commitBatch` /
  `notifyBatchListeners` / `discardStaged`), lazy async-replay broadcast
  streams, and lazy `StateDerived<S, R>` recipe caching with pre-read overrides.
- Command dispatch by event type using three-stage deterministic resolution
  (exact `runtimeType` fast-path, `DelegateableEvent` unwrapping, and
  `Command.matches(event)` inheritance subtype fallback), per-command concurrency
  policies (`inline`, `concurrent`, `sequential`, `restartable`, `droppable`,
  `debounceSequential`, `debounceRestartable`, `debounceDroppable`), stream
  binding helpers (`onEach` / `forEach`), supertype-state `delegatedCommands`
  (`Command<dynamic, dynamic>`), `bindContext`-driven custom `CommandContext`
  propagation across all aspect hooks (`before`, `execute`, `afterSuccess`,
  `afterFailure`, `after`), and subtype-compatible `capability<T>()` lookup.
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
- Pure-Dart ViewModel sub-library (`lib/view_model.dart`) specializing
  `CommandStateMachine` for UI channels while keeping `dangular_state_machine.dart`
  free of UI concepts (detailed UI/Flutter contract in
  [view model requirements](../view_model/requirements.md)).

## Out of Scope

- Detailed UI transition status semantics, one-shot view notifications,
  `FakeViewModel`, or Flutter widget bindings (owned by
  [view model requirements](../view_model/requirements.md)).
- Dependency injection containers, code generation, `rxdart`, or Flutter SDK
  dependencies.

## User Stories

- <a id="r-us-sm-core-001"></a>**R-US-SM-CORE-001** — As a library or domain author, I want a pure-Dart contract-first state machine backed by `fp_signal` without Flutter or `rxdart` dependencies, so that I can build, compose, and fake domain state machines (routers, media engines, sessions, ViewModels) on the Dart VM.
- <a id="r-us-sm-core-002"></a>**R-US-SM-CORE-002** — As a feature maintainer, I want each event handler isolated as a composable command with explicit concurrency policies and cooperative cancellation, so that complex async flows stay testable and free of stale emissions.
- <a id="r-us-sm-core-003"></a>**R-US-SM-CORE-003** — As an author extending the base state machine, I want Template Method lifecycle hooks and composable capability mixins, so that subclasses cannot leak timers or skip disposal cleanup.

## Use Cases

- <a id="r-uc-sm-core-001"></a>**R-UC-SM-CORE-001** — Manage pure construction and Template Method lifecycle
  - Actor: host or DI resource creator
  - Trigger: constructing, initializing, and disposing a state machine
  - Preconditions: none
  - Main flow: Constructing a state machine **MUST NOT** execute async side effects or invoke `init()` automatically. Calling `init()` **MUST** be idempotent, register commands once (rejecting duplicate event types with `StateError`), and invoke `onInit()`. Calling `dispose()` **MUST** be idempotent, notify observers, cancel all active command tokens, run registered mixin disposers and `onDispose()`, and close state listeners. `StateMachine<S, E>` **MUST** compose `StateReadable<S>`, `EventSink<E>`, `LifecycleManageable`, and `ObservableStateMachine` over a single concrete `CommandStateMachine<S, E>` engine with unconstrained `<S, E>` generics.
  - Alternative flows: Disposing before `init()` completes **MUST** mark the machine disposed and ignore subsequent emissions or events safely.
  - Postcondition: Subclasses cannot accidentally bypass core disposal or leak registered mixin resources.

- <a id="r-uc-sm-core-002"></a>**R-UC-SM-CORE-002** — Dispatch commands under concurrency policies and cooperative cancellation
  - Actor: caller dispatching events
  - Trigger: calling `add(event)` or `addCompletable(event)`
  - Preconditions: state machine initialized and not disposed
  - Main flow: Events **MUST** resolve deterministically in three stages: (1) O(1) exact `runtimeType` match, (2) `DelegateableEvent` unwrapping (or overridden `unwrapEvent`) matching exact `runtimeType`, and (3) registration-order `command.matches(event)` (`event is E`) inheritance subtype match (`commands` before `delegatedCommands`). When a `DelegateableEvent` wraps an inner `CompletableEvent`, settlement **MUST** complete both outer and inner completers without hanging. `inline` commands **MUST** execute synchronously on the fast path when synchronous. Policy commands **MUST** enforce `concurrent`, `sequential`, `restartable` (cancelling the previous command's token), `droppable` (ignoring incoming events while busy), and `debounce*` policies. When a parent cancel token cancels, the machine disposes, or a `restartable` command is superseded, the command's `CancelToken` **MUST** cancel immediately and its command-bound emitter **MUST** stop delivering new states (`isDone == true`).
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
  - Main flow: Shadow state updates **MUST NOT** notify state listeners (`ShadowStateMixin` **MUST** implement `ShadowStateAccess<U>`). External channels (`ExternalChannelMixin` **MUST** implement `ExternalEventSink<EE>`, `ExternalNotificationSource<EN>`, and `ExternalNotificationEmitter<EN>`) **MUST** deliver inbound external events and outbound delegate notifications symmetrically and close on disposal. Periodic heartbeat mixins (`PeriodicEventMixin` **MUST** implement `PeriodicEventControllable`) **MUST** invoke a fresh event factory per tick, short-circuit when disposed, and auto-cancel their timer on machine disposal without subclass `super.dispose()` boilerplate. Observers **MUST** receive `onCreate`, `onEvent`, `onChange`, `onError`, and `onDispose` hooks (supporting nullable states cleanly), and `registerObserver` **MUST** ignore registrations while `isDisposing || isDisposed`.
  - Alternative flows: `delegatedCommands` **MUST** accept supertype-state commands (`List<Command<dynamic, dynamic>>`). `Command.bindContext(CommandContext<dynamic, dynamic>)` **MUST** adapt state/event/emitter types and construct any custom `CommandContext` subtype once before `before` runs so `before`, `execute`, `afterSuccess`, `afterFailure`, and `after` all receive the exact same bound context instance (supporting `covariant` subtype narrowing in subclass hooks). `capability<T>()` **MUST** check exact key `_capabilities[T]` first and fall back to the first registered capability assignable to `T` so supertype base capabilities (such as `ViewChannels<BaseN>`) resolve cleanly while explicit adapters for `T` retain precedence. If `command.bindContext` throws synchronously, active job tracking **MUST** still clean up without stalling sequential or droppable queues.
  - Postcondition: Cross-cutting capabilities compose cleanly without bloating core generics.

- <a id="r-uc-sm-core-005"></a>**R-UC-SM-CORE-005** — Expose `fp_signal` reactivity, replay streams, batching, and `StateDerived<S, R>` caching on `StateEmitter`
  - Actor: state machine, derived consumer, or stream subscriber
  - Trigger: reading `.signal`, calling `derived(token)`, updating inside `SignalBatch.run`, or subscribing to `.stream`
  - Preconditions: `StateEmitter<S>` or `SeededStateEmitter<S>` active
  - Main flow: `StateSource<S>` **MUST** expose a non-throwing `Signal<S?> get signal` (`SeededStateSource<S>` **MUST** expose non-null `Signal<S> get signal`), compose a `BatchSignalNotifiable` backing participating natively in `SignalBatch.run` (`commitBatch` / `notifyBatchListeners` / `discardStaged`), skip equality checks while unobserved, notify signal listeners when unseeded `StateEmitter<S>` transitions `hasValue` `false -> true` (including first `emit(null)`), and provide lazy `derived(token)` caching with constructor `overrides` and pre-read `overrideDerived` (allowing overriding constructor defaults before first `derived(token)` read, asserting in debug mode and no-oping in release mode on late overrides). `StateEmitter.stream` **MUST** allocate lazily (`Stream.multi`) on first read, return an empty done stream if closed, and asynchronously replay the latest committed value once to each new subscriber when `hasValue == true` before delivering subsequent committed emissions (rolling back staged writes cleanly on `discardStaged()`).
  - Alternative flows: `StateEmitter.close()` **MUST** dispose its signal backing, close any active stream controllers, clear cached derived entries, refuse post-close cache repopulation, and ignore later writes or listener additions.
  - Postcondition: Downstream `fp_signal` / `fp_listenable` graphs receive glitch-free batched updates and existing `StreamBuilder` consumers receive the current state on mount without `rxdart`.

## Verification

- <a id="v-t-sm-core-001"></a>**V-T-SM-CORE-001** `[test]` Given a `CommandStateMachine` subclass with registered disposers and mixins, when constructed, initialized twice, disposed twice, and substituted through narrow facets (`StateReadable`, `EventSink`, `LifecycleManageable`, `ObservableStateMachine`), then construction runs no `onInit`, `init()` and `dispose()` are idempotent, duplicate command registrations throw `StateError`, facet substitutability compiles cleanly with unconstrained generics, and all disposers run on disposal. Covers: R-US-SM-CORE-001, R-US-SM-CORE-003, R-UC-SM-CORE-001.
- <a id="v-t-sm-core-002"></a>**V-T-SM-CORE-002** `[test]` Given commands under `inline`, `concurrent`, `sequential`, `restartable`, `droppable`, and `debounce*` policies, an exact handler plus a base-event handler, and `DelegateableEvent` wrappers (including wrapped `CompletableEvent` instances), when overlapping, subclass, or wrapped events arrive, then exact `runtimeType` beats inheritance fallback, `DelegateableEvent` unwraps cleanly and settles both completers, `SubEvent extends BaseEvent` dispatches to the base command, each concurrency policy enforces its exact execution/cancellation semantics, and superseded commands cannot emit after cancellation. Covers: R-US-SM-CORE-002, R-UC-SM-CORE-002.
- <a id="v-t-sm-core-003"></a>**V-T-SM-CORE-003** `[test]` Given a hierarchical `parentCancelToken` (simulating session teardown) and stream-bound `onEach`/`forEach` commands, when the parent token cancels or the machine disposes mid-flight, then active command tokens cancel synchronously, subscriptions close, and late emissions become no-ops. Covers: R-US-SM-CORE-002, R-UC-SM-CORE-002.
- <a id="v-t-sm-core-004"></a>**V-T-SM-CORE-004** `[test]` Given a machine overriding `scheduleEvent` with a sequential/droppable queue and `addCompletable`, when events succeed, throw, drop, or are pending at disposal, then every returned `Future` settles cleanly without hanging. Covers: R-US-SM-CORE-001, R-UC-SM-CORE-003.
- <a id="v-t-sm-core-005"></a>**V-T-SM-CORE-005** `[test]` Given shadow state (`ShadowStateAccess`), external channel (`ExternalEventSink`, `ExternalNotificationSource`, `ExternalNotificationEmitter`), periodic heartbeat (`PeriodicEventControllable`), supertype-state `delegatedCommands`, a custom `CommandContext` created in `bindContext`, subtype-compatible `capability<T>()` registrations (including exact-type adapter precedence), nullable state emissions, and a recording observer, when events and ticks execute until disposal, then shadow updates trigger zero state notifications, external channels relay symmetrically, periodic timers stop on disposal, supertype delegated commands emit concrete states, all five aspect hooks (`before`, `execute`, `afterSuccess`, `afterFailure`, `after`) receive the exact custom context instance, `capability<BaseCap>()` resolves subtype registrations while exact overrides win, nullable transitions forward safely, mixin contract facets match their declarations, and observer hooks ignore post-disposing registrations. Covers: R-US-SM-CORE-003, R-UC-SM-CORE-004.
- <a id="v-t-sm-core-006"></a>**V-T-SM-CORE-006** `[test]` Given `StateEmitter` and `SeededStateEmitter` over `fp_signal` with lazy replay `.stream`, `StateDerived<S, R>` recipes, and `SignalBatch.run`, when subscribers mount after emissions, batches mutate state alongside other signals, overrides supply replacements before first read vs after first read in debug mode, and emitters close, then new stream subscribers receive one async replay, batches commit atomically in Phase 1a before Phase 2 derived flush, repeated `derived(token)` calls return identical instances sharing one calculation, unused emitters allocate no derived cache, late overrides assert in debug mode, and `close()` clears cached entries. Covers: R-US-SM-CORE-001, R-UC-SM-CORE-005.
- <a id="v-l-sm-core-001"></a>**V-L-SM-CORE-001** `[lint]` Given `packages/dangular_state_machine`, when boundary checks and `dart analyze` run, then `fp_signal` is the sole runtime dependency, no Flutter, `rxdart`, `provider`, or `fp_di` library is imported, and analysis passes cleanly. Covers: R-US-SM-CORE-001.
