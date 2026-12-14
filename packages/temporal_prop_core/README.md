# temporal_prop_core

Minimal, zero-dependency pure-Dart temporal contracts and `assert`-guarded runtime monitor for library authors.
Verification harnesses (`ModelChecker`, PBT, benchmarks, `temporal_hunt`) and full guides live in [`temporal_prop`](https://pub.dev/packages/temporal_prop).

## Usage

Add `temporal_prop_core` to runtime `dependencies:` and `temporal_prop` to `dev_dependencies:`:

```yaml
dependencies:
  temporal_prop_core: ^0.1.0

dev_dependencies:
  temporal_prop: ^0.1.2
```

## Entry Points

| Library | Role |
|---|---|
| `package:temporal_prop_core/contract.dart` | Pure contracts (`TemporalSpec`, `TemporalSnapshot`, `TraceRingBuffer`, `TemporalViolation`) |
| `package:temporal_prop_core/temporal_prop_core.dart` | Contracts + `assert`-guarded monitor (`TemporalMonitor`, `TemporalRegistry`, `TemporalHostMixin`, `TemporalTestZone`) |

Granular barrels (`formula.dart`, `trace.dart`, `runtime.dart`) are also exported for selective imports.
See [example/example.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_core/example/example.dart) and [Contracts & AOT Tree-Shaking](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/contracts_and_treeshaking.md) for embedding and testing rules; monitoring stays off outside `TemporalTestZone` unless enabled via `TemporalRegistry.enabled = true` or `--dart-define=TEMPORAL_PROP_ENABLED=true`.
