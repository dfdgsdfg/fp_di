---
type: log
title: "Signal Architecture — Decision Log"
description: "Accepted architectural decisions for the fp_signal and fp_listenable package boundary."
tags: [architecture, signal, listenable, dart, flutter]
---

# Signal Architecture — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-07] decision | Establish specs/signal/architecture as the canonical architecture owner for fp_signal and fp_listenable

- Context: During the reorganization of workspace specs into domain folders (`specs/di`, `specs/signal`, `specs/temporal`), both `specs/signal/core/` and `specs/signal/listenable/` linked back to the `fp_di`-specific `specs/architecture/spec.md`, while the `fp_signal` / `fp_listenable` package boundary, `base class` engine inheritance, and shared API/tooling rules were split across the two signal topics.
- Decision: Create `specs/signal/architecture/` (`AR-SG`) with a full requirements, design, and decision log triad owning the package split, dependency rules, engine inheritance contract, API conventions, and tooling boundary for `fp_signal` and `fp_listenable`. Point `specs/signal/core/` and `specs/signal/listenable/` architecture links to `../architecture/spec.md`.
- Consequences: All three domains (`di`, `signal`, `temporal`) share a uniform `architecture` topic structure; `fp_di` architecture remains scoped to `fp_di` / `fp_di_flutter` / `fp_di_devtools`, and signal package-boundary verification (`AR-SG`) is explicit and traceable.

## [2026-12-14] decision | Allow contract-only temporal_prop_core dependency in fp_signal

- Context: Promoting first-class temporal contracts (`SignalTemporalSpec<T>`) onto `fp_signal` and `fp_listenable` enables shared `TemporalSpec` composition with `temporal_prop`, while `specs/signal/architecture` previously disallowed all `temporal_prop*` dependencies. `temporal_prop_core` isolates its zero-dependency formula and snapshot contracts (`contract.dart`) from runtime monitors (`runtime.dart`), allowing production signal entry points to carry zero runtime monitoring code.
- Decision: permit `fp_signal` to depend on zero-dependency `temporal_prop_core` while requiring production libraries (`fp_signal.dart`, `contract.dart`, `tooling.dart`, `fp_listenable.dart`) to import only `package:temporal_prop_core/contract.dart` via types-only `show` exports, keeping `temporal_prop_core/runtime.dart` isolated to `testing.dart` and keeping `fp_signal` and `fp_listenable` strictly independent of `temporal_prop`, `temporal_prop_flutter`, and `fp_di`.
- Consequences: domain code expresses first-class 1-channel temporal contracts directly against `fp_signal` and `fp_listenable` with zero production monitor overhead; `fp_signal` gains a single zero-dependency kernel dependency (`temporal_prop_core`), mirroring `fp_di -> fp_cancel`.
- References: [Signal temporal contracts](../temporal/spec.md), [Signal temporal decision log](../temporal/log.md).

## [2026-12-14] decision | Isolate temporal_prop_core imports behind fp_signal/temporal.dart and testing.dart

- Context: Comparative alignment with [the DI temporal specification](../../di/temporal/spec.md) favored keeping core barrels (`fp_signal.dart`, `contract.dart`, `tooling.dart`, `fp_listenable.dart`) completely free of `temporal_prop_core` imports.
- Decision: Keep `fp_signal.dart`, `contract.dart`, `tooling.dart`, and their `fp_listenable` counterparts free of `temporal_prop_core`, isolating contract-only declarations in `package:fp_signal/temporal.dart` / `package:fp_listenable/temporal.dart` and runtime observation in `testing.dart`.
- Supersedes: Production barrel placement in [Allow contract-only temporal_prop_core dependency in fp_signal](#2026-12-14-decision--allow-contract-only-temporal_prop_core-dependency-in-fp_signal).
- Consequences: `fp_di`, `fp_signal`, and `fp_listenable` share one uniform entrypoint boundary without exporting `Temporal*` types into unrelated core callers.
- References: [Signal temporal contracts](../temporal/spec.md), [Signal temporal decision log](../temporal/log.md).
