---
type: spec
title: "Temporal Modules and Model Packs — Spec"
description: "Three-tier taxonomy (core Dart stdlib, external @types-style model packs, first-party self-bundled modules), TemporalPackDescriptor SPI, module catalog with profiles and invariants, and pure-Dart vs runtime-probe package split."
tags: [temporal, modules, stdlib, model-packs, verification, flutter]
---

# Temporal Modules and Model Packs — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`temporal_prop` organizes reusable `TemporalModule` definitions into three tiers modeled after TypeScript's type distribution model: built-in Dart stdlib modules in `temporal_prop/stdlib.dart` (Tier 1), external `@types`-style model packs for third-party libraries and Flutter (Tier 2), and first-party self-bundled verification modules inside workspace packages (Tier 3). Each module exposes finite value-equal state, coarse/detailed abstraction profiles, explicit `WF`/`SF` fairness, and self-describing `TemporalPackDescriptor` metadata.

This design fulfills [the temporal modules requirements](requirements.md), records durable choices in [the decision log](log.md), and aligns with [Project architecture](../architecture/spec.md), [Verification checker](../checker/spec.md), [Spec-to-model bridge](../bridge/spec.md), and [State machine temporal verification](../../state_machine/temporal/spec.md).

## Context & Boundaries

C4 component view inside a **Dart VM test runner or debug Flutter application isolate**. Pure-Dart model layers from all three tiers compose into `ComposedSystem` and `ModelChecker` without initializing Flutter, while optional runtime probes attach inside `assert(...)` blocks during `testWidgets` and debug runs.

```mermaid
flowchart LR
  subgraph Tier1["Tier 1: temporal_prop/stdlib.dart (Zero Deps)"]
    t1Async["DartAsyncModel"]
    t1Stream["StreamResourceModel"]
    t1Med["MediationChannelModel"]
  end

  subgraph Tier2["Tier 2: External Model Packs (@types pattern)"]
    t2FltModel["temporal_prop_flutter_model (Pure Dart)"]
    t2FltProbe["temporal_prop_flutter (Flutter Probe)"]
    t2Infra["temporal_prop_network / temporal_prop_media (Pure Dart)"]
    t2FltProbe --> t2FltModel
  end

  subgraph Tier3["Tier 3: First-Party Verification Sub-Libraries"]
    t3Sm["dangular_state_machine/verification.dart: CommandConcurrencyModel"]
    t3Nav["dangular_router + dangular_overlay: NavigationOverlayModel"]
    t3Di["fp_di: ScopeSessionModel"]
  end

  MC["ComposedSystem + ModelChecker (Dart VM)"]
  Mon["TemporalMonitor + TemporalTestZone (Assert-Only Runtime)"]

  Tier1 --> MC
  t2FltModel --> MC
  t2Infra --> MC
  Tier3 --> MC
  t2FltProbe --> Mon
  Tier3 -.->|optional runtime specs| Mon
```

### Three-Tier Ownership Mapping

| Tier | TypeScript Analogy | Package / Entry Point | Runtime Dependencies | Target Consumers |
|---|---|---|---|---|
| **Tier 1 (Core Stdlib)** | `lib.es*.d.ts` | `packages/temporal_prop/lib/stdlib.dart` | None (Dart SDK only) | All Dart and Flutter verification targets |
| **Tier 2 (External Packs)** | `@types/*` | `temporal_prop_<target>_model` (pure Dart) + `temporal_prop_<target>` (runtime probe) | Model pack: `temporal_prop` only; Probe: `temporal_prop` + model pack + target SDK | Apps verifying Flutter or third-party packages via `dev_dependencies` |
| **Tier 3 (First-Party)** | Library-bundled `.d.ts` | `verification.dart` sub-library of `dangular_state_machine`, `dangular_router` / `dangular_overlay`, `fp_di` | Owning package + `temporal_prop` | Teams using first-party workspace engines |

## Constraints & Solution Strategy

1. **Two-Layer Split for Flutter and SDK-Bound External Packs**:
   - In Dart/Flutter `pub`, declaring `flutter: sdk: flutter` in `pubspec.yaml` prevents pure-Dart `dart test` runners from importing any library inside that package, even when a file avoids `dart:ui`.
   - Therefore, Tier 2 targets that require Flutter or native SDK bindings split into `temporal_prop_<target>_model` (pure Dart, depends only on `temporal_prop`, runs inside `dart test` and `ModelChecker`) and `temporal_prop_<target>` (Flutter/SDK runtime observer, `Zone` trackers, and `testWidgets` matchers running strictly inside `assert(...)`).
   - Pure-Dart third-party targets (such as pure-Dart HTTP or state libraries) **MAY** live in a single `temporal_prop_<target>` package with zero Flutter dependency.
2. **Transitional Boundary for `FlutterWidgetModel`**:
   - `FlutterWidgetModel` currently resides in [`packages/temporal_prop/lib/src/stdlib/flutter_widget_model.dart`](../../../packages/temporal_prop/lib/src/stdlib/flutter_widget_model.dart) with zero Flutter dependency.
   - Extracting the Tier 2 Flutter model pack moves canonical ownership of Flutter-specific models (`FlutterWidgetModel`, `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, `GesturePointerFocusModel`) into `temporal_prop_flutter_model` while `temporal_prop/stdlib.dart` retains a transitional compatibility export until downstream suites migrate.
3. **Finite Abstraction Boundary for Render Trees**:
   - Explicit-state BFS models **MUST NOT** encode `RenderObject` box constraints, pixel coordinates, or arbitrary child trees because state counts explode immediately.
   - Finite Flutter modules model only `SchedulerPhase`, dirty bits (`needsBuild`, `needsLayout`, `needsPaint`), `Ticker` activity, `Element` mount/`deactivate`/`activate`/`unmount` lifecycles, and pointer/focus states; concrete widget tree and layout verification runs in `testWidgets` via runtime probes.
4. **Uniform `Profile` + `WF`/`SF` Discipline**:
   - Every module declares a coarse profile (minimum states for product composition) and a detailed profile (interleaving queues, frames, or reordering), and pairs every liveness obligation with explicit `WF` or `SF` fairness constraints.

## Building Blocks

### 1. Pack & Module SPI (`temporal_prop/stdlib.dart` & `temporal_prop/tooling.dart`)

- `abstract class TemporalModule<S>` (existing contract in [`composed_system.dart`](../../../packages/temporal_prop/lib/src/stdlib/composed_system.dart)) remains the composition primitive across all three tiers.
- `enum TemporalModuleTier { coreStdlib, externalPack, firstPartyBundled }` classifies pack ownership.
- `final class TemporalModuleDescriptor` records `moduleName`, `stateTypeName`, `profiles` (`List<String>`), `invariantNames` (`List<String>`), and `livenessNames` (`List<String>`).
- `final class TemporalPackDescriptor` declares `id` (package name), `targetPackage`, `targetVersionConstraint`, `tier`, and `modules` (`List<TemporalModuleDescriptor>`).
- `tooling.dart` adds `Map<String, Object?> temporalPackToJson(TemporalPackDescriptor pack)` and `String temporalPacksToMermaid(List<TemporalPackDescriptor> packs)` for non-executing catalog generation.

### 2. Tier 1 — Core Dart Stdlib Catalog (`packages/temporal_prop/lib/src/stdlib/`)

| Module | Status | Coarse Profile | Detailed Profile | Modeled State | Built-in Invariants & Liveness |
|---|---|---|---|---|---|
| `DartAsyncModel` | `implemented` | `AsyncProfile.awaitOnly` | `AsyncProfile.eventLoop` | `pendingTasks`, `canceledTokens`, `microtaskQueue`, `eventQueue`, `activeTimers`, `activeSubscriptions` | `boundedMicrotaskQueue`, `microtaskQueueDrains` (with `WF(drainMicrotask)`, `WF(drainEvent)`) |
| `StreamResourceModel` | `planned` | `StreamProfile.lifecycleOnly` | `StreamProfile.bufferedPause` | `kind` (`single`/`broadcast`), `phase` (`open`/`paused`/`canceled`/`closed`), `pendingBuffer`, `activeListeners` | `noAddAfterClose`, `boundedPauseBuffer`, `noSubscriptionLeakOnDispose`, `bufferedEventsDrainOnResume` |
| `MediationChannelModel` | `implemented` | `MediationProfile.fifo` | `MediationProfile.reorderedAndStale` | `inFlightRequests`, `pendingReplies`, `activeSession` (monotonic `generation`) | `fifo` head-only consumption; stale-generation callback & unsolicited `authRequired` injection |

### 3. Tier 2 — External `@types`-Style Model Packs

#### Flutter Model & Probe Pack (`temporal_prop_flutter_model` + `temporal_prop_flutter`)

| Module | Status | Coarse Profile | Detailed Profile | Modeled State | Built-in Invariants & Liveness |
|---|---|---|---|---|---|
| `FlutterWidgetModel` | `implemented` (in core stdlib; migrates to Tier 2) | `WidgetProfile.mountDispose` | `WidgetProfile.frameAndApp` | `renderPhase`, `appLifecycle`, `routePhase`, `paramKey`, `syncEmitDuringBuild`, `updateAfterDispose` | `noSyncEmitDuringBuild`, `noUpdateAfterDispose` |
| `ElementTreeLifecycleModel` | `planned` | `ElementProfile.mountUnmount` | `ElementProfile.reparentAndInherited` | `elementPhase` (`unmounted`, `active`, `deactivated`, `disposed`), `dirty`, `depVersion`, `reparented` | `noUseAfterDeactivate`, `noSubscriptionLeakOnDeactivate`, `dirtyElementRebuilds` (`WF`) |
| `FlutterFrameSchedulerModel` | `planned` | `SchedulerProfile.framePhases` | `SchedulerProfile.withTickers` | `schedulerPhase` (`idle`, `transientCallbacks`, `midFrameMicrotasks`, `persistentCallbacks`, `postFrameCallbacks`), `activeTickers`, `mutedTickers`, `needsBuild`, `needsLayout`, `needsPaint` | `noSetStateInPersistentCallbacks`, `noLeakedTickerOnDispose`, `tickerMutedWhilePausedOrCovered`, `frameCompletesToIdle` (`WF`) |
| `GesturePointerFocusModel` | `planned` | `InputProfile.pointerLifecycle` | `InputProfile.pointerAndFocus` | `pointerPhase` (`idle`, `down`, `moving`), `focusDisposed`, `focusRequestedAfterDispose` | `noMissingPointerCancelOnCover`, `noFocusRequestAfterDispose`, `activePointerTerminates` |

#### Infrastructure Packs (`temporal_prop_network`, `temporal_prop_media`)

| Pack / Module | Target Example | Coarse / Detailed Profiles | Modeled State & Built-in Invariants |
|---|---|---|---|
| `NetworkCacheRetryModel` (`planned`) | HTTP / repository cache clients | `NetworkProfile.singleFlight` / `NetworkProfile.reorderedRetry` | `connectivity`, `inFlightRequests` (with `generation`), `cacheState` (`fresh`/`stale`/`invalidated`), `optimisticVersion`; enforces `noStaleGenerationOverwrite`, `noCorruptedOptimisticRollback`, `noPermanentBusyAfterReconnect` |
| `MediaPlaybackSessionModel` (`planned`) | Audio/video players (`just_audio`, platform players) | `PlaybackProfile.basicFocus` / `PlaybackProfile.audioFocusAndRoute` | `playerState` (`idle`/`buffering`/`playing`/`paused`/`disposed`), `audioFocus` (`none`/`gain`/`loss`/`duck`), `routeCovered`, `appPaused`; enforces `noPlaybackWhileRouteCovered`, `noPlaybackAfterFocusLoss`, `noCommandsAfterDispose` |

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
  participant Pack1 as Tier 1: DartAsyncModel
  participant Pack2 as Tier 2: FlutterFrameSchedulerModel
  participant Pack3 as Tier 3: CommandConcurrencyModel
  participant CS as ComposedSystem + ModelChecker
  participant Probe as Tier 2 Runtime Probe (testWidgets)

  Suite->>Pack1: select AsyncProfile.eventLoop
  Suite->>Pack2: select SchedulerProfile.withTickers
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

- **External packs vs monolithic stdlib**: Splitting Flutter and third-party library models into external packs adds extra `pubspec.yaml` manifests to maintain, accepted to preserve zero runtime dependencies in `temporal_prop` and prevent third-party churn from forcing core releases.
- **Pure-Dart model package split**: Creating `temporal_prop_flutter_model` alongside `temporal_prop_flutter` introduces a companion package name, accepted because Dart's `flutter: sdk: flutter` dependency blocks pure-Dart `dart test` suites from importing any sub-library in a Flutter package.
- **Product state explosion in `ComposedSystem`**: Combining multiple detailed profiles multiplies state counts quickly; requiring coarse default profiles and action suppression keeps `ModelChecker` runs fast in CI.

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-tp-mod-001"></a>V-T-TP-MOD-001 — `[test]` Tier 1 core Dart stdlib modules

- **Layer:** unit (Dart VM)
- **Target:** `DartAsyncModel`, `StreamResourceModel`, `MediationChannelModel`, `ComposedSystem`
- **Files:** `packages/temporal_prop/test/model_checker_and_stdlib_test.dart`, `packages/temporal_prop/test/stream_resource_model_test.dart`
- **Fakes / Fixtures:** pure-Dart `ComposedSystem` fixtures with coarse/detailed profiles and negative controls
- **Pass:** structural `==`/`hashCode` holds; coarse and detailed profiles bound state exploration; positive compositions pass while negative controls violate `boundedMicrotaskQueue`, `microtaskQueueDrains`, `noAddAfterClose`, and `noSubscriptionLeakOnDispose`.
- **Evidence:** missing — `DartAsyncModel` and `MediationChannelModel` tests are present in `packages/temporal_prop/test/model_checker_and_stdlib_test.dart`; `StreamResourceModel` is pending implementation.

#### <a id="v-t-tp-mod-002"></a>V-T-TP-MOD-002 — `[test]` Tier 2 Flutter pure-Dart model layer on Dart VM

- **Layer:** unit (Dart VM)
- **Target:** `FlutterWidgetModel`, `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, `GesturePointerFocusModel`
- **Files:** `packages/temporal_prop/test/model_checker_and_stdlib_test.dart` (existing `FlutterWidgetModel`); future `packages/temporal_prop_flutter_model/test/`
- **Fakes / Fixtures:** pure-Dart `ComposedSystem` tests running via `dart test` with zero Flutter engine dependency
- **Pass:** all Flutter lifecycle modules execute on the Dart VM and detect injected defects (`syncEmitDuringBuild`, `updateAfterDispose`, `useAfterDeactivate`, `setStateInPersistentCallbacks`, `leakedTickerOnDispose`, `missingPointerCancelOnCover`).
- **Evidence:** missing — `FlutterWidgetModel` tests are present; `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, and `GesturePointerFocusModel` are pending implementation.

#### <a id="v-t-tp-mod-003"></a>V-T-TP-MOD-003 — `[test]` Tier 2 external infrastructure model packs

- **Layer:** unit (Dart VM)
- **Target:** `NetworkCacheRetryModel`, `MediaPlaybackSessionModel`
- **Files:** `packages/temporal_prop_network/test/`, `packages/temporal_prop_media/test/` (planned pack locations)
- **Fakes / Fixtures:** finite out-of-order response and audio-focus negative controls
- **Pass:** guarded implementations pass `ModelChecker`; unguarded negative controls emit minimal counterexamples for out-of-order overwrite, rollback corruption, and missing background/focus pause.
- **Evidence:** missing — pending implementation.

#### <a id="v-t-tp-mod-004"></a>V-T-TP-MOD-004 — `[test]` Tier 3 first-party self-bundled workspace modules

- **Layer:** integration (Dart VM)
- **Target:** `CommandConcurrencyModel`, `NavigationOverlayModel`, `ScopeSessionModel`
- **Files:** `packages/dangular_state_machine/test/`, `packages/dangular_router/test/`, `packages/dangular_overlay/test/`, `packages/fp_di/test/`
- **Fakes / Fixtures:** `ComposedSystem` harnesses pairing Tier 3 modules with `DartAsyncModel` and `FlutterWidgetModel`
- **Pass:** defective controls fail `ModelChecker` for stale post-cancel emits, hung `CompletableEvent` settlement, stray overlays, and cross-session scope contamination; fixed compositions pass.
- **Evidence:** missing — pending implementation.

#### <a id="v-t-tp-mod-005"></a>V-T-TP-MOD-005 — `[test]` `TemporalPackDescriptor` tooling export

- **Layer:** unit (Dart VM)
- **Target:** `TemporalPackDescriptor`, `temporalPackToJson`, `temporalPacksToMermaid`
- **Files:** `packages/temporal_prop/test/temporal_spec_laws_and_tooling_test.dart`
- **Fakes / Fixtures:** sample Tier 1, Tier 2, and Tier 3 `TemporalPackDescriptor` instances
- **Pass:** JSON and Mermaid exports serialize pack IDs, target packages, version constraints, tiers, profiles, and property names deterministically with zero Flutter dependency.
- **Evidence:** missing — pending implementation.

#### <a id="v-l-tp-mod-001"></a>V-L-TP-MOD-001 — `[lint]` Three-tier package dependency and barrel boundaries

- **Layer:** static-analysis
- **Target:** `temporal_prop`, Tier 2 model/probe packages, and Tier 3 workspace packages
- **Files:** `agents/scripts/check_boundaries.dart`, package `pubspec.yaml` files
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze --fatal-infos` exit 0, confirming zero runtime dependencies in `temporal_prop`, pure-Dart isolation of Tier 2 model packs, `assert`-only runtime probes, and clean Tier 3 runtime barrels.
- **Evidence:** missing — baseline `check_boundaries.dart` passes for current workspace; Tier 2 pack rules and `TemporalPackDescriptor` bounds pending implementation.
