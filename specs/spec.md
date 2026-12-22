---
type: index
title: "fp_di Workspace Specifications"
description: "Entry point to independent domain contracts, the integrated enterprise dangular stack, and workspace meta verification and ontology contracts."
tags: [di, signal, temporal, path, state_machine, router, dangular, verification, ontology, algebra]
---

# fp_di Workspace Specifications

Canonical domain topics live under `specs/<domain>/<topic>/`, separated from
the integrated enterprise stack (`specs/dangular/`) and workspace-wide meta
verification and ontology topics (`specs/verification/`, `specs/ontology/`).
This navigation document owns no independent requirements or implementation
contract.

## Independent Domain Specifications

| Domain | Topic | Responsibility |
|---|---|---|
| `di` | [DI architecture](di/architecture/spec.md) | Package split (`fp_di` / `fp_di_flutter`), widget-scope ownership, and paper adoption |
| `di` | [Runtime lifecycle](di/lifecycle/spec.md) | Activation, rollback, dependency targets, and withdrawal |
| `di` | [DevTools extension](di/devtools/spec.md) | Inspector protocol that a debug build serves, and the DevTools extension app that shows it |
| `di` | [DI temporal contracts](di/temporal/spec.md) | Contract-only `temporal_prop_core` surface in `package:fp_di/temporal.dart` (`DiTemporalSpecs`, `ScopeTemporalEvent`, `DiTemporalSpecifiable`, `DiTemporalSpecLift`) and isolated `package:fp_di/testing.dart` `TemporalScope` observer |
| `signal` | [Signal architecture](signal/architecture/spec.md) | Package split (`fp_signal` / `fp_listenable`), engine inheritance, and `tooling.dart` boundary |
| `signal` | [Signal core](signal/core/spec.md) | Pure-Dart synchronous time-axis type (`Signal<T>`), algebraic composition, batching, and static DAG shape tooling (`fp_signal`) |
| `signal` | [ValueListenable adapter](signal/listenable/spec.md) | Flutter `ValueListenable<T>` adapter over `fp_signal`, bidirectional bridges, and inline widget selection (`fp_listenable`) |
| `signal` | [Signal temporal contracts](signal/temporal/spec.md) | Contract-only `temporal_prop_core` surface in `package:fp_signal/temporal.dart` & `package:fp_listenable/temporal.dart` (`SignalTemporalSpec`, `SignalTemporalSpecs`, `SignalTemporalSpecifiable`) and isolated `testing.dart` temporal observers |
| `temporal` | [Temporal architecture](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/architecture/spec.md) | Package split (`temporal_prop` / `temporal_prop_flutter`), algebraic `TemporalSpec` values, release AOT zero-cost boundary, and `tooling.dart` |
| `temporal` | [Runtime monitor](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/monitor/spec.md) | Unified 6+2 channel `TemporalSnapshot`, Quint-style formula AST, online ptLTL/LTLf evaluation, bounded liveness, and `TemporalTestZone` |
| `temporal` | [Verification checker](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/checker/spec.md) | Explicit-state BFS, Tarjan SCC `WF`/`SF` fairness, built-in composable lifecycle modules, and stateful PBT with shrinking |
| `temporal` | [Spec-to-model bridge](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/bridge/spec.md) | `TemporalSpec`-to-`TemporalModel` projection with past-time product automata, `TemporalRefinement` conformance, trace validation, counterexample replay, and BFS-prefix PBT |
| `temporal` | [Temporal modules & model packs](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/modules/spec.md) | Three-tier ownership taxonomy (Dart stdlib, `@types`-style packs with `models.dart` sub-library, `temporal_prop/packs.dart` protocol packs, and first-party self-bundled modules) plus `TemporalPackDescriptor` SPI |
| `temporal` | [Value generators & stateless PBT](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/generators/spec.md) | Lazy Rose-tree `Gen<T>` value generators, integrated shrinking, stateless `forAll`/`forAllAsync` runners, and two-phase joint sequence-plus-value shrinking for `PbtAction.withInput` |
| `temporal` | [Parallel isolate execution](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/parallel/spec.md) | Pure-Dart multi-Isolate parallel execution for stateless `forAll`, stateful `TemporalGenerator` PBT, portfolio `ModelChecker` runs, and multi-isolate VM line coverage |
| `temporal` | [Model scenarios & TLA+ controls](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/scenarios/spec.md) | Deadlock checking, constraints, state views, symmetry canonicalization, BFS reachability witnesses, and battery-included Pass/Negative/Witness `ModelScenario` suites |
| `temporal` | [Benchmarks & memory verification](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/benchmark/spec.md) | Deterministic `Gen`-seeded `BenchmarkRunner`, zero-dependency RSS & Dart VM Service memory profiling, `BenchmarkDiff`, and DDMin-shrinkable memory retention PBT |
| `path` | [Typed path algebra](path/core/spec.md) | Zero-dependency pure-Dart sealed `RouteablePath` ADT (`PatternPath`, `CanonicalPath`), typed codecs, DSL operators, and alias matching (`fp_path`) |
| `key` | [Boundary identity keys](key/core/spec.md) | Zero-dependency pure-Dart `IdentityKey` ADT with free-monoid scoping and Flutter `LocalKey` bridge excluding `GlobalKey` (`fp_key`, `fp_key_flutter`) |
| `cancel` | [Cooperative cancellation](cancel/core/spec.md) | Zero-dependency pure-Dart bounded distributive lattice `CancelToken`, extensible `CancelReason`, `CancelledException`, `CancelSource`, `CancelScope`, and 1-generic `CancelTask<T>` (`fp_cancel`) |
| `state_machine` | [State machine core](state_machine/core/spec.md) | Pure-Dart contract-first state machine over `fp_signal`, `StateEmitter` replay streams & `StateSelector` cache, commands, policies, cancellation, mixins, and `view_model.dart` (`dangular_state_machine`) |
| `state_machine` | [View model & Flutter binding](state_machine/view_model/spec.md) | Pure-Dart `view_model.dart` channels (`TransitionStatus`, `FakeViewModel`, `registerSignal`) and Flutter binding over `fp_listenable` (`ViewModelScope`, `StateSource.listenable`, `ValueListenableSelector`, notification listener, event transform builder in `dangular_view_model`) |
| `state_machine` | [Temporal verification](state_machine/temporal/spec.md) | Three-barrel `temporal_prop_core` integration in `dangular_state_machine` & `dangular_view_model`: zero-temporal core, contract-only `temporal.dart` (`StateMachineTemporalSpecifiable`, `Signal`/`Listenable` lifting), external `testing.dart` observers, and `verification.dart` pipelines |
| `state_machine` | [Cross-command coordination](state_machine/coordination/spec.md) | Pure-Dart two-axis coordination (`ExecutionLane`, `CommandCoordination` horizontal concurrency; `CommandPlan` vertical flows), `OverlayPlanSteps` bridge (`dangular_overlay`), static DAG validation, and derived temporal invariants (`dangular_state_machine`) |
| `state_machine` | [Supervised lifecycle](state_machine/supervisor/spec.md) | Algebraic `SupervisorPlan<K>` transition graph, `StateMachineSupervisor<K, S, E>`, and Flutter `ViewModelSupervisor<K, S, N, E>` orchestrating monotonic single-use child lifecycles (`dangular_state_machine`, `dangular_view_model`) |
| `router` | [Router](router/core/spec.md) | Event-queued `RouterDelegate`, `Parse -> Resolve -> Apply`, page caching, session detach, exit tracking, stray modal detection, and opt-in web sync (`dangular_router`) |
| `router` | [Overlay orchestration](router/overlay/spec.md) | Declarative overlay routes, z-order lanes, `allowedRoutes`, priority `OverlayScheduler`, `RouterOverlayMediator`, and page-scoped overlays (`dangular_overlay`) |

## Enterprise Integrated Stack

| Domain | Topic | Responsibility |
|---|---|---|
| `dangular` | [Enterprise stack architecture](dangular/architecture/spec.md) | Combined package DAG, `fp_*` vs `dangular_*` boundary rules, and full-stack `dangular` umbrella package |
| `dangular` | [`fp_di` binding](dangular/fp_di_binding/spec.md) | Optional pure-Dart `fp_di` cancellation bridge, managed components, `ScopeKeyStateSource` (`dangular_fp_di`), plus `DiViewModelScope` and session router teardown in `dangular` |
| `dangular` | [`temporal_prop` binding](dangular/temporal_binding/spec.md) | Zero-temporal `lib/dangular.dart`, contract-only `lib/temporal.dart`, and `TemporalViewModelScope`, `TemporalViewModelObserver`, `TemporalRouterVisibilityObserver`, and `verification.dart` test helpers in `lib/testing.dart` |

## Workspace Meta Specifications

| Topic | Responsibility |
|---|---|
| [Formal verification](verification/formal/spec.md) | Workspace TLA+ model registry, pinned TLC runner, evidence rules, bounds, and optional Lean proof boundary |
| [Algebraic structures](algebra/spec.md) | Workspace algebraic inventory, cross-domain morphisms and SM/VM interaction laws, and planned Lean 4 theorem catalog |
| [Automated tests & benchmarks](verification/test/spec.md) | Test layers, deterministic fixtures, property-based testing, fuzz provenance manifests, and benchmark evidence |
| [Ontology format](ontology/spec.md) | Format and vocabulary of the documentation-only [ontology](../ontology/AGENTS.md) |

Each canonical topic has `requirements.md`, `spec.md`, and `log.md`; verified open
differences are recorded in `gap.md` where applicable. The
[paper mapping](di/lifecycle/researches/spatiotemporal-composability.researches.md)
identifies the source and assumptions behind the DI lifecycle design.

Authoring follows [the documentation rules](../agents/rules/documentation_spec.rules.md).
