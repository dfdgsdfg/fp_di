# dangular_state_machine

Pure-Dart OOP contract-first state machine engine backed by `fp_signal`, with
`StateEmitter` / `SeededStateEmitter` replay streams, `StateSelector` caching,
`on(command)` registration, concurrency policies, cooperative cancellation,
scheduling, capability mixins, and three-barrel `temporal_prop_core` spec
integration (`temporal.dart`, `testing.dart`, `verification.dart`).

See [specs/state_machine/core/spec.md](../../specs/state_machine/core/spec.md)
and [specs/state_machine/temporal/spec.md](../../specs/state_machine/temporal/spec.md)
for contracts and architecture.

## Examples

| Example | Command | Focus |
|---|---|---|
| `example/state_machine_basic.dart` | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_basic.dart` | `CommandStateMachine`, `on(command)`, `EventPolicy.restartable`, `StateSelector` |
| `example/state_machine_temporal_verification.dart` | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_temporal_verification.dart` | Pure `CommandStateMachine`, external `TemporalSpec`, `StateMachineVerifier` |
