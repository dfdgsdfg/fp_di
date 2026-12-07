---
type: log
title: "Model Checking, Composable Stdlib, and Stateful PBT — Decision Log"
description: "Accepted decisions for the pure Dart explicit-state checker, stdlib abstraction profiles, and double-dispatch module lifting."
tags: [verification, model-checker, stdlib, pbt, log]
---

# Model Checking, Composable Stdlib, and Stateful PBT — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-03] decision | Implement Quint-style explicit-state engine in pure Dart instead of porting TLA+ SANY parser

- Context: Porting Java TLC's full indentation-sensitive SANY parser and multi-threaded shared-memory fingerprint store into Dart carries high maintenance cost while adding no direct integration with Dart ViewModels.
- Decision: Implement explicit-state BFS, TLA+ stuttering, and Tarjan SCC Emerson-Lei `WF`/`SF` fairness pruning directly over typed Dart `TemporalModel<S>` values, keeping JVM TLC for massive external protocol models when needed.
- Consequences: Bounded protocol models run inside `dart test` in milliseconds with zero JVM setup and share the exact formula AST used by runtime monitors and stateful PBT.

## [2026-12-03] decision | Provide tunable abstraction profiles on built-in stdlib modules

- Context: Composing full Flutter frame/lifecycle transitions, full Dart microtask/event queues, and reordered mediation channels unconditionally causes exponential state-space explosion.
- Decision: Parameterize `DartAsyncModel` (`awaitOnly` vs `eventLoop`), `FlutterWidgetModel` (`mountDispose` vs `frameAndApp`), and `MediationChannelModel` (`fifo` vs `reorderedAndStale`) with explicit profiles and finite task/reply bounds.
- Consequences: Model authors start with coarse profiles for fast exhaustive checks and escalate to detailed microtask or frame profiles only when investigating event-loop or build-phase races.

## [2026-12-03] decision | Lift TemporalModule<S> into ComposedState via double-dispatch

- Context: Iterating over a heterogeneous `List<TemporalModule<dynamic>>` erased each module's state type `S` to `dynamic`, causing runtime subtype errors when evaluating typed predicates (`bool Function(DartAsyncState)`).
- Decision: Implement `TemporalModule<S>.liftInto(...)` as a virtual method on the generic module base class so actions, fairness, invariants, and liveness close over the reified type `S`.
- Consequences: Arbitrary heterogeneous modules compose safely in `ComposedSystem.compose` without unchecked casts or dynamic dispatch failures.

## [2026-12-03] decision | Pair immutable TemporalSpec oracles with pure-Dart evolvable TemporalGenerators (Ephyra style)

- Context: Random stateful PBT often stalls on shallow states when hand-written action weights rarely satisfy guards or hit error branches, while adopting a Rust-based external fuzzer would add FFI overhead and a second toolchain for Dart/Flutter ViewModels.
- Decision: Keep the entire inductive hill-climbing loop in pure Dart: separate the immutable `TemporalSpec` oracle from a first-class `TemporalGenerator<VM>`, emit structured action/guard/tag/vacuity telemetry and replayable JSON counterexample records in `fp_temporal`, and pair them with a pure-Dart `agents/scripts/temporal_hunt.dart` CLI that collects Dart VM line coverage.
- Consequences: Coding agents rewrite only Dart generator files and hill-climb both code coverage and temporal-property triggers in ~1-second iterations with zero Rust/FFI dependencies, while `packages/fp_temporal` retains zero runtime dependencies.
