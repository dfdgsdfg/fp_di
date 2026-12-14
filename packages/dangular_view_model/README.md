# dangular_view_model

Provider-free Flutter `ViewModel` engine (`CommandViewModel`, `ViewCommand`,
`FakeViewModel`) and UI bindings built over `dangular_state_machine` and
`fp_listenable`, providing `ListenableStateEmitter`, `registerNotifier`,
`ViewModelScope` (`vmOf` / `readVm`), `ViewModelNotificationListener`, and
`ViewEventTransformBuilder`.

See [specs/state_machine/view_model/spec.md](../../specs/state_machine/view_model/spec.md)
for contracts and architecture.

## Examples

| Example | Focus | Test |
|---|---|---|
| `example/main.dart` | `ViewModelScope`, `selectListenable`, `ViewModelNotificationListener` | `flutter test packages/dangular_view_model/test/example_test.dart` |
| `example/search_transform.dart` | `ViewEventTransformBuilder.debounceDistinct` with `CommandViewModel` | `flutter test packages/dangular_view_model/test/example_test.dart` |
| `example/media_coordination.dart` | `ExecutionLane`, `CancelGroup` barriers, `restartable`/`droppable`, `parentCancelToken` | `flutter test packages/dangular_view_model/test/example_test.dart` |
