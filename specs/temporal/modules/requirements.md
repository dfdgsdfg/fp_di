---
type: requirement
title: "Temporal Modules and Model Packs — Requirements"
description: "Requirements for three-tier temporal module ownership, built-in Dart stdlib modules, external @types-style model packs, first-party self-bundled modules, and the uniform TemporalModule pack contract."
tags: [temporal, modules, stdlib, model-packs, verification, flutter]
id_prefix: "TP-MOD"
---

# Temporal Modules and Model Packs — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Bundling every external framework, SDK, and library model inside `temporal_prop` bloats the pure-Dart verification core, couples core releases to third-party breaking changes, and prevents external teams from publishing models for their own libraries. Without a clear ownership taxonomy and uniform pack contract, teams repeatedly hand-code Dart async/stream, Flutter frame/element, command concurrency, router/overlay, and DI scope models with inconsistent abstraction profiles and unbounded state spaces.

Following the TypeScript ecosystem separation (`lib.es*.d.ts` built into the compiler, `@types/*` external definition packages, and first-party bundled `.d.ts` files), `temporal_prop` needs a three-tier module architecture separating core Dart stdlib modules, external `@types`-style model packs, and first-party self-bundled verification modules.

## Scope

- Three-tier ownership taxonomy for reusable `TemporalModule` definitions:
  - **Tier 1 (Core Stdlib in `temporal_prop/stdlib.dart`)**: zero-dependency Dart runtime fundamentals (`DartAsyncModel`, `StreamResourceModel`) and framework-agnostic protocols (`MediationChannelModel`), plus the uniform `TemporalPackDescriptor` SPI.
  - **Tier 2 (External Model Packs, `@types/*` pattern `temporal_prop_<target>`)**: one pack package per target (for example `temporal_prop_flutter`), separating a pure-Dart `models.dart` sub-library (zero `package:flutter` or `dart:ui` imports inside `src/models/`, runnable inside `flutter test` with zero widget-binding overhead) from `assert`-only runtime probes in the root barrel, plus zero-dependency pure-Dart reference protocol packs bundled in `temporal_prop/packs.dart` (`NetworkCacheRetryModel`, `MediaPlaybackSessionModel`).
  - **Tier 3 (First-Party Self-Bundled Modules)**: workspace-owned libraries (`dangular_state_machine`, `dangular_router` with `dangular_overlay`, and `fp_di`) shipping their own `TemporalModule` and `TemporalSpec` assets in dedicated verification sub-libraries isolated from runtime barrels.
- Uniform `TemporalModule` and `TemporalPackDescriptor` SPI (immutable value-equal finite states, coarse and detailed `Profile` enums, explicit `WF`/`SF` fairness, catalog metadata export via `temporal_prop/tooling.dart`, and zero release-AOT runtime overhead for probe layers).
- Prioritized module catalog covering current stdlib modules (`DartAsyncModel`, `MediationChannelModel`, `FlutterWidgetModel`) and specified modules (`StreamResourceModel`, `FlutterFrameSchedulerModel`, `ElementTreeLifecycleModel`, `GesturePointerFocusModel`, `CommandConcurrencyModel`, `NavigationOverlayModel`, `ScopeSessionModel`, `NetworkCacheRetryModel`, `MediaPlaybackSessionModel`).

## Out of Scope

- Modeling full Flutter `RenderObject` layout and paint geometry trees inside explicit-state BFS (only scheduler phases, dirty flags, and ownership contracts belong in finite modules; concrete layout/render tree assertions stay in `testWidgets` observers).
- Re-implementing `ModelChecker`, `ComposedSystem`, or `TemporalSpec` primitives (owned by [Verification checker](../checker/requirements.md) and [Project architecture](../architecture/requirements.md)).
- Requiring third-party library authors to depend on `temporal_prop` at runtime.

## User Stories

- <a id="r-us-tp-mod-001"></a>**R-US-TP-MOD-001** — As a `temporal_prop` maintainer, I want a three-tier boundary between core Dart stdlib modules, external `@types`-style model packs, and first-party self-bundled modules, so that `temporal_prop` stays zero-dependency while the verification ecosystem scales across Flutter and third-party packages.
- <a id="r-us-tp-mod-002"></a>**R-US-TP-MOD-002** — As a Dart or Flutter engineer verifying an application, I want ready-to-compose finite models with tunable abstraction profiles for Dart async/streams, Flutter frames/elements/widgets, commands, routing/overlays, and DI scopes, so that I catch cross-boundary races without hand-modeling platform semantics.
- <a id="r-us-tp-mod-003"></a>**R-US-TP-MOD-003** — As a package or team author, I want a standard `TemporalPackDescriptor` and single-package `models.dart` vs runtime-probe sub-library contract, so that I can publish an external temporal pack for any target library usable in `dev_dependencies` without package proliferation.
- <a id="r-us-tp-mod-004"></a>**R-US-TP-MOD-004** — As a developer inspecting verified architecture, I want `temporal_prop/tooling.dart` to export pack metadata, profiles, and built-in properties to JSON and Mermaid, so that documentation and CI catalogs stay synchronized with installed packs.

## Use Cases

- <a id="r-uc-tp-mod-001"></a>**R-UC-TP-MOD-001** — Enforce three-tier package and dependency ownership boundaries
  - Actor: package maintainer or CI boundary check
  - Trigger: adding or organizing a `TemporalModule` or external model pack
  - Preconditions: workspace package layout with `temporal_prop` as core verification engine
  - Main flow: Tier 1 core stdlib modules and pure-Dart reference protocol packs in `temporal_prop` **MUST** declare zero runtime dependencies. Each Tier 2 external model pack **MUST** ship as one `temporal_prop_<target>` package separating pure-Dart `TemporalModule` declarations in `lib/models.dart` (zero `package:flutter` or `dart:ui` imports) from `assert`-only runtime probes in its root barrel. Tier 3 first-party modules **MUST** live in dedicated verification sub-libraries isolated from production runtime barrels.
  - Alternative flows: A pure-Dart external pack targeting a pure-Dart library **MAY** expose both `models.dart` and runtime probes in one Dart-only package.
  - Postcondition: `temporal_prop` remains zero-dependency, Tier 2 Flutter packs run `ModelChecker` tests inside `flutter test` with zero widget-binding overhead, and target libraries need no runtime dependency on `temporal_prop`.

- <a id="r-uc-tp-mod-002"></a>**R-UC-TP-MOD-002** — Enforce uniform `TemporalModule` conformance across all tiers
  - Actor: module author or `ComposedSystem` user
  - Trigger: instantiating and composing any module across Tier 1, Tier 2, or Tier 3
  - Preconditions: module implements `TemporalModule<S>`
  - Main flow: Every module **MUST** use an immutable state type `S` implementing structural equality (`==` and `hashCode`), expose deterministic `initialStates()`, keep local transitions free of wall-clock or IO side effects, declare explicit `WF` or `SF` fairness constraints for every liveness property it ships, and offer a `Profile` selector distinguishing a coarse default profile from a fine-grained detailed profile.
  - Alternative flows: Callers needing smaller product state spaces **MAY** select the coarse profile and override or suppress synchronized local actions in `ComposedSystem.compose`.
  - Postcondition: All modules compose cleanly inside `ComposedSystem` without state-space explosion or false-positive liveness cycles.

- <a id="r-uc-tp-mod-003"></a>**R-UC-TP-MOD-003** — Supply Tier 1 Dart stdlib modules
  - Actor: Dart VM test suite
  - Trigger: importing `package:temporal_prop/stdlib.dart`
  - Preconditions: pure-Dart runtime
  - Main flow: `temporal_prop/stdlib.dart` **MUST** supply `DartAsyncModel` (task cancellation and microtask/event-loop queue ordering), `StreamResourceModel` (single-subscription vs broadcast lifecycles, pause buffering bounds, and closed-sink/leak invariants), and `MediationChannelModel` (FIFO and reordered/stale request-reply mediation).
  - Alternative flows: Callers selecting coarse profiles **MAY** omit internal queue/buffer interleavings when testing higher-level protocols.
  - Postcondition: Core Dart concurrency and mediation bugs are verifiable with zero external dependencies.

- <a id="r-uc-tp-mod-004"></a>**R-UC-TP-MOD-004** — Supply Tier 2 external `@types`-style model packs
  - Actor: Flutter or application verification suite
  - Trigger: importing `package:temporal_prop_flutter/models.dart` or `package:temporal_prop/packs.dart`
  - Preconditions: pack added to `dependencies` or `dev_dependencies`
  - Main flow: `temporal_prop_flutter/models.dart` **MUST** supply `FlutterWidgetModel` (mount, rebuild, `didUpdateWidget`, `AppLifecycleState`, route visibility), `ElementTreeLifecycleModel` (`active`, `dirty`, `deactivate`/`activate` reparenting, `InheritedWidget` dependency subscriptions, `disposed`), `FlutterFrameSchedulerModel` (`FrameSchedulerPhase` ordering, `Ticker` mute/dispose, dirty bits), and `GesturePointerFocusModel` (pointer `down`/`move`/`up`/`cancel` and `FocusNode` disposal) without importing `package:flutter` or `dart:ui` inside `lib/src/models/`. `temporal_prop/packs.dart` **MUST** supply pure-Dart reference protocol packs `NetworkCacheRetryModel` (out-of-order response generation guards and optimistic rollback) and `MediaPlaybackSessionModel` (audio focus, buffering, and background/cover pause obligations).
  - Alternative flows: During transition of `FlutterWidgetModel` out of `temporal_prop/stdlib.dart`, `temporal_prop` **MAY** retain a transitional compatibility export until pure-Dart downstream examples migrate.
  - Postcondition: Teams adopt platform and third-party temporal models like `@types/*` definitions without modifying target libraries or splitting packages per target.

- <a id="r-uc-tp-mod-005"></a>**R-UC-TP-MOD-005** — Supply Tier 3 first-party self-bundled workspace modules
  - Actor: `dangular_state_machine`, `dangular_router` + `dangular_overlay`, or `fp_di` test suite
  - Trigger: verifying application workflows built on first-party workspace engines
  - Preconditions: workspace verification sub-libraries imported by tests
  - Main flow: `dangular_state_machine/verification.dart` **MUST** supply `CommandConcurrencyModel` (`EventPolicy`, hierarchical `CancelToken`, `CompletableEvent` settlement). `dangular_router` / `dangular_overlay` verification sub-libraries **MUST** supply `NavigationOverlayModel` (route stack, queued `Parse -> Resolve -> Apply`, `allowedRoutes` stray-modal invariant, system back). `fp_di` verification sub-libraries **MUST** supply `ScopeSessionModel` (transactional activation/rollback, withdrawal ordering, `ScopeBoundary` holds, and session generation isolation).
  - Alternative flows: Applications not using a given first-party package omit its Tier 3 verification module without pulling extra dependencies.
  - Postcondition: First-party workspace contracts remain synchronized with their verification modules in one repository.

- <a id="r-uc-tp-mod-006"></a>**R-UC-TP-MOD-006** — Declare and inspect `TemporalPackDescriptor` metadata
  - Actor: pack author or CI documentation tool
  - Trigger: calling `inspectTemporalPack`, `temporalPackToJson`, or `temporalPacksToMermaid` from `package:temporal_prop/tooling.dart`
  - Preconditions: pack declares a `TemporalPackDescriptor` value
  - Main flow: Tooling exports **MUST** serialize pack ID, target package name, target version constraint, tier classification, module descriptors, supported profiles, and declared property names into deterministic JSON and Mermaid graphs without running a target application or Flutter binding.
  - Alternative flows: Packs with multiple profiles **MUST** list each profile symbol explicitly in metadata.
  - Postcondition: Installed temporal packs are self-describing for CI catalogs and architecture diagrams.

## Verification

- <a id="v-t-tp-mod-001"></a>**V-T-TP-MOD-001** `[test]` Given Tier 1 stdlib modules (`DartAsyncModel`, `StreamResourceModel`, `MediationChannelModel`), when composed in `ComposedSystem` under coarse and detailed profiles, then structural `==`/`hashCode` passes, conforming models pass, and negative controls fail exact built-in invariants (`boundedMicrotaskQueue`, `microtaskQueueDrains`, `noAddAfterClose`, `noSubscriptionLeakOnDispose`) and stale-reply checks. Covers: `R-US-TP-MOD-001`, `R-US-TP-MOD-002`, `R-UC-TP-MOD-002`, `R-UC-TP-MOD-003`.
- <a id="v-t-tp-mod-002"></a>**V-T-TP-MOD-002** `[test]` Given `package:temporal_prop_flutter/models.dart` (`FlutterWidgetModel`, `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, `GesturePointerFocusModel`), when executed with plain `test(...)` without `testWidgets` binding initialization, then conforming compositions pass and negative controls trigger `noSyncEmitDuringBuild`, `noUpdateAfterDispose`, `noUseAfterDeactivate`, `noSetStateInPersistentCallbacks`, `noLeakedTickerOnDispose`, and `noMissingPointerCancelOnCover`. Covers: `R-US-TP-MOD-002`, `R-US-TP-MOD-003`, `R-UC-TP-MOD-002`, `R-UC-TP-MOD-004`.
- <a id="v-t-tp-mod-003"></a>**V-T-TP-MOD-003** `[test]` Given Tier 2 pure-Dart protocol packs (`NetworkCacheRetryModel`, `MediaPlaybackSessionModel`) in `package:temporal_prop/packs.dart`, when run under `ModelChecker` on the Dart VM, then out-of-order overwrite, rollback corruption, stale-generation cache writes, and missing audio-focus/background pauses fail with minimal counterexamples while guarded implementations pass. Covers: `R-US-TP-MOD-002`, `R-US-TP-MOD-003`, `R-UC-TP-MOD-002`, `R-UC-TP-MOD-004`.
- <a id="v-t-tp-mod-004"></a>**V-T-TP-MOD-004** `[test]` Given Tier 3 first-party modules (`CommandConcurrencyModel`, `NavigationOverlayModel`, `ScopeSessionModel`), when composed with Tier 1/Tier 2 modules in `ComposedSystem`, then stale post-cancel command emits, hung `CompletableEvent` settlement, stray modals, and cross-session scope contamination fail `ModelChecker` while fixed compositions pass. Covers: `R-US-TP-MOD-001`, `R-US-TP-MOD-002`, `R-UC-TP-MOD-002`, `R-UC-TP-MOD-005`.
- <a id="v-t-tp-mod-005"></a>**V-T-TP-MOD-005** `[test]` Given `TemporalPackDescriptor` declarations across Tier 1–3 packs, when `inspectTemporalPack`, `temporalPackToJson`, and `temporalPacksToMermaid` execute, then output contains deterministic pack IDs, target packages, version constraints, tiers, profiles, and property names without initializing Flutter. Covers: `R-US-TP-MOD-003`, `R-US-TP-MOD-004`, `R-UC-TP-MOD-006`.
- <a id="v-l-tp-mod-001"></a>**V-L-TP-MOD-001** `[lint]` Given Tier 1, Tier 2, and Tier 3 package manifests and imports, when boundary checks and `dart analyze` run, then `temporal_prop` has zero runtime dependencies, `temporal_prop_flutter/lib/src/models/` imports zero Flutter or `dart:ui` libraries, runtime probe companions wrap hooks in `assert(...)`, and Tier 3 runtime barrels re-export zero verification modules. Covers: `R-US-TP-MOD-001`, `R-US-TP-MOD-003`, `R-UC-TP-MOD-001`.
