---
type: spec
title: "State Machine Core — Spec"
description: "Pure-Dart OOP architecture of dangular_state_machine over fp_signal: contracts, fp_signal-backed StateEmitter with replay streams and StateSelector cache, on(command) registration, command policies, cooperative cancellation, and mixins."
tags: [state-machine, command, concurrency, cancellation]
---

# State Machine Core — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular_state_machine` is a pure-Dart OOP state machine engine built on
`fp_signal`. It exposes minimal consumer contracts (`abstract interface class`)
for faking and encapsulation, a single Template Method base implementation
(`abstract class CommandStateMachine<S, E>`) unifying synchronous and
policy-driven commands registered via `on<Ev extends E>(Command<S, Ev>)` over an
`fp_signal`-backed `StateEmitter<S>` (with batched commits, lazy async-replay
streams, and `StateSelector<S, R>` caching), hierarchical `CancelToken`
propagation, machine-wide `scheduleEvent`, and composable `mixin` capabilities.

This design fulfills [the state machine requirements](requirements.md) and
records durable decisions in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Dart isolate** (`packages/dangular_state_machine/`).
The core depends only on the Dart SDK, `fp_cancel`, `fp_key`, `fp_signal`,
`temporal_prop_core`, and `temporal_prop` (`lib/verification.dart`).

```mermaid
flowchart LR
  fpcnl[fp_cancel - Pure Dart]
  fpsig[fp_signal - Pure Dart]
  fptmp[temporal_prop - Pure Dart]
  subgraph core[dangular_state_machine - Pure Dart]
    contracts[Public ISP Contracts: StateReadable, EventSink, LifecycleManageable, ObserverManageable, StateMachine, CommandObserver]
    cell[StateEmitter / SeededStateEmitter - Signal + Derived Cache + Lazy Replay Stream]
    cancel[CancelGroup + SM Reasons + fp_signal Cancel Bridges]
    runner[CoordinationScheduler & Pure-Dart CommandPolicy Transformers]
    base[CommandStateMachine - Template Method Lifecycle & Disposers]
    mixins[Capability Mixins: ShadowState, ExternalChannel, PeriodicEvent]
    verifySub[lib/verification.dart - StateMachineVerifier, Probes, ModelChecker & PBT]
    contracts --> base
    cell --> base
    cancel --> runner
    runner --> base
    mixins --> base
    base --> verifySub
  end
  cancel --> fpcnl
  cancel --> fpsig
  cell --> fpsig
  verifySub --> fptmp
  caller[Router, Overlay, or Flutter Adapter] -->|imports umbrella or sub-library| core
```

## Building Blocks

### 1. Public OOP Contracts (`lib/contract.dart` & `lib/src/*/contract.dart`)

- `typedef VoidCallback = void Function();`
- `abstract interface class StateSource<S>`:
  - `S? get valueOrNull;`
  - `S get value;` (throws `StateError` if `!hasValue`)
  - `bool get hasValue;`
  - `Signal<S?> get signal;` (`fp_signal` non-throwing synchronous source)
  - `Stream<S> get stream;` (lazy broadcast stream replaying current value when `hasValue == true`)
  - `Signal<R> selectBy<R>(StateSelector<S?, R> selector);`
  - `VoidCallback listen(void Function(S state) listener);` (returns unsubscribe handle)
- `abstract interface class SeededStateSource<S> implements StateSource<S>`:
  - `@override Signal<S> get signal;` (non-null synchronous source for seeded machines such as `TransitionStatus`, `RouterState`, and `OverlayNavigatorState`)
  - `Signal<R> selectSeeded<R>(StateSelector<S, R> selector);`
- `abstract interface class StateReadable<S>`:
  - `StateSource<S> get state;`
- `abstract interface class EventSink<E>`:
  - `void add(E event);`
  - `Future<void> addCompletable(E event);`
- `abstract interface class LifecycleManageable`:
  - `bool get isInitialized;`
  - `bool get isDisposing;`
  - `bool get isDisposed;`
  - `FutureOr<void> init();`
  - `FutureOr<void> dispose();`
- `abstract interface class ObserverManageable`:
  - `void registerObserver(StateMachineObserver observer);`
  - `void unregisterObserver(StateMachineObserver observer);`
- `abstract interface class StateMachine<S, E> implements StateReadable<S>, EventSink<E>, LifecycleManageable, ObserverManageable {}` (pure ISP facet composition with zero duplicated members and unconstrained `<S, E>` generics)
- `abstract mixin class StateMachineObserver`:
  - `void onCreate(StateMachine<dynamic, dynamic> sm) {}`
  - `void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}`
  - `void onChange(StateMachine<dynamic, dynamic> sm, Object? previous, Object? next) {}`
  - `void onError(StateMachine<dynamic, dynamic> sm, Object error, StackTrace stackTrace) {}`
  - `void onDispose(StateMachine<dynamic, dynamic> sm) {}`
- `abstract mixin class CommandObserver implements StateMachineObserver`:
  - `void onCommandStart(StateMachine<dynamic, dynamic> sm, Command<dynamic, dynamic> command, Object? event) {}`
  - `void onCommandComplete(StateMachine<dynamic, dynamic> sm, Command<dynamic, dynamic> command, Object? event) {}`
  - `void onCommandError(StateMachine<dynamic, dynamic> sm, Command<dynamic, dynamic> command, Object? event, Object error, StackTrace stackTrace) {}`
  - `void onCommandCancel(StateMachine<dynamic, dynamic> sm, Command<dynamic, dynamic> command, Object? event, CancelReason reason) {}`
  - Registers seamlessly through `registerObserver` / constructor `observers` with zero extra registration API, remains strictly read-only, isolates thrown observer exceptions from command execution and cleanup, and supports both `with StateMachineObserver, CommandObserver` (inheriting no-op defaults without shadowing `StateMachineObserver` overrides) and `implements CommandObserver`.

### 2. SM Cancellation Groups & `fp_signal` Bridges (`lib/src/cancel/contract.dart`)

Core cancellation primitives (`CancelToken`, `CancelTokenAlgebra`, `CancelReason`,
`CancelledException`, `CancelSource`, `CancelScope`, `CancelTask`) live in zero-dep
[`fp_cancel`](../../cancel/core/spec.md) and are re-exported unchanged from
`lib/src/cancel/contract.dart`. `dangular_state_machine` adds state-machine and
`fp_signal` bindings atop them:

- `final class CancelGroup`: non-const unique cross-command cancellation group identity (`CancelGroup([this.debugLabel])`).
- SM-specific `CancelReason` subclasses (`extends CancelReason`):
  - `SupersededCancelReason([Object? byEvent])`
  - `GroupCancelReason(CancelGroup group, [Object? byEvent])`
  - `SignalCancelReason([String? label])`
- `CancelToken cancelTokenWhen(Signal<bool> predicate, {CancelReason? reason})` and `extension SignalCancelBridge on Signal<bool>` (`CancelToken toCancelToken({CancelReason? reason})`): lazy `fp_signal` bridge that cancels synchronously once `predicate.value` flips `true` while observed by an active listener or when polled, and stays latched even if `predicate.value` returns `false`. Unobserved `true -> false` pulses are not retained.
- `extension CancelTokenSignalBridge on CancelToken`: `Signal<bool> asSignal({String? debugLabel})` and `Signal<CancelReason?> asReasonSignal({String? debugLabel})` returning `ConstantSignal` for terminal tokens or a `SignalBridge` participating in `fp_signal` diamond deduplication and clearing listeners when cancelled.

### 3. Unified State Storage over `fp_signal` (`lib/src/state/`)

- `abstract interface class MutableStateSource<S> implements StateSource<S>`:
  - `void emit(S nextState);`
  - `void close();`
  - `void overrideSelector<R>(StateSelector<S?, R> selector, Signal<R> replacement);`
- `abstract interface class MutableSeededStateSource<S> implements MutableStateSource<S>, SeededStateSource<S>`:
  - `void overrideSelectorSeeded<R>(StateSelector<S, R> selector, Signal<R> replacement);`
- `final class StateSelectorOverride<S, R>`: pairs a `StateSelector<S, R> selector` with a `Signal<R> replacement`.
- `final class StateSelector<S, R>`: pure, stateless selector recipe keyed on
  a source signal (`const StateSelector(this._build)`, `Signal<R> build(Signal<S> source)`,
  `StateSelectorOverride<S, R> overrideWith(Signal<R> replacement)`). Tokens **MUST**
  be `static` or top-level `final`/`const` declarations rather than per-build closures.
- `final class StateEmitter<S> implements MutableStateSource<S>` (same library as `SeededStateEmitter<S>`):
  - Composes a private `MutableSignal`-derived backing signal participating natively in `SignalBatch`
    (`commitBatch`, `notifyBatchListeners`, `discardStaged`), and exposes `_backing.readOnly`
    via `Signal<S?> get signal` so `StateSource<S>.value` (`throws StateError` when `!hasValue`)
    never collides with non-throwing `Signal<S?>.value`.
  - Exposes synchronous `value`/`valueOrNull`/`hasValue`, `Signal<S?> get signal`,
    and callback `listen(void Function(S state) listener)` (wrapping committed
    emission notifications for active state values).
  - Exposes a lazy broadcast `Stream<S>` (`Stream<S>.multi`) allocated only on first `.stream` read:
    when already closed, yields an empty done stream; when open and `hasValue == true`,
    replays the latest committed state asynchronously once per subscriber before
    subsequent committed emissions while honoring synchronous `pause`/`cancel`.
  - Owns a nullable lazy `_selectorCache` (`null` until first `selectBy()` or
    `overrideSelector()` call) and per-selector read tracking (`_resolvedSelectors`),
    accepts `overrides` in the constructor, allows `overrideSelector(selector, value)`
    before that selector's first `selectBy(selector)` read (even if a constructor override
    exists), asserts in debug mode (and no-ops in release mode) on late override,
    refuses repopulating cache after `close()`, and clears caches on `close()`.
  - `void emit(S nextState)` — stages `nextState` and schedules a flush via
    `SignalBatch.schedule`; Phase 1a (`commitBatch`) commits `hasValue`/`value` and
    notifies `signal` / derived nodes when the value changed or `hasValue`
    transitioned `false -> true` (so unseeded `StateEmitter<int?>()` receiving its
    first `emit(null)` still commits and notifies), while Phase 1b delivers
    committed emits to `.stream` subscribers (zero equal-value drops) and
    direct `listen` callbacks (each `listen` error is isolated to
    `Zone.current.handleUncaughtError` without suppressing `signal` updates or
    sibling listeners). Reading `value` / `hasValue` sees a staged emit during
    both explicit batches and re-entrant listener flushes so back-to-back
    commands do not lose updates. If `SignalBatch.run` rejects an async callback
    and invokes `discardStaged()`, staged writes roll back cleanly without
    leaking to `.stream` or `hasValue`. No-op after `close()`.
- `final class SeededStateEmitter<S> extends StateEmitter<S> implements MutableSeededStateSource<S>`:
  - Requires non-null `initialState`, composes a non-null `MutableSignal<S>` backing,
    guarantees non-null `Signal<S> get signal`, supports `selectSeeded` /
    `overrideSelectorSeeded`, and backs `TransitionStatus` (while `RouterStateMachine`
    and `OverlayNavigatorStateMachine` pass `initialState:` to `CommandStateMachine`,
    creating a plain `StateEmitter<S>` unless an explicit `SeededStateEmitter` is injected).

### 4. Commands, Context & Pure-Dart Concurrency Policies (`lib/src/command/`)

- `sealed class CommandPolicy`:
  - `const CommandPolicy.inline()` (synchronous fast path when command returns non-Future)
  - `const CommandPolicy.concurrent()`
  - `const CommandPolicy.sequential()`
  - `const CommandPolicy.restartable()`
  - `const CommandPolicy.droppable()`
  - `const CommandPolicy.debounceSequential([Duration duration = const Duration(milliseconds: 300)])`
  - `const CommandPolicy.debounceRestartable([Duration duration = const Duration(milliseconds: 300)])`
  - `const CommandPolicy.debounceDroppable([Duration duration = const Duration(milliseconds: 300)])`
- `abstract interface class CommandEmitter<S>`:
  - `bool get isDone;`
  - `void call(S nextState);` (no-op when `isDone` or cancelled)
  - `Future<void> onEach<T>(Stream<T> stream, {required void Function(T data) onData, void Function(Object error, StackTrace stackTrace)? onError});`
  - `Future<void> forEach<T>(Stream<T> stream, {required S Function(T data) onData, S Function(Object error, StackTrace stackTrace)? onError});`
- `abstract interface class CommandContext<S, E>`:
  - `E get event;`
  - `S get currentState;`
  - `S? get currentStateOrNull;`
  - `bool get hasState;`
  - `CommandEmitter<S> get emit;`
  - `CancelToken get cancelToken;`
  - `void reportError(Object error, [StackTrace? stackTrace]);`
  - `T? capability<T extends Object>();` (typed lookup for host mixins such as
    shadow state or external channel without exploding command generics)
- `abstract class Command<S, E>`:
  - `Type get eventType => E;` (defaults to reified `E`).
  - `bool matches(Object? event) => event is E;` (enables subtype matching while preserving reified `E` inside heterogeneous `List<Command<dynamic, dynamic>>`).
  - `CommandPolicy get policy => const CommandPolicy.inline();`
  - `CommandContext<S, E> bindContext(CommandContext<dynamic, dynamic> context)`: adapts `event`, `currentState`, `currentStateOrNull`, and `CommandEmitter<S>` (wrapping `source.emit` in an adapted emitter whose `forEach` delegates per-element through `source.emit.onEach` + `call(...)` so supertype `delegatedCommands` never hit Dart covariant function-parameter `TypeError`s); subclasses **MAY** override `bindContext` to construct a custom `CommandContext<S, E>` subtype (such as `ViewCommandContext` or host `AppCommandContext`) once per run.
  - `FutureOr<void> execute(covariant CommandContext<S, E> context);`
  - Optional execution hooks taking `covariant CommandContext<S, E> context`:
    - `FutureOr<void> before(covariant CommandContext<S, E> context) {}`
    - `FutureOr<void> onError(covariant CommandContext<S, E> context, Object error, StackTrace stackTrace) {}` (runs only on uncaught exceptions from `before` or `execute`, **after** observer and machine error reporting so telemetry is never swallowed, and is **skipped when `context.cancelToken.isCancelled == true`**; if `command.onError` itself throws, it does not recurse, the error is reported, and execution proceeds to `after`)
    - `FutureOr<void> after(covariant CommandContext<S, E> context) {}` (unconditional post-run cleanup hook after `execute` or `onError`)
  - All four hooks (`before`, `execute`, `onError`, `after`) receive the exact context instance returned by `bindContext`. Exception-based `afterSuccess` / `afterFailure` hooks are intentionally omitted so core does not conflate non-throwing returns with domain business success (for example, `Either<Failure, R>`), leaving domain result branching in host command subclasses.
- `abstract interface class DelegatableEvent<E>`:
  - `E get event;`
- `abstract interface class CompletableEvent`:
  - `Completer<void> get completer;`
  - `mixin CompletableEventMixin implements CompletableEvent`

### 4a. Algebraic Context Projections & Command Lifting (`lib/src/command/command_algebra.dart`)

- `extension CommandContextAlgebra<S, E> on CommandContext<S, E>` (Reader `local` + Lens `focus`):
  - `CommandContext<S, E> withCancel(CancelToken token)`: narrows `cancelToken` (`cancelToken | token`) and wraps `emit` so `isDone`, `call`, `onEach`, and `forEach` stop synchronously upon local cancellation without cancelling the outer command.
  - `CommandContext<S, E2> withEvent<E2>(E2 event)`: locally replaces `event`.
  - `CommandContext<S, E> withCapability<T extends Object>(T value)`: overrides capability lookup locally for `T` and non-`Object` supertypes while delegating missing lookups upstream.
  - `CommandContext<SubS, E> focus<SubS>({required SubS Function(S state) get, required S Function(S current, SubS next) set})`: Lens projection reading `get(currentState)` and emitting `set(latestOuterState, nextSub)`.
  - `bool update(S Function(S current) transform)` and `R read<R>(R Function(CommandContext<S, E> context) selector)`.
- `extension CommandAlgebra<S, E> on Command<S, E>` (Profunctor & Lens lifting):
  - `Command<S, OuterE> contramapEvent<OuterE>(E Function(OuterE event) extract)`
  - `Command<OuterS, E> focusState<OuterS>({required S Function(OuterS state) get, required OuterS Function(OuterS current, S next) set})`
  - `Command<S, E> withPolicy(CommandPolicy policy)`
  - `Command<S, E> withScopedCancel(CancelToken Function(CommandContext<S, E> context) buildToken)`
  - `Command<S, E> withCancelToken(CancelToken token)`
  - `Command<S, E> withTimeout(Duration duration)` (allocates a fresh lazy `CancelToken.timeout(duration)` per run and detaches in `after`).
  - Lifting combinators resolve outer and inner `bindContext` once per run so custom contexts (`ViewCommand`, host contexts) stay intact across `before`, `execute`, `onError`, and `after`.

### 5. Template Method `CommandStateMachine<S, E>` (`lib/src/machine/`)

- `CommandStateMachine<S, E>` is the single concrete state-machine engine implementing `StateMachine<S, E>` (and all composed facets: `StateReadable<S>`, `EventSink<E>`, `LifecycleManageable`, `ObserverManageable`) with unconstrained `<S, E>` generics and zero `temporal_prop*` imports. Host applications **MAY** enforce domain marker bounds by defining thin host subclasses.
- Constructor is pure (assigns `initialState`, optional `parentCancelToken`,
  optional `MutableStateSource<S>? stateEmitter`, optional
  `List<StateSelectorOverride<S?, Object?>> selectorOverrides = const []`,
  attaches initial `observers`, notifies `onCreate`; **never** runs `init()`).
- Protected `void overrideSelector<R>(StateSelector<S?, R> selector, Signal<R> replacement)`
  forwards to the underlying `MutableStateSource<S>` for `onInit()` overrides.
- `void on<Ev extends E>(Command<S, Ev> command, {DispatchPolicy dispatch = const DispatchPolicy.none()})` registers a typed `Command<S, Ev>`
  enforcing `Ev extends E` at compile time before `init()`, applying horizontal `dispatch` rules (lanes, cancel groups, barriers, and busy drops) through `_CoordinationScheduler` (throws `StateError` if
  called after `init()` or during/after `dispose()`).
- `void onDelegated(Command<dynamic, dynamic> command, {DispatchPolicy dispatch = const DispatchPolicy.none()})` registers a supertype-state
  reusable command (`Command<SBase, EBase>`) or unwrapped `DelegatableEvent`
  handler before `init()` with optional `dispatch` rules (throws `StateError` if called after `init()` or
  during/after `dispose()`).
- `void cancelGroup(CancelGroup group, {CancelReason? reason})` cancels active, queued, and debounced commands registered in `group` and rotates `group` to a fresh active generation.
- Algebraic cancel composition: machine `cancelToken` is composed as `parentCancelToken | _disposeCancel.token` (cancelling `_disposeCancel` with `DisposedCancelReason` on `dispose()`), and each started command run binds `CancelToken.any([machine.cancelToken, jobCancel.token, ...groupTokens])` cleanly without leaking parent listeners.
- `@protected Object? unwrapEvent(E event)`: single-step default unwraps `DelegatableEvent` (`event is DelegatableEvent ? event.event : null`). `unwrapEvent` executes only after `_inactive` and `!_initialized` guards, at most once per scheduled event inside `_reportError` isolation. `StateMachineObserver.onEvent` always receives the originally dispatched `scheduled` event. Deterministic runner lookup resolves in three stages:
  1. Stage 1: O(1) exact `scheduled.runtimeType` in `_runners` -> `(runner, scheduled)`.
  2. Stage 2: when `unwrapped != null && !identical(unwrapped, scheduled)` and `_runners[unwrapped.runtimeType]` exists -> `(runner, unwrapped)`.
  3. Stage 3: registration-order fallback (`on(...)` commands before `onDelegated(...)` commands): first `runner.command.matches(scheduled)` -> `(runner, scheduled)`; else if `unwrapped != null && !identical(unwrapped, scheduled)`, first `runner.command.matches(unwrapped)` -> `(runner, unwrapped)`.
  Matches via Stage 2 or unwrapped Stage 3 pass the unwrapped event into `CommandContext.event`. Subtype events matching one base command share that command's `_CommandSlot` concurrency policy, and `_Settlement` tracks and settles `CompletableEvent` completers for the original event, its unwrapped event, and any transformed event (including its unwrapped inner event) passed by `scheduleEvent` into `run(scheduled)` (including when dropped or disposed before execution).
- Pure-Dart channel hooks (`String get machineStatusTag => 'init'`,
  `void notifyMachineTransition(String statusTag)`,
  `void notifyMachineNotification(Object? notification)`, and internal
  `attachMachineChannelTap`) allow `dangular_view_model`'s `CommandViewModel`,
  external `testing.dart` observers, and Track A `DirectFiniteModelConfig` to
  observe transition and notification channels without importing `ViewModel` or
  `temporal_prop_core` into `dangular_state_machine` core.
- `T? capability<T extends Object>()`: returns `null` immediately when `isDisposing || isDisposed` (on both `CommandStateMachine` and capability mixins `ShadowStateMixin` / `ExternalChannelMixin`), checks exact key `_capabilities[T]` first (preserving explicit adapter overrides), and excludes `T == Object` from subtype fallback (returning `null` unless `Object` was explicitly registered); otherwise falls back to the first registered capability satisfying `value is T` (supporting covariant capabilities; for sink/input interfaces such as `ViewChannels<N>`, subtype fallback requires emitted values to be runtime-compatible with the host's concrete type or else an explicit adapter registered via `registerCapability<ViewChannels<BaseN>>`).
- `FutureOr<void> init()` is non-overridable lifecycle orchestration (registers
  commands once, checks duplicate `eventType`, asserts in debug mode that every
  registered command declares a concrete `eventType` — rejecting `dynamic`,
  `Object`, and `Object?` so wildcard commands cannot hijack Stage 3 matching —
  and invokes `@protected onInit()`).
- `FutureOr<void> dispose()` coordinates lifecycle teardown
  (guards idempotently via `isDisposing`/`isDisposed`, cancels machine
  `CancelSource`, invokes registered disposers in LIFO order, invokes
  `@protected onDispose()`, closes `StateEmitter`, notifies `onDispose`).
  Subclasses **MAY** extend `dispose()` only when delegating to `super.dispose()`.
- `registerObserver` ignores calls when `isDisposing || isDisposed`, and
  `command.bindContext(source)` runs once before `before(...)` inside the
  lifecycle error/cleanup boundary so synchronous exceptions cannot leave
  `admittedJobs` stuck and all four hooks (`before`, `execute`, `onError`, `after`)
  receive the identical bound context instance.
- `CommandObserver` dispatch contract per started run (all `CommandObserver` callbacks receive `matchedEvent`, i.e. `_CoordinatedJob.event`, matching `CommandContext.event`, while `StateMachineObserver.onEvent` keeps receiving outer `scheduled`):
  1. **Start**: `onCommandStart(this, command, matchedEvent)` fires once at the start of `_CoordinationScheduler._runNow` **before** `command.bindContext(source)` so every started run — including `bindContext` failures — has a paired start notification (throwing `onCommandStart` observers are isolated).
  2. **Cancel**: `onCommandCancel(this, command, matchedEvent, reason)` fires **synchronously** when the command's `CancelToken` cancels (`SupersededCancelReason` on `restartable` supersession, `GroupCancelReason` on cross-command group cancel, `parentCancelToken` reason, or `DisposedCancelReason` on `dispose()`), at most once per started run and before `dispose()` clears `_observers`. `onCommandCancel` suppresses `onCommandComplete` and **MAY coexist** with `onCommandError` if an uncaught exception also occurs before or after cancellation.
  3. **Error (deduplicated)**: Cooperative `CancelledException` thrown while `context.cancelToken.isCancelled == true` settles cleanly without triggering error callbacks (while unrecovered local `CancelledException`s report normally and `after` still runs). For each uncaught exception thrown by `bindContext`, `before`, `execute`, `command.onError`, or `after` (invoked once per uncaught throw across chained failures), `CommandObserver.onCommandError(this, command, matchedEvent, error, stackTrace)` fires for registered `CommandObserver` instances, `StateMachineObserver.onError(this, error, stackTrace)` fires **only for observers that do not implement `CommandObserver`** (preventing duplicate error reporting on a single `CommandObserver` instance), and `machine.onError(error, stackTrace)` runs once. Non-command machine errors (`onInit`, `onDispose`, disposers, unregistered events, `scheduleEvent`, `unwrapEvent`, and `context.reportError`) continue dispatching `StateMachineObserver.onError` to all registered observers including `CommandObserver` instances.
  4. **Complete**: `onCommandComplete(this, command, matchedEvent)` fires once **only after `command.after(context)` finishes cleanly** with zero uncaught errors across the entire run (`bindContext`, `before`, `execute`, `command.onError`, `after`) and zero cancellation.
- `@protected void registerDisposer(FutureOr<void> Function() disposer)` —
  guarantees mixin cleanup without requiring `super.dispose()`.
- `FutureOr<void> scheduleEvent(E event, FutureOr<void> Function(E scheduled) run, {required bool shouldComplete})` —
  default invokes `run(event)` directly; subclasses such as routers override
  this hook to enforce custom pre-admission queues.
- `CancelToken? eventCancelToken(E event)` —
  default returns `null`. Subclasses override this pure synchronous hook to bind
  a per-event `CancelToken` across pre-admission, debounce, barriers, lane
  queuing, and execution. Exceptions isolate via `_reportError`. `CommandPlan.ensure`
  cleanup bypasses this hook.
- `LaneQueueBehavior laneQueueBehavior(E event)` —
  default returns `LaneQueueBehavior.enqueue`. Subclasses override this pure
  synchronous hook to select fixed-`CommandLane` queue admission behavior
  (`enqueue`, `dropIfBusy`, `replaceQueued`) without cancelling active holders.
  Exceptions isolate via `_reportError`. `CommandPlan.ensure` cleanup always
  uses `LaneQueueBehavior.enqueue`.
- `void onUnstartedEventSettled(E event, UnstartedEventReason reason)` —
  invoked synchronously at most once when a dispatched event settles before
  command `bindContext` or plan `buildForEvent` runs, strictly before
  `addCompletable` and `CompletableEvent` completers finish. `UnstartedEventReason`
  distinguishes `inactive`, `scheduleDropped`, `unhandled`, `debounced`,
  `policyDropped`, and `cancelled`. Unreached `CommandPlan` nodes are not
  dispatched and never invoke this hook. Exceptions thrown by overrides are
  isolated through error reporting. Internal `runPlan` sentinels never invoke
  this hook.
- Flutter `ViewModel` specialization lives in `packages/dangular_view_model/` over
  `fp_listenable` (documented in [the view model spec](../view_model/spec.md))
  while `dangular_state_machine` remains pure Dart and free of UI channels.

### 6. Capability Mixins & Contracts (`lib/src/mixins/`)

- Public mixin contracts in `lib/src/mixins/contract.dart` (exported via `lib/contract.dart`):
  - `abstract interface class ShadowStateAccess<U>`:
    - `U get shadowState;`
    - `set shadowState(U value);`
  - `abstract interface class ExternalEventSink<EE>`:
    - `void onExternalEvent(EE event);`
  - `abstract interface class ExternalNotificationSource<EN>`:
    - `Stream<EN> get externalNotifications;`
  - `abstract interface class ExternalNotificationEmitter<EN>`:
    - `void emitExternalNotification(EN notification);`
  - `abstract interface class PeriodicEventControllable`:
    - `Duration get periodicInterval;`
    - `void startPeriodicEvent([Duration? interval]);`
    - `void stopPeriodicEvent();`
  - `abstract mixin class ExternalChannelObserver implements StateMachineObserver` (use `with StateMachineObserver, ExternalChannelObserver` or `implements ExternalChannelObserver`).
- `mixin ShadowStateMixin<U, S, E> on CommandStateMachine<S, E> implements ShadowStateAccess<U>`: holds
  mutable shadow state `U` invisible to `state` listeners, exposed to commands
  via `context.capability<ShadowStateAccess<U>>()`, including during `dispose()`
  `CommandPlan.ensure` cleanup while external `machine.capability<T>()` returns
  `null` when disposing.
- `mixin ExternalChannelMixin<EE, EN, S, E> on CommandStateMachine<S, E> implements ExternalEventSink<EE>, ExternalNotificationSource<EN>, ExternalNotificationEmitter<EN>`:
  provides `Stream<EN> get externalNotifications`,
  concrete `void onExternalEvent(EE event)` delegating to `handleExternalEvent(EE event)` with error isolation via `reportError` and `assert`-only temporal recording, and `context.capability<ExternalNotificationEmitter<EN>>()` (also accessible during `CommandPlan.ensure` cleanup),
  auto-closing via `registerDisposer`.
- `mixin PeriodicEventMixin<S, E> on CommandStateMachine<S, E> implements PeriodicEventControllable`: drives
  `startPeriodicEvent()` / `stopPeriodicEvent()` using `Timer.periodic` and a
  fresh `E periodicEvent()` factory (routing tick exceptions through
  `reportError`), short-circuiting on `isDisposing || isDisposed`
  and auto-cancelling via `registerDisposer`.

## Algebraic Laws

Cross-domain interaction contracts for `SignalBatch` ↔ `TemporalMonitor`, `CancelToken` ↔ `Signal<bool>`, and the `LifecyclePhase × CancelState` product automaton live in [Workspace Algebraic Architecture](../../algebra/spec.md#cross-domain-morphisms-and-interaction-laws).

### Context & Command Algebra (`CommandContextAlgebra` & `CommandAlgebra`)

- **Reader `local` projections:** `withCancel(t)`, `withEvent(e)`, and `withCapability(v)` preserve all non-overridden channels; `withCancel(t1).withCancel(t2)` narrows cancellation under `cancelToken | t1 | t2` with `withCancel(CancelToken.never) ≡ id`.
- **Lawful Lens (`focus` / `focusState`):** `focus(get:, set:)` and `focusState(get:, set:)` preserve state composition laws when `(get, set)` forms a lawful lens (`set(s, get(s)) == s`, `get(set(s, a)) == a`, `set(set(s, a), b) == set(s, b)`). Calling `emit` on a focused context **MUST** guard `hasState` consistently with `update(...)` and become a no-op on unseeded machines.
- **Contravariant event functor (`contramapEvent`):** `cmd.contramapEvent(id)` preserves execution semantics, and `cmd.contramapEvent(f).contramapEvent(g) ≡ cmd.contramapEvent((e) => f(g(e)))` on single-dispatch runs.
- **Single-run `bindContext` and scope-boundary cancellation routing:** Lifting combinators **MUST** resolve `bindContext` once per run and preserve view-layer context channels through `ViewCommandContextAlgebra`. Command-level wrappers (`withTimeout`, `withCancelToken`, `withScopedCancel`) narrow the active run token returned by `bindContext`, so cancellation during `before()` or `execute()` skips remaining steps, fires `CommandObserver.onCommandCancel`, skips `onError`/`onCommandError`/`onCommandComplete`, and runs `after()`. Sub-step `CancelTask.withTimeout` or `context.withCancel` stays inside `execute()`, keeps the outer `emit` live, and reports unrecovered `CancelledException` as an error.

### Cancellation & Runner Consistency Contracts

- **Unique `CancelGroup` identity:** Distinct `CancelGroup` instances **MUST** retain unique object identity across unrelated modules without `const` canonicalization collisions.
- **`_SignalCancelToken` contract compliance:** `cancelTokenWhen` / `toCancelToken()` **MUST** satisfy `fp_cancel` `CancelTokenBase` invariants (per-`Zone` `whenCancelled` isolation and error-isolated listener dispatch).
- **Cleanup-before-reuse:** Serialized command slots (`sequential`, `CommandLane`, `CancelGroup` replacements, and `cancelAndAwaitGroups`) **MUST** await async `after()` completion before removing an active run or starting a successor, guard both `before()` and `execute()` on `!context.cancelToken.isCancelled`, and commit `SignalBatch` writes before recording `TemporalMonitor` / `StateMachineObserver` updates.
- **Parent-cancel vs disposal separation:** Cancelling `parentCancelToken` **MUST** obey the `LifecyclePhase × CancelState` product invariants without closing channels inside constructors or leaving half-disposed timers/capabilities.

## Runtime Behavior

### Command Execution & Hierarchical Cancellation Flow

```mermaid
sequenceDiagram
  participant Caller
  participant SM as CommandStateMachine
  participant Policy as CommandPolicy Runner
  participant Cmd as Command
  participant Emitter as StateEmitter

  Caller->>SM: add(event) / addCompletable(event)
  SM->>SM: scheduleEvent(event, run)
  SM->>Policy: enqueue under command.policy
  opt policy is restartable and previous active
    Policy->>Policy: previousCancel.cancel()
  end
  Policy->>Cmd: execute(CommandContext(childCancelToken))
  alt parentCancelToken cancels or SM.dispose()
    SM->>Policy: machineCancel.cancel() -> childCancelToken.cancel()
    Cmd->>Emitter: emit(staleState) -> no-op (emit.isDone == true)
  else normal completion
    Cmd->>Emitter: emit(nextState)
    Emitter-->>Caller: notify listeners & observers
  end
  Policy-->>Caller: settle CompletableEvent
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-sm-core-001"></a>V-T-SM-CORE-001 — `[test]` Pure construction, idempotent lifecycle, and disposer registration

- **Layer:** unit (Dart VM)
- **Target:** `CommandStateMachine`, `StateMachine`, `StateReadable`, `EventSink`, `LifecycleManageable`, `ObserverManageable`, `MutableStateSource`, `StateEmitter`
- **Files:** `packages/dangular_state_machine/test/unit/lifecycle_test.dart`
- **Fakes / Fixtures:** pure-Dart test state machine subclasses
- **Pass:** constructor never runs `onInit`; duplicate `init()`/`dispose()` are idempotent; duplicate `eventType` throws `StateError`; narrow facets (`StateReadable`, `EventSink`, `LifecycleManageable`, `ObserverManageable`) substitute seamlessly; registered disposers run in LIFO order even when subclass omits `super`.
- **Evidence:** present.

#### <a id="v-t-sm-core-002"></a>V-T-SM-CORE-002 — `[test]` Event concurrency policies and stale-emit suppression

- **Layer:** unit (Dart VM)
- **Target:** `CommandPolicy`, command runner, `CommandEmitter`, `DelegatableEvent`, `Command.matches`
- **Files:** `packages/dangular_state_machine/test/unit/command_policy_test.dart`
- **Fakes / Fixtures:** controlled `Completer`-backed async commands, base/subclass event pairs, and `DelegatableEvent` wrappers
- **Pass:** `inline` runs synchronously; `concurrent`, `sequential`, `restartable`, `droppable`, and `debounce*` enforce their exact policies; exact `runtimeType` takes priority over base `matches(event)`, guarded single-call `unwrapEvent` isolates exceptions and settles outer, unwrapped, and `scheduleEvent`-transformed `CompletableEvent` completers while passing `matchedEvent` to `CommandContext.event` and outer `scheduled` to `StateMachineObserver.onEvent`, and cancelled commands report `emit.isDone == true` and drop late emissions.
- **Evidence:** present.

#### <a id="v-t-sm-core-003"></a>V-T-SM-CORE-003 — `[test]` `fp_cancel` lattice, `CancelGroup` propagation, `fp_signal` bridges, and `onEach`/`forEach`

- **Layer:** unit (Dart VM)
- **Target:** `CancelToken`, `CancelGroup`, `CancelTokenSignalBridge`, `SignalCancelBridge`, `cancelTokenWhen`, `CommandEmitter.onEach`, `CommandEmitter.forEach`
- **Files:** `packages/dangular_state_machine/test/unit/cancellation_test.dart`
- **Fakes / Fixtures:** parent `CancelSource`, `CancelGroup` tokens, `MutableSignal<bool>`, and broadcast/single-subscription streams
- **Pass:** lattice laws (`never`, `cancelled`, `|`/`any`, `&`/`all`, flattening, diamond deduplication) and lazy auto-detach hold; `cancelTokenWhen` / `toCancelToken()` and `asSignal()`/`asReasonSignal()` bridge synchronously with `fp_signal`; `CancelGroup` cancels active, queued, and debounced peer commands while rotating cleanly across generations; cancelling parent tokens or disposing machine cancels child command tokens synchronously with exact `CancelReason`, closes active `onEach`/`forEach` subscriptions, and blocks post-cancel emissions.
- **Evidence:** present.

#### <a id="v-t-sm-core-004"></a>V-T-SM-CORE-004 — `[test]` Custom `scheduleEvent` and `CompletableEvent` settlement

- **Layer:** unit (Dart VM)
- **Target:** `CommandStateMachine.scheduleEvent`, `addCompletable`, `CompletableEventMixin`
- **Files:** `packages/dangular_state_machine/test/unit/scheduler_test.dart`
- **Fakes / Fixtures:** queue-backed subclass covering success, error, drop, and dispose-while-queued
- **Pass:** every `addCompletable` future settles cleanly across success, error, drop, and disposal paths with zero hanging futures.
- **Evidence:** present.

#### <a id="v-t-sm-core-005"></a>V-T-SM-CORE-005 — `[test]` Capability mixins, delegated command aspects, and observers

- **Layer:** unit (Dart VM)
- **Target:** `ShadowStateMixin`, `ShadowStateAccess`, `ExternalChannelMixin`, `ExternalEventSink`, `ExternalNotificationSource`, `ExternalNotificationEmitter`, `PeriodicEventMixin`, `PeriodicEventControllable`, `Command`, `onDelegated`, `CommandStateMachine.capability`, `StateMachineObserver`, `CommandObserver`
- **Files:** `packages/dangular_state_machine/test/unit/mixins_and_observer_test.dart`
- **Fakes / Fixtures:** recording `StateMachineObserver`, recording and throwing `CommandObserver`, multi-mixin machine, supertype-state `Command`, and custom `CommandContext` returned from `bindContext`
- **Pass:** shadow updates emit zero state events; external channel delivers bidirectionally and closes on dispose; periodic timer stops automatically on dispose; mixins satisfy their ISP contracts; supertype `onDelegated` commands update concrete machine state; custom `bindContext` instance reaches `before`, `execute`, `onError`, and `after` intact (`command.onError` runs after error reporting only on uncaught `before`/`execute` errors and skips when `cancelToken.isCancelled == true`); `CommandObserver` receives `matchedEvent`, fires `onCommandStart` before `bindContext`, fires synchronous single-shot `onCommandCancel` with exact `CancelReason` (suppressing `onCommandComplete` and coexisting with `onCommandError`), fires `onCommandComplete` only after clean `after`, and deduplicates `onCommandError` vs `StateMachineObserver.onError` per throw while non-command errors still hit all observers and observer exceptions isolate cleanly; `capability<T>()` returns `null` for `Object` fallback and when disposing/disposed (machine and mixins) while resolving subtype entries and exact overrides cleanly; debug `init()` asserts concrete `eventType` (rejecting `dynamic`, `Object`, `Object?`); nullable state changes forward without cast failures and post-disposing observer registrations are ignored.
- **Evidence:** present.

#### <a id="v-t-sm-core-006"></a>V-T-SM-CORE-006 — `[test]` `fp_signal` backing, async replay `.stream`, and `StateSelector<S, R>` caching

- **Layer:** unit (Dart VM)
- **Target:** `StateEmitter`, `SeededStateEmitter`, `StateSource.signal`, `StateSelector<S, R>`
- **Files:** `packages/dangular_state_machine/test/unit/state_emitter_signal_test.dart`
- **Fakes / Fixtures:** pure-Dart `StateEmitter`, `SeededStateEmitter`, and `SignalBatch.run` scenarios
- **Pass:** `.stream` allocates lazily and replays latest state once asynchronously on subscribe when `hasValue == true`; `SignalBatch.run` commits all emitters in Phase 1a before derived signals flush once in Phase 2; `selectBy(selector)` caches identically per emitter, honors pre-read overrides, asserts in debug mode on late overrides, allocates zero map overhead when unused, and clears on `close()`.
- **Evidence:** present.

#### <a id="v-t-sm-core-007"></a>V-T-SM-CORE-007 — `[test]` Reader/Lens context projections, Command lifting, and `CancelTask<T>` pipelines

- **Layer:** unit (Dart VM)
- **Target:** `CommandContextAlgebra`, `CommandAlgebra`, `CancelTask`, `CancelScope`, `CancelledException`, `CancelTokenAlgebra.throwIfCancelled`
- **Files:** `packages/dangular_state_machine/test/unit/command_algebra_test.dart`
- **Fakes / Fixtures:** pure-Dart `CommandStateMachine`, custom `bindContext` command, multi-field immutable state record, async completers, and `CommandObserver`
- **Pass:** `withCancel` stops scoped `emit`/`onEach`/`forEach` without cancelling the outer command; `focus` reads and updates nested state against latest outer state; `contramapEvent`/`focusState`/`withTimeout` preserve single-run `bindContext` and per-run timeouts; `CancelTask` preserves sync fast paths, cancels siblings on failure in `zip2`/`all`, recovers local cancels via `onCancel` while forwarding outer cancels, and outer `CancelledException` finishes `CommandStateMachine` runs cleanly without reporting errors while unrecovered local `CancelledException` reports normally.
- **Evidence:** present.

#### <a id="v-l-sm-core-001"></a>V-L-SM-CORE-001 — `[lint]` Pure-Dart dependency boundary

- **Layer:** static-analysis
- **Target:** `packages/dangular_state_machine/`
- **Files:** `agents/scripts/check_boundaries.dart`, `packages/dangular_state_machine/pubspec.yaml`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze packages/dangular_state_machine` exit 0 with only `fp_cancel`, `fp_key`, `fp_signal`, `temporal_prop_core`, and `temporal_prop` in runtime dependencies.
- **Evidence:** present.
