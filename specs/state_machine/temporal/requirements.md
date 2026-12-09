---
type: requirement
title: "State Machine Temporal Verification — Requirements"
description: "Requirements for first-class temporal_prop integration in dangular_state_machine enabling spec-bound state machines and view models with built-in state-space exploration and stateful property-based testing."
tags: [state-machine, view-model, temporal, verification, pbt, model-checker]
id_prefix: "SM-TMP"
---

# State Machine Temporal Verification — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Passive debug `assert` observers (`dangular_temporal`) check temporal invariants only when manual flows happen to run in debug builds. They do not explore reachable state spaces or stress concurrent command interleavings. The primary value of `temporal_prop` comes from exhaustive state-space exploration (`ModelChecker`) and stateful property-based testing (Stateful PBT with `TemporalRefinement` conformance).

Without first-class integration in `dangular_state_machine`, engineers must attach observers externally, invoke five-generic external-channel helpers by hand, and duplicate `PbtAction` lists, `TemporalSpecBridge.lift` wiring, and `TemporalRefinement` harnesses in every test suite. Binding `TemporalSpec` directly to `CommandStateMachine` and `CommandViewModel` turns each machine into a self-contained, verifiable unit while preserving zero release-AOT runtime cost.

## Scope

- First-class `TemporalSpec` binding on `CommandStateMachine<S, E>` and `CommandViewModel<S, N, E>` through an ISP facet and optional override hook, without adding extra type parameters to core classes or splitting the single concrete engine per layer.
- Automatic `assert`-only oracle recording across all 6+2 `TemporalSnapshot` channels (create, event, state change, `TransitionStatus`, one-shot notification, `ExternalChannelMixin` external event and notification, domain error, and dispose) with `TemporalViolation` isolation.
- A dedicated pure-Dart verification sub-library (`package:dangular_state_machine/verification.dart`) separated from the runtime barrels (`dangular_state_machine.dart` and `view_model.dart`).
- Dual-track exhaustive state-space exploration (`ModelChecker` BFS, Tarjan SCC, past-time product automata, and `WF`/`SF` fairness):
  - Track A: direct finite lift for pure synchronous finite state machines using finite event probes.
  - Track B: abstract `TemporalModelBinding` for async or IO-backed machines refined against an explicit `TemporalModel<M>`.
- Command-aware stateful property exploration (Stateful PBT) that synthesizes `PbtAction` sets from event probes and external channel probes, applies `EventPolicy`-aware adversarial bursts and `AsyncFuzzController` interleaving, supports BFS shortest-prefix seeding, reports vacuity and `PbtActionStats`, and shrinks failing traces with DDMin.
- Automatic model counterexample replay and step-by-step refinement conformance checks.
- Package consolidation path: promoting `temporal_prop` into `dangular_state_machine`, retiring pure-Dart `dangular_temporal` once migrated, and allowing `dangular_temporal_flutter` (`TemporalViewModelScope`) to auto-bind spec-bound `ViewModel` instances without duplicating `spec:`.

## Out of Scope

- Release-mode runtime enforcement, event rejection shields, or state rollback guards; runtime `TemporalSpec` evaluation remains strictly `assert`-only.
- Re-implementing temporal formula ASTs, past-time evaluators, BFS/Tarjan SCC model checking, or DDMin shrinking (owned by `temporal_prop`).
- Adding Flutter, `fp_di`, or `provider` dependencies to `dangular_state_machine`.
- Automatic static extraction of finite models from arbitrary async IO closures (addressed via Track B abstract model bindings).

## User Stories

- <a id="r-us-sm-tmp-001"></a>**R-US-SM-TMP-001** — As a state machine or ViewModel author, I want my machine to carry its `TemporalSpec` as a single source of truth with automatic channel recording and zero release-AOT cost, so that temporal constraints travel with every instance without manual observer wiring.
- <a id="r-us-sm-tmp-002"></a>**R-US-SM-TMP-002** — As an engineer verifying critical state logic, I want to run exhaustive `ModelChecker` exploration directly against a spec-bound machine (either via direct finite lift or an abstract model binding), so that safety and fairness-aware liveness bugs are found across every reachable state.
- <a id="r-us-sm-tmp-003"></a>**R-US-SM-TMP-003** — As an engineer testing async `Command` flows, I want built-in stateful PBT that synthesizes actions, stresses `EventPolicy` concurrency and cancellation, seeds deep BFS prefixes, and shrinks counterexamples, so that I do not hand-write repetitive fuzz harnesses for each machine.
- <a id="r-us-sm-tmp-004"></a>**R-US-SM-TMP-004** — As a Flutter engineer using `dangular_temporal_flutter`, I want `TemporalViewModelScope` to share the monitor attached to a spec-bound `ViewModel` without re-declaring `spec:`, so that widget render phases, router visibility, and VM channels unify on one trace.

## Use Cases

- <a id="r-uc-sm-tmp-001"></a>**R-UC-SM-TMP-001** — Bind `TemporalSpec` to `CommandStateMachine`, `CommandViewModel`, and `ExternalChannelMixin`
  - Actor: `CommandStateMachine`, `CommandViewModel`, or `ExternalChannelMixin` subclass
  - Trigger: machine construction, `init()`, event dispatch, state/transition/notification/external emission, domain error, or `dispose()`
  - Preconditions: subclass provides a `TemporalSpec` via its spec hook or constructor closure
  - Main flow: When assertions are enabled, the machine **MUST** defer virtual `buildTemporalSpec()` evaluation until `init()` (before `onInit()`) or an explicit `attachTemporalMonitor()` call so subclass fields are initialized before the spec is built. An optional non-`this`-dependent constructor `temporalSpec` closure **MAY** attach during construction. Attachment **MUST** instantiate the monitor through `resolvedSpec.createMonitor` to preserve full five-type reification (`<S, N, E, ExtE, ExtN>`) without adding extra type parameters to `CommandStateMachine` or `CommandViewModel`. Once attached, the machine **MUST** record create, event, state change, mapped `TransitionStatus`, one-shot notification, `ExternalChannelMixin` inbound/outbound external signals, domain error, and dispose events inside `assert(...)`, and detach cleanly on `dispose()`.
  - Alternative flows: In release AOT builds (assertions disabled), `buildTemporalSpec()`, `temporalSpec` closures, and channel recording **MUST NOT** execute. A machine returning `null` for its spec **MUST** incur zero monitor allocation even in debug builds.
  - Postcondition: Every spec-bound machine records a complete 6+2 channel trace in debug/test runs with zero release-mode cost.

- <a id="r-uc-sm-tmp-002"></a>**R-UC-SM-TMP-002** — Isolate `TemporalViolation` from domain error channels
  - Actor: `CommandStateMachine` or `CommandViewModel` error reporter
  - Trigger: a temporal invariant or liveness check raises `TemporalViolation` during channel recording or disposal
  - Preconditions: a `TemporalMonitor` is attached in debug/test mode
  - Main flow: Inside an active `TemporalTestZone` capture session (or `runManaged(throwOnViolation: false)`), violations **MUST** be captured cleanly by the zone without invoking `monitor.onFailure` or `CommandStateMachine.onError`. Outside a capturing zone (or when `throwOnViolation` is `true`), `TemporalViolation` **MUST NOT** recurse into `monitor.onFailure` or vanish silently behind observer isolation, and **MUST** surface via `onTemporalViolation` when overridden or via `Zone.current.handleUncaughtError`.
  - Alternative flows: Non-violation domain errors caught by the machine **MUST** still record via `monitor.onFailure(error)`.
  - Postcondition: Temporal violations never trigger feedback loops or silent loss in observer isolation.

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
  - Main flow: The verifier **MUST** synthesize `PbtAction` entries from configured event probes and external channel probes, interleave pending async operations via `AsyncFuzzController` under the selected `AsyncInterleavingMode`, inject `EventPolicy`-aware stress bursts and optional mid-flight `dispose()` probes when configured, seed trials with BFS shortest prefixes when Track B `useBfsPrefixes` is enabled, enforce vacuity checks (`requireTriggered`), collect `PbtActionStats`, verify quiescence, and shrink any failing trace via DDMin.
  - Alternative flows: A probe whose `guard` returns `false` **MUST** increment `guardBlocked` telemetry rather than failing silently, and un-triggered `requireTriggered` actions **MUST** fail the run as vacuous.
  - Postcondition: Async command races, cancellation bugs, and temporal violations surface with minimal reproducible step sequences.

- <a id="r-uc-sm-tmp-006"></a>**R-UC-SM-TMP-006** — Unify spec-bound `ViewModel` monitoring with `TemporalViewModelScope`
  - Actor: `TemporalViewModelScope` in `dangular_temporal_flutter`
  - Trigger: mounting, updating `paramKey` or `viewModel`, and unmounting a spec-bound `ViewModel`
  - Preconditions: `ViewModel` implements `TemporalSpecifiable` with a non-null spec or `TemporalViewModelScope` receives an explicit `spec:`
  - Main flow: In debug mode, `TemporalViewModelScope` **MUST** allow `spec:` to be omitted when the `ViewModel` provides its own spec, trigger `attachTemporalMonitor()` before `init()`, and wrap the subtree in `TemporalWidgetScope` targeting the VM's single `TemporalMonitor`.
  - Alternative flows: When `TemporalViewModelScope.value` unmounts a caller-owned VM that owns its own monitor (`hasOwnTemporalMonitor == true`), the scope **MUST NOT** detach or dispose the VM's monitor.
  - Postcondition: Widget render phases, route visibility, and VM channels share one timeline without duplicate spec declarations or premature monitor detachment.

## Verification

- <a id="v-t-sm-tmp-001"></a>**V-T-SM-TMP-001** `[test]` Given a spec-bound `CommandStateMachine`, `CommandViewModel`, and `ExternalChannelMixin` host, when constructed, initialized, driven with events, transitions, notifications, external events, external notifications, and disposed, then all 6+2 channels record in order inside `assert(...)`, `buildTemporalSpec()` runs only after field initialization on `init()`/`attachTemporalMonitor()`, release builds execute zero spec code, and monitors detach on dispose. Covers: `R-US-SM-TMP-001`, `R-UC-SM-TMP-001`.
- <a id="v-t-sm-tmp-002"></a>**V-T-SM-TMP-002** `[test]` Given a spec-bound machine whose `TemporalSpec` detects a violation alongside separate domain errors, when executed inside `TemporalTestZone.capture` and outside a capturing zone, then domain errors record via `onFailure`, `TemporalViolation` never recurses into `onFailure`, and violations surface via zone capture, `onTemporalViolation`, or `Zone.current.handleUncaughtError`. Covers: `R-US-SM-TMP-001`, `R-UC-SM-TMP-002`.
- <a id="v-t-sm-tmp-003"></a>**V-T-SM-TMP-003** `[test]` Given a pure synchronous finite machine with conforming and defective `TemporalSpec` variants under `DirectFiniteModelConfig`, when `checkModel()` runs, then conforming models pass exhaustive BFS/Tarjan-SCC exploration, defective models fail with exact property counterexamples, and async/unsettled probes fail deterministically with Track B guidance. Covers: `R-US-SM-TMP-002`, `R-UC-SM-TMP-003`.
- <a id="v-t-sm-tmp-004"></a>**V-T-SM-TMP-004** `[test]` Given an async machine paired with a `TemporalModelBinding`, when `checkModel()`, `replayCounterexample()`, and `checkRefinement()` execute, then `TemporalSpec` lifts onto the abstract model, failing model checks replay into `confirmed` or `diverged` reports, and refinement mismatches shrink via DDMin. Covers: `R-US-SM-TMP-002`, `R-UC-SM-TMP-004`.
- <a id="v-t-sm-tmp-005"></a>**V-T-SM-TMP-005** `[test]` Given a spec-bound async machine with `EventProbe` and `ExternalEventProbe` declarations under `StateMachinePbtConfig`, when `checkProperties()` or `verifyAll()` runs, then synthesized actions, `AsyncFuzzController` interleavings, `EventPolicy` bursts, mid-flight `dispose()`, BFS prefixes, `requireTriggered` vacuity checks, `PbtActionStats`, and DDMin shrinking detect injected temporal defects and report minimal traces. Covers: `R-US-SM-TMP-003`, `R-UC-SM-TMP-005`.
- <a id="v-t-sm-tmp-006"></a>**V-T-SM-TMP-006** `[test]` Given a spec-bound `CommandViewModel` hosted inside owned and `.value` `TemporalViewModelScope` widgets without passing `spec:`, when mounted, updated, and unmounted in `testWidgets`, then widget render phases and VM channels unify on one `TemporalMonitor` and `.value` unmount preserves VM-owned monitors. Covers: `R-US-SM-TMP-004`, `R-UC-SM-TMP-006`.
- <a id="v-l-sm-tmp-001"></a>**V-L-SM-TMP-001** `[lint]` Given `packages/dangular_state_machine/` with `temporal_prop` integrated, when `check_boundaries.dart`, `dart analyze`, and `dart run agents/scripts/test_core.dart` run, then `dangular_state_machine` stays pure Dart (zero Flutter, `fp_di`, or `provider` dependencies), runtime barrels do not re-export `verification.dart` exploration drivers, and analysis reports zero issues. Covers: `R-US-SM-TMP-001`, `R-US-SM-TMP-002`, `R-US-SM-TMP-003`.
