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
`fp_cancel` (`packages/fp_cancel/`), `fp_key` (`packages/fp_key/`),
`fp_signal` (`packages/fp_signal/`), `temporal_prop_core`, and
`temporal_prop` (`lib/verification.dart`) that exposes minimal public
interfaces first, isolates each event handler into a composable command object
registered via `on<Ev extends E>(Command<S, Ev>)`, backs `StateEmitter<S>` with
synchronous `fp_signal` reactivity + batched updates + asynchronous replay
streams + lazy `StateSelector<S, R>` caching, builds hierarchical and
group-scoped cancellation atop `fp_cancel`, hosts the temporal verification
sub-library (`verification.dart`), and provides safe mixin capabilities without
Flutter or `rxdart` dependencies.

## Scope

- Contract-first OOP interfaces composing ISP facets (`StateReadable`,
  `EventSink`, `LifecycleManageable`, `ObserverManageable`, `StateMachine`,
  `StateSource`, `SeededStateSource`, `Command`, `CommandContext`, `CancelToken`,
  `CancelReason`, `CancelGroup`, `StateMachineObserver`, `CommandObserver`) plus mixin capability contracts
  (`ShadowStateAccess`, `ExternalEventSink`, `ExternalNotificationSource`,
  `ExternalNotificationEmitter`, `PeriodicEventControllable`). Core generics
  `<S, E>` remain unconstrained so routers, overlays, and unit tests stay
  ergonomic while host applications **MAY** enforce domain marker bounds in host
  subclasses.
- Unified readable and observable state storage (`StateEmitter<S>`,
  `SeededStateEmitter<S>`) backed by `fp_signal` (`Signal`, `MutableSignal`,
  `BatchSignalNotifiable`, `SignalBatch`) with synchronous reads, unobserved
  equality skip, atomic two-phase batching (`commitBatch` /
  `notifyBatchListeners` / `discardStaged`), lazy async-replay broadcast
  streams, and lazy `StateSelector<S, R>` recipe caching with pre-read overrides.
- Command dispatch by event type using three-stage deterministic resolution
  (exact `runtimeType` fast-path, `DelegatableEvent` unwrapping, and
  `Command.matches(event)` inheritance subtype fallback), per-command concurrency
  policies (`inline`, `concurrent`, `sequential`, `restartable`, `droppable`,
  `debounceSequential`, `debounceRestartable`, `debounceDroppable`), stream
  binding helpers (`onEach` / `forEach`), `on<Ev extends E>(Command<S, Ev>)` and
  supertype-state `onDelegated(Command<dynamic, dynamic>)` constructor
  registration, `bindContext`-driven custom `CommandContext` propagation across
  all four execution hooks (`before`, `execute`, `onError`, `after` — omitting
  exception-based `afterSuccess` / `afterFailure` because core engines cannot
  infer domain business success for value-based error styles such as
  `Either<Failure, R>`), and subtype-compatible `capability<T>()` lookup.
- Machine-wide event scheduling hook (`scheduleEvent`) and awaitable
  `CompletableEvent` completion semantics.
- Algebraic cooperative cancellation (`CancelToken.never`, `CancelToken.cancelled`,
  `|` / `any`, `&` / `all`, `timeout`, `fromFuture`, `CancelToken.when(Signal<bool>)`,
  `asSignal` / `asReasonSignal`, `CancelReason` ADT, and cross-command `CancelGroup`
  propagation) with automatic cancellation on disposal, supersession, or group cancellation.
- Template Method lifecycle (`init()` / `dispose()` owned by the base class,
  subclasses override `onInit()` / `onDispose()`, and mixins register disposers
  so cleanup cannot be skipped).
- Composable capability mixins: shadow (un-emittable) state, external mediator
  channel, and periodic heartbeat events.
- Algebraic Reader/Lens projections on `CommandContext` (`CommandContextAlgebra`:
  `withCancel`, `withEvent`, `withCapability`, `focus`, `update`, `read`),
  `Command` lifting (`CommandAlgebra`: `contramapEvent`, `focusState`,
  `withPolicy`, `withCancelToken`, `withScopedCancel`, `withTimeout`), and
  1-generic `CancelToken` tasks (`CancelTask<T>`,
  `CancelledException`, and `CancelTokenAlgebra.throwIfCancelled`).
- Clear boundary keeping Flutter UI channels, `ViewModel`, and `fp_listenable`
  inside `dangular_view_model` ([view model requirements](../view_model/requirements.md)).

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
  - Main flow: Constructing a state machine **MUST NOT** execute async side effects or invoke `init()` automatically. Calling `init()` **MUST** be idempotent, register commands once (rejecting duplicate event types with `StateError` and asserting in debug mode that every command declares a concrete `eventType`, rejecting `dynamic`, `Object`, and `Object?`), and invoke `onInit()`. Calling `dispose()` **MUST** be idempotent, notify observers, cancel all active command tokens, run registered mixin disposers and `onDispose()`, and close state listeners. `StateMachine<S, E>` **MUST** compose `StateReadable<S>`, `EventSink<E>`, `LifecycleManageable`, and `ObserverManageable` over a single concrete `CommandStateMachine<S, E>` engine with unconstrained `<S, E>` generics.
  - Alternative flows: Disposing before `init()` completes **MUST** mark the machine disposed and ignore subsequent emissions or events safely.
  - Postcondition: Subclasses cannot accidentally bypass core disposal or leak registered mixin resources.

- <a id="r-uc-sm-core-002"></a>**R-UC-SM-CORE-002** — Dispatch commands under concurrency policies and cooperative cancellation
  - Actor: caller dispatching events
  - Trigger: calling `add(event)` or `addCompletable(event)`
  - Preconditions: state machine initialized and not disposed
  - Main flow: `StateMachineObserver.onEvent` **MUST** receive the originally dispatched `scheduled` event. Events **MUST** resolve deterministically in three stages: (1) O(1) exact `runtimeType` match (`scheduled`), (2) guarded single-call `unwrapEvent` (`DelegatableEvent`, running only after `_inactive`/`!_initialized` guards inside `_reportError` isolation) matching exact `runtimeType`, and (3) registration-order `command.matches(candidate)` (`candidate is E`) inheritance subtype match (`commands` before `delegatedCommands`, testing `scheduled` before `unwrapped`). Matches via Stage 2 or unwrapped Stage 3 **MUST** pass the unwrapped event to `CommandContext.event`, and subtype events falling back to one base command **MUST** share that command's concurrency runner. Settlement **MUST** complete outer, unwrapped, and `scheduleEvent`-transformed `CompletableEvent` completers (including inner unwrapped completers of transformed events) without hanging. `inline` commands **MUST** execute synchronously on the fast path when synchronous. Policy commands **MUST** enforce `concurrent`, `sequential`, `restartable` (cancelling the previous command's token with `SupersededCancelReason`), `droppable` (ignoring incoming events while busy), and `debounce*` policies. Commands registered with `cancelsGroups` (or imperative `cancelGroup`) **MUST** synchronously cancel active, queued, and debounced commands in those `CancelGroup`s with `GroupCancelReason` and rotate each cancelled group to a fresh active generation. Composite `CancelToken` combinators (`|`/`any`, `&`/`all`, `timeout`, `fromFuture`, `when`) **MUST** preserve bounded distributive lattice identities and lazy auto-detach on terminal cancellation. When a parent cancel token cancels, a joined `CancelGroup` cancels, the machine disposes, or a `restartable` command is superseded, the command's `CancelToken` **MUST** cancel immediately with the corresponding `CancelReason` and its command-bound emitter **MUST** stop delivering new states (`isDone == true`).
  - Alternative flows: A command throwing an uncaught error **MUST** route that error to observers and error callbacks rather than crashing the dispatcher silently, and **MUST** still complete any `CompletableEvent`.
  - Postcondition: Superseded or post-dispose commands cannot overwrite newer state.

- <a id="r-uc-sm-core-003"></a>**R-UC-SM-CORE-003** — Coordinate cross-event ordering with `scheduleEvent` and `CompletableEvent`
  - Actor: specialized state machine (such as a router) or awaiting caller
  - Trigger: calling `add(event)` or `addCompletable(event)` on a machine that overrides `scheduleEvent`
  - Preconditions: state machine defines a custom scheduler policy
  - Main flow: Both `add` and `addCompletable` **MUST** route through `scheduleEvent`. `addCompletable` **MUST** return a `Future<void>` that completes when the scheduled command finishes (or settles cleanly if dropped or disposed before execution).
  - Alternative flows: Machines without a custom `scheduleEvent` **MUST** execute `inline` commands immediately without adding unnecessary queue hops.
  - Postcondition: Callers awaiting `addCompletable` never hang forever when an event is dropped or the machine disposes. `CommandStateMachine.onUnstartedEventSettled(E event, UnstartedEventReason reason)` **MUST** fire synchronously at most once before caller settlement for every dispatched event that settles before command `bindContext` or plan `buildForEvent` runs (covering `inactive`, `scheduleDropped`, `unhandled`, `debounced`, `policyDropped`, and `cancelled`), while never firing for internal `runPlan` sentinels or unreached `CommandPlan` nodes.

- <a id="r-uc-sm-core-004"></a>**R-UC-SM-CORE-004** — Extend machines with capability mixins, delegated commands, and observers
  - Actor: domain author or mediator
  - Trigger: mixing in shadow state, external channel, or periodic heartbeat, or registering observers
  - Preconditions: host extends `CommandStateMachine`
  - Main flow: Shadow state updates **MUST NOT** notify state listeners (`ShadowStateMixin` **MUST** implement `ShadowStateAccess<U>`). External channels (`ExternalChannelMixin` **MUST** implement `ExternalEventSink<EE>`, `ExternalNotificationSource<EN>`, and `ExternalNotificationEmitter<EN>`) **MUST** deliver inbound external events and outbound delegate notifications symmetrically and close on disposal. Periodic heartbeat mixins (`PeriodicEventMixin` **MUST** implement `PeriodicEventControllable`) **MUST** invoke a fresh event factory per tick, short-circuit when disposed, and auto-cancel their timer on machine disposal without subclass `super.dispose()` boilerplate. Observers **MUST** receive `onCreate`, `onEvent`, `onChange`, `onError`, and `onDispose` hooks (supporting nullable states cleanly), and `registerObserver` **MUST** ignore registrations while `isDisposing || isDisposed`. `CommandObserver` (sub-interfaceable via `implements StateMachineObserver`, registered via `registerObserver` or constructor `observers`) **MUST** receive isolated, read-only lifecycle callbacks with `matchedEvent`: `onCommandStart` fires once before `command.bindContext`, `onCommandCancel` fires synchronously when cancelled with the `CancelReason` (at most once per run, before disposal clears observers, suppressing `onCommandComplete` while coexisting with `onCommandError`), `onCommandError` fires per uncaught throw (`bindContext`, `before`, `execute`, `command.onError`, `after`) without duplicating `StateMachineObserver.onError` on the same `CommandObserver` instance (while non-command machine errors still invoke `StateMachineObserver.onError` on all observers), and `onCommandComplete` fires once only after `command.after` finishes cleanly with zero uncaught errors and zero cancellation.
  - Alternative flows: `delegatedCommands` **MUST** accept supertype-state commands (`List<Command<dynamic, dynamic>>`). `Command.bindContext(CommandContext<dynamic, dynamic>)` **MUST** adapt state/event/emitter types (including adapting `CommandEmitter.forEach` via `onEach` + `call` so supertype emitters never throw covariant closure `TypeError`s) and construct any custom `CommandContext` subtype once before `before` runs so `before`, `execute`, `onError`, and `after` all receive the exact same bound context instance (supporting `covariant` subtype narrowing in subclass hooks). Observer and machine error reporting **MUST** always precede `command.onError`; `command.onError` **MUST** run only on uncaught `before` or `execute` exceptions when `context.cancelToken.isCancelled == false` (skipped when cancelled), `after` **MUST** run unconditionally after `execute` or `onError`, and exception-based `afterSuccess` / `afterFailure` hooks **MUST NOT** exist on core `Command`. `capability<T>()` **MUST** return `null` when `isDisposing || isDisposed` (on both machine and mixins), check exact key `_capabilities[T]` first, and exclude `T == Object` from subtype fallback before falling back to the first registered capability assignable to `T` (preserving explicit adapter precedence). If `command.bindContext` throws synchronously, active job tracking **MUST** still clean up without stalling sequential or droppable queues.
  - Postcondition: Cross-cutting capabilities compose cleanly without bloating core generics.

- <a id="r-uc-sm-core-005"></a>**R-UC-SM-CORE-005** — Expose `fp_signal` reactivity, replay streams, batching, and `StateSelector<S, R>` caching on `StateEmitter`
  - Actor: state machine, derived consumer, or stream subscriber
  - Trigger: reading `.signal`, calling `derived(token)`, updating inside `SignalBatch.run`, or subscribing to `.stream`
  - Preconditions: `StateEmitter<S>` or `SeededStateEmitter<S>` active
  - Main flow: `StateSource<S>` **MUST** expose a non-throwing `Signal<S?> get signal` (`SeededStateSource<S>` **MUST** expose non-null `Signal<S> get signal`), compose a `BatchSignalNotifiable` backing participating natively in `SignalBatch.run` (`commitBatch` / `notifyBatchListeners` / `discardStaged`), skip equality checks while unobserved, notify signal listeners when unseeded `StateEmitter<S>` transitions `hasValue` `false -> true` (including first `emit(null)`), and provide lazy `selectBy(selector)` caching with constructor `overrides` and pre-read `overrideSelector` (allowing overriding constructor defaults before first `selectBy(selector)` read, asserting in debug mode and no-oping in release mode on late overrides). `StateEmitter.stream` **MUST** allocate lazily (`Stream.multi`) on first read, return an empty done stream if closed, and asynchronously replay the latest committed value once to each new subscriber when `hasValue == true` before delivering subsequent committed emissions (rolling back staged writes cleanly on `discardStaged()`).
  - Alternative flows: `StateEmitter.close()` **MUST** dispose its signal backing, close any active stream controllers, clear cached derived entries, refuse post-close cache repopulation, and ignore later writes or listener additions.
  - Postcondition: Downstream `fp_signal` / `fp_listenable` graphs receive glitch-free batched updates and existing `StreamBuilder` consumers receive the current state on mount without `rxdart`.

- <a id="r-uc-sm-core-006"></a>**R-UC-SM-CORE-006** — Compose contexts, commands, and cancel-aware pipelines algebraically
  - Actor: command or feature author
  - Trigger: transforming a `CommandContext`, lifting a `Command`, or running a `CancelTask` pipeline
  - Preconditions: valid `CommandContext` or `CancelToken`
  - Main flow: `withCancel` **MUST** narrow both `cancelToken` (`this.cancelToken | token`) and `emit` (`isDone`, `call`, `onEach`, `forEach`) so local cancellation closes scoped stream bindings without cancelling the outer command. `focus` **MUST** project state reads and emissions through `(get, set)` lenses against the latest outer state. Lifted commands (`contramapEvent`, `focusState`, `withPolicy`, `withCancelToken`, `withScopedCancel`, `withTimeout`) **MUST** preserve custom `bindContext` subclasses once per run. `CancelTask<T>` computations (`value`, `of`, `map`, `flatMap`, `andThen`, `tap`, `zip2`, `all`, `withCancel`, `withScopedCancel`, `withTimeout`, `onCancel`) and `CancelScope` **MUST** decouple from machine state/events, preserve synchronous execution on synchronous steps, short-circuit with `CancelledException` when cancelled between steps, and allow `onCancel` recovery only for local cancellations while never swallowing outer cancellation.
  - Alternative flows: `CancelTask.zip2` and `CancelTask.all` **MUST** cancel sibling branches on first failure when `cancelSiblingOnError` is true without leaking unhandled async errors. When `CommandStateMachine` catches `CancelledException` from `before` or `execute`, it **MUST** treat it cleanly as cooperative cancellation if `context.cancelToken.isCancelled` is true and report it to command error handling otherwise.
  - Postcondition: Commands stay clean Reader/Lens environments while cancel-aware async orchestration composes via `CancelTask<T>` and `CancelScope`.

## Verification

- <a id="v-t-sm-core-001"></a>**V-T-SM-CORE-001** `[test]` Given a `CommandStateMachine` subclass with registered disposers and mixins (and debug wildcard `eventType` checks), when constructed, initialized twice, disposed twice, and substituted through narrow facets (`StateReadable`, `EventSink`, `LifecycleManageable`, `ObserverManageable`), then construction runs no `onInit`, `init()` and `dispose()` are idempotent, duplicate command registrations throw `StateError`, debug `init()` asserts against `dynamic`/`Object`/`Object?` event types, facet substitutability compiles cleanly with unconstrained generics, and all disposers run on disposal. Covers: R-US-SM-CORE-001, R-US-SM-CORE-003, R-UC-SM-CORE-001.
- <a id="v-t-sm-core-002"></a>**V-T-SM-CORE-002** `[test]` Given commands under `inline`, `concurrent`, `sequential`, `restartable`, `droppable`, and `debounce*` policies, an exact handler plus a base-event handler, and `DelegatableEvent` / `scheduleEvent`-transformed wrappers (including wrapped `CompletableEvent` instances and throwing `unwrapEvent` cases), when overlapping, subclass, or wrapped events arrive, then exact `runtimeType` beats inheritance fallback, guarded single-call `unwrapEvent` isolates exceptions and settles outer, unwrapped, and transformed `CompletableEvent` completers (passing `matchedEvent` to `CommandContext.event` and outer `scheduled` to `StateMachineObserver.onEvent`), `SubEvent extends BaseEvent` dispatches to the base command sharing its concurrency runner, each concurrency policy enforces its exact execution/cancellation semantics, and superseded commands cannot emit after cancellation. Covers: R-US-SM-CORE-002, R-UC-SM-CORE-002.
- <a id="v-t-sm-core-003"></a>**V-T-SM-CORE-003** `[test]` Given `fp_cancel` `CancelToken` combinators bridged with `fp_signal` (`cancelTokenWhen`, `SignalCancelBridge.toCancelToken`, `CancelTokenSignalBridge.asSignal`/`asReasonSignal`), `CancelGroup` cross-command registrations, and stream-bound `onEach`/`forEach` commands, when signal predicates flip `true`, groups cancel, parent tokens cancel, or the machine disposes mid-flight, then bridges latch once synchronously, active command tokens cancel synchronously with exact `CancelReason`, subscriptions close, queued/debounced group commands settle cleanly, and late emissions become no-ops. Covers: R-US-SM-CORE-002, R-UC-SM-CORE-002.
- <a id="v-t-sm-core-004"></a>**V-T-SM-CORE-004** `[test]` Given a machine overriding `scheduleEvent` with a sequential/droppable queue and `addCompletable`, when events succeed, throw, drop, or are pending at disposal, then every returned `Future` settles cleanly without hanging. Covers: R-US-SM-CORE-001, R-UC-SM-CORE-003.
- <a id="v-t-sm-core-005"></a>**V-T-SM-CORE-005** `[test]` Given shadow state (`ShadowStateAccess`), external channel (`ExternalEventSink`, `ExternalNotificationSource`, `ExternalNotificationEmitter`), periodic heartbeat (`PeriodicEventControllable`), supertype-state `delegatedCommands`, a custom `CommandContext` created in `bindContext` (plus failing `bindContext`), subtype-compatible `capability<T>()` registrations (including `Object` fallback exclusion, exact-type adapter precedence, and post-disposing machine/mixin `null` returns), nullable state emissions, a recording `StateMachineObserver`, and a recording `CommandObserver` (including throwing observer isolation), when events and ticks execute across normal, throwing, chained-failure, and cancelled runs until disposal, then shadow updates trigger zero state notifications, external channels relay symmetrically, periodic timers stop on disposal, supertype delegated commands emit concrete states, all four execution hooks (`before`, `execute`, `onError`, `after`) receive the exact custom context instance (`command.onError` runs after error reporting only on uncaught `before`/`execute` errors when uncancelled), `CommandObserver` receives `matchedEvent`, fires `onCommandStart` before `bindContext`, fires synchronous single-shot `onCommandCancel` with exact `CancelReason` (suppressing `onCommandComplete` and coexisting with `onCommandError`), fires `onCommandComplete` only after clean `after`, and deduplicates `onCommandError` vs `StateMachineObserver.onError` per throw while non-command errors hit all observers, `capability<BaseCap>()` resolves subtype registrations while excluding `Object` and returning `null` when disposing/disposed, nullable transitions forward safely, mixin contract facets match their declarations, and observer hooks ignore post-disposing registrations. Covers: R-US-SM-CORE-003, R-UC-SM-CORE-004.
- <a id="v-t-sm-core-006"></a>**V-T-SM-CORE-006** `[test]` Given `StateEmitter` and `SeededStateEmitter` over `fp_signal` with lazy replay `.stream`, `StateSelector<S, R>` recipes, and `SignalBatch.run`, when subscribers mount after emissions, batches mutate state alongside other signals, overrides supply replacements before first read vs after first read in debug mode, and emitters close, then new stream subscribers receive one async replay, batches commit atomically in Phase 1a before Phase 2 derived flush, repeated `selectBy(selector)` calls return identical instances sharing one calculation, unused emitters allocate no selector cache, late overrides assert in debug mode, and `close()` clears cached entries. Covers: R-US-SM-CORE-001, R-UC-SM-CORE-005.
- <a id="v-t-sm-core-007"></a>**V-T-SM-CORE-007** `[test]` Given `CommandContextAlgebra` (`withCancel`, `withEvent`, `withCapability`, `focus`, `update`, `read`), `CommandAlgebra` (`contramapEvent`, `focusState`, `withPolicy`, `withCancelToken`, `withScopedCancel`, `withTimeout`), `CancelScope`, and `CancelTask<T>` (`value`, `of`, `map`, `flatMap`, `andThen`, `tap`, `zip2`, `all`, `withCancel`, `withScopedCancel`, `withTimeout`, `onCancel`) with `CancelledException`, when scoped cancels expire, lenses emit against concurrent outer updates, lifted commands preserve custom `bindContext`, and tasks short-circuit or fail concurrently inside `CommandStateMachine`, then scoped stream bindings close synchronously, lenses preserve sibling state fields, synchronous tasks stay synchronous, outer `CancelledException` bypasses `onCancel` and command error callbacks cleanly, unrecovered local cancellations surface as command errors, and `zip2`/`all` cancel sibling runs cleanly on failure. Covers: R-US-SM-CORE-002, R-UC-SM-CORE-006.
- <a id="v-l-sm-core-001"></a>**V-L-SM-CORE-001** `[lint]` Given `packages/dangular_state_machine`, when boundary checks and `dart analyze` run, then `fp_cancel`, `fp_key`, `fp_signal`, `temporal_prop_core`, and `temporal_prop` are the sole runtime dependencies, no Flutter, `rxdart`, `provider`, or `fp_di` library is imported, and analysis passes cleanly. Covers: R-US-SM-CORE-001.
