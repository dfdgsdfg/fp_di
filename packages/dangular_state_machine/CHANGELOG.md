# Changelog

## 0.1.0

- Initial public release of `dangular_state_machine` over `fp_cancel: ^0.2.0`,
  `fp_key: ^0.1.1`, `fp_signal: ^0.5.0`, `temporal_prop_core: ^0.1.2`, and
  `temporal_prop: ^0.1.4`.
- Added pure-Dart `CommandStateMachine`, `Command`, `StateEmitter`,
  `SeededStateEmitter`, `StateSelector`, `EventPolicy` (`inline`,
  `concurrent`, `sequential`, `restartable`, `droppable`, debounced policies),
  and observer error isolation.
- Added two-axis coordination (`ExecutionLane`, `CancelGroup`,
  `CommandCoordination` barriers, `dropWhile*`, and `cancelAndAwaitGroups`),
  `CommandPlan` vertical sequential orchestration with `recover` and `ensure`,
  and cooperative `CancelToken` propagation with `cancelTokenWhen`.
- Added `CommandAlgebra` (`focusState`, `contramapEvent`, `filterEvent`,
  `withTimeout`) with scope-boundary local-cancel routing and unseeded focus
  guards, plus capability mixins (`ExternalChannelMixin`, `PeriodicEventMixin`,
  `ShadowStateMixin`).
- Added `SupervisorPlan`, `StateMachinePlanKeySource`, and
  `StateMachineSupervisor` with atomic rollback, `reboot`, `resync`, and
  `fromSignal` lifecycle tracking.
- Split entry points into `dangular_state_machine.dart`, `contract.dart`,
  `temporal.dart`, `testing.dart`, and `verification.dart` so release builds
  tree-shake unreferenced temporal specs, observers, and model-checking tools.
