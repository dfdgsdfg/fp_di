---
type: spec
title: "State Machine Temporal Verification — Spec"
description: "Design of three-barrel temporal_prop_core integration across dangular_state_machine and dangular_view_model: zero-temporal core barrels, contract-only temporal.dart with Signal/Listenable lifting, isolated testing.dart observers, and verification.dart exploration."
tags: [state-machine, view-model, temporal, verification, pbt, model-checker]
---

# State Machine Temporal Verification — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular_state_machine` and `dangular_view_model` follow the workspace's symmetric three-barrel `temporal_prop_core` architecture established by [the DI temporal spec](../../di/temporal/spec.md) and [the signal temporal spec](../../signal/temporal/spec.md):

1. **Core runtime barrels (`dangular_state_machine.dart`, `contract.dart`, `dangular_view_model.dart`, `dangular_view_model/contract.dart`)**: import zero `temporal_prop*` symbols, expose pure-Dart observers (`StateMachineObserver`, `ViewModelObserver`, `ExternalChannelObserver`) and channel taps, and incur zero release-AOT temporal cost.
2. **Contract-only `temporal.dart` barrels (`package:dangular_state_machine/temporal.dart`, `package:dangular_view_model/temporal.dart`)**: import strictly `package:temporal_prop_core/contract.dart` (via explicit `show`), `package:fp_signal/temporal.dart`, and `package:fp_listenable/temporal.dart` to expose `StateMachineTemporalSpecifiable`, `StateMachineTemporalSpecs`, `ViewModelTemporalSpecifiable`, `ViewModelTemporalSpecs`, and `SignalTemporalSpec` / `StateSelector` lifting helpers.
3. **Test-only `testing.dart` & verification barrels (`testing.dart`, `verification.dart`)**: isolate `StateMachineTemporalObserver`, `ViewModelTemporalObserver`, `SignalTemporalObserver` / `ListenableTemporalObserver` bridges, `TemporalTestZone`, `DirectFiniteModelConfig`, `TemporalModelBinding`, and Stateful PBT runners cleanly from production code.

This design fulfills [the state machine temporal verification requirements](requirements.md), records durable choices in [the decision log](log.md), and builds on [the state machine core spec](../core/spec.md), [the view model spec](../view_model/spec.md), and [the spec-to-model bridge spec](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/bridge/spec.md).

## Context & Boundaries

C4 component view within a **Dart or Flutter application isolate**. Pure-Dart `dangular_state_machine` separates zero-temporal core barrels from contract-only `temporal.dart` (`temporal_prop_core/contract.dart`), external test observers in `testing.dart` (`temporal_prop_core/runtime.dart`), and verification harnesses in `verification.dart` (`temporal_prop`).

```mermaid
flowchart LR
  fpsig["fp_signal (core + temporal.dart + testing.dart)"]
  fplst["fp_listenable (core + temporal.dart + testing.dart)"]
  tpcoreContract["temporal_prop_core/contract.dart"]
  tpcoreRuntime["temporal_prop_core/runtime.dart"]
  fptmp["temporal_prop (Pure Dart Exploration)"]
  fptmpf["temporal_prop_flutter (Flutter)"]
  subgraph smPkg["dangular_state_machine (Pure Dart)"]
    smCore["Core Runtime: CommandStateMachine, ExternalChannelObserver, Channel Tap"]
    smTemp["temporal.dart: StateMachineTemporalSpecifiable, StateMachineTemporalSpecs"]
    smTest["testing.dart: StateMachineTemporalObserver"]
    smVerify["verification.dart: StateMachineVerifier, DirectFiniteModelConfig, PBT"]
    smTest --> smCore
    smTest --> smTemp
    smVerify --> smCore
    smVerify --> smTest
  end
  vmCore["dangular_view_model (core + temporal.dart + testing.dart)"]
  bindFlutter["dangular (temporal.dart + testing.dart)"]

  smTemp --> tpcoreContract
  smTemp --> fpsig
  smTest --> tpcoreRuntime
  smTest --> fpsig
  smVerify --> fptmp
  vmCore --> smPkg
  vmCore --> fplst
  bindFlutter --> vmCore
  bindFlutter --> fptmpf
```

### Dependency Boundary Transition

This spec enforces the symmetric workspace boundary:
- Core barrels (`dangular_state_machine.dart`, `dangular_state_machine/contract.dart`, `dangular_view_model.dart`, `dangular_view_model/contract.dart`, `dangular.dart`, `dangular/contract.dart`) **MUST NOT** import or export any `package:temporal_prop*` library, `temporal.dart`, `testing.dart`, or `verification.dart`.
- Contract barrels (`package:dangular_state_machine/temporal.dart`, `package:dangular_view_model/temporal.dart`, `package:dangular/temporal.dart`) **MUST** import only pure contract types (`temporal_prop_core/contract.dart` with explicit `show` plus sibling `temporal.dart` barrels) and **MUST NOT** import `runtime.dart`, `testing.dart`, or `temporal_prop`.
- `packages/dangular_state_machine/pubspec.yaml` declares runtime dependencies on `fp_cancel`, `fp_signal`, `temporal_prop_core`, and optional `temporal_prop` (used strictly inside `lib/verification.dart` and `lib/src/verification/`).
- `agents/scripts/check_boundaries.dart`, [state machine core spec](../core/spec.md), [enterprise stack architecture](../../dangular/architecture/spec.md), and [temporal_prop binding spec](../../dangular/temporal_binding/spec.md) enforce this contract.

## Constraints & Solution Strategy

1. **Zero-Temporal Core Engines & External Observer Hooks**:
   - Production `CommandStateMachine<S, E>`, `CommandViewModel<S, N, E>`, and `ExternalChannelMixin<EE, EN, S, E>` declare zero `temporalSpec` parameters, fields, or `temporal_prop*` imports.
   - Instead, core classes expose pure-Dart `StateMachineObserver`, `ViewModelObserver`, `ExternalChannelObserver`, `machineStatusTag`, and internal `attachMachineChannelTap` hooks used by `testing.dart` and `verification.dart`.
2. **Release AOT Tree-Shaking & Contract-Only `temporal.dart`**:
   - Domain classes implement `StateMachineTemporalSpecifiable<S, N, E, ExtE, ExtN>` or `ViewModelTemporalSpecifiable<S, N, E, ExtE, ExtN>` (pure `temporal_prop_core/contract.dart` getter `TemporalSpec<...>? get temporalSpec`), ignored completely by production runtime paths.
   - Unreferenced `temporalSpec` getters and `StateMachineTemporalSpecs` expressions are eliminated completely by Dart AOT compilation.
3. **Symmetric Signal & Listenable Spec Lifting**:
   - `StateMachineTemporalSpecs` (`fromSignal`, `liftSignal`, `fromSignalHost`, `fromSelector`, plus `StateMachineSignalSpecLift`) lifts `fp_signal` 1-channel contracts onto 2-channel SM or 5-channel host contracts.
   - `ViewModelTemporalSpecs` adds `fromTransitionSignal` alongside `fromSignal` and `fromSelector` for 3-channel `ViewModelTemporalSpec<S, N, E>` contracts.
4. **Full 5-Type Reification & `TemporalViolation` Isolation in `testing.dart`**:
   - `StateMachineTemporalObserver.attachHost` / `ViewModelTemporalObserver.attachHost` read `host.temporalSpec` lazily (after construction and `init()` field initialization) and invoke `spec.createMonitor` so full `<S, N, E, ExtE, ExtN>` runtime generics remain intact.
   - Observers isolate `TemporalViolation` in `_guard` so violations never escape into `CommandStateMachine._notify` or domain `onFailure`/`onError` callbacks, surfacing directly via `TemporalTestZone`, `onTemporalViolation`, or `Zone.current.handleUncaughtError`.
5. **Dual-Track State-Space Exploration**:
   - Track A (`DirectFiniteModelConfig`) provides zero-model exhaustive BFS/Tarjan-SCC exploration for pure synchronous finite state machines using finite event probes.
   - Track B (`TemporalModelBinding`) provides exhaustive exploration, counterexample replay, and step-by-step refinement conformance for async/IO-backed machines paired with an abstract `TemporalModel<M>`.

## Building Blocks

### 1. Three-Barrel Contracts, External Observers, and Bridges

| File | Symbol | Responsibility |
|---|---|---|
| `packages/dangular_state_machine/lib/src/mixins/contract.dart` | `ExternalChannelObserver` | Pure-Dart zero-temporal observer receiving `onExternalEvent` and `onExternalNotification` |
| `packages/dangular_state_machine/lib/src/machine/command_state_machine.dart` | `machineStatusTag`, `notifyMachineTransition`, `notifyMachineNotification`, `attachMachineChannelTap` | Pure-Dart channel forwarding to internal taps and `ExternalChannelObserver`s |
| `packages/dangular_state_machine/lib/temporal.dart` & `lib/src/temporal/state_machine_temporal.dart` | `StateMachineTemporalSpecifiable`, `StateMachineTemporalSpec`, `StateMachineTemporalSpecs`, `StateMachineSignalSpecLift` | Contract-only SM temporal specs (`temporal_prop_core/contract.dart` + `fp_signal/temporal.dart`) |
| `packages/dangular_state_machine/lib/testing.dart` & `lib/src/testing/state_machine_temporal_observer.dart` | `StateMachineTemporalObserver` (`attach`, `attachHost`, `attachStateSignal`, `attachSelectorSignal`) | External runtime observer wiring all 6+2 channels and `SignalTemporalObserver` bridges with `TemporalViolation` isolation |
| `packages/dangular_view_model/lib/temporal.dart` & `lib/src/temporal/view_model_temporal.dart` | `TemporalTransitionStatusMapper`, `ViewModelTemporalSpecifiable`, `ViewModelTemporalSpec`, `ViewModelTemporalSpecs` | Contract-only VM temporal specs (`fromSignal`, `fromSelector`, `fromTransitionSignal`) |
| `packages/dangular_view_model/lib/testing.dart` & `lib/src/testing/view_model_temporal_observer.dart` | `ViewModelTemporalObserver` (`attach`, `attachHost`, `attachStateListenable`, `attachTransitionListenable`, `attachSelectorListenable`) | External VM observer wiring all 6+2 channels and `ListenableTemporalObserver` bridges |

### 2. Pure-Dart Verification Sub-Library (`lib/verification.dart` & `lib/src/verification/`)

`package:dangular_state_machine/verification.dart` exports the exploration drivers built directly over `temporal_prop/temporal_prop.dart`:

- **`EventProbe<VM, E>` & `ExternalEventProbe<VM, ExtE>`**:
  - `EventProbe.finite({required String name, required List<E> values, bool Function(VM vm)? guard, int weight = 1, bool useCompletable = true})` — finite deterministic sample list usable by both Track A (`ModelChecker`) and Track B / PBT.
  - `EventProbe.generated({required String name, required E Function(VM vm, PbtContext ctx) build, bool Function(VM vm)? guard, int weight = 1, bool useCompletable = true})` — randomized event builder for Stateful PBT.
  - `ExternalEventProbe<VM, ExtE>` — `.finite(...)` and `.generated(...)` probes targeting `ExternalEventSink<ExtE>.onExternalEvent`.
- **Track A — `DirectFiniteModelConfig<SM, S, N, E, ExtE, ExtN>` & `DirectMachineSnapshot<S>`**:
  - Accepts `SM Function() create`, `List<EventProbe<SM, E>> probes`, optional `TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec`, optional `List<ExternalEventProbe<SM, ExtE>> externalProbes`, optional `S Function(S)? canonicalizeState`, and `ModelChecker checker`.
  - `toModelBinding()` explores reachable concrete states by initializing a fresh isolated machine per candidate path prefix (or resetting via `create()` + `init()`), asserting synchronous command settlement (zero pending `Future` results or timers), capturing `DirectMachineSnapshot<S>` via `parseMachineTransitionStatus(sm.machineStatusTag)` and an internal `attachMachineChannelTap` tap (without depending on `ViewModel`), and synthesizing a zero-stutter (`allowStuttering: false`) `TemporalModelBinding` whose `project` maps the recorded transition edges.
  - Throws `StateError` with actionable diagnostics when a probed step yields an unsettled `Future` or timer, no spec is provided to `checkModel()`, or non-finite state blowup exceeds `checker.maxStates`.
- **Track B — `TemporalModelBinding<VM, S, N, E, ExtE, ExtN, M>`**:
  - Pairs `TemporalModel<M> model`, `M Function(VM vm) abstractOf`, `SnapshotProjector<M, S, N, E, ExtE, ExtN> project`, and `Map<String, PbtAction<VM>> actions` (optionally constructed from `EventProbe` / `ExternalEventProbe` + `AsyncFuzzController` completion bindings).
  - Bridges directly to `TemporalSpecBridge.lift`, `TemporalRefinement<VM, M>`, `replayModelCounterexample`, and `TemporalRefinement.toGenerator(useBfsPrefixes: true)`.
- **PBT Configuration — `StateMachinePbtConfig`**:
  - Configures `runs`, `maxSteps`, `seed`, `AsyncInterleavingMode interleaving`, `double asyncErrorProbability`, `bool policyStressBurst` (back-to-back dispatches stressing `restartable` / `droppable` / `sequential` / `debounce*` commands), `bool includeMidFlightDispose`, `bool useBfsPrefixes`, `List<String> requireTriggered`, `bool drainBeforeCheck`, and `bool checkQuiescence`.
- **Unified Driver — `StateMachineVerifier<VM, S, N, E, ExtE, ExtN, M>` & `VerificationReport<M>`**:
  - Constructors `.direct`, `.withModel`, and `.pbtOnly` route model-backed runs through a unified `TemporalModelBinding` pipeline (`.direct` synthesizes a lazy 0-stutter binding via `config.toModelBinding()`) and accept an optional `spec:` factory (`TemporalSpec<S, N, E, ExtE, ExtN> Function()?`) overriding `config.spec` and `StateMachineTemporalSpecifiable.temporalSpec` (`verifier.spec ?? config.spec ?? vm.temporalSpec`).
  - `StateMachineVerifier` attaches `StateMachineTemporalObserver` externally via `testing.dart` before `vm.init()` during PBT and counterexample replay, and disposes it cleanly on VM disposal.
  - `ModelCheckResult<M> checkModel()` — runs `ModelChecker` against the resolved `TemporalModelBinding` with the resolved `TemporalSpec` lifted onto the model.
  - `Future<CounterexampleReplayResult<M>> replayCounterexample(ModelCheckResult<M> result, {int lassoUnrolls = 2})` — replays failing model counterexamples against concrete `VM` instances inside `TemporalTestZone`.
  - `Future<RefinementCheckResult<M>> checkRefinement()` — runs `runRefinementCheck` with DDMin shrinking for Track A (`allowStuttering: false`) and Track B bindings.
  - `Future<PropertyCheckResult> checkProperties()` — synthesizes `TemporalGenerator<VM>` from probes (including `useBfsPrefixes` for model bindings) and `StateMachinePbtConfig`, attaches the resolved `TemporalSpec` oracle before `vm.init()`, and runs `runTemporalGenerator`.
  - `Future<VerificationReport<M>> verifyAll()` — executes the four-stage verification pipeline (`checkModel` -> `replayCounterexample` on failure -> `checkRefinement` -> `checkProperties`) and returns an aggregated report carrying `ModelCheckResult`, optional `CounterexampleReplayResult`, optional `RefinementCheckResult`, `PropertyCheckResult`, `PbtActionStats`, and vacuity summaries.

### 3. Flutter Bridge Unification (`package:dangular/testing.dart`)

- `TemporalViewModelScope<VM extends ViewModel<S, N, E>, S, N, E, ExtE, ExtN>` makes `spec` optional (`TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec`).
- On mount inside `assert(...)`:
  - If `TemporalRegistry.monitorOf(vm) != null`, `TemporalViewModelScope` reuses that pre-attached caller monitor without attaching a duplicate observer.
  - Otherwise, it resolves `widget.spec` or `(vm as StateMachineTemporalSpecifiable).temporalSpec` (throwing `StateError` if absent) and attaches `TemporalViewModelObserver` before `init()`.
- On `.value` unmount, `TemporalViewModelScope.value` detaches the monitor only if this scope attached it, preserving any pre-existing caller-attached monitors.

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
  Verifier->>Bridge: lift(model, vm.temporalSpec)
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

### External Observer Attachment & 6+2 Channel Forwarding (`testing.dart`)

```mermaid
sequenceDiagram
  participant Caller
  participant Obs as "StateMachineTemporalObserver / ViewModelTemporalObserver"
  participant VM as "CommandViewModel + ExternalChannelMixin"
  participant Mon as TemporalMonitor

  Caller->>Obs: attachHost(vm) or attach(vm, spec: ...)
  Obs->>VM: attachMachineChannelTap + registerObserver(obs)
  Obs->>Mon: onCreate(initialState)
  Caller->>VM: init() & add(event)
  VM->>Obs: onEvent / onChange / onTransition / onNotification
  Obs->>Mon: record 4 channels in order
  Caller->>VM: onExternalEvent(extE)
  VM->>Obs: onExternalEvent(extE) -> handleExternalEvent -> onExternalNotification(extN)
  Obs->>Mon: forward external channels
  alt TemporalViolation occurs
    Obs-->>Caller: capture in TemporalTestZone or onTemporalViolation / Zone error
  else Domain error occurs
    VM->>Obs: onError(domainError)
    Obs->>Mon: onFailure(domainError)
  end
  Caller->>VM: dispose()
  VM->>Obs: onDispose() -> detach tap & monitor
```

## Trade-offs & Risks

### Approach: Three-Barrel `temporal_prop_core` Isolation vs Core Engine Coupling

**Pros**
- Aligns `dangular_state_machine` and `dangular_view_model` symmetrically with `fp_di`, `fp_signal`, and `fp_listenable` (`core` + contract-only `temporal.dart` + isolated `testing.dart`).
- Structurally guarantees release AOT elimination of unreferenced `TemporalSpec` ASTs with zero runtime overhead on production machines.
- Bridges `SignalTemporalSpec` and `ListenableTemporalObserver` cleanly into SM and VM verification.

**Cons**
- Tests and `TemporalViewModelScope` attach `StateMachineTemporalObserver` / `ViewModelTemporalObserver` explicitly via `testing.dart` or `verification.dart` rather than relying on `CommandStateMachine.init()` self-attachment.

### Scope Boundary of Track A Direct Finite Lift

- Track A (`DirectFiniteModelConfig`) guarantees exact BFS exploration only for pure synchronous deterministic finite machines whose commands settle without async `Future` gaps or external side effects.
- Async/IO machines with `CommandPolicy` concurrency, network futures, or unbounded domains **MUST** use Track B (`TemporalModelBinding`) so state spaces stay tractable and `AsyncFuzzController` interleavings remain controllable.

## Trace Preservation and Quotient Bounds

See [Workspace Algebraic Architecture](../../algebra/spec.md#5-track-a--track-b-trace-preservation--quotient-soundness-verificationdart--temporal_prop) and [Spec-to-Model Bridge](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/bridge/spec.md#soundness-and-semantic-bounds).

- **Single-edge snapshot collapse (Track A):** `DirectFiniteModelConfig` collapses the multi-step sequence of snapshots produced during one synchronous command (`event -> transition(busy) -> stateChange -> notification -> transition(idle)`) into a single `_DirectEdge` carrying only the settled `DirectMachineSnapshot`, the last captured `notification`/`failure`, and one `TemporalStepKind` selected by precedence. Consequently, Track A **MUST NOT** be used to verify specs asserting intra-command intermediate `busy` states, exact step counts (`previously` across sub-steps), or multiple notifications per event.
- **Hidden-state quotient restriction:** `DirectMachineSnapshot` keys BFS states strictly by `(state, hasState, status, disposed)`. Machines whose transitions depend on `ShadowStateMixin` or private mutable fields outside `state` break bisimulation under Track A and **MUST** use Track B (`TemporalModelBinding` with explicit `abstractOf`) for exhaustive checking.

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-sm-tmp-001"></a>V-T-SM-TMP-001 — `[test]` Contract `temporalSpec`, `attachHost`, 5-type reification, and 6+2 channel recording

- **Layer:** unit (Dart VM)
- **Target:** `StateMachineTemporalSpecifiable`, `StateMachineTemporalObserver`, `CommandStateMachine`, `ExternalChannelMixin`
- **Files:** `packages/dangular_state_machine/test/temporal/temporal_spec_binding_test.dart`
- **Fakes / Fixtures:** `StateMachineTemporalSpecifiable` `CommandStateMachine`, `ExternalChannelMixin` host, `TemporalTestZone`
- **Pass:** `attachHost` evaluates `temporalSpec` lazily and preserves full `<S, N, E, ExtE, ExtN>` runtime generics; all 6+2 channels record in order and detach cleanly on `dispose()`.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-002"></a>V-T-SM-TMP-002 — `[test]` `TemporalViolation` isolation and error routing

- **Layer:** unit (Dart VM)
- **Target:** `StateMachineTemporalObserver` and `CommandStateMachine` error boundaries
- **Files:** `packages/dangular_state_machine/test/temporal/temporal_violation_isolation_test.dart`
- **Fakes / Fixtures:** violating `TemporalSpec` machines emitting both domain errors and temporal violations
- **Pass:** domain errors record via `onFailure`; `TemporalViolation` never recurses into `onFailure` or domain `onError` and surfaces cleanly in `TemporalTestZone.capture`, `onTemporalViolation`, or `Zone.current.handleUncaughtError`.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-003"></a>V-T-SM-TMP-003 — `[test]` Track A direct finite `ModelChecker` exploration

- **Layer:** unit (Dart VM)
- **Target:** `StateMachineVerifier`, `DirectFiniteModelConfig`, `EventProbe.finite`
- **Files:** `packages/dangular_state_machine/test/temporal/temporal_direct_model_check_test.dart`
- **Fakes / Fixtures:** pure synchronous finite `CommandStateMachine` / `CommandViewModel` (passing and invariant/liveness-violating) and an async machine triggering Track B rejection
- **Pass:** conforming finite machines pass exhaustive BFS/Tarjan-SCC exploration; defective machines emit minimal counterexamples naming the violated `TemporalSpec` property; async probes fail fast with Track B diagnostics.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-004"></a>V-T-SM-TMP-004 — `[test]` Track B `TemporalModelBinding`, counterexample replay, and refinement conformance

- **Layer:** integration (Dart VM)
- **Target:** `StateMachineVerifier`, `TemporalModelBinding`, `TemporalSpecBridge`, `TemporalRefinement`
- **Files:** `packages/dangular_state_machine/test/temporal/temporal_refinement_verifier_test.dart`
- **Fakes / Fixtures:** async `CommandViewModel` with `AsyncFuzzController`, abstract `TemporalModel<M>`, and conforming/defective bindings
- **Pass:** `checkModel()` lifts `TemporalSpec` onto `TemporalModel<M>`, `replayCounterexample()` confirms or reports divergence on failing models, and `checkRefinement()` catches illegal transitions with DDMin-shrunk sequences.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-005"></a>V-T-SM-TMP-005 — `[test]` Command-aware Stateful PBT, policy stress, BFS prefixes, and vacuity diagnostics

- **Layer:** integration (Dart VM)
- **Target:** `StateMachineVerifier.checkProperties`, `StateMachineVerifier.verifyAll`, `StateMachinePbtConfig`
- **Files:** `packages/dangular_state_machine/test/pbt/temporal_pbt_verifier_test.dart`
- **Fakes / Fixtures:** async `CommandViewModel` with `restartable`/`sequential` commands, `ExternalChannelMixin`, `AsyncFuzzController`, and seeded `TemporalModelBinding`
- **Pass:** synthesized probes uncover injected concurrency/cancellation violations and shrink traces with DDMin; `requireTriggered` rejects vacuous runs; `PbtActionStats` accurately tracks attempts, guard blocks, and executions; `verifyAll()` populates all report stages.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-006"></a>V-T-SM-TMP-006 — `[test]` `TemporalViewModelScope` unification with `StateMachineTemporalSpecifiable` `ViewModel`

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalViewModelScope`, `TemporalViewModelScope.value`
- **Files:** `packages/dangular_view_model/test/temporal/temporal_view_model_scope_test.dart`
- **Fakes / Fixtures:** `ViewModelTemporalSpecifiable` `CommandViewModel`, `TemporalTestZone`, `testWidgets`
- **Pass:** `TemporalViewModelScope` accepts omitted `spec:` for `StateMachineTemporalSpecifiable` VMs, shares one `TemporalMonitor` across widget render phases and VM channels, and `.value` unmount preserves pre-attached caller monitors.
- **Evidence:** present.

#### <a id="v-t-sm-tmp-007"></a>V-T-SM-TMP-007 — `[test]` Release AOT tree-shaking and `Signal`/`Listenable` lifting bridges

- **Layer:** unit + AOT (`dart test` + `flutter test`)
- **Target:** `StateMachineTemporalSpecifiable`, `StateMachineTemporalSpecs`, `ViewModelTemporalSpecs`, `StateMachineTemporalObserver`, `ViewModelTemporalObserver`
- **Files:** `packages/dangular_state_machine/test/temporal/temporal_aot_treeshake_test.dart`, `packages/dangular_state_machine/test/temporal/signal_temporal_bridge_test.dart`, `packages/dangular_view_model/test/temporal/temporal_observer_test.dart`
- **Fakes / Fixtures:** release `dart compile exe` probe binary, `SignalTemporalSpec`, `StateSelector`, `TransitionStatus` listenable
- **Pass:** core SM construction allocates zero `TemporalRegistry` monitors even with `TemporalRegistry.enabled = true`, release AOT strips unreferenced `temporalSpec` AST sentinels, and `fromSignal` / `fromSelector` / `fromTransitionSignal` plus signal/listenable observer helpers record every change.
- **Evidence:** present.

#### <a id="v-l-sm-tmp-001"></a>V-L-SM-TMP-001 — `[lint]` Three-barrel `temporal_prop_core` dependency boundary and barrel isolation

- **Layer:** static-analysis
- **Target:** `packages/dangular_state_machine/`, `packages/dangular_view_model/`
- **Files:** `agents/scripts/check_boundaries.dart`, `packages/dangular_state_machine/pubspec.yaml`, `packages/dangular_view_model/pubspec.yaml`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart`, `dart analyze`, and `dart run agents/scripts/test_core.dart` exit 0 with zero `temporal_prop*` imports in core barrels, `temporal.dart` restricted to `temporal_prop_core/contract.dart` with explicit `show`, and `testing.dart` free of `verification.dart`.
- **Evidence:** present.
