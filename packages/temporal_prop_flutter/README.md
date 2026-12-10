# temporal_prop_flutter — Flutter bindings and models for temporal_prop

`temporal_prop_flutter` connects Flutter widget lifecycle phases, `Zone` async
timers and microtasks, and `flutter_test` matchers to `TemporalSpec` monitors.
All observers and zones attach inside `assert` blocks, so release builds strip
monitoring overhead.

## Features

- **Batteries-included Flutter native temporal models.** Explore pure-Dart
  models for widget trees, element lifecycles, frame scheduling, and
  gesture/pointer/focus flows (`package:temporal_prop_flutter/models.dart`) with
  `ModelChecker` without launching the Flutter engine.
- **Live widget and app-lifecycle temporal bindings.** Feed
  `WidgetRenderPhase`, `AppLifecyclePhase`, and route visibility from widgets
  into host `TemporalMonitor` instances through `TemporalWidgetScope` and
  `TemporalWidgetObserver`.
- **Zone-tracked async timers and microtasks.** Capture pending timers and
  microtasks with `TemporalAsyncZone` so leaked timers and `within` timeouts fail
  deterministically under `flutter_test` and `FakeAsync`.
- **Zero-cost in release builds.** Observers and async zones attach inside
  `assert` blocks so release Flutter builds strip monitoring overhead.

## Entry points

| Library | Exports |
|---|---|
| `package:temporal_prop_flutter/temporal_prop_flutter.dart` | `TemporalWidgetObserver`, `TemporalWidgetScope`, `TemporalAsyncZone`, and test matchers |
| `package:temporal_prop_flutter/models.dart` | Pure-Dart models (`FlutterWidgetModel`, `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, `GesturePointerFocusModel`) |

## Quickstart

Wrap a widget subtree with `TemporalWidgetScope` and run work inside
`TemporalAsyncZone`:

```dart
import 'package:flutter/widgets.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

Widget buildScopedHost(Object host, WidgetBuilder builder) {
  return TemporalWidgetScope<int, void, String, void, void>(
    host: host,
    builder: (context) => TemporalAsyncZone.run<Widget, int, void, String, void, void>(
      host,
      () => builder(context),
    ),
  );
}
```

Use `TemporalWidgetObserver` to feed `WidgetRenderPhase`, `AppLifecyclePhase`,
and route visibility into the host `TemporalMonitor`. Use `TemporalAsyncZone`
in widget tests with `FakeAsync` so leaked timers fail determinism checks
immediately.

## Examples

| File | Description |
|---|---|
| [main.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/example/main.dart) | Counter widget wired with `TemporalSpec`, `TemporalWidgetScope`, and `TemporalAsyncZone` |

## Documentation

Read the
[temporal architecture spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/temporal/architecture/spec.md)
for adapter contracts and Flutter model boundaries.
