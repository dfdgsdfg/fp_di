---
type: spec
title: "Runtime Temporal Monitor Spec"
description: "Design of TemporalSnapshot, PastEvaluator, TemporalMonitor obligation state machine, TraceRingBuffer, and TemporalTestZone."
tags: [runtime, monitor, ptltl, liveness]
---

# Runtime Temporal Monitor Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

The runtime monitor evaluates Quint-style temporal properties online against a
unified 6+2 channel `TemporalSnapshot` timeline. Propositional and past-time
LTL operators execute in $O(1)$ memory via `PastEvaluator`, while liveness
properties (`LeadsTo`, `Eventually`) run an explicit obligation state machine
bounded by step count, Zone-aware `Timer`, `dispose`, and quiescence.

## Building Blocks

- Formula AST and builders:
  [`packages/temporal_prop_core/lib/src/formula/temporal_expr.dart`](../../../packages/temporal_prop_core/lib/src/formula/temporal_expr.dart),
  [`packages/temporal_prop_core/lib/src/formula/temporal_property.dart`](../../../packages/temporal_prop_core/lib/src/formula/temporal_property.dart)
- Unified snapshot and counterexample buffer:
  [`packages/temporal_prop_core/lib/src/trace/temporal_snapshot.dart`](../../../packages/temporal_prop_core/lib/src/trace/temporal_snapshot.dart),
  [`packages/temporal_prop_core/lib/src/trace/trace_buffer.dart`](../../../packages/temporal_prop_core/lib/src/trace/trace_buffer.dart)
- Online evaluator, monitor, and zone session:
  [`packages/temporal_prop_core/lib/src/runtime/past_evaluator.dart`](../../../packages/temporal_prop_core/lib/src/runtime/past_evaluator.dart),
  [`packages/temporal_prop_core/lib/src/runtime/temporal_monitor.dart`](../../../packages/temporal_prop_core/lib/src/runtime/temporal_monitor.dart),
  [`packages/temporal_prop_core/lib/src/runtime/temporal_test_zone.dart`](../../../packages/temporal_prop_core/lib/src/runtime/temporal_test_zone.dart)

## Runtime Behavior

### Unified 6+2 Channel Snapshot Semantics

Every call to a `TemporalSink` method constructs an immutable
`TemporalSnapshot<S, N, E, ExtE, ExtN>` with:

- Persistent channels carried forward across steps: `state`, `hasState`
  (recording explicit `null` initialization via
  `TemporalMonitor.onCreate(..., hasInitialState: true)`), `status`,
  `disposed`, `widget` (`renderPhase`, `appLifecycle`,
  `routePhase` including `popping`, `paramKey`, `activeModalCount`,
  `pendingPostFrameCallbacks`, `postFrameFiredAfterDispose`), and `asyncEnv`.
- Transient channels populated only on the emitting step: `prevState`,
  `hasPrevState`, `event`, `notification`, `externalEvent`,
  `externalNotification`, `failure`.
  - `isStateTransition` checks `(kind == stateChange || kind == transition) && hasPrevState && hasState` so nullable `S` timelines match `null <-> non-null` transitions.
  - `TemporalSnapshot.mapChannels` invokes `state(this.state as S)` whenever `hasState` is `true` and `state(prevState as S)` whenever `hasPrevState` is `true` (not only when values are non-null), computes `suppressParentStutter = hasPrevState && hasState && prevState != this.state && mappedPrev == mappedState`, and preserves `mappedHasState = hasState && state != null && (mappedState != null || null is S2)` alongside `mappedHasPrevState = hasPrevState && state != null && !suppressParentStutter && (mappedPrev != null || null is S2)` so projecting a nullable field from a non-null parent state preserves `null <-> non-null` transitions while non-null `S2` retains `null`-filtering compatibility.
  - Precondition for `temporal_prop_core 0.1.0`: `hasInitialState`, `hasPrevState`, and nullable `mapChannels` support **MUST** land in `temporal_prop_core` before tagging `temporal_prop_core 0.1.0`.
- Bounded history: `TraceRingBuffer` retains the last `maxTraceHistory`
  snapshots (default 64) in $O(1)$ per step for `TemporalViolation` formatting.
- Opt-in debug toggle: `TemporalRegistry.enabled` defaults to
  `bool.fromEnvironment('TEMPORAL_PROP_ENABLED', defaultValue: false)` outside
  `TemporalTestZone` and activates automatically inside `TemporalTestZone`
  (`temporalPropertyTest`, `widgetPropertyTest`, `TemporalTestZone.capture`/
  `runManaged`). Setting `TemporalRegistry.enabled = true` (or passing
  `--dart-define=TEMPORAL_PROP_ENABLED=true`) opts live debug apps into
  `TemporalRegistry` and Flutter widget/navigator/zone hooks.

### Online Past-Time LTL Evaluation (`PastEvaluator`)

Each past-time operator maintains one boolean bit updated per step:

| Operator | State update at step `i` | Initial value before step 0 |
|---|---|---|
| `once(P)` | `seen[i] = P[i] \|\| seen[i-1]` | `false` |
| `historically(P)` | `all[i] = P[i] && all[i-1]` | `true` |
| `previously(P)` | `out[i] = prev[i-1]; prev[i] = P[i]` | `false` |
| `since(P, Q)` | `hold[i] = Q[i] \|\| (P[i] && hold[i-1])` | `false` |

Short-circuit policy in `_AndEval`, `_OrEval`, `_ImpliesEval`, and
`_AlwaysCompiled`:

- If the right-hand expression has `hasPastOperators == true`, the evaluator
  **MUST** call `observe(snapshot)` on the short-circuited branch so nested
  past-time subtrees still invoke `step(snapshot)` and never drift, while
  standalone atomic leaf predicates outside past-time operators skip evaluation.
  Consequently, a left-hand `when` or implication guard **MUST NOT** be assumed
  to shield unsafe casts inside `once(...)`, `historically(...)`,
  `previously(...)`, or `since(...)`.
- If the right-hand expression has `hasPastOperators == false`, the evaluator
  **MUST** short-circuit when the left-hand value or `when` guard decides the
  result, preserving Dart null- and type-narrowing idioms.
- **ptLTL duality laws:** Across all finite traces, `historically(P) ≡ ~once(~P)`
  and `once(P) ≡ since(literal(true), P)`.

### Liveness Obligation Lifecycle (`LeadsTo` & `Eventually`)

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Idle: trigger && target (resolved immediately)
    Idle --> Pending: trigger && !target [open obligation, start optional Timer]
    Pending --> Idle: target becomes true [cancel Timer, resolution++]
    Pending --> Violated: elapsedSteps > withinSteps
    Pending --> Violated: Timer(within) fires
    Pending --> Violated: checkQuiescence()
    Pending --> Idle: onDispose() && allowDispose == true [cancel Timer]
    Pending --> Violated: onDispose() && allowDispose == false [cancel Timer]
    Violated --> [*]
```

### Violation Delivery & `TemporalTestZone`

```mermaid
sequenceDiagram
    participant VM as Monitored VM
    participant Mon as TemporalMonitor
    participant Zone as TemporalTestZone
    participant Caller as Test / App

    VM->>Mon: record step (onEvent / onStateChange / ...)
    Mon->>Mon: push snapshot to TraceRingBuffer
    Mon->>Mon: evaluate compiled properties & update coverage
    alt Violation detected
        Mon->>Zone: check TemporalTestZone.current
        alt Inside capture zone (throwOnViolation=false)
            Zone->>Zone: append TemporalViolation to session.violations
        else Outside capture zone (or throwOnViolation=true)
            Mon-->>Caller: throw TemporalViolation (AssertionError)
        end
    end
```

## Verification

### <a id="v-t-rt-mn-001"></a>V-T-RT-MN-001 — `[test]` Safety, transition, and ptLTL online evaluation

- **Layer:** unit
- **Target:** `TemporalMonitor`, `PastEvaluator`, `TraceRingBuffer`, `TemporalViolation`
- **Files:** [`packages/temporal_prop_core/test/runtime_monitor_test.dart`](../../../packages/temporal_prop_core/test/runtime_monitor_test.dart)
- **Fixtures:** inline `TemporalMonitor<int, String, String, String, String>` traces
- **Pass:** Valid traces with `always`, `transition`, `once`, `historically`, `previously`, and `since` record zero violations; violating traces emit `TemporalViolation` containing monitor name, property name, and `violated here` marker.
- **Evidence:** present

### <a id="v-t-rt-mn-002"></a>V-T-RT-MN-002 — `[test]` Past-aware eager evaluation vs. propositional short-circuiting

- **Layer:** unit
- **Target:** `PastEvaluator` (`_ImpliesEval`), `_AlwaysCompiled` (`when` guard)
- **Files:** [`packages/temporal_prop_core/test/runtime_monitor_test.dart`](../../../packages/temporal_prop_core/test/runtime_monitor_test.dart), [`examples/membership_episode_example/test/membership_episode_verification_test.dart`](../../../examples/membership_episode_example/test/membership_episode_verification_test.dart)
- **Fixtures:** `ShortCircuitTest` (`finish => once(start)`) and `mediaMediationSpec` (`when: extNotif is PlayMediaExtNotif`)
- **Pass:** `once(start)` evaluates true after an earlier `start` step where `finish` was false; `when`-guarded type casts never throw when the guard is false.
- **Evidence:** present

### <a id="v-t-rt-mn-003"></a>V-T-RT-MN-003 — `[test]` Bounded and disposal liveness obligation boundaries

- **Layer:** unit + widget
- **Target:** `_LeadsToCompiled`, `_EventuallyCompiled`, `onDispose`, `Timer` cleanup
- **Files:** [`packages/temporal_prop_core/test/runtime_monitor_test.dart`](../../../packages/temporal_prop_core/test/runtime_monitor_test.dart), [`packages/temporal_prop_flutter/test/temporal_flutter_widget_test.dart`](../../../packages/temporal_prop_flutter/test/temporal_flutter_widget_test.dart)
- **Fixtures:** `StepsVM`, `DisposeLivenessVM`, `TimeoutVM`, `_CounterWidgetVM`
- **Pass:** `withinSteps=2`, `within=20ms`, `FakeAsync` 6s pump, and `allowDispose=false` each report the expected `TemporalViolation`, while `allowDispose=true` clears without error or dangling timers.
- **Evidence:** present

### <a id="v-t-rt-mn-004"></a>V-T-RT-MN-004 — `[test]` Zone-based capture and coverage aggregation

- **Layer:** unit
- **Target:** `TemporalTestZone.capture`, `TemporalTestZone.runManaged`, `TemporalPropertyCoverage`
- **Files:** [`packages/temporal_prop_core/test/runtime_monitor_test.dart`](../../../packages/temporal_prop_core/test/runtime_monitor_test.dart), [`packages/temporal_prop/test/pbt_shrinking_test.dart`](../../../packages/temporal_prop/test/pbt_shrinking_test.dart)
- **Fixtures:** captured monitor sessions and PBT trials
- **Pass:** Violations are captured without crashing; `aggregateCoverage()` sums `evaluations`, `triggers`, `resolutions`, and `violations` across all monitors created in the zone.
- **Evidence:** present

### <a id="v-t-rt-fl-001"></a>V-T-RT-FL-001 — `[test]` Flutter route exit, modal stack, post-frame, and `widgetPropertyTest` shrinking

- **Layer:** widget
- **Target:** `TemporalNavigatorObserver`, `TemporalWidgetScope.schedulePostFrame`, `FlutterTemporalSpecs`, `widgetPropertyTest`
- **Files:** [`packages/temporal_prop_flutter/test/flutter_temporal_pbt_test.dart`](../../../packages/temporal_prop_flutter/test/flutter_temporal_pbt_test.dart)
- **Fixtures:** stateful navigation/modal harnesses and timer/build harnesses inside `testWidgets`
- **Pass:** `widgetPropertyTest` catches and shrinks async work during the `popping` transition (`NoWorkAfterRoutePop`) and double modals (`NoDoubleModal`); `TemporalTestZone.capture` catches ghost post-frame callbacks (`NoPostFrameAfterDispose`), build-phase side effects (`NoBuildPhaseSideEffects`), background timers (`NoBackgroundTimers`), and leaked timers (`NoLeakedTimerOnDispose`).
- **Evidence:** present

### <a id="v-t-rt-fl-002"></a>V-T-RT-FL-002 — `[test]` Visual state graph, PNG screenshots, preview widgets, and `temporal_hunt --flutter`

- **Layer:** widget + cli
- **Target:** `ObservedStateGraph`, `captureRepaintBoundaryPng`, `runWidgetPropertyTest`, `TemporalReplayPreview`, `TemporalStateGallery`, `temporal_hunt --flutter`
- **Files:** [`packages/temporal_prop_flutter/test/flutter_visual_and_preview_test.dart`](../../../packages/temporal_prop_flutter/test/flutter_visual_and_preview_test.dart), [`packages/temporal_prop_flutter/test/flutter_temporal_hunt_cli_test.dart`](../../../packages/temporal_prop_flutter/test/flutter_temporal_hunt_cli_test.dart)
- **Fixtures:** stateful flow harnesses and `test/fixtures/widget_hunt_fixture.dart`
- **Pass:** `runWidgetPropertyTest` visits all BFS prefixes, captures PNG state screenshots and shrunk counterexample filmstrips into standard gitignored `build/temporal_prop/` bundles (`manifest.json`, `report.json`, `report.md`, `properties.csv`, `transitions.csv`, `counterexample.json`, `screenshots/*.png`), renders `TemporalReplayPreview` and `TemporalStateGallery` cleanly, and passes `temporal_hunt run --flutter --coverage` + `diff` (`improved == true`).
- **Evidence:** present

### <a id="v-t-rt-fl-003"></a>V-T-RT-FL-003 — `[test]` `FlutterMemoryAllocations` controller/notifier leak shrinking

- **Layer:** widget
- **Target:** `TemporalAllocationTracker`, `TemporalLeakedObject`, `widgetPropertyTest(trackDisposedObjects: true)`
- **Files:** [`packages/temporal_prop_flutter/test/flutter_allocation_leak_test.dart`](../../../packages/temporal_prop_flutter/test/flutter_allocation_leak_test.dart), [`packages/temporal_prop_flutter/example/controller_leak_detection.dart`](../../../packages/temporal_prop_flutter/example/controller_leak_detection.dart)
- **Fixtures:** `LeakyQuerySearchField` (`didUpdateWidget` `TextEditingController` overwrite) and `AsyncNotifierLoader` (`create-after-dispose` `ValueNotifier`)
- **Pass:** `widgetPropertyTest(trackDisposedObjects: true)` catches and shrinks both controller overwrite and post-unmount allocation leaks into `NoLeakedDisposables`, and passes once fixed (`dispose()` old controller or guard `mounted`).
- **Evidence:** present
