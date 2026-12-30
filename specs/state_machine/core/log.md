---
type: log
title: "State Machine Core — Decision Log"
description: "Accepted design decisions for dangular_state_machine."
tags: [state-machine, log]
---

# State Machine Core — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Unify Inlineable, Transformable, and Pullable into one CommandStateMachine over StateCell

- Context: Maintaining three parallel ViewModel base hierarchies (`InlineableViewModel`, `TransformableViewModel`, `PullableViewModel`) duplicated action registers and forced callers to choose between synchronous reads and policy-driven async commands.
- Decision: Replace the three-hierarchy split with one `CommandStateMachine<S, E>` backed by a zero-dependency `StateCell<S>` (synchronous read + listeners + lazy broadcast stream) where each `Command` declares its own `EventPolicy`.
- Consequences: Eliminates `rxdart` and `flutter/foundation.dart` from the core, cuts API surface in half, and lets one machine mix fast synchronous `inline` commands with `restartable` or `debounce*` commands cleanly.

## [2026-12-06] decision | Enforce pure constructors and Template Method lifecycle with registerDisposer

- Context: Auto-invoking `init()` inside constructors breaks DI resource ordering and requires fragile `super(shouldInit: false)` workarounds, while requiring subclasses to chain `super.dispose()` in the right order causes timer leaks.
- Decision: Keep constructors pure (field assignment only), make `init()` and `dispose()` Template Methods delegating to `@protected onInit()` and `onDispose()`, and let mixins register cleanup via `registerDisposer`.
- Consequences: Aligns directly with `fp_di` resource acquire/release semantics and prevents mixin cleanup leaks structurally.

## [2026-12-06] decision | Relax base modifier on CommandStateMachine and capability mixins

- Context: Marking `CommandStateMachine` and capability mixins `base` forces every downstream ViewModel, router, overlay machine, and app subclass to declare `base` or `final`, adding friction when applications or coding agents extend implementations.
- Decision: Keep `StateMachine<S, E>` as the canonical `abstract interface class` contract while declaring `CommandStateMachine<S, E>` as an open `abstract class` and capability mixins as plain `mixin`s.
- Consequences: Downstream subclasses can use plain `class` declarations without modifier contagion while consumer contracts remain strictly interface-based.

## [2026-12-07] decision | Separate subdomain contract.dart modules without *Base or Default* suffixes

- Context: Co-locating contract interfaces and default implementations inside flat `lib/src/*.dart` files obscured the dependency DAG and coupled consumers to `*Base` names.
- Decision: Split `lib/src/` into subdomain folders (`state`, `cancel`, `command`, `machine`, `mixins`), export only contracts through `lib/contract.dart`, promote `MutableStateSource<S>`, and rename `StateMachineBase` to `CommandStateMachine`.
- Consequences: Enforces an acyclic contract DAG across subdomains and lets hosts inject alternative `MutableStateSource<S>` implementations without concrete coupling.

## [2026-12-07] decision | Back StateEmitter with fp_signal, add replay streams and StateDerived cache, and host pure-Dart view_model.dart

- Context: Keeping an isolated `StateCell` listener list and non-replaying broadcast stream created two incompatible synchronous reactive engines (`fp_signal` vs `StateCell`) and omitted replay on subscribe expected by `StreamBuilder` callers, while the `StateCell` name diverged from the codebase's established `StateEmitter` terminology. Meanwhile, pure-Dart `dangular_view_model` (3 files) duplicated package overhead over `dangular_state_machine`.
- Decision: Depend `dangular_state_machine` on pure-Dart `fp_signal`, rename `StateCell` to `StateEmitter` (`SeededStateEmitter` for seeded states) and implement it directly over `fp_signal` (`Signal`, `MutableSignal`, `BatchSignalNotifiable` two-phase commits), add lazy async-replay `.stream` support and lazy `StateDerived<S, R>` caching with pre-read overrides, and house the pure-Dart ViewModel specialization in `packages/dangular_state_machine/lib/view_model.dart`.
- Consequences: `StateMachine`, `ViewModel`, `Router`, and `Overlay` adopt familiar `StateEmitter` naming while sharing `SignalBatch` atomicity, unobserved equality skipping, diamond glitch-freedom, and `StateDerived` caching on the Dart VM, and `dangular_state_machine.dart` remains free of UI channel types. Enabling async replay on `.stream` is an intentional breaking change from the prior non-replaying `StateCell.stream` so `StreamBuilder` consumers receive the current state on mount.
- Supersedes: The zero-dependency custom `StateCell` listener list in `Unify Inlineable, Transformable, and Pullable into one CommandStateMachine over StateCell` (`2026-12-06`).

## [2026-12-08] decision | Decompose StateMachine and mixin contracts into ISP facets while keeping one unconstrained CommandStateMachine engine

- Context: Concentrating `state`, `add`/`addCompletable`, lifecycle hooks, and observer management inside a monolithic `StateMachine<S, E>` interface prevented collaborators from depending on narrow facets, while capability mixins lacked read/control contracts (`ExternalEventSink`, `ExternalNotificationSource`, `PeriodicEventControllable`) and required explicit policy on domain marker type bounds.
- Decision: Decompose `StateMachine<S, E>` into `StateReadable<S>`, `EventSink<E>`, `LifecycleManageable`, and `ObserverManageable` facets, formalize mixin capability contracts (`ShadowStateAccess<U>`, `ExternalEventSink<EE>`, `ExternalNotificationSource<EN>`, `ExternalNotificationEmitter<EN>`, `PeriodicEventControllable`), keep `CommandStateMachine<S, E>` as the single concrete engine with unconstrained `<S, E>` generics, and let host applications declare domain marker bounds in host subclasses.
- Consequences: Mediators, observers, test harnesses, and callers depend strictly on the narrow capability they need at zero runtime cost, routers and unit tests avoid forced marker boilerplate, and downstream apps retain static state/event guardrails via thin host base classes.

## [2026-12-08] decision | Support supertype delegated commands, bindContext-unified aspect contexts, and three-stage event matching

- Context: Reusing shared commands across multiple ViewModels (where concrete screen states and notifications implement shared base interfaces), propagating custom app command contexts across `before`/`after` hooks, and dispatching wrapper or subclass events previously forced applications to duplicate parallel action registers and runtime `contextEnricher` callbacks.
- Decision: Widen `delegatedCommands` to `List<Command<dynamic, dynamic>>` and `Command.bindContext` to `CommandContext<dynamic, dynamic>` (with adapted `CommandEmitter.forEach` delegation), add subtype-compatible lookup fallback in `CommandStateMachine.capability<T>()`, deliver the single bound context from `bindContext` uniformly across `before`, `execute`, `afterSuccess`, `afterFailure`, and `after` (with `covariant` parameter overrides), and add `DelegatableEvent` plus three-stage event resolution (`runtimeType` fast-path -> unwrap -> `Command.matches(event)`).
- Consequences: Multi-screen OOP command inheritance and delegation work natively inside the single `CommandStateMachine` engine without separate delegatable registers, dynamic emitter wrappers, or `contextEnricher` plumbing.

## [2026-12-08] decision | Replace exception-based afterSuccess/afterFailure with before/execute/onError/after and add CommandObserver

- Context: Core `Command` hooks inferred domain success whenever `execute` returned without throwing, which misfired on value-based failures such as `fpdart` `Either.Left` (`Failure`), while `StateMachineObserver` lacked read-only command execution lifecycle callbacks (start, completion, error, and cancellation).
- Decision: Simplify `Command<S, E>` lifecycle hooks to `before`, `execute`, `onError` (uncaught exception recovery running after error reporting and skipped when cancelled), and `after` (unconditional cleanup), removing exception-based `afterSuccess` and `afterFailure`, and add read-only `CommandObserver` (`abstract interface class` sub-interfaceable via `implements StateMachineObserver`) receiving `matchedEvent` with exact firing boundaries: `onCommandStart` before `bindContext`, synchronous single-shot `onCommandCancel`, deduplicated `onCommandError` per uncaught throw (suppressing duplicate `StateMachineObserver.onError` on the same `CommandObserver` instance), and post-`after` `onCommandComplete`.
- Consequences: Core command hooks reflect guaranteed execution facts without conflating non-throwing returns with business success, telemetry pairs every start/cancel/error/complete reliably without duplicate crash reports, `Either` result branching stays cleanly in host command subclasses, and external observers inspect command execution and cancellation without modifying engine generics.
- Supersedes: Exception-based `afterSuccess` and `afterFailure` hooks in `Support supertype delegated commands, bindContext-unified aspect contexts, and three-stage event matching` (`2026-12-08`).

## [2026-12-11] decision | Adopt TemporalSpecifiable and ExternalChannelMixin Template Method split for first-class temporal verification

- Context: Integrating `temporal_prop` into `dangular_state_machine` (see [temporal verification log](../temporal/log.md)) adds `TemporalSpecifiable` to `CommandStateMachine`, requires `ExternalChannelMixin` to record inbound external events automatically inside `assert(...)`, and introduces `temporal_prop` as a pure-Dart runtime dependency alongside `fp_signal`.
- Decision: Implement `TemporalSpecifiable<S, dynamic, E, dynamic, dynamic>` on `CommandStateMachine`, split `ExternalChannelMixin.onExternalEvent` into concrete recording + `@protected handleExternalEvent`, and isolate `ModelChecker` / PBT runners in `lib/verification.dart`.
- Consequences: Production runtime barrels retain zero `ModelChecker` or `TemporalGenerator` bloat, release AOT builds strip all temporal hooks, and `ExternalChannelMixin` subclasses implement `handleExternalEvent` instead of overriding `onExternalEvent`.

## [2026-12-12] decision | Register commands via constructor on/onDelegated and move ViewModel out of pure-Dart core

- Context: Getter lists `List<Command<S, dynamic>> get commands` bypassed compile-time event checks (`dynamic`), felt unnatural next to dependency-injected constructor setup, and hosting Flutter-oriented `ViewModel` channels over `fp_signal` inside pure-Dart `dangular_state_machine` forced `.listenable` wrappers throughout Flutter code.
- Decision: Replace `get commands` and `get delegatedCommands` with constructor-time `on<Ev extends E>(Command<S, Ev>)` and `onDelegated(Command<dynamic, dynamic>)` on `CommandStateMachine`, add lightweight temporal channel hooks (`currentTemporalStatus`, `recordTemporalTransition`, `recordTemporalNotification`) on `CommandStateMachine`, and move `ViewModel` into `dangular_view_model` over `fp_listenable`.
- Consequences: `dangular_state_machine` remains pure-Dart domain `StateMachine` machinery over `fp_signal`, command event types check statically at compile time via `on<Ev extends E>`, and Flutter ViewModels live naturally in `dangular_view_model` over `fp_listenable`.
- Supersedes: `view_model.dart` in `Back StateEmitter with fp_signal, add replay streams and StateDerived cache, and host pure-Dart view_model.dart` (`2026-12-07`), and `delegatedCommands` getter naming in `Support supertype delegated commands, bindContext-unified aspect contexts, and three-stage event matching` (`2026-12-08`).

## [2026-12-12] decision | Adopt algebraic CancelToken lattice with CancelReason, fp_signal bridges, and CancelGroup

- Context: Imperative single-parent `CancelTokenController(parent:)` wiring prevented composing cancellation conditions (`parent | timeout | signal`), required manual `dispose()` cleanup on intermediate bridges, lacked causal diagnostics in `CommandObserver.onCommandCancel`, and offered no declarative cross-command cancellation primitive.
- Decision: Model `CancelToken` as a lazy, auto-detaching bounded distributive lattice (`never`, `cancelled`, `|`/`any`, `&`/`all`, `timeout`, `fromFuture`) carrying a sealed `CancelReason` ADT, add bidirectional `fp_signal` bridges (`CancelToken.when(Signal<bool>)` and `asSignal`/`asReasonSignal`), support cross-command `CancelGroup` bindings (`cancelGroups` / `cancelsGroups` on `on`/`onDelegated` and `cancelGroup`), and pass `CancelReason` to `CommandObserver.onCommandCancel`.
- Consequences: Derived tokens require zero manual `dispose()`, state signals trigger machine/command cancellation declaratively, cross-command exclusion works without custom queues, and changing `CommandObserver.onCommandCancel` to 4 parameters breaks custom observers during 0.x.

## [2026-12-12] decision | Add Reader/Lens CommandContext projections, Command lifting, and CancelArrow

- Context: Even with an algebraic `CancelToken` lattice, `CommandContext` only acted as an imperative environment bag without `local` scoping onto `emit`/`onEach` or state lens projection, while wrapping `CommandContext` in a 4-generic State-monad pipeline overcomplicated state updates already handled natively by `Command.execute` and `context.emit`.
- Decision: Keep `CommandContext` as a Reader/Lens environment (`CommandContextAlgebra`: `withCancel`, `withEvent`, `withCapability`, `focus`, `update`, `read`) plus `CommandAlgebra` (`contramapEvent`, `focusState`, `withPolicy`, `withScopedCancel`, `withCancelToken`, `withTimeout`), add `CancelledException` / `throwIfCancelled()` with cooperative absorption in `CommandStateMachine`, and provide a pure 2-generic `CancelToken`-only Kleisli arrow `CancelArrow<In, Out>` in `lib/src/cancel/cancel_arrow.dart`.
- Consequences: Commands avoid 4-generic type ceremony while still scoping `CancelToken` down through `emit`, projecting sub-state lenses, lifting smaller commands cleanly, and composing cancel-aware sequential/parallel `CancelArrow` pipelines inside any `Command.execute`.

## [2026-12-12] decision | Extract core cancellation algebra to zero-dependency fp_cancel package

- Context: Core `CancelToken` lattice, `CancelReason`, `CancelledException`, `CancelTokenController`, and `CancelArrow` are general Dart concurrency abstractions independent of state machines or signals.
- Decision: Move core cancellation primitives into zero-dep `packages/fp_cancel/` (`specs/cancel/core/`), depend `dangular_state_machine` on `fp_cancel`, re-export `fp_cancel` from `lib/src/cancel/contract.dart`, keep SM-specific `CancelGroup` / `SupersededCancelReason` / `GroupCancelReason` / `SignalCancelReason` and `fp_signal` bridges (`cancelTokenWhen`, `SignalCancelBridge`, `CancelTokenSignalBridge`) in `dangular_state_machine`.
- Consequences: Repositories and pure-Dart packages can adopt `fp_cancel` without pulling `fp_signal` or `temporal_prop`, while `dangular_state_machine` re-exports all cancellation types seamlessly.

## [2026-12-28] decision | Resolve G-SM-CORE-005 with scope-boundary cancellation duality (Option A)

- Context: `_PairedCommandContext.cancelToken` exposed `outer.cancelToken`, causing command-level `withTimeout` / `withCancelToken` cancellations to fire error hooks and miss `execute()` skipping after async `before()`. Meanwhile, `_FocusedCommandEmitter.call` threw `StateError` when unseeded, and `CommandContextAlgebra` erased `ViewCommandContext` channels.
- Decision: Apply scope-boundary duality (Option A). Return `inner.cancelToken` from `_PairedCommandContext`, switch the runner's `activeToken` after `bindContext`, guard `_FocusedCommandEmitter.call` on `_source.hasState`, and add `ViewCommandContextAlgebra` in `dangular_view_model`. Keep sub-step `CancelTask.withTimeout` and `context.withCancel` scoped inside `execute()` with a live outer `emit`.
- Consequences: Command-level cancellation matches `CancelGroup` cancellation uniformly across `before()` and `execute()`, unrecovered sub-step failures still report errors with live `emit`, unseeded `focus` emissions match `update(...)`, and `ViewCommandContext` channels survive context projections.

## [2026-12-28] decision | Convert observers to abstract mixin class, lock supervisor base class, and isolate hook failures

- Context: `abstract interface class` observers blocked `extends`/`with` reuse of default `{}` bodies and forced every future hook addition to break external `implements` callers, `StateMachineSupervisor` leaked children or wedged `dispose()` when subclass hooks threw, and `ShadowStateMixin`/`ExternalChannelMixin` returned `null` during `dispose()` `CommandPlan.ensure` cleanup.
- Decision: Declare `StateMachineObserver`, `CommandObserver`, and `ExternalChannelObserver` as `abstract mixin class` (with non-shadowing `{}` defaults on `CommandObserver`), mark `StateMachineSupervisor` as `base class` with error isolation across all 6 lifecycle hooks, isolate `ExternalChannelMixin.handleExternalEvent` and `PeriodicEventMixin.periodicEvent` throws via `reportError`, and gate mixin `capability<T>()` through package-internal `isCapabilityLookupClosed` so `_capabilityForCleanup` resolves mixin capabilities during `dispose()`.
- Consequences: Callers can mix in observers without shadowing `StateMachineObserver` overrides or losing `implements` compatibility, supervisor and mixin hook failures no longer wedge teardown or drop outgoing disposal, and `CommandPlan.ensure` sees mixin capabilities during shutdown.

## [2026-12-30] decision | Rename EventPolicy to CommandPolicy, ExecutionLane to CommandLane, and CommandCoordination to DispatchPolicy

- Context: Having `EventPolicy`, `ExecutionLane`, `CommandCoordination`, and separate `cancelGroups:` / `cancelsGroups:` parameters blurred per-command concurrency policy with cross-command dispatch rules.
- Decision: Adopt Alternative A across `dangular_state_machine` and `dangular_view_model`: rename `EventPolicy` to `CommandPolicy`, `EventPolicyKind` to `CommandPolicyKind`, `ExecutionLane` to `CommandLane`, and `CommandCoordination` to `DispatchPolicy`, and absorb `cancelGroups` / `cancelsGroups` into `DispatchPolicy` passed via `dispatch:`.
- Consequences: Public registration APIs take a single `DispatchPolicy dispatch` parameter while `Command.policy` uses `CommandPolicy`. This is a breaking 0.x rename recorded under `## Unreleased`.
- References: [Core spec](spec.md), [Coordination spec](../coordination/spec.md).

## [2026-12-30] decision | Add eventCancelToken and laneQueueBehavior virtual OOP hooks

- Context: Subclasses such as `RouterStateMachine` needed fixed-lane queue admission (`dropIfBusy`, `replaceQueued`) and per-event `CancelToken` binding without duplicating `_CoordinationScheduler` via `scheduleEvent` or introducing a general per-call `EventPolicy`.
- Decision: Add unannotated virtual hooks `CancelToken? eventCancelToken(E event) => null` and `LaneQueueBehavior laneQueueBehavior(E event) => LaneQueueBehavior.enqueue` on `CommandStateMachine`, with error isolation and `CommandPlan.ensure` bypass.
- Consequences: `CommandPolicy` stays slot-fixed while subclasses compose per-event cancellation and non-preemptive lane queue admission directly inside `_CoordinationScheduler`.
- References: [Core spec](spec.md), [Coordination spec](../coordination/spec.md).
