# dangular_view_model

Provider-free Flutter bindings for `dangular_state_machine/view_model.dart` over
`fp_listenable`, providing `ViewModelScope` (`vmOf` / `readVm`), `StateSource` /
`SeededStateSource` `.listenable` and `StateSelector` bridges,
`ViewModelNotificationListener`, and `ViewEventTransformBuilder`.

See [specs/state_machine/view_model/spec.md](../../specs/state_machine/view_model/spec.md)
for contracts and architecture.

## Examples

| Example | Focus | Test |
|---|---|---|
| `example/main.dart` | `ViewModelScope`, `selectListenable`, `ViewModelNotificationListener` | `flutter test packages/dangular_view_model/test/example_test.dart` |
| `example/search_transform.dart` | `ViewEventTransformBuilder.debounceDistinct` with `CommandViewModel` | `flutter test packages/dangular_view_model/test/example_test.dart` |
