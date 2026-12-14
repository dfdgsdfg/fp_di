---
type: spec
title: "State Machine Temporal Verification — Spec"
description: "Design of first-class temporal_prop integration in dangular_state_machine: spec-bound CommandStateMachine and dangular_view_model CommandViewModel, ExternalChannelMixin auto-recording, verification.dart dual-track ModelChecker and Stateful PBT engine, and Flutter scope unification."
tags: [state-machine, view-model, temporal, verification, pbt, model-checker]
---

# State Machine Temporal Verification — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

First-class `temporal_prop` integration promotes temporal specifications and exploration into `dangular_state_machine` while keeping release AOT builds zero-cost. `CommandStateMachine<S, E>`, `CommandViewModel<S, N, E>`, and `ExternalChannelMixin<EE, EN, S, E>` bind a `TemporalSpec` directly, record all 6+2 channels strictly inside `assert(...)`, and expose a pure-Dart `lib/verification.dart` sub-library for dual-track `ModelChecker` exploration, counterexample replay, refinement conformance, and command-aware Stateful PBT.

This design fulfills [the state machine temporal verification requirements](requirements.md), records durable choices in [the decision log](log.md), and builds on [the state machine core spec](../core/spec.md), [the view model spec](../view_model/spec.md), and [the spec-to-model bridge spec](../../temporal/bridge/spec.md).

## Context & Boundaries

C4 component view within a **Dart or Flutter application isolate**. Pure-Dart `dangular_state_machine` depends only on `fp_signal` and `temporal_prop`, separating runtime barrels (`dangular_state_machine.dart`, `view_model.dart`) from the verification engine (`verification.dart`).

```mermaid
flowchart LR
  fpsig["fp_signal (Pure Dart)"]
  fptmp["temporal_prop (Pure Dart)"]
  fptmpf["temporal_prop_flutter (Flutter)"]
  subgraph smPkg["dangular_state_machine (Pure Dart)"]
    smRuntime["Runtime Engine: CommandStateMachine, CommandViewModel, ExternalChannelMixin"]
    smVerify["lib/verification.dart: StateMachineVerifier, Probes, Track A and B Runners"]
    smVerify --> smRuntime
  end
  vmFlutter["dangular_view_model (Flutter)"]
  rtrFlutter["dangular_router (Flutter)"]
  bindFlutter["dangular (Flutter Umbrella)"]
  testHarness["Dart VM Tests and CI Exploration"]

  smRuntime --> fpsig
    smRuntime -->|assert-only oracle| fptmp
  smVerify --> fptmp
  vmFlutter --> smRuntime
  rtrFlutter --> smRuntime
  bindFlutter --> vmFlutter
  bindFlutter --> rtrFlutter
  bindFlutter --> fptmpf
  testHarness --> smVerify
```

### Dependency Boundary Transition

This spec reflects the implemented architecture:
- `packages/dangular_state_machine/pubspec.yaml` declares runtime dependencies solely on `fp_signal` and `temporal_prop` (zero Flutter, `fp_di`, or `provider` dependencies).
- Pure-Dart `dangular_temporal` retired once `CommandStateMachine`, `dangular_view_model`'s `CommandViewModel`, and `ExternalChannelMixin` internalized its observer and external-channel bridges.
- `dangular` depends on `dangular_state_machine`, `dangular_view_model`, `dangular_router`, `dangular_overlay`, `dangular_fp_di`, `fp_path`, `fp_signal`, `fp_listenable`, `fp_di`, `fp_di_flutter`, `temporal_prop`, `temporal_prop_flutter`, and `flutter`.
- `agents/scripts/check_boundaries.dart`, [state machine core spec](../core/spec.md), [enterprise stack architecture](../../dangular/architecture/spec.md), and [temporal_prop binding spec](../../dangular/temporal_binding/spec.md) enforce this contract.

## Constraints & Solution Strategy

1. **Single Concrete Engine Preservation & ISP Facets**:
   - Follow the workspace naming contract in [the enterprise stack architecture](../../dangular/architecture/spec.md#abstract-type-naming--contract-composition): use `TemporalSpecifiable<S, N, E, ExtE, ExtN>` (`-able` capability facet) and noun value types (`EventProbe`, `TemporalModelBinding`, `StateMachineVerifier`).
   - Do **NOT** fork `CommandStateMachine` or `CommandViewModel` into separate temporal subclasses and do **NOT** add `<ExtE, ExtN>` type parameters to `CommandStateMachine<S, E>` or `CommandViewModel<S, N, E>`.
2. **Zero Release-AOT Overhead**:
   - All `TemporalRegistry` lookups, `buildTemporalSpec()` invocations, `TemporalMonitor` allocations, and channel recordings execute strictly inside Dart `assert(...)` blocks.
   - Runtime barrels (`dangular_state_machine.dart`, `contract.dart`, `view_model.dart`, `view_model_contract.dart`) **MUST NOT** export `StateMachineVerifier`, `ModelChecker`, or `TemporalGenerator`; verification drivers live exclusively in `lib/verification.dart` so production apps import only lightweight spec declarations and `assert`-stripped recording hooks.
3. **Safe Lazy Spec Attachment**:
   - `CommandStateMachine` constructor bodies run before subclass fields initialize, so invoking a virtual `buildTemporalSpec()` from `super(...)` would observe uninitialized `late` or `final` fields.
   - Therefore, virtual `buildTemporalSpec()` attaches lazily on `init()` (prior to invoking `onInit()`) or on explicit `attachTemporalMonitor()`, recording the initial state snapshot at attachment time.
   - An optional constructor parameter `TemporalSpec<S, dynamic, E, dynamic, dynamic> Function()? temporalSpec` (for static or closed-over specs that do not touch `this`) **MAY** attach during construction so `onCreate` captures pre-`init()` activity immediately.
4. **Full 5-Type Reification Without Generic Bloat**:
   - `CommandStateMachine<S, E>` exposes `TemporalSpec<S, dynamic, E, dynamic, dynamic>? buildTemporalSpec() => null;`.
   - `CommandViewModel<S, N, E>` (in `dangular_view_model`) covariantly refines the return type to `TemporalSpec<S, N, E, dynamic, dynamic>?`.
   - Concrete machines that mix in `ExternalChannelMixin<EE, EN, S, E>` covariantly return `TemporalSpec<S, N, E, EE, EN>`.
   - Attachment invokes `resolvedSpec.createMonitor(...)` on the runtime spec object, preserving concrete `<S, N, E, ExtE, ExtN>` generics inside the stored `TemporalMonitor`, while `ExternalChannelMixin<EE, EN, S, E>` records directly through `TemporalRegistry.record<S, dynamic, E, EE, EN>`.
5. **Dual-Track State-Space Exploration**:
   - Track A (`DirectFiniteModelConfig`) provides zero-model exhaustive BFS/Tarjan-SCC exploration for pure synchronous finite state machines using finite event probes.
   - Track B (`TemporalModelBinding`) provides exhaustive exploration, counterexample replay, and step-by-step refinement conformance for async/IO-backed machines paired with an abstract `TemporalModel<M>`.

## Building Blocks

### 1. First-Class Spec Contracts & Engine Integration (`packages/dangular_state_machine/lib/` & `packages/dangular_view_model/`)

| File | Symbol | Responsibility |
|---|---|---|
| `packages/dangular_state_machine/lib/contract.dart` | `TemporalSpecifiable<S, N, E, ExtE, ExtN>` | Pure ISP facet exposing `bool get hasOwnTemporalMonitor`, `void attachTemporalMonitor()`, and `TemporalSpec<S, N, E, ExtE, ExtN>? buildTemporalSpec()` |
| `packages/dangular_state_machine/lib/src/machine/command_state_machine.dart` | `CommandStateMachine<S, E>` | Implements `TemporalSpecifiable<S, dynamic, E, dynamic, dynamic>`; accepts optional constructor `temporalSpec`, `temporalMonitorName`, `onTemporalViolation`; adds `@protected buildTemporalSpec()`, `@protected onTemporalViolation(TemporalViolation, StackTrace)`, `@protected currentTemporalStatus`, `recordTemporalTransition`, `recordTemporalNotification`, `attachTemporalMonitor()`, and `hasOwnTemporalMonitor` |
| `packages/dangular_view_model/lib/src/view_model/command_view_model.dart` | `CommandViewModel<S, N, E>` | Covariantly refines `buildTemporalSpec()` to `TemporalSpec<S, N, E, dynamic, dynamic>?`; overrides `currentTemporalStatus`; forwards `emitTransition` and `emitNotification` via `recordTemporalTransition` / `recordTemporalNotification` inside `assert(...)`; isolates `TemporalViolation` in `_notifyView` |
| `packages/dangular_state_machine/lib/src/mixins/external_channel_mixin.dart` | `ExternalChannelMixin<EE, EN, S, E>` | Template Method split: concrete `onExternalEvent(EE event)` guards `_inactive`, records `onExternalEvent` inside `assert(...)`, and delegates to `@protected void handleExternalEvent(EE event)`; `emitExternalNotification(EN notification)` records `onExternalNotification` inside `assert(...)` |

- **Channel Recording Order & Ownership**:
  - `attachTemporalMonitor()` is idempotent inside `assert(...)`: if no monitor is registered yet and `buildTemporalSpec()` returns non-null, it attaches via `resolvedSpec.createMonitor` with `initialState: state.valueOrNull` and marks `_ownsTemporalMonitor = true`.
  - `add` / `addCompletable` record `onEvent(scheduled)` on the machine monitor inside `assert(...)` when `scheduled is E`.
  - `_emit(next)` records `onStateChange(next)` inside `assert(...)`.
  - `CommandViewModel.emitTransition(status)` calls `recordTemporalTransition` and `emitNotification(n)` calls `recordTemporalNotification` inside `assert(...)` (forwarding both to the active monitor and any registered verification channel tap).
  - `dispose()` records `onDispose()` inside `assert(...)` and calls `TemporalRegistry.detach(this)` in a `finally` block before clearing internal monitor ownership.
- **`TemporalViolation` Isolation**:
  - `_reportError`, `_reportCommandError`, and `_notifyView` inspect `error is TemporalViolation` inside `assert(...)`:
    - A `TemporalViolation` **MUST NEVER** call `monitor.onFailure(error)` and **MUST NEVER** be swallowed silently.
    - When an active `TemporalTestZone` captures violations (`throwOnViolation == false`), the zone records the violation cleanly.
    - Otherwise, it invokes `onTemporalViolation(error, stackTrace)` when overridden or forwards to `Zone.current.handleUncaughtError(error, stackTrace)`.
  - Non-violation domain errors continue calling `monitor.onFailure(error)` inside `assert(...)`.

### 2. Pure-Dart Verification Sub-Library (`lib/verification.dart` & `lib/src/verification/`)

`package:dangular_state_machine/verification.dart` exports the exploration drivers built directly over `temporal_prop/temporal_prop.dart`:

- **`EventProbe<VM, E>` & `ExternalEventProbe<VM, ExtE>`**:
  - `EventProbe.finite({required String name, required List<E> values, bool Function(VM vm)? guard, int weight = 1, bool useCompletable = true})` — finite deterministic sample list usable by both Track A (`ModelChecker`) and Track B / PBT.
  - `EventProbe.generated({required String name, required E Function(VM vm, PbtContext ctx) build, bool Function(VM vm)? guard, int weight = 1, bool useCompletable = true})` — randomized event builder for Stateful PBT.
  - `ExternalEventProbe<VM, ExtE>` — `.finite(...)` and `.generated(...)` probes targeting `ExternalEventSink<ExtE>.onExternalEvent`.
- **Track A — `DirectFiniteModelConfig<SM, S, N, E, ExtE, ExtN>` & `DirectMachineSnapshot<S>`**:
  - Accepts `SM Function() create`, `List<EventProbe<SM, E>> probes`, optional `TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec`, optional `List<ExternalEventProbe<SM, ExtE>> externalProbes`, optional `S Function(S)? canonicalizeState`, and `ModelChecker checker`.
  - Explores reachable concrete states by initializing a fresh isolated machine per candidate path prefix (or resetting via `create()` + `init()`), asserting synchronous command settlement (zero pending `Future` results), executing each enabled finite probe value, capturing `DirectMachineSnapshot<S>` via `sm.currentTemporalStatus` and an internal `attachMachineChannelTap` channel tap (without depending on `ViewModel`), building a `TemporalModel<DirectMachineSnapshot<S>>`, and lifting the resolved spec (`specOverride ?? config.spec ?? vm.buildTemporalSpec()`) via `TemporalSpecBridge.lift`.
  - Throws `StateError` with actionable diagnostics when no spec is provided, a probed step yields an unsettled `Future`, or non-finite state blowup exceeds `checker.maxStates`.
- **Track B — `TemporalModelBinding<VM, S, N, E, ExtE, ExtN, M>`**:
  - Pairs `TemporalModel<M> model`, `M Function(VM vm) abstractOf`, `SnapshotProjector<M, S, N, E, ExtE, ExtN> project`, and `Map<String, PbtAction<VM>> actions` (optionally constructed from `EventProbe` / `ExternalEventProbe` + `AsyncFuzzController` completion bindings).
  - Bridges directly to `TemporalSpecBridge.lift`, `TemporalRefinement<VM, M>`, `replayModelCounterexample`, and `TemporalRefinement.toGenerator(useBfsPrefixes: true)`.
- **PBT Configuration — `StateMachinePbtConfig`**:
  - Configures `runs`, `maxSteps`, `seed`, `AsyncInterleavingMode interleaving`, `double asyncErrorProbability`, `bool policyStressBurst` (back-to-back dispatches stressing `restartable` / `droppable` / `sequential` / `debounce*` commands), `bool includeMidFlightDispose`, `bool useBfsPrefixes`, `List<String> requireTriggered`, `bool drainBeforeCheck`, and `bool checkQuiescence`.
- **Unified Driver — `StateMachineVerifier<VM, S, N, E, ExtE, ExtN, M>` & `VerificationReport<M>`**:
  - Constructors `.direct`, `.withModel`, and `.pbtOnly` accept an optional `spec:` factory (`TemporalSpec<S, N, E, ExtE, ExtN> Function()?`) overriding `config.spec` and `vm.buildTemporalSpec()` (`verifier.spec ?? config.spec ?? vm.buildTemporalSpec()`).
  - `ModelCheckResult<M> checkModel()` — runs Track A or Track B `ModelChecker` with the resolved `TemporalSpec` lifted onto the model.
  - `Future<CounterexampleReplayResult<M>> replayCounterexample(ModelCheckResult<M> result, {int lassoUnrolls = 2})` — replays failing Track B counterexamples against concrete `VM` instances inside `TemporalTestZone`.
  - `Future<RefinementCheckResult<M>> checkRefinement()` — runs `runRefinementCheck` with DDMin shrinking for Track B bindings.
  - `Future<PropertyCheckResult> checkProperties()` — synthesizes `TemporalGenerator<VM>` from probes and `StateMachinePbtConfig`, attaches the resolved `TemporalSpec` oracle before `vm.init()`, and runs `runTemporalGenerator`.
  - `Future<VerificationReport<M>> verifyAll()` — executes the four-stage verification pipeline (`checkModel` -> `replayCounterexample` on failure -> `checkRefinement` -> `checkProperties`) and returns an aggregated report carrying `ModelCheckResult`, optional `CounterexampleReplayResult`, optional `RefinementCheckResult`, `PropertyCheckResult`, `PbtActionStats`, and vacuity summaries.

### 3. Flutter Bridge Unification (`packages/dangular/`)

- `TemporalViewModelScope<VM extends ViewModel<S, N, E>, S, N, E, ExtE, ExtN>` makes `spec` optional (`TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec`).
- On mount inside `assert(...)`:
  - If `vm is TemporalSpecifiable` with a non-null `buildTemporalSpec()` (or `hasOwnTemporalMonitor == true`), `TemporalViewModelScope` calls `vm.attachTemporalMonitor()` before `init()` without creating a competing observer.
  - Otherwise, it requires `spec != null` and attaches an external `TemporalViewModelObserver`.
- On `.value` unmount, `TemporalViewModelScope.value` detaches the monitor only when `vm.hasOwnTemporalMonitor` is `false`, preserving VM-owned monitors for caller-owned ViewModels.

## Runtime Behavior

### Unified Four-Stage Verification Pipeline

```mermaid
sequenceDiagram
  participant Test as Dart VM Test
  participant Verifier as StateMachineVerifier
  participant Bridge as TemporalSpecBridge
  participant MC as ModelChecker
  participant Ref as TemporalRefinement
  participant VM as Spec-Bound VM
  participant Mon as TemporalMonitor

  Test->>Verifier: verifyAll()
  Verifier->>Bridge: lift(model, vm.buildTemporalSpec())
  Bridge-->>Verifier: Lifted TemporalModel
  Verifier->>MC: verify(liftedModel)
  MC-->>Verifier: ModelCheckResult
  opt ModelCheckResult failed on Track B
    Verifier->>Ref: replayModelCounterexample(result)
    Ref->>VM: execute counterexample actions
    VM->>Mon: assert-record channels
    Ref-->>Verifier: CounterexampleReplayResult
  end
  opt Track B TemporalModelBinding present
    Verifier->>Ref: runRefinementCheck()
    Ref->>VM: step conformance + DDMin shrink
    Ref-->>Verifier: RefinementCheckResult
  end
  Verifier->>VM: runTemporalGenerator(synthesized PbtActions + BFS prefixes)
  loop Each trial step & async fuzz interleaving
    VM->>Mon: auto-record 6+2 channels
    Mon-->>Verifier: TemporalViolation if spec violated
  end
  Verifier-->>Test: VerificationReport
```

### First-Class Spec Lifecycle and Channel Recording

```mermaid
sequenceDiagram
  participant Caller
  participant VM as CommandViewModel + ExternalChannelMixin
  participant Reg as TemporalRegistry
  participant Mon as TemporalMonitor

  Caller->>VM: construct() [pure, no virtual spec read]
  Caller->>VM: init()
  opt assert enabled and spec non-null
    VM->>VM: buildTemporalSpec()
    VM->>Reg: attachSpec(resolvedSpec.createMonitor)
    Reg->>Mon: onCreate(initialState)
  end
  Caller->>VM: add(event)
  VM->>Mon: onEvent(event) [assert]
  VM->>Mon: onStateChange(next) / onTransitionStatus / onNotification [assert]
  Caller->>VM: onExternalEvent(extE)
  VM->>Mon: onExternalEvent(extE) [assert]
  VM->>VM: handleExternalEvent(extE)
  VM->>Mon: onExternalNotification(extN) [assert]
  alt TemporalViolation occurs
    VM-->>Caller: capture in TemporalTestZone or onTemporalViolation / Zone error
  else Domain error occurs
    VM->>Mon: onFailure(error) [assert]
  end
  Caller->>VM: dispose()
  VM->>Mon: onDispose() and detach [assert]
```

## Trade-offs & Risks

### Approach: First-class `temporal_prop` dependency in `dangular_state_machine` with isolated `verification.dart`

**Pros**
- Eliminates duplicate `dangular_temporal` observer wiring and five-generic external-channel helpers.
- Makes `TemporalSpec`, `ModelChecker`, `TemporalRefinement`, and Stateful PBT first-class capabilities of every state machine and ViewModel.
- Keeps production runtime bundles lightweight and zero-cost by isolating `ModelChecker` / `TemporalGenerator` orchestration inside `lib/verification.dart` and gating runtime oracle recording inside `assert(...)`.

**Cons**
- Adds `temporal_prop` to `dangular_state_machine` runtime dependencies (pure Dart only).
- Requires updating `ExternalChannelMixin` subclasses to implement `handleExternalEvent` instead of overriding `onExternalEvent` directly.

**Considered alternatives**
- Keeping `temporal_prop` strictly in optional `dangular_temporal` — rejected: prevents first-class `TemporalSpec` inheritance on `CommandStateMachine`/`CommandViewModel`, requires manual external-channel helpers, and forces every test suite to manually assemble `TemporalSpecBridge`, `TemporalRefinement`, and `TemporalGenerator`.

### Scope Boundary of Track A Direct Finite Lift

- Track A (`DirectFiniteModelConfig`) guarantees exact BFS exploration only for pure synchronous deterministic finite machines whose commands settle without async `Future` gaps or external side effects.
- Async/IO machines with `EventPolicy` concurrency, network futures, or unbounded domains **MUST** use Track B (`TemporalModelBinding`) so state spaces stay tractable and `AsyncFuzzController` interleavings remain controllable.

## Trace Preservation and Quotient Bounds

See [Workspace Algebraic Architecture](../../algebra/spec.md#5-track-a--track-b-trace-preservation--quotient-soundness-verificationdart--temporal_prop) and [Spec-to-Model Bridge](../../temporal/bridge/spec.md#soundness-and-semantic-bounds).

- **Single-edge snapshot collapse (Track A):** `DirectFiniteModelConfig` collapses the multi-step sequence of snapshots produced during one synchronous command (`event -> transition(busy) -> stateChange -> notification -> transition(idle)`) into a single `_DirectEdge` carrying only the settled `DirectMachineSnapshot`, the last captured `notification`/`failure`, and one `TemporalStepKind` selected by precedence. Consequently, Track A **MUST NOT** be used to verify specs asserting intra-command intermediate `busy` states, exact step counts (`previously` across sub-steps), or multiple notifications per event.
- **Hidden-state quotient restriction:** `DirectMachineSnapshot` keys BFS states strictly by `(state, hasState, status, disposed)`. Machines whose transitions depend on `ShadowStateMixin` or private mutable fields outside `state` break bisimulation under Track A and **MUST** use Track B (`TemporalModelBinding` with explicit `abstractOf`) for exhaustive checking.

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-sm-tmp-001"></a>V-T-SM-TMP-001 — `[test]` Spec-bound lifecycle, lazy attachment, 5-type reification, and 6+2 channel recording

- **Layer:** unit (Dart VM)
- **Target:** `TemporalSpecifiable`, `CommandStateMachine`, `CommandViewModel`, `ExternalChannelMixin`
- **Files:** `packages/dangular_state_machine/test/temporal_spec_binding_test.dart`
- **Fakes / Fixtures:** spec-bound `CommandStateMachine`, `CommandViewModel` with `ExternalChannelMixin`, `TemporalTestZone`
- **Pass:** `buildTemporalSpec()` runs on `init()` / `attachTemporalMonitor()` after subclass fields initialize; all 6+2 channels (including `ExtE` and `ExtN`) record with preserved concrete types; `dispose()` records `onDispose` and detaches; release/null-spec paths allocate zero monitors.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-002"></a>V-T-SM-TMP-002 — `[test]` `TemporalViolation` isolation and error routing

- **Layer:** unit (Dart VM)
- **Target:** `CommandStateMachine` and `CommandViewModel` error boundaries
- **Files:** `packages/dangular_state_machine/test/temporal_violation_isolation_test.dart`
- **Fakes / Fixtures:** violating `TemporalSpec` machines emitting both domain errors and temporal violations
- **Pass:** domain errors record via `onFailure`; `TemporalViolation` never recurses into `onFailure` and surfaces cleanly in `TemporalTestZone.capture`, `onTemporalViolation`, or `Zone.current.handleUncaughtError`.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-003"></a>V-T-SM-TMP-003 — `[test]` Track A direct finite `ModelChecker` exploration

- **Layer:** unit (Dart VM)
- **Target:** `StateMachineVerifier`, `DirectFiniteModelConfig`, `EventProbe.finite`
- **Files:** `packages/dangular_state_machine/test/temporal_direct_model_check_test.dart`
- **Fakes / Fixtures:** pure synchronous finite `CommandStateMachine` / `CommandViewModel` (passing and invariant/liveness-violating) and an async machine triggering Track B rejection
- **Pass:** conforming finite machines pass exhaustive BFS/Tarjan-SCC exploration; defective machines emit minimal counterexamples naming the violated `TemporalSpec` property; async probes fail fast with Track B diagnostics.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-004"></a>V-T-SM-TMP-004 — `[test]` Track B `TemporalModelBinding`, counterexample replay, and refinement conformance

- **Layer:** integration (Dart VM)
- **Target:** `StateMachineVerifier`, `TemporalModelBinding`, `TemporalSpecBridge`, `TemporalRefinement`
- **Files:** `packages/dangular_state_machine/test/temporal_refinement_verifier_test.dart`
- **Fakes / Fixtures:** async `CommandViewModel` with `AsyncFuzzController`, abstract `TemporalModel<M>`, and conforming/defective bindings
- **Pass:** `checkModel()` lifts `TemporalSpec` onto `TemporalModel<M>`, `replayCounterexample()` confirms or reports divergence on failing models, and `checkRefinement()` catches illegal transitions with DDMin-shrunk sequences.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-005"></a>V-T-SM-TMP-005 — `[test]` Command-aware Stateful PBT, policy stress, BFS prefixes, and vacuity diagnostics

- **Layer:** integration (Dart VM)
- **Target:** `StateMachineVerifier.checkProperties`, `StateMachineVerifier.verifyAll`, `StateMachinePbtConfig`
- **Files:** `packages/dangular_state_machine/test/temporal_pbt_verifier_test.dart`
- **Fakes / Fixtures:** async `CommandViewModel` with `restartable`/`sequential` commands, `ExternalChannelMixin`, `AsyncFuzzController`, and seeded `TemporalModelBinding`
- **Pass:** synthesized probes uncover injected concurrency/cancellation violations and shrink traces with DDMin; `requireTriggered` rejects vacuous runs; `PbtActionStats` accurately tracks attempts, guard blocks, and executions; `verifyAll()` populates all report stages.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-006"></a>V-T-SM-TMP-006 — `[test]` `TemporalViewModelScope` unification with spec-bound `ViewModel`

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalViewModelScope`, `TemporalViewModelScope.value`
- **Files:** `packages/dangular/test/temporal_view_model_scope_test.dart`
- **Fakes / Fixtures:** spec-bound `CommandViewModel`, `TemporalTestZone`, `testWidgets`
- **Pass:** `TemporalViewModelScope` accepts omitted `spec:` for spec-bound VMs, shares one `TemporalMonitor` across widget render phases and VM channels, and `.value` unmount preserves VM-owned monitors.
- **Evidence:** present.

#### <a id="v-l-sm-tmp-001"></a>V-L-SM-TMP-001 — `[lint]` Pure-Dart `fp_signal` + `temporal_prop` dependency boundary and barrel isolation

- **Layer:** static-analysis
- **Target:** `packages/dangular_state_machine/`
- **Files:** `agents/scripts/check_boundaries.dart`, `packages/dangular_state_machine/pubspec.yaml`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart`, `dart analyze`, and `dart run agents/scripts/test_core.dart` exit 0 with only `fp_signal` and `temporal_prop` in `dangular_state_machine` dependencies and no `verification.dart` exports leaked through runtime barrels.
- **Evidence:** present.
