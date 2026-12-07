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
