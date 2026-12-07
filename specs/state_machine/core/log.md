---
type: log
title: "State Machine Core — Decision Log"
description: "Accepted design decisions for dangular_state_machine."
tags: [state-machine, log]
---

# State Machine Core — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Unify Inlineable, Transformable, and Pullable into one CommandStateMachine over StateCell

- Context: Maintaining three parallel ViewModel base hierarchies (`InlineableViewModel`, `TransformableViewModel`, `PullableViewModel`) duplicated action registers and forced callers to choose between synchronous reads and policy-driven async commands.
- Decision: Replace the three-hierarchy split with one `CommandStateMachine<S, E>` backed by a zero-dependency `StateCell<S>` (synchronous read + listeners + lazy broadcast stream) where each `Command` declares its own `EventPolicy`.
- Consequences: Eliminates `rxdart` and `flutter/foundation.dart` from the core, cuts API surface in half, and lets one machine mix fast synchronous `inline` commands with `restartable` or `debounce*` commands cleanly.

## [2026-12-06] decision | Enforce pure constructors and Template Method lifecycle with registerDisposer

- Context: Auto-invoking `init()` inside constructors breaks DI resource ordering and requires fragile `super(shouldInit: false)` workarounds, while requiring subclasses to chain `super.dispose()` in the right order causes timer leaks.
- Decision: Keep constructors pure (field assignment only), make `init()` and `dispose()` Template Methods delegating to `@protected onInit()` and `onDispose()`, and let mixins register cleanup via `registerDisposer`.
- Consequences: Aligns directly with `fp_di` resource acquire/release semantics and prevents mixin cleanup leaks structurally.

## [2026-12-06] decision | Relax base modifier on CommandStateMachine and capability mixins

- Context: Marking `CommandStateMachine` and capability mixins `base` forces every downstream ViewModel, router, overlay machine, and app subclass to declare `base` or `final`, adding friction when applications or coding agents extend implementations.
- Decision: Keep `StateMachine<S, E>` as the canonical `abstract interface class` contract while declaring `CommandStateMachine<S, E>` as an open `abstract class` and capability mixins as plain `mixin`s.
- Consequences: Downstream subclasses can use plain `class` declarations without modifier contagion while consumer contracts remain strictly interface-based.

## [2026-12-07] decision | Separate subdomain contract.dart modules without *Base or Default* suffixes

- Context: Co-locating contract interfaces and default implementations inside flat `lib/src/*.dart` files obscured the dependency DAG and coupled consumers to `*Base` names.
- Decision: Split `lib/src/` into subdomain folders (`state`, `cancel`, `command`, `machine`, `mixins`), export only contracts through `lib/contract.dart`, promote `MutableStateSource<S>`, and rename `StateMachineBase` to `CommandStateMachine`.
- Consequences: Enforces an acyclic contract DAG across subdomains and lets hosts inject alternative `MutableStateSource<S>` implementations without concrete coupling.
