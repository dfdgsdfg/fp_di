---
type: log
title: "DI Temporal Contracts — Decision Log"
description: "Accepted architectural decisions for first-class temporal_prop_core adoption in fp_di."
tags: [di, temporal, contract, log]
---

# DI Temporal Contracts — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-14] decision | Expose DI temporal contracts via package:fp_di/temporal.dart and ScopeBase decorator

- Context: Users of `fp_di` wanted first-class `TemporalSpec` contracts and `TemporalTestZone` integration for `Scope` lifecycles without pulling `temporal_prop` search harnesses, Flutter dependencies, or release-AOT code bloat into core `fp_di`.
- Decision: Depend only on zero-dependency `temporal_prop_core`, expose a dedicated pure-Dart `package:fp_di/temporal.dart` entrypoint re-exporting `package:temporal_prop_core/contract.dart` (excluding `runtime.dart`), define `ScopeTemporalEvent`, `DiTemporalSpec`, `DiTemporalSnapshot`, `fpDiLifecycleSpec()`, and composable domain helpers, and implement live observation through an `assert`-guarded `TemporalScope extends ScopeBase` decorator.
- Rejected Alternatives:
  - Embedding `TemporalSpec` hooks directly into `Scope` or `_Runtime`: pollutes `package:fp_di/contract.dart` and `_Runtime` internals and forces temporal awareness on all DI scopes even when unused.
  - Depending on full `temporal_prop` in `fp_di`: forces `ModelChecker`, PBT generators, and coverage harnesses into `fp_di` production `dependencies`.
  - Re-exporting `package:temporal_prop_core/runtime.dart`: exposes internal `TemporalMonitor` and `TemporalRegistry` mutation APIs on the public contract surface and weakens release tree-shaking boundaries.
- Consequences: `package:fp_di/fp_di.dart`, `package:fp_di/contract.dart`, `src/core/`, and `_Runtime` stay clean and unchanged, release AOT builds eliminate `TemporalMonitor`, `TemporalRegistry`, and formula ASTs via `assert` stripping, and releasing an `fp_di` version using this contract requires publishing `temporal_prop_core 0.1.0` to pub.dev first.

## [2026-12-14] decision | Split pure DI temporal contracts (temporal.dart) from runtime observation (testing.dart) and adopt types-only DiTemporalSpecs

- Context: Comparative review against [the signal temporal specification](../../signal/temporal/spec.md) identified three risks in bundling `TemporalScope` inside `package:fp_di/temporal.dart` alongside contracts: transitive `runtime.dart` visibility on the contract barrel, potential release AOT closure retention when passing `spec:` closures to `TemporalScope(...)`, and top-level helper naming diverging from the workspace's types-only `SignalTemporalSpecs` / `liftTo` convention.
- Decision: Keep `package:fp_di/temporal.dart` strictly contract-only (importing only `fp_di/contract.dart` and `show`-listed types from `temporal_prop_core/contract.dart`), expose the types-only `DiTemporalSpecs`, `DiTemporalSpecifiable`, and `DiTemporalSpecLift.liftTo` APIs, move `TemporalScope` (`TemporalScope(...)`, `TemporalScope.attachHost(...)`, and `@pragma('vm:prefer-inline') TemporalScope.wrap(...)` returning raw `delegate` outside active `assert`s) into `package:fp_di/testing.dart`, define `holdsCloseBeforeDisposed` via `t.once`/`t.since`, and record listener transitions via `monitor.onStateChange(next, event: ...)`.
- Consequences: `fp_di`, `fp_signal`, and `fp_listenable` share one uniform contract-only vs `testing.dart` architecture with zero `runtime.dart` coupling on contract barrels and strict AOT dead-code elimination via `TemporalScope.wrap`.
