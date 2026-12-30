# Changelog

## Unreleased

- Aligned with `dangular_state_machine` Alternative A naming: `CommandPolicy`,
  `CommandLane`, and `DispatchPolicy` (folding `cancelGroups` and
  `cancelsGroups` under `dispatch:`) across examples, tests, and docs.

## 0.1.0

- Initial public release of `dangular_view_model` over
  `dangular_state_machine: ^0.1.0`, `fp_key_flutter: ^0.2.0`,
  `fp_listenable: ^0.5.0`, and `temporal_prop_core: ^0.1.2`.
- Added `CommandViewModel`, `ViewCommand`, `ViewChannels`, `TransitionStatus`,
  `ListenableStateEmitter`, and `ViewCommandContextAlgebra` preserving
  `ViewCommandContext` across command lifts.
- Added provider-free Flutter widgets: `ViewModelScope` (`create` and
  caller-owned `.value`), `context.vmOf<VM>()`, `context.readVm<VM>()`,
  `ViewModelNotificationListener`, and `ViewEventTransformBuilder`.
- Added `FakeViewModel` for deterministic widget testing with
  `ListenableBatch.run` parity and inner `CompletableEvent` settlement.
- Added `ViewModelSupervisor` keeping state, transition, and notification
  channels stable across child rotations, rollbacks, and `reboot`.
- Split entry points into `dangular_view_model.dart`, `contract.dart`,
  `temporal.dart`, and `testing.dart`.
