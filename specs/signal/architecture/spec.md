---
type: spec
title: "Signal Architecture Specification"
description: "Package split, engine inheritance, API boundaries, and contract ownership for fp_signal and fp_listenable."
tags: [architecture, signal, listenable, dart, flutter]
---

# Signal Architecture Specification

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

The signal domain comprises two packages: `fp_signal` (pure Dart synchronous
time-axis composition) and `fp_listenable` (Flutter `ValueListenable<T>` and
widget adapter). Both packages share one rank-ordered push-pull engine owned by
`fp_signal`, stay independent of `fp_di`, `temporal_prop`, and
`temporal_prop_flutter`, isolate `temporal_prop_core/contract.dart` strictly
behind `temporal.dart` and `temporal_prop_core/runtime.dart` strictly behind
`testing.dart` (leaving core barrels untouched), and mirror the algebraic
conventions of [DI architecture](../../di/architecture/spec.md).

## Why Two Packages

Separating `fp_signal` from `fp_listenable` preserves a clean platform boundary:

- `fp_signal` owns the synchronous `Signal<T>` protocol, `MutableSignal<T>`,
  `SignalBatch`, `base` derived combinators, the push-pull DAG scheduler,
  contract-only `SignalTemporalSpec` declarations, isolated `testing.dart`
  observers, and `SignalShapeGraph`. Keeping Flutter out of `fp_signal` allows
  pure-Dart domain packages, CLI tools, and Dart VM tests to compose
  synchronous signals directly.
- `fp_listenable` owns Flutter adaptation: `SignalValueListenable<T>`,
  `*ValueListenable` subclasses, `BatchValueNotifier<T>`, `ListenableBatch`,
  bidirectional `asValueListenable()` / `asSignal()` bridges,
  `ValueShapeGraph`, `ValueListenableSelector`, and `ListenableTemporalObserver`
  in `testing.dart`.
- `fp_di` and `fp_di_flutter` depend on neither signal package; hosts compose
  them together at the application composition root when desired.

## Context & Boundaries

Source dependency direction is `host -> fp_listenable -> fp_signal -> temporal_prop_core`
(plus Flutter SDK for `fp_listenable`). Core signal and listenable barrels
(`fp_signal.dart`, `contract.dart`, `tooling.dart`, `fp_listenable.dart`) carry
zero `temporal_prop_core` imports: `temporal.dart` imports only
`package:temporal_prop_core/contract.dart` (via `fp_signal/temporal.dart`), and
`testing.dart` imports `package:temporal_prop_core/runtime.dart`. Neither
package imports internal `src/` files of another package.

```mermaid
flowchart LR
  subgraph Host["Host application"]
    App["App composition root / UI"]
  end
  subgraph Adapter["packages/fp_listenable (Flutter adapter)"]
    VL["*ValueListenable / BatchValueNotifier / ValueListenableSelector"]
    VLTool["tooling.dart (ValueShapeGraph)"]
    VLTemp["temporal.dart (Signal temporal contracts)"]
    VLTest["testing.dart (ListenableTemporalObserver)"]
  end
  subgraph Core["packages/fp_signal (Dart SDK + temporal_prop_core)"]
    Sig["Signal<T> / MutableSignal / SignalBatch / base *Signal"]
    SigTool["tooling.dart (SignalShapeGraph)"]
    SigTemp["temporal.dart (SignalTemporalSpec / SignalTemporalSpecs)"]
    SigTest["testing.dart (SignalTemporalObserver)"]
  end
  subgraph TempCore["packages/temporal_prop_core"]
    TCContract["contract.dart (TemporalSpec / Expr AST)"]
    TCRuntime["runtime.dart (TemporalMonitor / TemporalTestZone)"]
  end
  DartSDK["Dart SDK / VM"]
  FlutterSDK["Flutter SDK"]

  App -->|public API| VL
  App -->|public API| Sig
  VL -->|extends base classes| Sig
  VLTool -->|wraps| SigTool
  VLTemp -->|re-exports| SigTemp
  VLTest -->|delegates| SigTest
  SigTemp -->|imports contracts only| TCContract
  SigTest -->|feeds monitor| TCRuntime
  VL -->|implements ValueListenable / Widget| FlutterSDK
  Sig -->|runs on| DartSDK
```

| Boundary | Owns | Public entry |
|---|---|---|
| `fp_signal` | `Signal<T>`, `MutableSignal<T>`, `SignalBatch`, `BatchSignalNotifiable<T>`, `SignalBridge<T>`, `base` combinators, push-pull scheduler, `SignalShapeGraph`, plus planned `temporal.dart` (`SignalTemporalSpec`) and `testing.dart` (`SignalTemporalObserver`) | [fp_signal.dart](../../../packages/fp_signal/lib/fp_signal.dart), [contract.dart](../../../packages/fp_signal/lib/contract.dart), [tooling.dart](../../../packages/fp_signal/lib/tooling.dart), `temporal.dart` & `testing.dart` (planned) |
| `fp_listenable` | `*ValueListenable` subclasses, `BatchValueNotifier<T>`, `BatchValueNotifiable<T>`, `ListenableBatch`, `asValueListenable` / `asSignal` bridges, `ValueShapeGraph`, `ValueListenableSelector`, plus planned `temporal.dart` and `testing.dart` (`ListenableTemporalObserver`) | [fp_listenable.dart](../../../packages/fp_listenable/lib/fp_listenable.dart), [contract.dart](../../../packages/fp_listenable/lib/contract.dart), [tooling.dart](../../../packages/fp_listenable/lib/tooling.dart), `temporal.dart` & `testing.dart` (planned) |

## Public API & Engine Inheritance

1. **Structural alignment**: `SignalListener` matches `VoidCallback`, and
   `Signal<T>` (`value`, `addListener`, `removeListener`) matches Flutter
   `ValueListenable<T>`. One instance in `fp_listenable` implements both
   interfaces directly with zero forwarding overhead.
2. **Engine inheritance**: `fp_signal` declares `MutableSignal<T>`, `MapSignal`,
   `DistinctSignal`, `CombiningSignal2`..`CombiningSignal8`, `SelectSignal`,
   `BranchSignal`, `IfSignal`, and `OrElseSignal` as `base class` types.
   `fp_listenable` subclasses them and delegates `ListenableBatch` to
   `SignalBatch`, keeping one scheduler and one reference-counting mechanism.
3. **Types-only namespaces**: Every public library exports types and
   extensions only, with no top-level functions or variables. Both packages share
   the `Choice` sum convention (`SignalChoice`, `SignalLeft`, `SignalRight`)
   with `fp_di` (`DiChoice`, `DiLeft`, `DiRight`). Chaining extensions cover
   algebraic combinators and bridges (`map`, `distinct`, `zip`, `mapN`,
   `select`, `branch`, `choose`, `when`, `orElse`, `asSignal`,
   `asValueListenable`), while constructors and widgets use named configuration
   arguments (`onLeft`, `onRight`, `onTrue`, `onFalse`).
4. **Non-executing tooling**: `package:fp_signal/tooling.dart` and
   `package:fp_listenable/tooling.dart` inspect static graph shapes without
   registering upstream listeners or evaluating transform callbacks.

## Contract Ownership

| Topic | Canonical responsibility |
|---|---|
| This topic | Package split, dependency direction, engine inheritance, API conventions, and tooling boundaries (`AR-SG`) |
| [Signal core](../core/spec.md) | `Signal<T>` semantics, push-pull scheduler, `SignalBatch`, memoization, ref-counting, `SignalShapeGraph`, and cost bounds (`RT-SG`) |
| [ValueListenable adapter](../listenable/spec.md) | `*ValueListenable` types, `BatchValueNotifier`, `ListenableBatch`, bridges, `ValueShapeGraph`, and `ValueListenableSelector` (`RT-VL`) |
| [Signal temporal contracts](../temporal/spec.md) | Contract-only `temporal_prop_core` surface (`SignalTemporalSpec`), zero-runtime production isolation, and `testing.dart` temporal observers (`SG-TMP`) |
| [Formal verification](../../verification/formal/spec.md) | Pure-Dart `Listenable` model suite (`tla_port_listenable_test.dart`) and formal evidence rules |
| [Automated tests](../../verification/test/spec.md) | Workspace test, property-based law, and evidence policy |

## Verification

- <a id="v-l-ar-sg-001"></a>**V-L-AR-SG-001** — `[lint]` Package boundaries and
  types-only exports ([requirements](requirements.md#v-l-ar-sg-001)): verified via
  [`pubspec.yaml`](../../../packages/fp_signal/pubspec.yaml),
  [`fp_listenable/pubspec.yaml`](../../../packages/fp_listenable/pubspec.yaml),
  `dart analyze --fatal-infos`, and
  `dart run agents/scripts/validate_specs.dart --final`.
- <a id="v-t-ar-sg-001"></a>**V-T-AR-SG-001** — `[test]` Pure-Dart `fp_signal`
  execution on Dart VM ([requirements](requirements.md#v-t-ar-sg-001)):
  verified via `dart run agents/scripts/test_core.dart packages/fp_signal/test`.
- <a id="v-t-ar-sg-002"></a>**V-T-AR-SG-002** — `[test]` Flutter adapter reuse
  without scheduler duplication ([requirements](requirements.md#v-t-ar-sg-002)):
  verified via `flutter test packages/fp_listenable/test`.
