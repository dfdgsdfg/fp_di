# dangular_state_machine

Pure-Dart OOP contract-first state machine engine backed by `fp_signal`, with
`StateEmitter` / `SeededStateEmitter` replay streams, `StateSelector` caching,
`on(command)` registration, concurrency policies, cooperative cancellation,
scheduling, capability mixins, `SupervisorPlan` / `StateMachineSupervisor`
lifecycle orchestration, and three-barrel `temporal_prop_core` spec
integration (`temporal.dart`, `testing.dart`, `verification.dart`).

See [specs/state_machine/core/spec.md](../../specs/state_machine/core/spec.md),
[specs/state_machine/supervisor/spec.md](../../specs/state_machine/supervisor/spec.md),
and [specs/state_machine/temporal/spec.md](../../specs/state_machine/temporal/spec.md)
for contracts and architecture.

## Examples

| Example | Command | Focus |
|---|---|---|
| `example/state_machine_basic.dart` | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_basic.dart` | `CommandStateMachine`, `on(command)`, `EventPolicy.restartable`, `StateSelector` |
| `example/state_machine_lanes_and_coordination.dart` | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_lanes_and_coordination.dart` | `ExecutionLane`, `CancelGroup`, coordination barriers, `EventPolicy.droppable`, `CommandObserver` |
| `example/state_machine_cancellation_and_algebra.dart` | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_cancellation_and_algebra.dart` | `CommandAlgebra` (`focusState`, `contramapEvent`, `withTimeout`), `SignalCancelBridge`, `parentCancelToken`, `PeriodicEventMixin`, `ShadowStateMixin` |
| `example/state_machine_supervisor.dart` | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_supervisor.dart` | `SupervisorPlan` (`product`, `toMermaid`), `StateMachinePlanKeySource`, `StateMachineSupervisor` atomic rollback, `reboot`, `fromSignal`, `disposeBeforeCreate` |
| `example/state_machine_temporal_verification.dart` | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_temporal_verification.dart` | Pure `CommandStateMachine`, external `TemporalSpec`, `StateMachineVerifier` |
