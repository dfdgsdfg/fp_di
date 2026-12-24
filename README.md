# dangular

[![CI](https://github.com/dfdgsdfg/fp_di/actions/workflows/ci.yml/badge.svg)](https://github.com/dfdgsdfg/fp_di/actions/workflows/ci.yml)

Algebraic Dart and Flutter architecture stack covering command state machines, supervised lifecycles, provider-free view models, queued routing, declarative overlays, lifecycle-aware dependency injection, synchronous reactive signals, boundary identity keys, cooperative cancellation, and temporal verification.

Start with [`dangular` Umbrella](packages/dangular/README.md), [Dangular Architecture](specs/dangular/architecture/spec.md), [Specifications](specs/spec.md), [Algebraic Architecture](specs/algebra/spec.md), [Formal Verification](specs/verification/formal/spec.md), [`fp_di` Motivation](packages/fp_di/doc/motivation.md), or [Agent Setup](agents/README.md).

## Package Map

### Dangular Architecture Stack

| Package | Path | Platform | Responsibility | Docs & Spec |
|---|---|---|---|---|
| `dangular_state_machine` | [`packages/dangular_state_machine`](packages/dangular_state_machine) | Dart | Command state machine, `SupervisorPlan`, `StateMachinePlanKeySource`, `StateMachineSupervisor`, and `verification.dart` | [README](packages/dangular_state_machine/README.md) · [Spec](specs/state_machine/core/spec.md) · [Supervisor](specs/state_machine/supervisor/spec.md) |
| `dangular_view_model` | [`packages/dangular_view_model`](packages/dangular_view_model) | Flutter | `CommandViewModel`, `ViewModelSupervisor`, `ViewModelScope`, `fp_listenable` bindings | [README](packages/dangular_view_model/README.md) · [Spec](specs/state_machine/view_model/spec.md) |
| `dangular_router` | [`packages/dangular_router`](packages/dangular_router) | Flutter | Queued `RouterStateMachine`, `RouterSupervisor`, `SwitchingRouter`, `Parse -> Resolve -> Apply`, session proxy | [README](packages/dangular_router/README.md) · [Spec](specs/router/core/spec.md) |
| `dangular_overlay` | [`packages/dangular_overlay`](packages/dangular_overlay) | Flutter | Declarative overlay lanes, priority scheduler, router mediator | [README](packages/dangular_overlay/README.md) · [Spec](specs/router/overlay/spec.md) |
| `dangular_fp_di` | [`packages/dangular_fp_di`](packages/dangular_fp_di) | Dart | Pure-Dart `fp_di` lifecycle and reactive key bindings | [README](packages/dangular_fp_di/README.md) · [Spec](specs/dangular/fp_di_binding/spec.md) |
| `dangular` | [`packages/dangular`](packages/dangular) | Flutter | Full-stack umbrella integrating `dangular_*`, `fp_di_flutter`, and `temporal_prop_flutter` | [README](packages/dangular/README.md) · [Spec](specs/dangular/architecture/spec.md) |

### Foundations

| Package | Path | Platform | Responsibility | Docs & Spec |
|---|---|---|---|---|
| `fp_key` | [`packages/fp_key`](packages/fp_key) | Dart | Zero-dependency boundary `IdentityKey` ADT (`ValueIdentityKey`, `ObjectIdentityKey`, `UniqueIdentityKey`, `ScopedIdentityKey`, `TypedIdentityKey`) and `/` free monoid | [README](packages/fp_key/README.md) · [Spec](specs/key/core/spec.md) |
| `fp_key_flutter` | [`packages/fp_key_flutter`](packages/fp_key_flutter) | Flutter | `IdentityKey` → `LocalKey` projection and unwrapping (`toLocalKey`, `tryToIdentityKey`) excluding `GlobalKey` | [README](packages/fp_key_flutter/README.md) · [Spec](specs/key/core/spec.md) |
| `fp_di` | [`packages/fp_di`](packages/fp_di) | Dart | Algebraic, lifecycle-aware DI runtime | [README](packages/fp_di/README.md) · [Motivation](packages/fp_di/doc/motivation.md) · [Spec](specs/di/lifecycle/spec.md) |
| `fp_di_flutter` | [`packages/fp_di_flutter`](packages/fp_di_flutter) | Flutter | Widget-tree scope publication (`ScopeProvider`, `ScopeBuilder`, `ScopeBoundary`) | [README](packages/fp_di_flutter/README.md) · [Spec](specs/di/architecture/spec.md) |
| `fp_signal` | [`packages/fp_signal`](packages/fp_signal) | Dart | Synchronous time-axis signals, selective algebra, atomic batches, static DAG tooling | [README](packages/fp_signal/README.md) · [Spec](specs/signal/core/spec.md) |
| `fp_listenable` | [`packages/fp_listenable`](packages/fp_listenable) | Flutter | `ValueListenable` adapter over `fp_signal` and selector widget | [README](packages/fp_listenable/README.md) · [Spec](specs/signal/listenable/spec.md) |
| `fp_cancel` | [`packages/fp_cancel`](packages/fp_cancel) | Dart | Zero-dependency cooperative cancellation lattice (`CancelToken`), `CancelScope`, `CancelTask` | [README](packages/fp_cancel/README.md) · [Spec](specs/cancel/core/spec.md) |
| `fp_path` | [`packages/fp_path`](packages/fp_path) | Dart | Zero-dependency sealed `RouteablePath` ADT, typed codecs, URI parser | [README](packages/fp_path/README.md) · [Spec](specs/path/core/spec.md) |

### Temporal Verification

| Package | Path | Platform | Responsibility | Docs & Spec |
|---|---|---|---|---|
| `temporal_prop_core` | [`packages/temporal_prop_core`](packages/temporal_prop_core) | Dart | Zero-dependency temporal contracts (`TemporalSpec`, ptLTL AST) and `assert`-only runtime monitor | [README](packages/temporal_prop_core/README.md) · [Spec](specs/temporal/monitor/spec.md) |
| `temporal_prop` | [`packages/temporal_prop`](packages/temporal_prop) | Dart | Stateful/stateless PBT, Rose-tree `Gen`, BFS/Tarjan-SCC `ModelChecker`, spec-to-model bridge, benchmarks | [README](packages/temporal_prop/README.md) · [Spec](specs/temporal/architecture/spec.md) |
| `temporal_prop_flutter` | [`packages/temporal_prop_flutter`](packages/temporal_prop_flutter) | Flutter | Widget lifecycle observer, async zone tracker, `widget_test` matchers | [README](packages/temporal_prop_flutter/README.md) · [Spec](specs/temporal/architecture/spec.md) |

### Experimental & Examples

| Package / Example | Path | Platform | Responsibility | Docs & Spec |
|---|---|---|---|---|
| `fp_di_fpdart` | [`packages/fp_di_fpdart`](packages/fp_di_fpdart) | Dart (experimental) | Standalone fpdart static component graph runtime | [README](packages/fp_di_fpdart/README.md) |
| `fp_di_devtools` | [`packages/fp_di_devtools`](packages/fp_di_devtools) | Flutter (experimental) | DevTools scope and node inspector extension | [README](packages/fp_di_devtools/README.md) · [Spec](specs/di/devtools/spec.md) |
| `membership_episode_example` | [`examples/membership_episode_example`](examples/membership_episode_example) | Dart | Composed `TemporalSpec` PBT and model-checking example | [Tests](examples/membership_episode_example/test) |

## Development

```sh
flutter pub get
dart analyze
dart run agents/scripts/check_boundaries.dart
dart run agents/scripts/validate_specs.dart --final
dart run agents/scripts/check_vocabulary.dart --prose
```

See [`AGENTS.md`](AGENTS.md#verification) for the full per-package test and verification matrix.
