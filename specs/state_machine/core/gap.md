---
type: gap
title: "State Machine Core — Known Gaps"
description: "Verified open differences between accepted algebraic/lifecycle contracts and the current dangular_state_machine and dangular_view_model implementations."
tags: [state-machine, view-model, cancel, signal, temporal, gap]
---

# State Machine Core — Known Gaps

## <a id="g-sm-core-005"></a>G-SM-CORE-005 — Local `CommandAlgebra` cancellation routing, `ViewCommandContext` erasure, and unseeded `focus` emission

- Spec: [`spec.md#context--command-algebra-commandcontextalgebra--commandalgebra`](spec.md#context--command-algebra-commandcontextalgebra--commandalgebra) requires local cancellation parity, preservation of `ViewCommandContext`, and unseeded-state guards on `focus`.
- Implementation: In [`command_algebra.dart`](../../../packages/dangular_state_machine/lib/src/command/command_algebra.dart#L370-L402) and lines 536–598 (`_ScopedCancelCommand`), `_PairedCommandContext.cancelToken` exposes `outer.cancelToken` rather than the narrowed local token, so an unrecovered `CancelledException` from `withTimeout` or `withCancelToken` triggers `command.onError` and `onCommandError` instead of cancellation handling. The runner also checks `outer.cancelToken` after an asynchronous `before()`, so a `withTimeout` deadline that expires during `before()` still enters `execute()`. Moreover, `CommandContextAlgebra` extensions (`withCancel`, `withEvent`, `withCapability`, `focus`) return plain `CommandContext` wrappers that erase `ViewCommandContext` channels, and `_FocusedCommandEmitter.call` (line 346) reads `_source.currentState` without checking `_source.hasState`.
- Impact: `withTimeout` / `withCancelToken` behaves asymmetrically from `CancelGroup` cancellation, an expired `withTimeout` in `before()` does not block `execute()`, `ViewCommandContext` methods disappear across context projections, and calling a focused emitter on an unseeded machine throws `StateError`.
- Resolution condition: Unseeded `focus` emissions guard `hasState`, view context projections preserve `ViewCommandContext` or provide typed adapters, and local vs external cancellation routing is unified or explicitly separated in runner contracts.
- Evidence: Inspected `packages/dangular_state_machine/lib/src/command/command_algebra.dart` lines 333–402 and 536–598.
