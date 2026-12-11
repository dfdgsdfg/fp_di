# dangular_state_machine

Pure-Dart OOP contract-first state machine engine backed by `fp_signal`, with
`StateEmitter` / `SeededStateEmitter` replay streams, `StateSelector` caching,
commands, concurrency policies, cooperative cancellation, scheduling, capability
mixins, first-class `temporal_prop` spec binding (`TemporalSpecifiable`,
`verification.dart`), and the pure-Dart `view_model.dart` sub-library.

See [specs/state_machine/core/spec.md](../../specs/state_machine/core/spec.md),
[specs/state_machine/view_model/spec.md](../../specs/state_machine/view_model/spec.md),
and [specs/state_machine/temporal/spec.md](../../specs/state_machine/temporal/spec.md)
for contracts and architecture.

## Examples

| Example | Command | Focus |
|---|---|---|
| `example/state_machine_basic.dart` | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_basic.dart` | `CommandStateMachine`, `EventPolicy.restartable`, `StateSelector` |
| `example/view_model_temporal_verification.dart` | `dart run --enable-asserts packages/dangular_state_machine/example/view_model_temporal_verification.dart` | Pure `CommandViewModel`, external `TemporalSpec`, `StateMachineVerifier` |
