---
type: log
title: "Overlay and Orchestration — Decision Log"
description: "Accepted design decisions for dangular_overlay."
tags: [overlay, log]
---

# Overlay and Orchestration — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Separate persistent/debug overlay lanes from modal back-button consumption

- Context: Treating any non-null top overlay as a back-button consumer breaks Android system back on every screen that displays a persistent FAB or MiniPlayer.
- Decision: Classify overlays into four explicit layers (`persistent`, `bottomSheet`, `dialog`, `debug`) and restrict `RouterOverlayMediator.handleSystemBack()` consumption strictly to modal layers (`dialog`, `bottomSheet`), falling through (`false`) for `persistent`, `debug`, and empty stacks.
- Consequences: Persistent chrome and debug controls coexist with page navigation without blocking system back, while blocking modals retain full back interception.

## [2026-12-06] decision | Extract OverlayNavigator and OverlayScheduler interfaces and open overlay events

- Context: Binding `OverlayHostView` and `RouterOverlayMediator` directly to concrete `OverlayNavigatorStateMachine` and sealing `OverlayNavigatorEvent` / `PageOverlayEvent` prevented custom implementations, lightweight fakes, and app-defined overlay commands.
- Decision: Extract `abstract interface class OverlayNavigator`, `abstract interface class OverlayScheduler` (implemented by `PriorityOverlayScheduler`), and `abstract interface class OverlayMediator` (implemented by `RouterOverlayMediator`), wire `OverlayHostView` and `RouterOverlayMediator` to contract interfaces via `contract.dart`, open `OverlayNavigatorEvent` and `PageOverlayEvent` as `abstract class`es, add `extraCommands`, and declare `OverlayNavigatorStateMachine` and `PageOverlayStateMachine` as open `class`es.
- Consequences: Eliminates concrete `*Base` and `Default*` coupling while giving consumers full interface substitutability and open event extensibility matching `dangular_router`.
