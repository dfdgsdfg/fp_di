---
type: index
title: "fp_di Workspace Specifications"
description: "Entry point to domain contracts (di, signal, temporal) and workspace meta verification and ontology contracts."
tags: [di, signal, temporal, verification, ontology]
---

# fp_di Workspace Specifications

Canonical domain topics live under `specs/<domain>/<topic>/`, separated from
workspace-wide meta verification and ontology topics under `specs/verification/`
and `specs/ontology/`. This navigation document owns no independent
requirements or implementation contract.

## Domain Specifications

| Domain | Topic | Responsibility |
|---|---|---|
| `di` | [DI architecture](di/architecture/spec.md) | Package split (`fp_di` / `fp_di_flutter`), widget-scope ownership, and paper adoption |
| `di` | [Runtime lifecycle](di/lifecycle/spec.md) | Activation, rollback, dependency targets, and withdrawal |
| `di` | [DevTools extension](di/devtools/spec.md) | Inspector protocol that a debug build serves, and the DevTools extension app that shows it |
| `signal` | [Signal architecture](signal/architecture/spec.md) | Package split (`fp_signal` / `fp_listenable`), engine inheritance, and `tooling.dart` boundary |
| `signal` | [Signal core](signal/core/spec.md) | Pure-Dart synchronous time-axis type (`Signal<T>`), algebraic composition, batching, and static DAG shape tooling (`fp_signal`) |
| `signal` | [ValueListenable adapter](signal/listenable/spec.md) | Flutter `ValueListenable<T>` adapter over `fp_signal`, bidirectional bridges, and inline widget selection (`fp_listenable`) |
| `temporal` | [Temporal architecture](temporal/architecture/spec.md) | Package split (`fp_temporal` / `fp_temporal_flutter`), algebraic `TemporalSpec` values, release AOT zero-cost boundary, and `tooling.dart` |
| `temporal` | [Runtime monitor](temporal/monitor/spec.md) | Unified 6+2 channel `TemporalSnapshot`, Quint-style formula AST, online ptLTL/LTLf evaluation, bounded liveness, and `TemporalTestZone` |
| `temporal` | [Verification checker](temporal/checker/spec.md) | Explicit-state BFS, Tarjan SCC `WF`/`SF` fairness, built-in composable lifecycle modules, and stateful PBT with shrinking |
| `temporal` | [Spec-to-model bridge](temporal/bridge/spec.md) | `TemporalSpec`-to-`TemporalModel` projection with past-time product automata, `TemporalRefinement` conformance, trace validation, counterexample replay, and BFS-prefix PBT |

## Workspace Meta Specifications

| Topic | Responsibility |
|---|---|
| [Formal verification](verification/formal/spec.md) | Workspace TLA+ model registry, pinned TLC runner, evidence rules, bounds, and optional Lean proof boundary |
| [Automated tests & benchmarks](verification/test/spec.md) | Test layers, deterministic fixtures, property-based testing, fuzz provenance manifests, and benchmark evidence |
| [Ontology format](ontology/spec.md) | Format and vocabulary of the documentation-only [ontology](../ontology/AGENTS.md) |

Each canonical topic has `requirements.md`, `spec.md`, and `log.md`; verified open
differences are recorded in `gap.md` where applicable. The
[paper mapping](di/lifecycle/researches/spatiotemporal-composability.researches.md)
identifies the source and assumptions behind the DI lifecycle design.

Authoring follows [the documentation rules](../agents/rules/documentation_spec.rules.md).
