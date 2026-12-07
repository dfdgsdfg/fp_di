---
type: log
title: "fp_temporal Binding — Decision Log"
description: "Accepted design decisions for dangular_temporal and dangular_temporal_flutter."
tags: [temporal, binding, log]
---

# fp_temporal Binding — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Bind fp_temporal through assert-only observer and Flutter scope adapters

- Context: The core temporal verification engine lives in the sibling `fp_temporal` repository, and `dangular` core packages must remain free of temporal dependencies while still offering ergonomic, zero-release-cost runtime verification.
- Decision: Provide `dangular_temporal` (pure Dart observer adapters over `StateMachineObserver`/`ViewModelObserver`) and `dangular_temporal_flutter` (`TemporalViewModelScope` and `TemporalRouterVisibilityObserver`), isolating `TemporalViolation` from `CommandStateMachine.onError` so violations never recurse into domain failure channels.
- Consequences: Zero runtime overhead in release AOT builds via `assert(...)`, clean separation from `fp_di` and core packages, and unified traces spanning VM channels, widget render phases, and router visibility.
