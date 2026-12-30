# Changelog

## 0.2.1

- Added `LaneQueueBehavior` (`enqueue`, `dropIfBusy`, `replaceQueued`) and
  virtual hooks `eventCancelToken(E event)` and `laneQueueBehavior(E event)`
  on `CommandStateMachine` for fixed-lane queue admission and per-event
  cancellation without dual queues.
- Added the eighth coordination safety invariant `lane_queue_non_preemption`
  (`CoordinationLaneQueueReplaced`) to `buildCoordinationTemporalSpec` and
  `CoordinationTemporalObserver`.
- Fixed synchronous `dispose()` inside `StateMachineObserver.onEvent` (or
  event-routing hooks) so unstarted events settle at most once and debounced
  commands never arm timers after disposal.

## 0.2.0

- **Breaking:** Rename `EventPolicy` to `CommandPolicy`, `EventPolicyKind` to
  `CommandPolicyKind`, `ExecutionLane` to `CommandLane`, and
  `CommandCoordination` to `DispatchPolicy`.
- **Breaking:** Fold `cancelGroups` and `cancelsGroups` into `DispatchPolicy`
  (with `DispatchPolicy.cancelGroups` and `DispatchPolicy.cancelsGroups`) and
  replace separate `cancelGroups:`, `cancelsGroups:`, and `coordination:`
  parameters on `on`, `onDelegated`, `onPlan`, and `runPlan` with
  `DispatchPolicy dispatch = const DispatchPolicy.none()`.
- Added `UnstartedEventReason` and `onUnstartedEventSettled` on
  `CommandStateMachine` and `StateMachineSupervisor`, plus the
  `event_conservation` temporal safety invariant.
- Fixed `CommandPlan.dispatch` to settle `CompletableEvent` completers across
  completion, failure, drop, unhandled, and cancellation paths.

## 0.1.0

- Initial public release of `dangular_state_machine` over `fp_cancel: ^0.2.1`,
  `fp_key: ^0.1.2`, `fp_signal: ^0.5.1`, and `temporal_prop_core: ^0.1.2`.
- Added pure-Dart `CommandStateMachine`, `Command`, `StateEmitter`,
  `SeededStateEmitter`, `StateSelector`, `EventPolicy` (`inline`,
  `concurrent`, `sequential`, `restartable`, `droppable`, debounced policies),
  and observer error isolation.
- Added two-axis coordination (`ExecutionLane`, `CancelGroup`,
  `CommandCoordination` barriers, `dropWhile*`, and `cancelAndAwaitGroups`),
  `CommandPlan` vertical sequential orchestration with `recover` and `ensure`,
  and cooperative `CancelToken` propagation with `cancelTokenWhen`.
- Added `CommandAlgebra` (`focusState`, `contramapEvent`, `withPolicy`,
  `withTimeout`) with scope-boundary local-cancel routing and unseeded focus
  guards, plus capability mixins (`ExternalChannelMixin`, `PeriodicEventMixin`,
  `ShadowStateMixin`).
- Added `SupervisorPlan`, `StateMachinePlanKeySource`, and
  `StateMachineSupervisor` with atomic rollback, `reboot`, `resync`, and
  `fromSignal` lifecycle tracking.
- Split entry points into `dangular_state_machine.dart`, `contract.dart`,
  `temporal.dart`, and `testing.dart` so release builds tree-shake
  unreferenced temporal specs and observers.
