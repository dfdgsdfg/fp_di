---
type: spec
title: "Temporal Modules and Model Packs — Spec"
description: "Three-tier taxonomy (core Dart stdlib, external @types-style model packs, first-party self-bundled modules), TemporalPackDescriptor SPI, module catalog with profiles and invariants, and single-package models.dart vs runtime-probe sub-library split."
tags: [temporal, modules, stdlib, model-packs, verification, flutter]
---

# Temporal Modules and Model Packs — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`temporal_prop` organizes reusable `TemporalModule` definitions into three tiers modeled after TypeScript's type distribution model: built-in Dart stdlib modules in `temporal_prop/stdlib.dart` (Tier 1), external `@types`-style model packs bundled as one package per target with a pure-Dart `models.dart` sub-library alongside `assert`-only runtime probes plus pure-Dart reference protocol packs in `temporal_prop/packs.dart` (Tier 2), and first-party self-bundled verification modules inside workspace packages (Tier 3). Each module exposes finite value-equal state, coarse/detailed abstraction profiles, explicit `WF`/`SF` fairness, and self-describing `TemporalPackDescriptor` metadata.

This design fulfills [the temporal modules requirements](requirements.md), records durable choices in [the decision log](log.md), and aligns with [Project architecture](../architecture/spec.md), [Verification checker](../checker/spec.md), [Spec-to-model bridge](../bridge/spec.md), and [State machine temporal verification](../../state_machine/temporal/spec.md).

## Context & Boundaries

C4 component view inside a **Dart VM test runner or debug Flutter application isolate**. Pure-Dart model layers from Tier 1 and Tier 2 compose into `ComposedSystem` and `ModelChecker` without initializing widget bindings, while optional runtime probes attach inside `assert(...)` blocks during `testWidgets` and debug runs.

```mermaid
flowchart LR
  subgraph Tier1["Tier 1: temporal_prop/stdlib.dart (Zero Deps)"]
    t1Async["DartAsyncModel"]
    t1Stream["StreamResourceModel"]
    t1Med["MediationChannelModel"]
  end

  subgraph Tier2["Tier 2: External Model Packs (@types pattern)"]
    t2Packs["temporal_prop/packs.dart: NetworkCacheRetryModel, MediaPlaybackSessionModel"]
    subgraph fltPack["temporal_prop_flutter (Single Flutter Pack)"]
      t2FltModels["lib/models.dart (Zero flutter/dart:ui imports)"]
      t2FltProbes["lib/temporal_prop_flutter.dart (Assert-only Probes)"]
    end
  end

  subgraph Tier3["Tier 3: First-Party Verification Sub-Libraries"]
    t3Sm["dangular_state_machine/verification.dart: CommandConcurrencyModel"]
    t3Nav["dangular_router + dangular_overlay: NavigationOverlayModel"]
    t3Di["fp_di: ScopeSessionModel"]
  end

  MC["ComposedSystem + ModelChecker"]
  Mon["TemporalMonitor + TemporalTestZone (Assert-Only Runtime)"]

  Tier1 --> MC
  t2Packs --> MC
  t2FltModels --> MC
  Tier3 --> MC
  t2FltProbes --> Mon
  Tier3 -.->|optional runtime specs| Mon
```

### Three-Tier Ownership Mapping

| Tier | TypeScript Analogy | Package / Entry Point | Runtime Dependencies | Target Consumers |
|---|---|---|---|---|
| **Tier 1 (Core Stdlib)** | `lib.es*.d.ts` | `packages/temporal_prop/lib/stdlib.dart` | None (Dart SDK only) | All Dart and Flutter verification targets |
| **Tier 2 (External Packs)** | `@types/*` | One package `temporal_prop_<target>` exposing `models.dart` + root runtime barrel (plus pure-Dart reference packs in `temporal_prop/packs.dart`) | `temporal_prop` + target SDK (with `lib/src/models/` free of SDK imports) | Apps verifying Flutter or third-party packages via `dev_dependencies` |
| **Tier 3 (First-Party)** | Library-bundled `.d.ts` | `verification.dart` sub-library of `dangular_state_machine`, `dangular_router` / `dangular_overlay`, `fp_di` | Owning package + `temporal_prop` | Teams using first-party workspace engines |

## Constraints & Solution Strategy

1. **Single-Package `models.dart` Sub-Library for External Packs**:
   - Splitting Flutter models into a separate `temporal_prop_flutter_model` package multiplies manifests and version coupling for users who already depend on Flutter and run `flutter test`.
   - Instead, each Tier 2 pack ships as **one package** (`temporal_prop_<target>`), isolating pure-Dart `TemporalModule` declarations under `lib/models.dart` (`lib/src/models/`, zero `package:flutter` or `dart:ui` imports) so plain `test(...)` runs under `flutter test` execute `ModelChecker` at Dart VM speed without booting widget bindings.
   - Zero-dependency generic protocol packs (`NetworkCacheRetryModel`, `MediaPlaybackSessionModel`) ship in `package:temporal_prop/packs.dart` so pure-Dart VM packages can import them directly under `dart test`.
2. **Transitional Boundary for `FlutterWidgetModel`**:
   - `FlutterWidgetModel` remains exported by `temporal_prop/stdlib.dart` for pure-Dart backward compatibility (`examples/membership_episode_example`) while `package:temporal_prop_flutter/models.dart` re-exports it alongside `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, and `GesturePointerFocusModel`.
3. **Finite Abstraction Boundary for Render Trees**:
   - Explicit-state BFS models **MUST NOT** encode `RenderObject` box constraints, pixel coordinates, or arbitrary child trees because state counts explode immediately.
   - Finite Flutter modules model only `FrameSchedulerPhase`, dirty bits (`needsBuild`, `needsLayout`, `needsPaint`), `Ticker` activity, `Element` mount/`deactivate`/`activate`/`unmount` lifecycles, and pointer/focus states; concrete widget tree and layout verification runs in `testWidgets` via runtime probes.
4. **Uniform `Profile` + `WF`/`SF` Discipline**:
   - Every module declares a coarse profile (minimum states for product composition) and a detailed profile (interleaving queues, frames, or reordering), and pairs every liveness obligation with explicit `WF` or `SF` fairness constraints.

## Building Blocks

### 1. Pack & Module SPI (`temporal_prop/stdlib.dart` & `temporal_prop/tooling.dart`)

- `abstract class TemporalModule<S>` (existing contract in [`composed_system.dart`](../../../packages/temporal_prop/lib/src/stdlib/composed_system.dart)) remains the composition primitive across all three tiers.
- `enum TemporalModuleTier { coreStdlib, externalPack, firstPartyBundled }` classifies pack ownership.
- `final class TemporalModuleDescriptor` records `moduleName`, `stateTypeName`, `profiles` (`List<String>`), `invariantNames` (`List<String>`), and `livenessNames` (`List<String>`).
- `final class TemporalPackDescriptor` declares `id` (package name), `targetPackage`, `targetVersionConstraint`, `tier`, and `modules` (`List<TemporalModuleDescriptor>`).
- `tooling.dart` exports `inspectTemporalPack(TemporalPackDescriptor pack)`, `temporalPackToJson(TemporalPackDescriptor pack)`, and `temporalPacksToMermaid(List<TemporalPackDescriptor> packs)` for non-executing catalog generation.

### 2. Tier 1 — Core Dart Stdlib Catalog (`packages/temporal_prop/lib/src/stdlib/`)

| Module | Status | Coarse Profile | Detailed Profile | Modeled State | Built-in Invariants & Liveness |
|---|---|---|---|---|---|
| `DartAsyncModel` | `implemented` | `AsyncProfile.awaitOnly` | `AsyncProfile.eventLoop` | `pendingTasks`, `canceledTokens`, `microtaskQueue`, `eventQueue`, `activeTimers`, `activeSubscriptions` | `boundedMicrotaskQueue`, `microtaskQueueDrains` (with `WF(drainMicrotask)`, `WF(drainEvent)`) |
| `StreamResourceModel` | `implemented` | `StreamProfile.lifecycleOnly` | `StreamProfile.bufferedPause` | `kind` (`singleSubscription`/`broadcast`), `phase` (`open`/`paused`/`canceled`/`closed`), `activeListeners`, `bufferedEvents`, `controllerDisposed`, `addedAfterClose` | `noAddAfterClose`, `boundedPauseBuffer`, `noSubscriptionLeakOnDispose`, `bufferedEventsDrainOnResume` (`WF(drainBuffered)`) |
| `MediationChannelModel` | `implemented` | `MediationProfile.fifo` | `MediationProfile.reorderedAndStale` | `inFlightRequests`, `pendingReplies`, `activeSession` (monotonic `generation`) | `fifo` head-only consumption; stale-generation callback & unsolicited `authRequired` injection |

### 3. Tier 2 — External `@types`-Style Model Packs

#### Flutter Model Pack (`packages/temporal_prop_flutter/lib/models.dart`)

| Module | Status | Coarse Profile | Detailed Profile | Modeled State | Built-in Invariants & Liveness |
|---|---|---|---|---|---|
| `FlutterWidgetModel` | `implemented` (re-exported from `stdlib.dart`) | `WidgetProfile.mountDispose` | `WidgetProfile.frameAndApp` | `renderPhase`, `appLifecycle`, `routePhase`, `paramKey`, `syncEmitDuringBuild`, `updateAfterDispose` | `noSyncEmitDuringBuild`, `noUpdateAfterDispose` |
| `ElementTreeLifecycleModel` | `implemented` | `ElementProfile.mountUnmount` | `ElementProfile.reparentAndInherited` | `phase` (`unmounted`, `active`, `deactivated`, `disposed`), `dirty`, `dependencyVersion`, `subscribedVersion`, `activeDependencySubscriptions`, `usedAfterDeactivate` | `noUseAfterDeactivate`, `noDuplicateDependencySubscription`, `noSubscriptionLeakOnDispose`, `dirtyElementRebuilds` (`WF(rebuild)`) |
| `FlutterFrameSchedulerModel` | `implemented` | `SchedulerProfile.framePhases` | `SchedulerProfile.withTickers` | `phase` (`idle`, `transientCallbacks`, `midFrameMicrotasks`, `persistentCallbacks`, `postFrameCallbacks`), `needsBuild`, `needsLayout`, `needsPaint`, `tickerPhase`, `hostDisposed`, `appPausedOrCovered`, `setStateInPersistentCallbacks` | `noSetStateInPersistentCallbacks`, `noLeakedTickerOnDispose`, `tickerMutedWhilePausedOrCovered`, `frameCompletesToIdle` (`WF`) |
| `GesturePointerFocusModel` | `implemented` | `InputProfile.pointerLifecycle` | `InputProfile.pointerAndFocus` | `pointerPhase` (`idle`, `down`, `moving`), `routeCovered`, `focusDisposed`, `hasFocus`, `missingPointerCancelOnCover`, `focusRequestedAfterDispose` | `noMissingPointerCancelOnCover`, `noFocusRequestAfterDispose`, `noActivePointerWhileCovered`, `activePointerTerminates` (`WF`) |

#### Pure-Dart Infrastructure Reference Packs (`packages/temporal_prop/lib/packs.dart`)

| Pack / Module | Status | Coarse / Detailed Profiles | Modeled State & Built-in Invariants |
|---|---|---|---|
| `NetworkCacheRetryModel` (`temporalPropNetworkPack`) | `implemented` | `NetworkProfile.singleFlight` / `NetworkProfile.reorderedRetry` | `connectivity`, `cache`, `currentGeneration`, `inFlightGenerations`, `appliedVersion`, `optimisticRollbackVersion`, `staleGenerationOverwrite`, `corruptedOptimisticRollback`; enforces `noStaleGenerationOverwrite`, `noCorruptedOptimisticRollback`, `inFlightRequestsSettle` (`WF`) |
| `MediaPlaybackSessionModel` (`temporalPropMediaPack`) | `implemented` | `PlaybackProfile.basicFocus` / `PlaybackProfile.audioFocusAndRoute` | `phase` (`idle`, `buffering`, `playing`, `paused`, `disposed`), `audioFocus` (`none`, `gained`, `ducked`, `lost`), `routeCovered`, `appPaused`, `commandAfterDispose`; enforces `noPlaybackWhileRouteCovered`, `noPlaybackWhileAppPaused`, `noPlaybackAfterFocusLoss`, `noCommandsAfterDispose`, `bufferingSettles` (`WF`) |

### 4. Tier 3 — First-Party Self-Bundled Workspace Modules

| Owning Package | Verification Entry Point | Module | Key Modeled Semantics & Properties |
|---|---|---|---|
| `dangular_state_machine` | `package:dangular_state_machine/verification.dart` | `CommandConcurrencyModel` (`planned`) | `EventPolicy` (`inline`, `concurrent`, `sequential`, `restartable`, `droppable`, `debounce*`), hierarchical `CancelToken`, settlement queue; enforces `noStaleEmitAfterCancel`, `completableAlwaysSettles`, `noActiveCommandsAfterDispose` |
| `dangular_router` + `dangular_overlay` | `package:dangular_router/verification.dart` / `dangular_overlay/verification.dart` | `NavigationOverlayModel` (`planned`) | Route stack, queued `Parse -> Resolve -> Apply`, overlay lanes with `allowedRoutes`, system back; enforces `noStrayOverlayAfterRouteChange`, `nonEmptyRootStack`, `queuedNavigationSettles` |
| `fp_di` | `package:fp_di/verification.dart` | `ScopeSessionModel` (`planned`) | Transactional staging/commit/rollback, dependent-before-publisher withdrawal order, `ScopeBoundary` holds with `ignoreHolds`, session `generation`; enforces `noCrossSessionContamination`, `noHeldValueAfterWithdrawal`, `ignoreHoldsCompletesDisposal` |

## Runtime Behavior

### Cross-Tier Model Checking and Runtime Probe Flow

```mermaid
sequenceDiagram
  participant Suite as Host Test Suite
  participant Pack1 as Tier 1: DartAsyncModel / StreamResourceModel
  participant Pack2 as Tier 2: temporal_prop_flutter/models.dart
  participant Pack3 as Tier 3: CommandConcurrencyModel
  participant CS as ComposedSystem + ModelChecker
  participant Probe as Tier 2 Runtime Probe (testWidgets)

  Suite->>Pack1: select AsyncProfile.eventLoop / StreamProfile
  Suite->>Pack2: select SchedulerProfile.withTickers / ElementProfile
  Suite->>Pack3: configure EventPolicy + CancelToken
  Suite->>CS: ComposedSystem.compose(modules + syncActions)
  CS->>CS: explore Cartesian product via BFS and Tarjan SCC
  CS-->>Suite: ModelCheckResult (safety + WF/SF liveness)
  opt Widget integration check (assert enabled)
    Suite->>Probe: mount TemporalWidgetScope + TemporalAsyncZone
    Probe-->>Suite: assert unified TemporalMonitor trace matches TemporalSpec
  end
```

## Trade-offs & Risks

- **External packs vs monolithic stdlib**: Separating Flutter and third-party library models into external packs or `packs.dart` preserves zero runtime dependencies in `temporal_prop` and prevents third-party churn from forcing core releases.
- **Single-package `models.dart` vs separate `_model` package**: Bundling Flutter models inside `temporal_prop_flutter/models.dart` eliminates extra package manifests and version lockstep at the cost that pure-Dart `dart test` targets (without `flutter test`) cannot import `temporal_prop_flutter/models.dart`.
- **Product state explosion in `ComposedSystem`**: Combining multiple detailed profiles multiplies state counts quickly; requiring coarse default profiles and action suppression keeps `ModelChecker` runs fast in CI.

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-tp-mod-001"></a>V-T-TP-MOD-001 — `[test]` Tier 1 core Dart stdlib modules

- **Layer:** unit (Dart VM)
- **Target:** `DartAsyncModel`, `StreamResourceModel`, `MediationChannelModel`, `ComposedSystem`
- **Files:** `packages/temporal_prop/test/model_checker_and_stdlib_test.dart`, `packages/temporal_prop/test/stream_resource_model_test.dart`
- **Fakes / Fixtures:** pure-Dart `ComposedSystem` fixtures with coarse/detailed profiles and negative controls
- **Pass:** structural `==`/`hashCode` holds; coarse and detailed profiles bound state exploration; positive compositions pass while negative controls violate `boundedMicrotaskQueue`, `microtaskQueueDrains`, `noAddAfterClose`, `boundedPauseBuffer`, and `noSubscriptionLeakOnDispose`.
- **Evidence:** present — `packages/temporal_prop/test/model_checker_and_stdlib_test.dart` (`DartAsyncModel`, `MediationChannelModel`) and `packages/temporal_prop/test/stream_resource_model_test.dart` (`StreamResourceModel`).

#### <a id="v-t-tp-mod-002"></a>V-T-TP-MOD-002 — `[test]` Tier 2 Flutter `models.dart` layer without widget bindings

- **Layer:** unit (`flutter test` without `testWidgets`)
- **Target:** `FlutterWidgetModel`, `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, `GesturePointerFocusModel`
- **Files:** `packages/temporal_prop/test/model_checker_and_stdlib_test.dart` (existing `FlutterWidgetModel`); `packages/temporal_prop_flutter/test/flutter_models_test.dart`
- **Fakes / Fixtures:** plain `test(...)` `ComposedSystem` harnesses running with zero widget-binding overhead
- **Pass:** all Flutter lifecycle modules execute without `testWidgets` and detect injected defects (`syncEmitDuringBuild`, `updateAfterDispose`, `useAfterDeactivate`, `setStateInPersistentCallbacks`, `leakedTickerOnDispose`, `missingPointerCancelOnCover`).
- **Evidence:** present — `packages/temporal_prop/test/model_checker_and_stdlib_test.dart` (`FlutterWidgetModel`) and `packages/temporal_prop_flutter/test/flutter_models_test.dart` (`ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, `GesturePointerFocusModel`).

#### <a id="v-t-tp-mod-003"></a>V-T-TP-MOD-003 — `[test]` Tier 2 pure-Dart reference protocol packs

- **Layer:** unit (Dart VM)
- **Target:** `NetworkCacheRetryModel`, `MediaPlaybackSessionModel`
- **Files:** `packages/temporal_prop/test/protocol_packs_test.dart`
- **Fakes / Fixtures:** finite out-of-order response and audio-focus negative controls
- **Pass:** guarded implementations pass `ModelChecker`; unguarded negative controls emit minimal counterexamples for out-of-order overwrite, rollback corruption, and missing background/focus pause.
- **Evidence:** present — `packages/temporal_prop/test/protocol_packs_test.dart`.

#### <a id="v-t-tp-mod-004"></a>V-T-TP-MOD-004 — `[test]` Tier 3 first-party self-bundled workspace modules

- **Layer:** integration (Dart VM)
- **Target:** `CommandConcurrencyModel`, `NavigationOverlayModel`, `ScopeSessionModel`
- **Files:** `packages/dangular_state_machine/test/`, `packages/dangular_router/test/`, `packages/dangular_overlay/test/`, `packages/fp_di/test/`
- **Fakes / Fixtures:** `ComposedSystem` harnesses pairing Tier 3 modules with `DartAsyncModel` and `FlutterWidgetModel`
- **Pass:** defective controls fail `ModelChecker` for stale post-cancel emits, hung `CompletableEvent` settlement, stray overlays, and cross-session scope contamination; fixed compositions pass.
- **Evidence:** missing — pending implementation.

#### <a id="v-t-tp-mod-005"></a>V-T-TP-MOD-005 — `[test]` `TemporalPackDescriptor` tooling export

- **Layer:** unit (Dart VM)
- **Target:** `TemporalPackDescriptor`, `inspectTemporalPack`, `temporalPackToJson`, `temporalPacksToMermaid`
- **Files:** `packages/temporal_prop/test/temporal_spec_laws_and_tooling_test.dart`, `packages/temporal_prop_flutter/test/flutter_models_test.dart`
- **Fakes / Fixtures:** Tier 1 and Tier 2 `TemporalPackDescriptor` instances
- **Pass:** JSON and Mermaid exports serialize pack IDs, target packages, version constraints, tiers, profiles, and property names deterministically with zero Flutter widget initialization.
- **Evidence:** present — `packages/temporal_prop/test/temporal_spec_laws_and_tooling_test.dart` and `packages/temporal_prop_flutter/test/flutter_models_test.dart`.

#### <a id="v-l-tp-mod-001"></a>V-L-TP-MOD-001 — `[lint]` Three-tier package dependency and barrel boundaries

- **Layer:** static-analysis
- **Target:** `temporal_prop`, `temporal_prop_flutter`, and Tier 3 workspace packages
- **Files:** `agents/scripts/check_boundaries.dart`, package `pubspec.yaml` files
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze --fatal-infos` exit 0, confirming zero runtime dependencies in `temporal_prop`, zero Flutter or `dart:ui` imports inside `temporal_prop_flutter/lib/src/models/`, `assert`-only runtime probes, and clean Tier 3 runtime barrels.
- **Evidence:** missing — baseline `check_boundaries.dart` passes for current workspace; Tier 2 model imports pending verification step.
