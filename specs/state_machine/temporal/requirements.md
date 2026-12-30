---
type: requirement
title: "State Machine Temporal Verification — Requirements"
description: "Requirements for three-barrel contract-only temporal_prop_core integration across dangular_state_machine and dangular_view_model with external testing.dart observers, Signal/Listenable lifting, release AOT tree-shaking, and ModelChecker/PBT verification."
tags: [state-machine, view-model, temporal, verification, pbt, model-checker]
id_prefix: "SM-TMP"
---

# State Machine Temporal Verification — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Passive debug `assert` observers (`dangular_temporal`) check temporal invariants only when manual flows happen to run in debug builds. They do not explore reachable state spaces or stress concurrent command interleavings. The primary value of `temporal_prop` comes from exhaustive state-space exploration (`ModelChecker`) and stateful property-based testing (Stateful PBT with `TemporalRefinement` conformance).

Without first-class integration in `dangular_state_machine`, engineers must attach observers externally, invoke five-generic external-channel helpers by hand, and duplicate `PbtAction` lists, `TemporalSpecBridge.lift` wiring, and `TemporalRefinement` harnesses in every test suite. Binding `TemporalSpec` directly to `CommandStateMachine` and `CommandViewModel` turns each machine into a self-contained, verifiable unit while preserving zero release-AOT runtime cost.

## Scope

- Zero-temporal core runtime barrels (`dangular_state_machine.dart`, `dangular_state_machine/contract.dart`, `dangular_view_model.dart`, `dangular_view_model/contract.dart`) exposing pure-Dart `StateMachineObserver`, `ViewModelObserver`, `ExternalChannelObserver`, and internal channel taps with zero `temporal_prop*` imports or fields.
- Contract-only pure barrels (`package:dangular_state_machine/temporal.dart`, `package:dangular_view_model/temporal.dart`) importing strictly `package:temporal_prop_core/contract.dart` (via explicit `show`), `package:fp_signal/temporal.dart`, and `package:fp_listenable/temporal.dart` to expose `StateMachineTemporalSpec<S, E>`, `StateMachineTemporalSpecs` (including `fromSignal`, `liftSignal`, `fromSignalHost`, `fromSelector`), `ViewModelTemporalSpec<S, N, E>`, `ViewModelTemporalSpecs` (including `fromTransitionSignal`), `StateMachineTemporalSpecifiable`, and `ViewModelTemporalSpecifiable`.
- Release AOT tree-shaking guarantee: production constructors omit `temporalSpec:` parameters and never invoke `.temporalSpec` getters, letting Dart AOT eliminate unreferenced `TemporalSpec` ASTs.
- Isolated test-only runtime observers (`package:dangular_state_machine/testing.dart` `StateMachineTemporalObserver` and `package:dangular_view_model/testing.dart` `ViewModelTemporalObserver`) forwarding all 6+2 channels into `TemporalMonitor`, isolating `TemporalViolation`, and offering `SignalTemporalObserver` / `ListenableTemporalObserver` bridges.
- A dedicated pure-Dart verification sub-library (`package:dangular_state_machine/verification.dart`) separated from core and contract barrels for Track A `DirectFiniteModelConfig`, Track B `TemporalModelBinding`, counterexample replay, refinement checks, and Stateful PBT.

## Out of Scope

- Release-mode runtime enforcement, event rejection shields, or state rollback guards; runtime `TemporalSpec` evaluation remains strictly `assert`-only.
- Re-implementing temporal formula ASTs, past-time evaluators, BFS/Tarjan SCC model checking, or DDMin shrinking (owned by `temporal_prop`).
- Adding Flutter, `fp_di`, or `provider` dependencies to `dangular_state_machine`.
- Automatic static extraction of finite models from arbitrary async IO closures (addressed via Track B abstract model bindings).

## User Stories

- <a id="r-us-sm-tmp-001"></a>**R-US-SM-TMP-001** — As a state machine or ViewModel author, I want my machine to implement a pure contract-only `StateMachineTemporalSpecifiable` getter from `temporal.dart` while core barrels import zero temporal packages, so that unreferenced specs tree-shake completely in release AOT builds.
- <a id="r-us-sm-tmp-002"></a>**R-US-SM-TMP-002** — As an engineer verifying critical state logic, I want to run exhaustive `ModelChecker` exploration directly against a spec-bound machine (either via direct finite lift or an abstract model binding), so that safety and fairness-aware liveness bugs are found across every reachable state.
- <a id="r-us-sm-tmp-003"></a>**R-US-SM-TMP-003** — As an engineer testing async `Command` flows, I want built-in stateful PBT that synthesizes actions, stresses `CommandPolicy` concurrency and cancellation, seeds deep BFS prefixes, and shrinks counterexamples, so that I do not hand-write repetitive fuzz harnesses for each machine.
- <a id="r-us-sm-tmp-004"></a>**R-US-SM-TMP-004** — As a Flutter engineer using `dangular`, I want `TemporalViewModelScope` to share the monitor attached to a spec-bound `ViewModel` without re-declaring `spec:`, so that widget render phases, router visibility, and VM channels unify on one trace.

## Use Cases

- <a id="r-uc-sm-tmp-001"></a>**R-UC-SM-TMP-001** — Declare contract-only `StateMachineTemporalSpecifiable` and monitor all 6+2 channels externally via `testing.dart`
  - Actor: `StateMachine`, `ViewModel`, `ExternalChannelMixin`, `StateMachineTemporalObserver`, and `ViewModelTemporalObserver`
  - Trigger: attaching an observer in tests (`attach`, `attachHost`) or lifting `SignalTemporalSpec` values via `StateMachineTemporalSpecs` / `ViewModelTemporalSpecs`
  - Preconditions: machine implements `StateMachineTemporalSpecifiable` or caller passes an explicit `TemporalSpec`
  - Main flow: Production barrels (`dangular_state_machine.dart`, `dangular_state_machine/contract.dart`, `dangular_view_model.dart`, `dangular_view_model/contract.dart`) **MUST** declare zero imports from `temporal_prop*` and **MUST NOT** invoke `.temporalSpec` getters or accept `temporalSpec:` constructor parameters. Contract barrels (`dangular_state_machine/temporal.dart`, `dangular_view_model/temporal.dart`) **MUST** import only `temporal_prop_core/contract.dart` (via explicit `show`) and sibling `temporal.dart` barrels, providing pure `StateMachineTemporalSpecs` / `ViewModelTemporalSpecs` factories and `fp_signal` / `fp_listenable` lifting helpers. In tests (`testing.dart`), `StateMachineTemporalObserver.attachHost` / `ViewModelTemporalObserver.attachHost` **MUST** evaluate `host.temporalSpec` lazily on attach (preserving full 5-type reification via `spec.createMonitor`), forward create, event, state change, mapped `TransitionStatus`, notification, external event/notification, domain failure, and dispose callbacks into the `TemporalMonitor`, and detach cleanly on dispose.
  - Alternative flows: When no `testing.dart` or `TemporalViewModelScope` caller reads `.temporalSpec`, release Dart AOT builds **MUST** eliminate `temporalSpec` strings and AST closures completely (`0` retained temporal monitor instances on live state machines).
  - Postcondition: Core runtimes incur zero `temporal_prop_core` runtime cost, while test observers record complete 6+2 traces and preserve signal/listenable bridge parity.

- <a id="r-uc-sm-tmp-002"></a>**R-UC-SM-TMP-002** — Isolate `TemporalViolation` from domain error channels in external observers
  - Actor: `StateMachineTemporalObserver`, `ViewModelTemporalObserver`, or `TemporalViewModelObserver`
  - Trigger: a temporal invariant or liveness check raises `TemporalViolation` during observer recording or disposal
  - Preconditions: an external temporal observer is attached inside `testing.dart`
  - Main flow: Inside an active `TemporalTestZone` capture session (or `runManaged(throwOnViolation: false)`), violations **MUST** be captured cleanly by the zone without invoking `monitor.onFailure` or `CommandStateMachine.onError`. Outside a capturing zone (or when `throwOnViolation` is `true`), `TemporalViolation` **MUST NOT** escape into `CommandStateMachine._notify` or recurse into `monitor.onFailure`, and **MUST** surface via `onTemporalViolation` when supplied or via `Zone.current.handleUncaughtError`.
  - Alternative flows: Non-violation domain errors passed to `onError` **MUST** still record via `monitor.onFailure(error)`.
  - Postcondition: Temporal violations never trigger domain `onError` feedback loops or silent loss behind observer isolation.

- <a id="r-uc-sm-tmp-003"></a>**R-UC-SM-TMP-003** — Run Track A direct finite `ModelChecker` exploration
  - Actor: verification test suite calling `verification.dart`
  - Trigger: invoking `checkModel()` on a pure synchronous finite machine configured with `DirectFiniteModelConfig` and finite `EventProbe` values
  - Preconditions: machine exposes a non-null `TemporalSpec`, executes enabled probe transitions synchronously without pending futures or external IO side effects, and yields finite equality-comparable states
  - Main flow: The verifier **MUST** lift the machine's `TemporalSpec` onto a derived `TemporalModel<DirectMachineSnapshot<S>>` via `TemporalSpecBridge.lift`, explore reachable states using `ModelChecker` (BFS + Tarjan SCC + past-time product automata), and return a `ModelCheckResult` containing any counterexample trace.
  - Alternative flows: If a probed transition returns an unresolved `Future` or triggers asynchronous state mutation outside synchronous settlement, Track A exploration **MUST** fail deterministically with a diagnostic explaining that async machines require Track B (`TemporalModelBinding`).
  - Postcondition: Pure finite state machines achieve exhaustive safety and liveness verification without writing a duplicate `TemporalModel` by hand.

- <a id="r-uc-sm-tmp-004"></a>**R-UC-SM-TMP-004** — Run Track B abstract model checking, counterexample replay, and refinement checks
  - Actor: verification test suite verifying an async or IO-backed `CommandStateMachine` / `CommandViewModel`
  - Trigger: invoking `checkModel()`, `replayCounterexample()`, `checkRefinement()`, or `verifyAll()` with a `TemporalModelBinding`
  - Preconditions: `TemporalModelBinding` pairs an abstract `TemporalModel<M>`, `abstractOf`, `SnapshotProjector`, and action bindings
  - Main flow: `checkModel()` **MUST** lift the machine's own `TemporalSpec` onto `model` via `TemporalSpecBridge.lift` and run `ModelChecker` with declared `WF`/`SF` fairness. When `checkModel()` fails, `replayCounterexample()` **MUST** unroll and execute the counterexample on a concrete machine instance via `replayModelCounterexample` and report `confirmed`, `diverged`, or `notReproduced`. `checkRefinement()` **MUST** verify initial state conformance, allowed abstract transitions, and concrete `TemporalSpec` invariants using `runRefinementCheck` with DDMin shrinking.
  - Alternative flows: When `checkModel()` passes, `verifyAll()` **MAY** skip counterexample replay and proceed directly to refinement and property exploration.
  - Postcondition: One `TemporalSpec` drives abstract model checking, concrete counterexample replay, and step-level refinement conformance without specification drift.

- <a id="r-uc-sm-tmp-005"></a>**R-UC-SM-TMP-005** — Run command-aware stateful property exploration (Stateful PBT)
  - Actor: verification test suite invoking `checkProperties()` or `verifyAll()`
  - Trigger: running stateful PBT against a spec-bound machine factory and `EventProbe` / `ExternalEventProbe` declarations
  - Preconditions: machine binds a `TemporalSpec` oracle (or verification runs inside `TemporalTestZone`)
  - Main flow: The verifier **MUST** synthesize `PbtAction` entries from configured event probes and external channel probes, interleave pending async operations via `AsyncFuzzController` under the selected `AsyncInterleavingMode`, inject `CommandPolicy`-aware stress bursts and optional mid-flight `dispose()` probes when configured, seed trials with BFS shortest prefixes when Track B `useBfsPrefixes` is enabled, enforce vacuity checks (`requireTriggered`), collect `PbtActionStats`, verify quiescence, and shrink any failing trace via DDMin.
  - Alternative flows: A probe whose `guard` returns `false` **MUST** increment `guardBlocked` telemetry rather than failing silently, and un-triggered `requireTriggered` actions **MUST** fail the run as vacuous.
  - Postcondition: Async command races, cancellation bugs, and temporal violations surface with minimal reproducible step sequences.

- <a id="r-uc-sm-tmp-006"></a>**R-UC-SM-TMP-006** — Unify spec-bound `ViewModel` monitoring with `TemporalViewModelScope`
  - Actor: `TemporalViewModelScope` in `package:dangular/testing.dart`
  - Trigger: mounting, updating `paramKey` or `viewModel`, and unmounting a `ViewModel`
  - Preconditions: `ViewModel` exposes a non-null `StateMachineTemporalSpecifiable.temporalSpec`, already has a monitor in `TemporalRegistry`, or `TemporalViewModelScope` receives an explicit `spec:`
  - Main flow: In debug mode, `TemporalViewModelScope` **MUST** allow `spec:` to be omitted when the `ViewModel` exposes `StateMachineTemporalSpecifiable.temporalSpec` (or already owns a registered monitor), attach `TemporalViewModelObserver` before `init()` when none is registered yet, and wrap the subtree in `TemporalWidgetScope` targeting the VM's monitor.
  - Alternative flows: When `TemporalViewModelScope.value` unmounts a caller-owned VM that already owned a registered monitor prior to scope mount, the scope **MUST NOT** detach that caller monitor or dispose the VM.
  - Postcondition: Widget render phases, route visibility, and VM channels share one timeline without duplicate spec declarations or premature monitor detachment.

## Verification

- <a id="v-t-sm-tmp-001"></a>**V-T-SM-TMP-001** `[test]` Given `CommandStateMachine`, `CommandViewModel`, and `ExternalChannelMixin` hosts observed via `StateMachineTemporalObserver` / `ViewModelTemporalObserver` (`attach` and `attachHost`), when created, initialized, driven with events, transitions, notifications, external events/notifications, and disposed, then `temporalSpec` attaches lazily on `attachHost`, all 6+2 channels record in order, and observers detach cleanly on dispose. Covers: `R-US-SM-TMP-001`, `R-UC-SM-TMP-001`.
- <a id="v-t-sm-tmp-002"></a>**V-T-SM-TMP-002** `[test]` Given observed machines whose `TemporalSpec` detects a violation alongside separate domain errors, when executed inside `TemporalTestZone.capture` and outside a capturing zone, then domain errors record via `onFailure`, `TemporalViolation` never recurses into `onFailure` or domain `onError`, and violations surface via zone capture, `onTemporalViolation`, or `Zone.current.handleUncaughtError`. Covers: `R-US-SM-TMP-001`, `R-UC-SM-TMP-002`.
- <a id="v-t-sm-tmp-003"></a>**V-T-SM-TMP-003** `[test]` Given a pure synchronous finite machine with conforming and defective `TemporalSpec` variants under `DirectFiniteModelConfig`, when `checkModel()` runs, then conforming models pass exhaustive BFS/Tarjan-SCC exploration, defective models fail with exact property counterexamples, and async/unsettled probes fail deterministically with Track B guidance. Covers: `R-US-SM-TMP-002`, `R-UC-SM-TMP-003`.
- <a id="v-t-sm-tmp-004"></a>**V-T-SM-TMP-004** `[test]` Given an async machine paired with a `TemporalModelBinding`, when `checkModel()`, `replayCounterexample()`, and `checkRefinement()` execute, then `TemporalSpec` lifts onto the abstract model, failing model checks replay into `confirmed` or `diverged` reports, and refinement mismatches shrink via DDMin. Covers: `R-US-SM-TMP-002`, `R-UC-SM-TMP-004`.
- <a id="v-t-sm-tmp-005"></a>**V-T-SM-TMP-005** `[test]` Given an async machine with `EventProbe` and `ExternalEventProbe` declarations under `StateMachinePbtConfig`, when `checkProperties()` or `verifyAll()` runs, then synthesized actions, `AsyncFuzzController` interleavings, `CommandPolicy` bursts, mid-flight `dispose()`, BFS prefixes, `requireTriggered` vacuity checks, `PbtActionStats`, and DDMin shrinking detect injected temporal defects and report minimal traces. Covers: `R-US-SM-TMP-003`, `R-UC-SM-TMP-005`.
- <a id="v-t-sm-tmp-006"></a>**V-T-SM-TMP-006** `[test]` Given a `ViewModel` exposing `StateMachineTemporalSpecifiable.temporalSpec` or pre-attached monitor hosted inside owned and `.value` `TemporalViewModelScope` widgets in `package:dangular/testing.dart`, when mounted, swapped, and unmounted in `testWidgets`, then widget render phases and VM channels unify on one `TemporalMonitor` and `.value` unmount preserves pre-attached caller monitors. Covers: `R-US-SM-TMP-004`, `R-UC-SM-TMP-006`.
- <a id="v-t-sm-tmp-007"></a>**V-T-SM-TMP-007** `[test]` Given release AOT compilation (`dart compile exe`), core `CommandStateMachine` construction under `TemporalRegistry.enabled = true`, and `SignalTemporalSpec` / `ListenableTemporalObserver` bridges in `dangular_state_machine` and `dangular_view_model`, when compiled and executed, then release AOT strips unreferenced `StateMachineTemporalSpecifiable.temporalSpec` ASTs, core SM execution registers zero `TemporalRegistry` monitors, and `fromSignal` / `fromSelector` / `fromTransitionSignal` plus `attachStateSignal` / `attachSelectorSignal` / `attachStateListenable` / `attachTransitionListenable` record all updates accurately. Covers: `R-US-SM-TMP-001`, `R-UC-SM-TMP-001`.
- <a id="v-l-sm-tmp-001"></a>**V-L-SM-TMP-001** `[lint]` Given `packages/dangular_state_machine/` and `packages/dangular_view_model/`, when `check_boundaries.dart`, `dart analyze`, and `dart run agents/scripts/test_core.dart` run, then core runtime barrels contain zero `temporal_prop*` imports, `temporal.dart` barrels import only `temporal_prop_core/contract.dart` with explicit `show` restrictions, `testing.dart` omits `verification.dart`, and analysis reports zero issues. Covers: `R-US-SM-TMP-001`, `R-US-SM-TMP-002`, `R-US-SM-TMP-003`.
