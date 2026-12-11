# dangular_state_machine

Pure-Dart OOP contract-first state machine engine backed by `fp_signal`, with
`StateEmitter` / `SeededStateEmitter` replay streams, `StateSelector` caching,
commands, concurrency policies, cooperative cancellation, scheduling, capability
mixins, and the pure-Dart `view_model.dart` sub-library.

See [specs/state_machine/core/spec.md](../../specs/state_machine/core/spec.md)
and [specs/state_machine/view_model/spec.md](../../specs/state_machine/view_model/spec.md)
for contracts and architecture.
