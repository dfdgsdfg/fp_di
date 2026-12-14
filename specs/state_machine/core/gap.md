---
type: gap
title: "State Machine Core — Known Gaps"
description: "Verified open differences between accepted algebraic/lifecycle contracts and the current dangular_state_machine and dangular_view_model implementations."
tags: [state-machine, view-model, cancel, signal, temporal, gap]
---

# State Machine Core — Known Gaps

## <a id="g-sm-core-003"></a>G-SM-CORE-003 — Early active removal and settlement before async `after()` completes on `restartable` or group cancel

- Spec: [`specs/algebra/spec.md#4-sm--vm-three-axis-concurrency--commandalgebra--commandplan-laws`](../../algebra/spec.md#4-sm--vm-three-axis-concurrency--commandalgebra--commandplan-laws) and [`spec.md#cancellation--runner-consistency-contracts`](spec.md#cancellation--runner-consistency-contracts) require serialized successors to wait for async `after()` cleanup before reusing the slot.
- Implementation: In [`command_state_machine.dart`](../../../packages/dangular_state_machine/lib/src/machine/command_state_machine.dart#L901-L906) and lines 1031–1047 (`prepareGroupCancel`), `EventPolicy.restartable` supersession and group cancellation remove active jobs from `_active` and call `job.settle()` synchronously before the cancelled command's async `execute()` or `after()` finishes. Additionally, `_Runner._start` checks `!context.cancelToken.isCancelled` before `execute()` (line 998) but not before `before()` (line 996).
- Impact: A cancelled `sequential` command in a `CancelGroup` can overlap its async `after()` cleanup with the next incoming event's execution, and a `before()` hook can run when `onCommandStart` or `bindContext` cancels the token.
- Resolution condition: Runner cleanup settles active handles only after `after()` completes, `_start` guards `before()` on `!context.cancelToken.isCancelled`, and concurrency tests confirm overlap-free cleanup.
- Evidence: Inspected `_Runner._accept`, `_Runner._start`, and `_Runner.prepareGroupCancel` in `packages/dangular_state_machine/lib/src/machine/command_state_machine.dart` lines 901–906, 995–1000, and 1031–1047.

## <a id="g-sm-core-005"></a>G-SM-CORE-005 — Local `CommandAlgebra` cancellation routing, `ViewCommandContext` erasure, and unseeded `focus` emission

- Spec: [`spec.md#context--command-algebra-commandcontextalgebra--commandalgebra`](spec.md#context--command-algebra-commandcontextalgebra--commandalgebra) requires local cancellation parity, preservation of `ViewCommandContext`, and unseeded-state guards on `focus`.
- Implementation: In [`command_algebra.dart`](../../../packages/dangular_state_machine/lib/src/command/command_algebra.dart#L370-L402) and lines 536–598 (`_ScopedCancelCommand`), `_PairedCommandContext.cancelToken` exposes `outer.cancelToken` rather than the narrowed local token, so an unrecovered `CancelledException` from `withTimeout` or `withCancelToken` triggers `command.onError` and `onCommandError` instead of cancellation handling. Moreover, `CommandContextAlgebra` extensions (`withCancel`, `withEvent`, `withCapability`, `focus`) return plain `CommandContext` wrappers that erase `ViewCommandContext` channels, and `_FocusedCommandEmitter.call` (line 346) reads `_source.currentState` without checking `_source.hasState`.
- Impact: `withTimeout` / `withCancelToken` behaves asymmetrically from `CancelGroup` cancellation, `ViewCommandContext` methods disappear across context projections, and calling a focused emitter on an unseeded machine throws `StateError`.
- Resolution condition: Unseeded `focus` emissions guard `hasState`, view context projections preserve `ViewCommandContext` or provide typed adapters, and local vs external cancellation routing is unified or explicitly separated in runner contracts.
- Evidence: Inspected `packages/dangular_state_machine/lib/src/command/command_algebra.dart` lines 333–402 and 536–598.
