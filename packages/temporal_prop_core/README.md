# temporal_prop_core

Zero-dependency pure-Dart temporal contracts and opt-in `assert`-guarded runtime monitoring extracted from [`temporal_prop`](https://pub.dev/packages/temporal_prop).

Use `temporal_prop_core` in your library or app `dependencies:` when you want first-class temporal specifications and debug runtime checks without pulling in test runners, model checking, PBT, or benchmark harnesses (`dev_dependencies: temporal_prop`).

## Entry Points

| Library | Contents | Intended Use |
|---|---|---|
| `package:temporal_prop_core/contract.dart` | `TemporalSpec`, `TemporalExpr`, `TemporalProperty`, `TemporalSnapshot`, `TraceRingBuffer`, `TemporalViolation` | Pure declarative contracts (zero runtime monitor code) |
| `package:temporal_prop_core/temporal_prop_core.dart` | `contract.dart` + `TemporalMonitor`, `TemporalSpecRuntime.createMonitor`, `TemporalRegistry`, `TemporalHostMixin`, `TemporalTestZone`, `PastEvaluator` | Live `assert`-guarded instrumentation in libraries & ViewModels |
| `package:temporal_prop_core/formula.dart`, `trace.dart`, `runtime.dart` | Granular barrels for targeted imports | Selective re-exports |

## Quickstart

### 1. Declare pure contracts (`contract.dart`)

```dart
import 'package:temporal_prop_core/contract.dart';

typedef SessionState = ({bool open, int pending});
typedef SessionSpec = TemporalSpec<SessionState, void, String, void, void>;

final SessionSpec sessionSpec = SessionSpec.all([
  SessionSpec.invariant(
    'NonNegativePending',
    holds: (s) => s.state!.pending >= 0,
  ),
  SessionSpec.leadsTo(
    'CloseDrainsPending',
    trigger: (s) => !s.state!.open,
    target: (s) => s.state!.pending == 0,
  ),
]);
```

### 2. Instrument a host with `TemporalHostMixin` (`temporal_prop_core.dart`)

```dart
import 'package:temporal_prop_core/temporal_prop_core.dart';

final class SessionHost with TemporalHostMixin<SessionState, void, String, void, void> {
  SessionHost() {
    initTemporalMonitor(initialState: _state);
  }

  SessionState _state = (open: true, pending: 0);

  @override
  TemporalSpec<SessionState, void, String, void, void> get temporalSpec => sessionSpec;

  void addWork() {
    _state = (open: _state.open, pending: _state.pending + 1);
    recordTemporal((m) => m.onStateChange(_state, event: 'AddWork'));
  }

  void dispose() {
    _state = (open: false, pending: 0);
    recordTemporal((m) => m.onStateChange(_state, event: 'Close'));
    disposeTemporalMonitor();
  }
}
```

Outside `TemporalTestZone`, `TemporalRegistry` defaults to `false`; set `TemporalRegistry.enabled = true` or pass `--dart-define=TEMPORAL_PROP_ENABLED=true` to monitor live debug builds. In tests, add `temporal_prop` to `dev_dependencies:` to run `ModelChecker`, `temporalPropertyTest`, and `temporal_hunt`.
