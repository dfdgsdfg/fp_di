---
type: spec
title: "State Machine Cross-Command Coordination — Spec"
description: "Design of two-axis cross-command coordination: CommandLane and DispatchPolicy (horizontal concurrency), CommandPlan AST and OverlayPlanSteps (vertical sequential flows), static DAG validation, and three-barrel temporal_prop_core monitoring."
tags: [state-machine, view-model, concurrency, ordering, cancel, temporal]
---

# State Machine Cross-Command Coordination — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

Cross-command coordination extends `dangular_state_machine` with two orthogonal compositional axes while preserving `CommandPolicy` and `CancelGroup` semantics:

- **Horizontal Concurrency (`DispatchPolicy`)**: Composes `CommandLane` and `DispatchPolicy` values to express shared FIFO mutual exclusion (`lane`), conditional start barriers (`afterLanes`, `afterGroups`), cleanup-before-start cancellation (`cancelAndAwaitGroups`), and busy drops (`dropWhileLanes`, `dropWhileGroups`).
- **Vertical Sequential Orchestration (`CommandPlan<S, E>`)**: Expresses post-`init` sequential steps, state-driven branches, and external effect prompts (such as overlays via `OverlayPlanSteps` in `dangular_overlay`) as immutable AST values with `IOSQE_IO_LINK`-style short-circuiting and cancellation pruning.

Because `CommandViewModel` inherits `CommandStateMachine`, Flutter view models acquire both axes with zero duplicate APIs. This design fulfills [the coordination requirements](requirements.md), records durable rationale in [the decision log](log.md), and builds on [the state machine core spec](../core/spec.md), [the cooperative cancellation spec](../../cancel/core/spec.md), [the overlay spec](../../router/overlay/spec.md), and [the state machine temporal verification spec](../temporal/spec.md).

## Context & Boundaries

C4 component view within a pure-Dart `dangular_state_machine` isolate boundary and optional Flutter consumers. Core `DispatchPolicy`, `CommandPlan`, and `_CoordinationScheduler` depend strictly on `fp_cancel` and `fp_signal` (zero `temporal_prop*` imports), contract-only `temporal.dart` imports `temporal_prop_core/contract.dart`, `testing.dart` attaches `CoordinationTemporalObserver` via `temporal_prop_core/runtime.dart`, `dangular_view_model` inherits both axes, `dangular_overlay` provides `OverlayPlanSteps` one-way over `awaitEffect`, and `lib/verification.dart` hosts `temporal_prop` exploration harnesses.

```mermaid
flowchart LR
  fpcnl["fp_cancel (Pure Dart)"]
  fpsig["fp_signal (Pure Dart)"]
  tpContract["temporal_prop_core/contract.dart"]
  tpRuntime["temporal_prop_core/runtime.dart"]
  fptmp["temporal_prop (Verification Harness)"]
  subgraph smPkg["dangular_state_machine (Pure Dart)"]
    coordVal["coordination/contract.dart: CommandLane and DispatchPolicy"]
    planVal["coordination/contract.dart: CommandPlan and PlanOutcome"]
    coordSched["CoordinationScheduler: Lanes, Barriers, PlanRunner, and Pure Tap"]
    smCore["CommandStateMachine: on, onPlan, runPlan, init"]
    coordSpec["temporal.dart: CoordinationTraceEvent and buildCoordinationTemporalSpec"]
    coordObs["testing.dart: CoordinationTemporalObserver"]
    smVerify["verification.dart: Track A and B Exploration"]
    smCore --> coordVal
    smCore --> planVal
    smCore --> coordSched
    coordSched --> coordVal
    coordSched --> planVal
    coordObs --> coordSched
    coordObs --> coordSpec
    smVerify --> smCore
    smVerify --> coordObs
  end
  vmPkg["dangular_view_model (Flutter)"]
  ovlPkg["dangular_overlay (Flutter): OverlayPlanSteps"]

  smCore --> fpcnl
  smCore --> fpsig
  coordSpec --> tpContract
  coordObs --> tpRuntime
  smVerify --> fptmp
  vmPkg -->|inherits CommandStateMachine| smCore
  ovlPkg -->|uses CommandPlan.awaitEffect| smCore
```

## Constraints & Solution Strategy

1. **Orthogonal Three-Layer Concurrency Model**:
   - `CommandPolicy` governs duplicate occurrences within one command stream (for example, `sequential`, `restartable`, `droppable`, and debounce intervals).
   - `CancelGroup` (`cancelGroups`, `cancelsGroups`) propagates synchronous fire-and-forget cancellation across commands.
   - `DispatchPolicy` governs cross-command ordering (`lane`, `afterLanes`, `afterGroups`, `cancelAndAwaitGroups`, `dropWhileLanes`, `dropWhileGroups`) without mutating existing per-command `CommandPolicy` behavior.
2. **Single-Lane-Per-Command Invariant & Nested Plan Lane Order**:
   - Each `DispatchPolicy` targets at most one `CommandLane? lane`, eliminating direct multi-lock acquisition deadlocks across plain commands.
   - However, a `CommandPlan` holding `planLane` that awaits a child `CommandPlan.dispatch` targeting a distinct `childLane` acquires nested locks (`planLane -> childLane`), risking an AB-BA deadlock if another plan holds `childLane` and dispatches into `planLane`.
   - `init()` includes statically reachable nested `dispatch` steps in its DAG cycle check when static plan templates are declared, while dynamic `branch` or `awaitEffect.next` plans crossing distinct lanes **SHOULD** remain lane-free (`lane: null`) or follow a strict acyclic lane order.
3. **Admission-Snapshot Barriers**:
   - `afterLanes`, `afterGroups`, and `cancelAndAwaitGroups` resolve target runs to a fixed set of active run handles when a command passes `dropWhile*` checks.
   - Subsequent arrivals into those lanes or groups after admission never extend the waiting set, eliminating starvation and livelock under continuous load.
4. **Zero-Allocation Synchronous Fast Path & Gated Trace Recording**:
   - An `CommandPolicy.inline` command using `DispatchPolicy.none()`, or targeting an idle `lane` with zero active barriers or busy groups, executes synchronously without allocating a `Future`, timer, or waiter list.
   - Core `_CoordinationScheduler` carries zero `temporal_prop_core` references and emits `CoordinationTraceEvent` steps only when an external `CoordinationTemporalObserver` tap is registered by `testing.dart` or `verification.dart`.
5. **Static `init()` Validation & Three-Barrel `temporal_prop_core` Monitoring**:
   - `CommandStateMachine.init()` inspects registered `DispatchPolicy` metadata to reject self-lane waits and `afterLanes` cycles before any event runs.
   - `package:dangular_state_machine/temporal.dart` provides contract-only `buildCoordinationTemporalSpec` (`temporal_prop_core/contract.dart`), while `testing.dart` attaches `CoordinationTemporalObserver` externally so live debug apps and `TemporalTestZone` PBT verify ordering invariants cleanly.
6. **Two-Axis Separation & One-Way Overlay Boundary**:
   - `CommandPlan<S, E>` models sequential orchestration as pure-Dart immutable values inside `dangular_state_machine`, exposing a generic `awaitEffect<R>` bridge rather than referencing Flutter or modal widgets.
   - Flutter overlay steps (`OverlayPlanSteps`) live in `dangular_overlay`, depending one-way on `dangular_state_machine`.
7. **Short-Circuit Link & Ancestor-Safe Lane Re-entrancy**:
   - `CommandPlan` mirrors `IOSQE_IO_LINK` and Orc pruning: any step error, cancellation, or `PlanDropBehavior.abort` skips every trailing step and invokes `awaitEffect.onCancel` synchronously.
   - When an active plan holds an `CommandLane` and executes `CommandPlan.dispatch(child)` onto the **same** held lane, the child inherits the ancestor run token and **MUST** proceed without self-deadlock or `dropWhileLanes` self-drop. Cross-lane nested `dispatch` calls follow a strict acyclic lane order as noted above.

## Building Blocks

### 1. Three-Axis Algebraic Structure

| Axis | Types | Algebraic Structure | Core Laws & Guarantees |
|---|---|---|---|
| **Cancellation** | `CancelToken`, `CancelGroup` | Bounded Distributive Lattice (`fp_cancel`) | Order-independent `any`/`all` composition with identities `never`/`cancelled` and distributive propagation |
| **Horizontal Concurrency** | `DispatchPolicy`, `CommandLane` | Bounded Partial Join-Semilattice + Finite DAG | Associative, commutative, idempotent `merge`/`+` with `none()`; distinct-lane `ArgumentError`; static `afterLanes` DAG validation in `init()` |
| **Vertical Sequence** | `CommandPlan<S, E>` | Selective-first Interaction Tree with Recovery & Cleanup | Monoid (`empty`, `then`/`sequence`), inspectable `when` branches, dynamic `branch`/`awaitEffect`, recoverable failure (`recover`), absorbing cancellation (`cancel`), and uninterruptible finalization (`ensure`) |

### 2. Public Contracts, Runtime Scheduler, and Verification Bridge

| File | Symbol | Responsibility |
|---|---|---|
| `packages/dangular_state_machine/lib/src/coordination/contract.dart` | `CommandLane`, `DispatchPolicy` | Identity lane handle and immutable, composable horizontal coordination value exported via `contract.dart` and `dangular_state_machine.dart` |
| `packages/dangular_state_machine/lib/src/coordination/contract.dart` | `CommandPlan`, `CommandPlanContext`, `PlanDropBehavior`, `PlanOutcome` | Immutable vertical Selective-first AST (`empty`, `dispatch`, `sequence`, `when`, `branch`, `guard`, `awaitEffect`, `recover`, `ensure`) and execution outcome exported via `contract.dart` and `dangular_state_machine.dart` |
| `packages/dangular_state_machine/lib/src/machine/command_state_machine.dart` | `on`, `onDelegated`, `onPlan`, `runPlan`, `init`, `_CoordinationScheduler` | Registers commands and plans, validates static lane graphs in `init()`, runs barriers, lane FIFO queues, and sequential plan execution |
| `packages/dangular_overlay/lib/src/coordination/overlay_plan_steps.dart` | `OverlayPlanSteps`, `OverlayScheduler.cancel` | Pure adapter (`show`, `schedule`) translating `OverlayNavigator` and `OverlayScheduler` prompts into `CommandPlan.awaitEffect` steps, removing pending queue entries via `OverlayScheduler.cancel` before promotion on abort, exported via `dangular_overlay.dart` |
| `packages/dangular_state_machine/lib/src/temporal/coordination_spec.dart` | `CoordinationTraceState`, `CoordinationTraceEvent`, `buildCoordinationTemporalSpec` | Pure `temporal_prop_core/contract.dart` coordination trace contract and `TemporalSpec` builder exported via `temporal.dart` |
| `packages/dangular_state_machine/lib/src/testing/coordination_temporal_observer.dart` | `CoordinationTemporalObserver` | External `temporal_prop_core/runtime.dart` observer subscribing to pure-Dart coordination taps, exported via `testing.dart` |

### 3. Core Type Contracts

```dart
/// Non-const identity token grouping commands onto a shared FIFO execution lane.
///
/// Using a non-const constructor guarantees each `CommandLane` instance has
/// unique object identity (`identical`) even when identical [debugLabel] strings
/// appear in separate modules, matching `CancelGroup` usage without Dart `const`
/// canonicalization collisions.
final class CommandLane {
  /// Creates an execution lane with an optional [debugLabel].
  CommandLane([this.debugLabel]);

  /// Optional label shown in diagnostics and string representations.
  final String? debugLabel;
}

/// Immutable, composable cross-command dispatch, lane, barrier, and cancel
/// group rules.
final class DispatchPolicy {
  const DispatchPolicy({
    this.lane,
    this.cancelGroups = const <CancelGroup>{},
    this.cancelsGroups = const <CancelGroup>{},
    this.afterLanes = const <CommandLane>{},
    this.afterGroups = const <CancelGroup>{},
    this.cancelAndAwaitGroups = const <CancelGroup>{},
    this.dropWhileLanes = const <CommandLane>{},
    this.dropWhileGroups = const <CancelGroup>{},
  });

  const factory DispatchPolicy.none() = DispatchPolicy;
  factory DispatchPolicy.onLane(CommandLane lane) => ...;
  factory DispatchPolicy.cancelGroups(Iterable<CancelGroup> groups) => ...;
  factory DispatchPolicy.cancelsGroups(Iterable<CancelGroup> groups) => ...;
  factory DispatchPolicy.afterLanes(Iterable<CommandLane> lanes) => ...;
  factory DispatchPolicy.afterGroups(Iterable<CancelGroup> groups) => ...;
  factory DispatchPolicy.cancelAndAwaitGroups(Iterable<CancelGroup> groups) => ...;
  factory DispatchPolicy.dropWhileLanes(Iterable<CommandLane> lanes) => ...;
  factory DispatchPolicy.dropWhileGroups(Iterable<CancelGroup> groups) => ...;

  final CommandLane? lane;
  final Set<CancelGroup> cancelGroups;
  final Set<CancelGroup> cancelsGroups;
  final Set<CommandLane> afterLanes;
  final Set<CancelGroup> afterGroups;
  final Set<CancelGroup> cancelAndAwaitGroups;
  final Set<CommandLane> dropWhileLanes;
  final Set<CancelGroup> dropWhileGroups;

  bool get isNone;

  /// Combines two rules: takes union of target sets and preserves a single [lane].
  /// Throws [ArgumentError] when both rules specify distinct non-null lanes.
  DispatchPolicy merge(DispatchPolicy other);

  DispatchPolicy operator +(DispatchPolicy other) => merge(other);
}
```

- **Immutability & Algebraic Laws of `DispatchPolicy`**:
  - Factory constructors (`cancelGroups`, `cancelsGroups`, `afterLanes`, `afterGroups`, `cancelAndAwaitGroups`, `dropWhileLanes`, `dropWhileGroups`) and `merge` (`+`) **MUST** return unmodifiable target sets (`Set.unmodifiable`) so values stay deeply immutable.
  - Identity: `a + const DispatchPolicy.none() == a` and `const DispatchPolicy.none() + a == a`.
  - Associativity (when compatible): `(a + b) + c == a + (b + c)`.
  - Idempotence: `a + a == a`.
  - Conflict rejection: `merge` **MUST** throw `ArgumentError` if `this.lane != null && other.lane != null && !identical(this.lane, other.lane)`.

### 4. Vertical Sequential Contracts (`CommandPlan` & `OverlayPlanSteps`)

```dart
/// Behavior when a child dispatch step inside a [CommandPlan] is dropped.
enum PlanDropBehavior {
  /// Stops remaining steps cleanly with [PlanOutcome.dropped].
  abort,

  /// Skips the dropped step and continues with the next step.
  continuePlan,
}

/// Terminal settlement classification of a [CommandPlan] execution.
enum PlanOutcome { completed, dropped, cancelled, failed }

/// Execution context supplied to [CommandPlan] predicates, branches, and effects.
abstract interface class CommandPlanContext<S, E> {
  S get currentState;
  S? get currentStateOrNull;
  bool get hasState;
  CancelToken get cancelToken;
  void reportError(Object error, [StackTrace? stackTrace]);
  T? capability<T extends Object>();
}

/// Immutable Selective-first Interaction Tree AST for sequential orchestration.
sealed class CommandPlan<S, E> {
  const CommandPlan();

  const factory CommandPlan.empty() = _EmptyPlan<S, E>;

  const factory CommandPlan.dispatch(
    E event, {
    PlanDropBehavior onDrop = PlanDropBehavior.abort,
  }) = _DispatchPlan<S, E>;

  factory CommandPlan.sequence(Iterable<CommandPlan<S, E>> steps) => ...;

  /// Selective static branch exposing both subtrees in the AST for inspection.
  const factory CommandPlan.when(
    bool Function(CommandPlanContext<S, E> context) predicate, {
    required CommandPlan<S, E> thenPlan,
    CommandPlan<S, E> elsePlan = const CommandPlan.empty(),
  }) = _WhenPlan<S, E>;

  const factory CommandPlan.branch(
    CommandPlan<S, E> Function(CommandPlanContext<S, E> context) select,
  ) = _BranchPlan<S, E>;

  const factory CommandPlan.guard(
    bool Function(CommandPlanContext<S, E> context) predicate,
  ) = _GuardPlan<S, E>;

  /// Awaits an external effect, checking [CommandPlanContext.cancelToken].
  static CommandPlan<S, E> awaitEffect<S, E, R>(
    FutureOr<R> Function(CommandPlanContext<S, E> context) run, {
    FutureOr<void> Function()? onCancel,
    CommandPlan<S, E> Function(R result, CommandPlanContext<S, E> context)?
    next,
  }) => _AwaitEffectPlan<S, E, R>(run, onCancel: onCancel, next: next);

  /// Intercepts [PlanOutcome.failed] from [body] without catching cancellation.
  const factory CommandPlan.recover(
    CommandPlan<S, E> body,
    CommandPlan<S, E> Function(
      Object error,
      StackTrace stackTrace,
      CommandPlanContext<S, E> context,
    )
    onError,
  ) = _RecoverPlan<S, E>;

  /// Runs [cleanup] unconditionally once [body] starts, holding settlement.
  const factory CommandPlan.ensure(
    CommandPlan<S, E> body,
    CommandPlan<S, E> cleanup,
  ) = _EnsurePlan<S, E>;

  CommandPlan<S, E> then(CommandPlan<S, E> next) =>
      CommandPlan<S, E>.sequence([this, next]);

  CommandPlan<S, E> recover(
    CommandPlan<S, E> Function(
      Object error,
      StackTrace stackTrace,
      CommandPlanContext<S, E> context,
    )
    onError,
  ) => CommandPlan<S, E>.recover(this, onError);

  CommandPlan<S, E> ensure(CommandPlan<S, E> cleanup) =>
      CommandPlan<S, E>.ensure(this, cleanup);
}
```

- **Algebraic Laws of `CommandPlan`**:
  - Monoid Identity & Associativity: `CommandPlan.empty().then(p)` and `p.then(CommandPlan.empty())` execute equivalently to `p`; `(a.then(b)).then(c)` executes identically to `a.then(b.then(c))`.
  - Selective Static Visibility: `CommandPlan.when` retains both `thenPlan` and `elsePlan` as inspectable AST values, preferring `when` over opaque `branch` closures whenever dynamic payload binding is unnecessary. After checking cancellation, the runner **MUST** evaluate `predicate` once and execute only the selected subtree.
  - Left-Zero Short-Circuiting (`0 >> p == 0`): If a step terminates in `cancelled`, `failed`, `PlanDropBehavior.abort`, or `guard == false`, the runner **MUST** skip all remaining sequential tail steps, **MUST NOT** evaluate trailing `when`, `branch`, or `guard` closures, and **MUST** propagate `PlanOutcome.cancelled`, `PlanOutcome.failed`, or `PlanOutcome.dropped` to enclosing `recover` or `ensure` nodes.
  - **Recoverable Failure vs Absorbing Cancellation**: `CommandPlan.recover(body, onError)` **MUST** catch unhandled domain failures inside `body` (`fail.recover(f) == f(err, st, ctx)`), running the fallback plan under the active scoped `CancelToken`. By contrast, cancellation is an absorbing zero (`cancel.recover(f) == cancel`), and `dropped.recover(f) == dropped`: `recover` **MUST NOT** intercept `PlanOutcome.cancelled` or `PlanOutcome.dropped`. `CommandPlan.recover` **MUST NOT** catch `TemporalViolation`; violations **MUST** bypass recovery into the active `TemporalTestZone` or observer error boundary. If no `recover` catches an error (or the fallback plan fails), the runner reports the error via `CommandStateMachine.onError` and settles as `PlanOutcome.failed`.
  - **Uninterruptible Finalization (`ensure`) & Dispose Ordering**: Once execution enters `body.ensure(cleanup)`, `cleanup` **MUST** execute unconditionally upon `body` exit (whether `body` ends in `completed`, `failed`, `cancelled`, or `dropped`) inside an uninterruptible finalization window (`CancelToken.never`, carrying `ancestorRunIds`, and ignoring cancelled session `CancelGroup` tokens so cleanup dispatches complete). When `cleanup` finishes normally, the runner **MUST** preserve `body`'s original `failed` or `cancelled` outcome; if `cleanup` itself throws an unhandled domain error, the runner reports it via `CommandStateMachine.onError` and upgrades a `completed` outcome to `PlanOutcome.failed`. A `CommandPlan.recover` nested inside `cleanup` **MAY** catch domain errors thrown by `cleanup` while preserving the outer `CancelToken.never` window, and nested `ensure` blocks **MUST** unwind innermost-first (LIFO). Neither `ensure` nor `CommandStateMachine.onError` **MAY** absorb a `TemporalViolation`. The plan's settlement handle **MUST** remain pending until `cleanup` settles so `cancelAndAwaitGroups` and `CommandPolicy.restartable` replacements await cleanup completion before starting. During `CommandStateMachine.dispose()`, the machine **MUST** mark `_disposing = true`, cancel active work, await pending `ensure` cleanups and registered disposers, mark `_disposed = true`, and invoke `observer.onDispose` strictly after cleanup finishes.
  - **Drop Classification (`PlanDropBehavior`)**: `PlanDropBehavior` (`abort` vs `continuePlan`) applies strictly to policy and coordination drops (`CommandPolicy.droppable`, `dropWhileLanes`, `dropWhileGroups`). Machine cancellation or disposal **MUST** settle as `PlanOutcome.cancelled` without continuing trailing steps, and unregistered child events **MUST** fail with `StateError` / `PlanOutcome.failed`.
  - **Child `CompletableEvent` Settlement**: Every reached `CommandPlan.dispatch` step **MUST** settle outer, unwrapped, and `DelegatableEvent`-nested `CompletableEvent` completers across completion, failure, drop, unhandled, and cancellation paths (strictly after `onUnstartedEventSettled` when unstarted). Unreached AST nodes never invoke settlement or `onUnstartedEventSettled`.
  - Cancellation Distribution (`cancel(a >> b, t) == cancel(a, t) >> cancel(b, t)`): Cancelling the scoped `CancelToken` propagates to every child `dispatch` step and active `awaitEffect`. The runner invokes `onCancel` synchronously and awaits any `Future` returned by `onCancel` before settlement. A synchronous `onCancel` settles the run immediately without waiting on an uncooperative effect future.
  - Ancestor Transparency (Lane Re-entrancy): Every internal dispatch carries its active `ancestorRunIds` down the plan tree. Target checks for `dropWhileLanes`, `dropWhileGroups`, `afterLanes`, `afterGroups`, and target-lane ownership exclusion treat `ancestorRunIds` as owned rather than blocking work, preventing self-deadlock and self-drop while serializing against unrelated external runs.

```dart
/// Overlay bridge translating [OverlayNavigator] and [OverlayScheduler] into [CommandPlan] steps.
///
/// Requires `OverlayScheduler.cancel(OverlaySchedulerRoute entry)` (returning
/// `true` if removed from the pending queue before promotion, or `false` if
/// already active or absent) in `dangular_overlay` so cancelled scheduled steps
/// leave the queue without 1-frame popup flicker.
abstract final class OverlayPlanSteps {
  static CommandPlan<S, E> show<S, E, R>({
    OverlayNavigator? navigator,
    required OverlayRoute<R> Function(CommandPlanContext<S, E> context) buildRoute,
    CommandPlan<S, E> Function(R? result, CommandPlanContext<S, E> context)? next,
  });

  static CommandPlan<S, E> schedule<S, E, R>({
    required OverlayScheduler scheduler,
    OverlayNavigator? navigator,
    required OverlaySchedulerRoute Function(CommandPlanContext<S, E> context)
    buildEntry,
    required OverlayRoute<R> Function(OverlaySchedulerRoute entry) extractRoute,
    CommandPlan<S, E> Function(R? result, CommandPlanContext<S, E> context)? next,
  });
}
```

- If `navigator` is omitted, `OverlayPlanSteps` **MUST** resolve `context.capability<OverlayNavigator>()` at step execution time and throw `StateError` if missing.

### 5. Machine Registration Signatures

```dart
void on<Ev extends E>(
  Command<S, Ev> command, {
  DispatchPolicy dispatch = const DispatchPolicy.none(),
});

void onDelegated(
  Command<dynamic, dynamic> command, {
  DispatchPolicy dispatch = const DispatchPolicy.none(),
});

void onPlan<Ev extends E>(
  CommandPlan<S, E> Function(Ev event) buildPlan, {
  CommandPolicy policy = const CommandPolicy.concurrent(),
  DispatchPolicy dispatch = const DispatchPolicy.none(),
  Iterable<CommandLane> childLanes = const [],
});

Future<PlanOutcome> runPlan(
  CommandPlan<S, E> plan, {
  DispatchPolicy dispatch = const DispatchPolicy.none(),
  CancelToken? cancelToken,
});
```

- Optional named `dispatch` defaults to `const DispatchPolicy.none()`.
- Registered targets **MUST** copy all seven target sets into unmodifiable sets at registration time (`_freezeDispatch`) so caller mutations cannot alter runtime behavior.
- `runPlan` **MUST** route through the exact same admission barriers, `cancelAndAwaitGroups`, `CommandLane` queue, and cancellation propagation as `onPlan`, settling with `PlanOutcome.dropped` when `dropWhile*` drops the plan before entry.

### 6. Static Validation Rules in `CommandStateMachine.init()`

1. **Self-Lane Barrier Prohibition**:
   - If any command specifies `dispatch.lane != null` and `dispatch.afterLanes.contains(dispatch.lane)`, `init()` **MUST** throw `StateError`. A shared `lane` already serializes commands FIFO without self-deadlock.
2. **Static `afterLanes` & Declared Cross-Lane Plan Cycle Detection**:
   - Each registered command with non-null `lane` and non-empty `afterLanes` adds directed edges `lane -> targetLane` to the machine's static lane graph.
   - Where an `onPlan` registration declares a non-null `lane` alongside non-empty `childLanes` (or a static `CommandPlan` template), `init()` **MUST** add directed edges `planLane -> childLane` for each distinct `childLane` without invoking runtime `buildPlan(Ev)` closures during `init()` (dynamic cross-lane dispatches omitted from `childLanes` remain the caller's responsibility to keep lane-free or acyclic).
   - `init()` **MUST** traverse this graph using depth-first cycle detection and throw `StateError` with the cycle path if any cycle exists.
3. **Self-Exclusion Rule for `cancelAndAwaitGroups`**:
   - When a command both subscribes to `group` in `cancelGroups` and lists `group` in `cancelAndAwaitGroups`, the scheduler **MUST** apply the existing `cancelsGroups` self-exclusion rule: it cancels and awaits prior active runs in `group`, rotates `group` to a fresh token generation, and subscribes the starting command to the rotated token.
4. **Wait-Queue Deadlock Prevention for Overlapping `lane` and `afterGroups`**:
   - A command waiting on barriers (`WaitingBarriers`) **MUST NOT** hold its destination `lane` lock while blocked; lane FIFO acquisition occurs strictly after all barriers resolve.

### 7. Contract-Only Coordination `TemporalSpec` & External `CoordinationTemporalObserver`

- Standard 6+2 domain `TemporalSnapshot` channels do not record internal lock acquisition, `after()`/`ensure` settlement timestamps, or per-step plan transitions. Therefore, core `CommandStateMachine` exposes a zero-temporal coordination tap (`attachCoordinationTap`), `temporal.dart` defines pure `CoordinationTraceState`, `CoordinationTraceEvent`, and `buildCoordinationTemporalSpec` using strictly `temporal_prop_core/contract.dart`, and `testing.dart` provides `CoordinationTemporalObserver` attaching a dedicated `TemporalMonitor<CoordinationTraceState, Never, CoordinationTraceEvent, Never, Never>` externally to avoid polluting domain traces or core barrels.

```dart
/// Contract-only trace model exported by `dangular_state_machine/temporal.dart`.
sealed class CoordinationTraceEvent { ... } // runWaiting, laneAcquired, runStarted, runAfterCompleted, ensureStarted, ensureCompleted, laneReleased, laneQueueReplaced, planStepStarted, recoverStarted, planAborted, eventDispatched, eventStarted, eventUnstartedSettled, machineDisposed
final class CoordinationTraceState { ... }

TemporalSpec<CoordinationTraceState, Never, CoordinationTraceEvent, Never, Never>
buildCoordinationTemporalSpec(
  StateMachine<dynamic, dynamic> machine, {
  bool includeLiveness = false,
});
```

- `CoordinationTemporalObserver.attach(machine)` attaches a monitor built from `buildCoordinationTemporalSpec(machine)` and verifies eight safety properties inside `TemporalTestZone` (unifying with `fp_di`, `fp_signal`, and domain observers), plus two `leadsTo` liveness obligations when `includeLiveness` is `true` (`lane_releases` with `allowDispose: true` and `ensure_completes` with `allowDispose: false`):
  - **Lane Mutual Exclusion**: for every declared `CommandLane`, at most one non-ancestor run chain holds that lane at any trace step.
  - **After-Barrier Ordering**: when command B depends on active handle H via `afterLanes` or `afterGroups`, B's `runStarted` never precedes H's `runAfterCompleted`.
  - **Cleanup-Before-Start (`cancelAndAwaitGroups`)**: when command B replaces active run A in a `cancelAndAwaitGroups` target group, B never records `runStarted` before A records `runAfterCompleted` and any active `CommandPlan` invokes `awaitEffect.onCancel`.
  - **Plan Tail Safety**: once a `CommandPlan` run records `planAborted` (`cancelled`, `failed`, or `PlanDropBehavior.abort`), no trailing sequential `planStepStarted` (`dispatch`, `when`, `branch`, `guard`, or `awaitEffect`) from that run ID ever occurs.
  - **Absorbing Cancellation**: no `recoverStarted` fallback executes after a `CommandPlan` run transitions to `cancelled`.
  - **Ensure Before Replacement**: for `cancelAndAwaitGroups`, no replacement command records `runStarted` while a cancelled plan's `ensureStarted` cleanup has not emitted `ensureCompleted`.
  - **Event Conservation (`event_conservation`)**: every dispatched event (`eventDispatched`) has a unique ID, transitions to `eventStarted` or `eventUnstartedSettled` exclusively and at most once, and leaves `pendingDispatchedEvents.isEmpty` when `machineDisposed` fires at teardown.
  - **Lane Queue Non-Preemption (`lane_queue_non_preemption`)**: `LaneQueueBehavior.replaceQueued` (`CoordinationLaneQueueReplaced`) never evicts an active lane holder, an already-started run (`startedRunIds`), or an `ensure` cleanup waiter (`replacedInEnsureCleanup`).

### 8. Fixed-Lane Queue Admission & Per-Event Cancel Hooks

- `enum LaneQueueBehavior { enqueue, dropIfBusy, replaceQueued }` selects fixed-`CommandLane` queue admission behavior without altering `CommandPolicy` or cancelling an active lane holder.
- `CommandStateMachine.eventCancelToken(E event)` returns an optional per-event `CancelToken` bound across pre-admission, debounce, `WaitingBarriers`, `QueuedInLane`, and execution. Pre-cancelled events settle with `UnstartedEventReason.cancelled` before `onEvent` and `_resolveRunner`. `CommandPlan.ensure` cleanup dispatches ignore this hook.
- `CommandStateMachine.laneQueueBehavior(E event)` maps an event to `LaneQueueBehavior`. Slots without an effective `CommandLane` ignore non-default values. `CommandPlan.ensure` cleanup dispatches always use `LaneQueueBehavior.enqueue`.
- Both hooks are pure, synchronous, and error-isolated (`_reportError`). `dropIfBusy` and `replaceQueued` evictions settle with `UnstartedEventReason.policyDropped` strictly before `addCompletable` and `CompletableEvent` completers finish.

## Runtime Behavior

### 1. Deterministic Dispatch & Execution Pipeline

Every event dispatched through `add` or `addCompletable` advances through the following deterministic stages:

1. **Schedule Event**: Drop silently (and settle `CompletableEvent`) if the machine is inactive or unregistered.
2. **CommandPolicy Front-End**: Apply debounce delay if configured; for per-command `droppable`, drop while the command runner is busy; for per-command `restartable`, cancel prior command runs (including any run in `WaitingBarriers` or `QueuedInLane`) and await any active `ensure` cleanup before starting the replacement run.
3. **Cross-Command Busy Drop (`dropWhileLanes` / `dropWhileGroups`)**: At admission after debounce, if any target `CommandLane` has an active holder or lane-queued run (excluding pre-lane `WaitingBarriers` jobs), or if any target `CancelGroup` has an active run, drop the incoming event immediately and settle `CompletableEvent`.
4. **Cancel & Snapshot Target Groups (`cancelAndAwaitGroups`)**: Synchronously cancel active, queued, and debounced work in each target `CancelGroup` (excluding the starting job), rotate each group to a fresh generation, and collect settlement handles for currently active runs in those groups.
5. **Admission Barrier Snapshot (`afterLanes` / `afterGroups`)**: Collect settlement handles for all currently active and already lane-queued runs in `afterLanes` and `afterGroups` (deduplicated against step 4 handles).
6. **Wait Barriers (`WaitingBarriers`)**: If the barrier handle set is non-empty, attach cancellation listeners and wait until all snapshotted handles settle.
7. **Acquire Execution Lane (`QueuedInLane`)**: Apply `laneQueueBehavior(event)` on non-`ensure` jobs (`dropIfBusy` drops when the same slot holds or waits on the lane; `replaceQueued` evicts non-`ensure` queued same-slot waiters without cancelling the active holder). If `dispatch.lane` is non-null and currently held or queued ahead, append to that lane's FIFO queue and wait until reaching the queue head.
8. **Fire-and-Forget Cancel (`cancelsGroups`) & Execute**: Synchronously trigger `cancelsGroups` (excluding self), acquire combined `CancelToken` (`machine`, `cancelGroups`, `restartable`), and run command lifecycle (`before` -> `execute` -> `onError` -> `after`).
9. **Release & Settle**: In `finally`, mark the active run handle settled, release `dispatch.lane` and advance the next live lane waiter, unblock `WaitingBarriers` listeners, and settle any attached `CompletableEvent`.

- **Synchronous Fast Path Requirement**: When `CommandPolicy` is `inline`, steps 3 through 7 find zero busy drops, zero active `cancelAndAwaitGroups` handles, zero active `after*` handles, and an unheld `lane`, the scheduler **MUST** execute steps 8 and 9 synchronously in the caller frame with zero `Future` or `Completer` allocations (allocating a settlement handle lazily only if a downstream observer attaches while the run remains async-pending).
- **Wait-Queue Cancellation Requirement**: If `CancelToken` cancels while a job resides in `WaitingBarriers` or `QueuedInLane` (from `dispose()`, `parentCancelToken`, `cancelGroup()`, `cancelsGroups`, or `restartable`), a synchronous listener **MUST** unlink the waiter immediately, skip steps 8 execution (`before`/`execute`), trigger downstream notifications (`LaneReleased`), and settle `CompletableEvent`.

### 2. Coordinated Job Lifecycle State Diagram

```mermaid
stateDiagram-v2
  [*] --> Scheduled: "add / addCompletable"
  Scheduled --> Debouncing: "policy has debounce"
  Scheduled --> Dropped: "dropWhile* busy or policy droppable"
  Debouncing --> Dropped: "dropWhile* busy after timer"
  Debouncing --> Cancelled: "dispose or group cancel"
  Debouncing --> WaitingBarriers: "active handles in cancelAndAwait or after*"
  Scheduled --> WaitingBarriers: "active handles in cancelAndAwait or after*"
  Debouncing --> QueuedInLane: "barriers empty and lane held"
  Scheduled --> QueuedInLane: "barriers empty and lane held"
  Debouncing --> Running: "barriers empty and lane idle"
  Scheduled --> Running: "barriers empty and lane idle (sync fast path)"
  WaitingBarriers --> QueuedInLane: "all snapshotted handles settled and lane held"
  WaitingBarriers --> Running: "all snapshotted handles settled and lane idle"
  WaitingBarriers --> Cancelled: "own CancelToken cancelled"
  QueuedInLane --> Running: "reached lane FIFO head"
  QueuedInLane --> Cancelled: "own CancelToken cancelled"
  Running --> Settled: "after() cleanup finished"
  Dropped --> Settled: "complete CompletableEvent"
  Cancelled --> Settled: "complete CompletableEvent"
  Settled --> [*]
```

### 3. Cancel-and-Await Cleanup Ordering Sequence

```mermaid
sequenceDiagram
  actor Caller
  participant Sched as CoordinationScheduler
  participant CmdA as "Command A (Group G, Lane L1)"
  participant CmdB as "Command B (cancelAndAwait G, Lane L2)"
  participant CmdC as "Command C (afterLanes L2)"

  Caller->>Sched: add(EventA)
  Sched->>CmdA: run synchronously on L1 (active in G)
  Caller->>Sched: addCompletable(EventB)
  Sched->>CmdA: cancel Group G (GroupCancelReason) and rotate G
  Note over Sched,CmdB: CmdB waits in WaitingBarriers on CmdA handle
  Caller->>Sched: addCompletable(EventC)
  Note over Sched,CmdC: CmdC snapshots CmdB in L2 and waits in WaitingBarriers
  Caller->>Sched: cancelGroup on CmdC before CmdB starts
  Sched-->>Caller: CmdC cancelled synchronously and settles CompletableEvent
  CmdA->>CmdA: finish async after() cleanup
  CmdA-->>Sched: mark handle settled and release L1
  Sched->>CmdB: barriers clear -> acquire L2 -> run before() and execute()
  CmdB-->>Sched: finish after(), release L2, settle CompletableEvent
```

### 4. CommandPlan Sequential Execution & Overlay Cancellation

```mermaid
sequenceDiagram
  actor Caller
  participant Sched as CoordinationScheduler
  participant Plan as "BootPlan (onPlan, sessionGroup, bootLane)"
  participant CmdLoad as "LoadSession (bootLane re-entrant)"
  participant Ovl as "OverlayPlanSteps.show(TermsRoute)"
  participant Logout as "Logout (cancelAndAwait sessionGroup)"

  Caller->>Sched: add(BootRequestedEvent)
  Sched->>Plan: acquire bootLane and start run
  Plan->>CmdLoad: await internal dispatch(LoadSession) using ancestorRunIds
  CmdLoad-->>Plan: complete synchronously/async without lane self-deadlock
  Plan->>Plan: check CancelToken and evaluate branch(currentState)
  Plan->>Ovl: push TermsOverlayRoute and subscribe onCancel
  Caller->>Sched: add(LogoutEvent)
  Sched->>Plan: cancel sessionGroup (planToken cancelled)
  Plan->>Ovl: invoke onCancel synchronously -> navigator.pop(TermsRoute)
  Ovl-->>Plan: resolve effect cancelled
  Plan-->>Sched: skip tail LoadHome -> settle BootPlan with PlanOutcome.cancelled
  Sched->>Logout: barriers clear -> execute Logout safely after cleanup
```

## Verification

- <a id="v-t-sm-ord-001"></a>**V-T-SM-ORD-001** `[test]` Shared `CommandLane` mutual exclusion and sync fast path
  - **Covers:** `R-US-SM-ORD-001`, `R-UC-SM-ORD-001`
  - **Artifact:** `packages/dangular_state_machine/test/unit/coordination_test.dart`
  - **Assertion:** Dispatching interleaved events across distinct command types sharing an `CommandLane` preserves strict FIFO non-overlapping execution, while uncontended `CommandPolicy.inline` runs (both `DispatchPolicy.none()` and idle lane) emit state synchronously inside `add()` before returning.
  - **Evidence:** present
- <a id="v-t-sm-ord-002"></a>**V-T-SM-ORD-002** `[test]` `DispatchPolicy` algebra, `after*` snapshot barriers, and `dropWhile*`
  - **Covers:** `R-US-SM-ORD-001`, `R-UC-SM-ORD-002`
  - **Artifact:** `packages/dangular_state_machine/test/unit/coordination_test.dart`
  - **Assertion:** `DispatchPolicy` obeys monoid identity, associativity, and idempotence under `+`/`merge`; merging distinct non-null lanes throws `ArgumentError`; `afterLanes` and `afterGroups` start immediately when idle, wait only for admission-snapshotted runs without starving on subsequent arrivals, and `dropWhileLanes`/`dropWhileGroups` drop busy admissions and settle `CompletableEvent`.
  - **Evidence:** present
- <a id="v-t-sm-ord-003"></a>**V-T-SM-ORD-003** `[test]` `cancelAndAwaitGroups` cleanup ordering and wait-queue cancellation
  - **Covers:** `R-US-SM-ORD-002`, `R-UC-SM-ORD-003`
  - **Artifact:** `packages/dangular_state_machine/test/unit/coordination_test.dart`
  - **Assertion:** `cancelAndAwaitGroups` cancels active, queued, and debounced target work (excluding self when also subscribed), rotates group tokens, and delays replacement `before`/`execute` until async `after` cleanup completes; cancelling waiting jobs in `WaitingBarriers` or `QueuedInLane` via `dispose()`, `parentCancelToken`, `cancelGroup()`, `cancelsGroups`, or `restartable` skips execution and settles `CompletableEvent`.
  - **Evidence:** present
- <a id="v-t-sm-ord-004"></a>**V-T-SM-ORD-004** `[test]` Static `init()` validation and external `CoordinationTemporalObserver` monitoring
  - **Covers:** `R-US-SM-ORD-002`, `R-US-SM-ORD-003`, `R-UC-SM-ORD-004`
  - **Artifact:** `packages/dangular_state_machine/test/unit/coordination_test.dart`, `packages/dangular_state_machine/test/temporal/coordination_temporal_test.dart`
  - **Assertion:** `init()` throws `StateError` for self-lane `afterLanes` and cyclic `afterLanes` graphs; distinct `CommandLane('x')` instances remain isolated; core machine runs register zero `TemporalRegistry` entries; and `CoordinationTemporalObserver` from `testing.dart` catches injected lane overlap and barrier defects inside `TemporalTestZone`.
  - **Evidence:** present
- <a id="v-t-sm-ord-005"></a>**V-T-SM-ORD-005** `[test]` `CommandPlan` monoid, Selective `when`, `recover`/`ensure`, `TemporalViolation` isolation, and re-entrancy laws
  - **Covers:** `R-US-SM-ORD-004`, `R-UC-SM-ORD-005`
  - **Artifact:** `packages/dangular_state_machine/test/unit/command_plan_test.dart`, `packages/dangular_state_machine/test/temporal/coordination_temporal_test.dart`
  - **Assertion:** `CommandPlan` satisfies identity (`empty`), associativity (`then`/`sequence`), Left-Zero short-circuiting, and cancellation distribution laws; `recover` intercepts only `PlanOutcome.failed` without catching `TemporalViolation` or running after `cancelled`/`dropped`; `ensure` completes uninterruptible cleanup before `onDispose()` and `cancelAndAwaitGroups` replacements without absorbing `TemporalViolation`; `CommandPlan.when` exposes both `thenPlan` and `elsePlan` subtrees statically while evaluating only the chosen branch; `guard == false`, child errors, `PlanDropBehavior.abort`, and mid-flight cancellation skip all tail steps; `PlanDropBehavior.continuePlan` advances safely; nested child `dispatch` sharing the parent `CommandLane` runs without deadlock or `dropWhileLanes` self-drop; and `buildCoordinationTemporalSpec` verifies plan tail safety, absorbing cancellation, and ensure-before-replacement under PBT.
  - **Evidence:** present
- <a id="v-t-sm-ord-006"></a>**V-T-SM-ORD-006** `[test]` `OverlayPlanSteps` sequential bridging, capability lookup, and cancellation cleanup
  - **Covers:** `R-US-SM-ORD-004`, `R-UC-SM-ORD-006`
  - **Artifact:** `packages/dangular_overlay/test/unit/overlay_plan_steps_test.dart`
  - **Assertion:** `OverlayPlanSteps.show` and `OverlayPlanSteps.schedule` push or enqueue typed `OverlayRoute<R>` instances inside `CommandPlan` (with explicit `navigator` or `capability<OverlayNavigator>()`), forward dismissal values `R?` to downstream `branch` builders, invoke `OverlayScheduler.cancel(entry)` synchronously inside `onCancel` to remove pending queued entries cleanly before promotion (avoiding 1-frame flicker), and fall back to popping the active overlay via `navigator` only when `cancel` returns `false`, leaving tail steps unexecuted on `CancelGroup` or `dispose()`.
  - **Evidence:** present
- <a id="v-l-sm-ord-001"></a>**V-L-SM-ORD-001** `[lint]` Package boundaries and static analysis compliance
  - **Covers:** `R-US-SM-ORD-001`, `R-US-SM-ORD-003`, `R-US-SM-ORD-004`
  - **Artifact:** `agents/scripts/check_boundaries.dart`, `packages/dangular_state_machine/lib/dangular_state_machine.dart`, `packages/dangular_state_machine/lib/contract.dart`
  - **Assertion:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze` report zero errors, core runtime barrels import zero `temporal_prop*` packages, `temporal.dart` imports only `temporal_prop_core/contract.dart` with explicit `show`, `testing.dart` avoids `temporal_prop`, and core packages exclude Flutter, `dangular_overlay`, `fp_di`, or `rxdart`.
  - **Evidence:** present
- <a id="v-t-sm-ord-007"></a>**V-T-SM-ORD-007** `[test]` Fixed-lane `LaneQueueBehavior`, per-event `eventCancelToken`, and `lane_queue_non_preemption`
  - **Covers:** `R-US-SM-ORD-001`, `R-US-SM-ORD-002`, `R-US-SM-ORD-003`
  - **Artifact:** `packages/dangular_state_machine/test/unit/lane_queue_and_event_token_test.dart`, `packages/dangular_state_machine/test/temporal/coordination_temporal_test.dart`, `verification/test/coordination_scheduler_model_test.dart`, `verification/lean/Verification/StateMachine/Coordination.lean`
  - **Assertion:** `LaneQueueBehavior.dropIfBusy` drops same-slot lane arrivals without blocking other slots; `LaneQueueBehavior.replaceQueued` evicts only non-`ensure` queued same-slot waiters without cancelling active holders; `eventCancelToken` cancels across pre-admission, debounce, barriers, lane queuing, and execution while bypassing `CommandPlan.ensure`; throwing hooks isolate via error reporting; and `lane_queue_non_preemption` detects synthetic holder, started-run, and `ensure` evictions.
  - **Evidence:** present

## Trade-offs & Future Alignment

- **Single Lane per Command vs Nested Plan Lanes**: Limiting each plain command to one `CommandLane?` eliminates direct multi-lock deadlocks. When a lane-bound `CommandPlan` dispatches child commands onto a **different** lane (either statically or dynamically via `branch`/`awaitEffect.next`), nested locking (`planLane -> childLane`) arises; callers crossing distinct lanes MUST either keep the enclosing `onPlan` lane-free (`lane: null`) or enforce a strict global lane order (covered by `init()` cycle detection for static declarations). Dynamic barrier crossings also stay caller-owned: a plan holding lane `L` MUST NOT dispatch a lane-free child with `afterLanes: {L}` while external waiters queue on `L`.
- **Admission Snapshot vs Continuous Quiescence**: Snapshotting active handles at admission means `afterLanes` guarantees ordering relative to already-running or queued work rather than requiring an empty stream pause under continuous bursts. Callers needing strict busy-rejection combine `afterLanes` with `dropWhileLanes` or debounce policies.
- **Selective-First Split (`CommandPlan.when` vs Dynamic `branch`)**: `CommandPlan.when` keeps non-payload state branches statically visible inside the AST for inspection and verification coverage, reserving dynamic `branch` and `awaitEffect.next` closures strictly for flows that bind runtime values (such as dismissed `OverlayRoute<R>` results) into downstream event payloads.
- **Alignment with `dangular_overlay`**: `OverlayScheduler` in `dangular_overlay` coordinates single-active modal transitions using an equivalent priority-and-lane concept. `OverlayPlanSteps` bridges overlays into `CommandPlan` through `CommandPlan.awaitEffect` while keeping `dangular_state_machine` completely decoupled from Flutter.
