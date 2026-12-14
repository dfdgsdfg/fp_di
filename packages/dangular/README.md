# dangular

Full-stack Flutter umbrella package combining `dangular_state_machine`,
`dangular_view_model`, `dangular_router`, `dangular_overlay`, `dangular_fp_di`,
`fp_di`, `fp_di_flutter`, `fp_signal`, `fp_listenable`, `fp_path`, and
`assert`-only `temporal_prop` / `temporal_prop_flutter` bindings.

- Import `package:dangular/dangular.dart` for runtime application APIs.
- Import `package:dangular/testing.dart` in tests for `StateMachineVerifier`,
  `ModelChecker`, `TemporalGenerator`, `FakeViewModel`, `TemporalTestZone`,
  and Flutter temporal matchers.

See [specs/dangular/architecture/spec.md](../../specs/dangular/architecture/spec.md),
[specs/dangular/fp_di_binding/spec.md](../../specs/dangular/fp_di_binding/spec.md),
and [specs/dangular/temporal_binding/spec.md](../../specs/dangular/temporal_binding/spec.md)
for contracts and architecture.

## Examples

| Example | Focus | Test |
|---|---|---|
| `example/main.dart` | Single-import production stack (`ScopeProvider`, `DiViewModelScope`, `RouterStateMachine`, `OverlayHostView`) plus test-attached `TemporalViewModelScope` and `StateMachineVerifier` in `example_test.dart` | `flutter test packages/dangular/test/example_test.dart` |
| `example/session_scope.dart` | `FpDiSessionRouterController`, `ScopeProvider.listenable`, and per-session `DiViewModelScope` disposal | `flutter test packages/dangular/test/example_test.dart` |
| `example/supervisor_session_router.dart` | `SwitchingRouter` + `FpDiSessionRouterController`, `ScopeBoundary` decoration, `stateMachineComponent` session router, and pre-login deep-link replay | `flutter test packages/dangular/test/example_test.dart` |
