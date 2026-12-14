---
type: gap
title: "State Machine Core — Known Gaps"
description: "Verified open differences between accepted algebraic/lifecycle contracts and the current dangular_state_machine and dangular_view_model implementations."
tags: [state-machine, view-model, cancel, signal, temporal, gap]
---

# State Machine Core — Known Gaps

## <a id="g-sm-core-001"></a>G-SM-CORE-001 — `SignalBatch` eager observer and `TemporalMonitor` recording before commit

- Spec: [`specs/algebra/spec.md#2-signalbatch--temporalmonitor-commit-homomorphism`](../../algebra/spec.md#2-signalbatch--temporalmonitor-commit-homomorphism) and [`spec.md#cancellation--runner-consistency-contracts`](spec.md#cancellation--runner-consistency-contracts) require `TemporalMonitor` and `StateMachineObserver` updates to reflect committed `SignalBatch` writes rather than speculative staged writes.
- Implementation: In [`command_state_machine.dart`](../../../packages/dangular_state_machine/lib/src/machine/command_state_machine.dart#L584-L602), `_emit` invokes `_emitter.emit(next)` (which only stages inside `SignalBatch.run`) and immediately fires `TemporalRegistry.record(..., (m) => m.onStateChange(next))` and `observer.onChange(this, previous, next)`. Similarly, [`command_view_model.dart`](../../../packages/dangular_view_model/lib/src/view_model/command_view_model.dart#L125-L147) fires `recordTemporalTransition` and `ViewModelObserver.onTransition` immediately on staged `TransitionStatus` writes.
- Impact: Aborted `SignalBatch.run` calls that invoke `discardStaged()` leave ghost state transitions recorded in `TemporalMonitor` and observers, and cross-channel invariants evaluating both `state` and `transition` observe non-atomic intermediate states inside a batch.
- Resolution condition: `StateEmitter`, `CommandStateMachine`, and `CommandViewModel` defer `TemporalMonitor` and observer notifications until `SignalBatch` Phase 1a commits, and batch-abort tests verify zero ghost recordings.
- Evidence: Inspected `CommandStateMachine._emit` (`packages/dangular_state_machine/lib/src/machine/command_state_machine.dart` lines 584–602) and `CommandViewModel.emitTransition` (`packages/dangular_view_model/lib/src/view_model/command_view_model.dart` lines 125–147).

## <a id="g-sm-core-002"></a>G-SM-CORE-002 — Parent `CancelToken` cancellation without `dispose` leaves half-dead machine state

- Spec: [`specs/algebra/spec.md#3-lifecycle--cancel-product-automaton`](../../algebra/spec.md#3-lifecycle--cancel-product-automaton) and [`spec.md#cancellation--runner-consistency-contracts`](spec.md#cancellation--runner-consistency-contracts) require `parentCancelToken` cancellation to silence dispatches/emissions and stop periodic work without closing channels inside constructors or drifting from `isDisposed` lifecycle guards.
- Implementation: In [`command_state_machine.dart`](../../../packages/dangular_state_machine/lib/src/machine/command_state_machine.dart#L145-L146), `_inactive` combines `_disposing || _disposed || _machineCancelToken.isCancelled`. `registerDisposer` (lines 345–351) runs disposers immediately when `_inactive` is true — so constructing `CommandViewModel` with an already-cancelled `parentCancelToken` closes `_transition` and `_notifications` inside the constructor ([`command_view_model.dart`](../../../packages/dangular_view_model/lib/src/view_model/command_view_model.dart#L63-L64)) while `isDisposed == false`. Meanwhile `capability<T>()` (lines 360–369) and `registerObserver` (lines 443–446) check only `_disposing || _disposed`, `PeriodicEventMixin` (`periodic_event_mixin.dart` lines 19–33) waits until the next timer tick to stop, and `TemporalMonitor.onDispose()` never runs until `dispose()`.
- Impact: Machines cancelled via `parentCancelToken` enter an inconsistent half-dead state with closed `ViewModel` channels yet `isDisposed == false` and active observers/capabilities.
- Resolution condition: `LifecyclePhase` and `CancelState` follow the product automaton contract uniformly across constructors, `registerDisposer`, `capability()`, observers, and periodic timers, verified by lifecycle-cancel tests.
- Evidence: Inspected `CommandStateMachine` lines 145–146, 345–369, 431–446; `CommandViewModel` lines 63–64; `PeriodicEventMixin` lines 19–33.

## <a id="g-sm-core-003"></a>G-SM-CORE-003 — Early active removal and settlement before async `after()` completes on `restartable` or group cancel

- Spec: [`specs/algebra/spec.md#4-sm--vm-three-axis-concurrency--commandalgebra--commandplan-laws`](../../algebra/spec.md#4-sm--vm-three-axis-concurrency--commandalgebra--commandplan-laws) and [`spec.md#cancellation--runner-consistency-contracts`](spec.md#cancellation--runner-consistency-contracts) require serialized successors to wait for async `after()` cleanup before reusing the slot.
- Implementation: In [`command_state_machine.dart`](../../../packages/dangular_state_machine/lib/src/machine/command_state_machine.dart#L901-L906) and lines 1031–1047 (`prepareGroupCancel`), `EventPolicy.restartable` supersession and group cancellation remove active jobs from `_active` and call `job.settle()` synchronously before the cancelled command's async `execute()` or `after()` finishes. Additionally, `_Runner._start` checks `!context.cancelToken.isCancelled` before `execute()` (line 998) but not before `before()` (line 996).
- Impact: A cancelled `sequential` command in a `CancelGroup` can overlap its async `after()` cleanup with the next incoming event's execution, and a `before()` hook can run when `onCommandStart` or `bindContext` cancels the token.
- Resolution condition: Runner cleanup settles active handles only after `after()` completes, `_start` guards `before()` on `!context.cancelToken.isCancelled`, and concurrency tests confirm overlap-free cleanup.
- Evidence: Inspected `_Runner._accept`, `_Runner._start`, and `_Runner.prepareGroupCancel` in `packages/dangular_state_machine/lib/src/machine/command_state_machine.dart` lines 901–906, 995–1000, and 1031–1047.

## <a id="g-sm-core-004"></a>G-SM-CORE-004 — `CancelGroup` `const` canonicalization and non-conforming `_SignalCancelToken`

- Spec: [`spec.md#cancellation--runner-consistency-contracts`](spec.md#cancellation--runner-consistency-contracts) requires unique non-canonicalized `CancelGroup` identities and `fp_cancel`-compliant `_SignalCancelToken` isolation.
- Implementation: In [`packages/dangular_state_machine/lib/src/cancel/contract.dart`](../../../packages/dangular_state_machine/lib/src/cancel/contract.dart#L10-L20), `CancelGroup` uses `const CancelGroup([this.debugLabel])`, causing Dart `const` canonicalization to merge distinct modules sharing the same label string. In the same file (lines 169–268), `_SignalCancelToken` implements `CancelToken` manually instead of extending `CancelTokenBase`, sharing one `_whenCancelledCompleter` across `Zone`s and rethrowing `firstError` in `_dispatchListeners` (lines 152–167) instead of isolating listener errors.
- Impact: `const CancelGroup('load')` instances in independent features collide, and `_SignalCancelToken` violates `fp_cancel`'s dead-`Zone` isolation and error-isolation contracts.
- Resolution condition: `CancelGroup` uses a non-const identity constructor matching `ExecutionLane`, and `_SignalCancelToken` inherits `CancelTokenBase` (or matches per-`Zone` `whenCancelled` and error-isolated dispatch), covered by unit tests.
- Evidence: Inspected `packages/dangular_state_machine/lib/src/cancel/contract.dart` lines 10–20, 152–167, and 169–268.

## <a id="g-sm-core-005"></a>G-SM-CORE-005 — Local `CommandAlgebra` cancellation routing, `ViewCommandContext` erasure, and unseeded `focus` emission

- Spec: [`spec.md#context--command-algebra-commandcontextalgebra--commandalgebra`](spec.md#context--command-algebra-commandcontextalgebra--commandalgebra) requires local cancellation parity, preservation of `ViewCommandContext`, and unseeded-state guards on `focus`.
- Implementation: In [`command_algebra.dart`](../../../packages/dangular_state_machine/lib/src/command/command_algebra.dart#L370-L402) and lines 536–598 (`_ScopedCancelCommand`), `_PairedCommandContext.cancelToken` exposes `outer.cancelToken` rather than the narrowed local token, so an unrecovered `CancelledException` from `withTimeout` or `withCancelToken` triggers `command.onError` and `onCommandError` instead of cancellation handling. Moreover, `CommandContextAlgebra` extensions (`withCancel`, `withEvent`, `withCapability`, `focus`) return plain `CommandContext` wrappers that erase `ViewCommandContext` channels, and `_FocusedCommandEmitter.call` (line 346) reads `_source.currentState` without checking `_source.hasState`.
- Impact: `withTimeout` / `withCancelToken` behaves asymmetrically from `CancelGroup` cancellation, `ViewCommandContext` methods disappear across context projections, and calling a focused emitter on an unseeded machine throws `StateError`.
- Resolution condition: Unseeded `focus` emissions guard `hasState`, view context projections preserve `ViewCommandContext` or provide typed adapters, and local vs external cancellation routing is unified or explicitly separated in runner contracts.
- Evidence: Inspected `packages/dangular_state_machine/lib/src/command/command_algebra.dart` lines 333–402 and 536–598.
