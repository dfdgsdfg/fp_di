---
type: requirement
title: "Runtime Temporal Monitor Requirements"
description: "Unified 6+2 channel observation timeline, Quint-style temporal formulas, O(1) online ptLTL evaluation, bounded LTLf liveness obligations, and test-zone capture."
tags: [runtime, monitor, ptltl, liveness]
id_prefix: "RT-MN"
---

# Runtime Temporal Monitor Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Conventional unit and widget assertions inspect isolated snapshots after an
action finishes. Multi-channel ViewModels fail across sequences of events,
state transitions, transition statuses, one-shot notifications, external
mediation callbacks, and Flutter widget or async lifecycle boundaries.

The runtime monitor evaluates Quint-style safety, transition, past-time LTL,
and bounded liveness properties online against every observed step and emits
structured TLA+/Quint-style counterexample traces on violation.

## Scope

- Unified 6+2 channel `TemporalSnapshot` timeline and bounded `TraceRingBuffer`.
- Quint-style `TemporalExpr` AST (`prop`, `and`, `or`, `implies`, `iff`, `not`,
  `once`, `historically`, `previously`, `since`, `allHold`, `anyHolds`) and
  `TemporalProperty` (`always`, `transition`, `leadsTo`, `eventually`).
- Online $O(1)$-memory ptLTL evaluation and past-aware short-circuit semantics.
- Finite-trace liveness (`LeadsTo`, `Eventually`) across step bounds, Zone-aware
  duration bounds, disposal (`allowDispose`), and quiescence (`checkQuiescence`).
- `TemporalViolation` formatting and `TemporalTestZone` capture/coverage sessions.

## Out of Scope

- Release AOT zero-cost stripping and Flutter observer wiring, owned by
  [Project architecture](../architecture/requirements.md).
- Explicit-state model checking, fairness pruning, built-in stdlib modules,
  and stateful PBT shrinking, owned by
  [Verification checker](../checker/requirements.md).

## User Stories

- <a id="r-us-rt-mn-001"></a>**R-US-RT-MN-001** — As a ViewModel author, I want safety, prime-state transition, and past-time temporal properties checked on every emitted step, so that illegal sequences fail immediately with a recent trace.
- <a id="r-us-rt-mn-002"></a>**R-US-RT-MN-002** — As a Flutter developer, I want liveness properties (`LeadsTo` and `Eventually`) bounded by steps, duration, disposal, or quiescence, so that stuck loading states and leaked obligations fail without waiting forever.
- <a id="r-us-rt-mn-003"></a>**R-US-RT-MN-003** — As a test author, I want a zone-scoped session that captures violations and property coverage without crashing immediately, so that I can write negative controls and vacuity checks.

## Use Cases

- <a id="r-uc-rt-mn-001"></a>**R-UC-RT-MN-001** — Record a unified 6+2 channel timeline
  - Actor: ViewModel, widget observer, or async zone
  - Trigger: calling `onCreate`, `onEvent`, `onStateChange`, `onTransitionStatus`, `onNotification`, `onExternalEvent`, `onExternalNotification`, `onFailure`, `onWidgetLifecycle`, `onAsyncLifecycle`, or `onDispose`
  - Preconditions: Active `TemporalMonitor`
  - Main flow: The monitor **MUST** assign a monotonically increasing `stepIndex`, retain current state, transition status, disposal flag, and environment snapshots across steps, expose transient inputs (`event`, `notification`, `externalEvent`, `externalNotification`, `failure`) only on the step where they occur, and store the most recent `maxTraceHistory` snapshots in a ring buffer.
  - Alternative flows: Calling any recording method before `onCreate` **MUST** synthesize an initial `create` step automatically.
  - Postcondition: Every property evaluates on an immutable, complete `TemporalSnapshot`.

- <a id="r-uc-rt-mn-002"></a>**R-UC-RT-MN-002** — Evaluate online ptLTL and safety invariants
  - Actor: `TemporalMonitor`
  - Trigger: each recorded `TemporalSnapshot`
  - Preconditions: Compiled `AlwaysProperty` or `TransitionProperty`
  - Main flow: `AlwaysProperty` **MUST** evaluate on every step; `TransitionProperty` **MUST** evaluate only when both `prevState` and `state` exist on a state-change step. `once`, `historically`, `previously`, and `since` **MUST** update in $O(1)$ memory per operator. Binary operators (`&&`, `||`, `=>`) and `AlwaysProperty.when` **MUST** advance a right-hand branch containing past-time operators on every step, and **MUST** short-circuit a purely propositional right-hand branch when the left-hand condition already determines the result.
  - Alternative flows: A failing property **MUST** report a `TemporalViolation` (`AssertionError`) containing monitor name, property name, formula description, failure reason, step index, and formatted recent trace.
  - Postcondition: Type-narrowed propositional guards (`x is Foo => (x as Foo).ok`) do not throw null/cast errors, while nested past-time formulas never miss earlier events.

- <a id="r-uc-rt-mn-003"></a>**R-UC-RT-MN-003** — Track finite-trace liveness obligations
  - Actor: `TemporalMonitor`
  - Trigger: `trigger` becomes true on `LeadsToProperty`, monitor creation on `EventuallyProperty`, subsequent steps, timer expiration, `onDispose`, or `checkQuiescence`
  - Preconditions: Compiled `LeadsToProperty` or `EventuallyProperty`
  - Main flow: Opening an obligation **MUST** resolve immediately if `target` already holds on the same step, otherwise track `openedAtStep` and schedule a Zone-aware `Timer` when `within` is set. Exceeding `withinSteps` or `within` **MUST** emit a `TemporalViolation`. `onDispose` **MUST** cancel active timers and **MUST** fail unresolved obligations when `allowDispose` is `false` while clearing them silently when `allowDispose` is `true`. `checkQuiescence` **MUST** fail any remaining open obligation.
  - Alternative flows: `disposeMonitor()` cancels pending timers cleanly without leaving dangling timers in tests.
  - Postcondition: Finite executions verify liveness without timer leaks or false positives on allowed user navigation exits.

- <a id="r-uc-rt-mn-004"></a>**R-UC-RT-MN-004** — Capture violations and coverage inside `TemporalTestZone`
  - Actor: test suite or PBT runner
  - Trigger: running code inside `TemporalTestZone.capture` or `TemporalTestZone.runManaged`
  - Preconditions: Code executing inside the Dart zone
  - Main flow: Every `TemporalMonitor` created inside the zone **MUST** register itself with the active `TemporalZoneSession`. Violations **MUST** route into `session.violations` (suppressing throws when `throwOnViolation` is `false`). The session **MUST** support `checkAllQuiescence()`, `disposeAllMonitors()`, and aggregated per-property `TemporalPropertyCoverage` (`evaluations`, `triggers`, `resolutions`, `violations`).
  - Alternative flows: Outside a `TemporalTestZone`, violations throw `TemporalViolation` directly.
  - Postcondition: Negative-control tests and stateful PBT runners observe all monitor violations and coverage without manual monitor plumbing.

## Verification

- <a id="v-t-rt-mn-001"></a>**V-T-RT-MN-001** `[test]` Given a `TemporalMonitor` with `always`, `transition`, `once`, `historically`, `previously`, and `since`, when valid and violating sequences run, then valid traces pass and violations produce a `TemporalViolation` naming the monitor, property, and violating step. Covers: R-US-RT-MN-001, R-UC-RT-MN-001, R-UC-RT-MN-002.
- <a id="v-t-rt-mn-002"></a>**V-T-RT-MN-002** `[test]` Given an implication whose consequent contains `once(...)` and an invariant whose `when` guard narrows a nullable type in a propositional `holds` predicate, when the antecedent is false on earlier steps, then `once(...)` still records earlier events while propositional type-narrowed guards do not throw. Covers: R-US-RT-MN-001, R-UC-RT-MN-002.
- <a id="v-t-rt-mn-003"></a>**V-T-RT-MN-003** `[test]` Given `LeadsToProperty` with `withinSteps`, `within: Duration`, `allowDispose: true`, and `allowDispose: false`, when each boundary triggers, then step-bound, timer-bound, and strong-dispose violations fire while weak-dispose clears cleanly without leaking timers. Covers: R-US-RT-MN-002, R-UC-RT-MN-003.
- <a id="v-t-rt-mn-004"></a>**V-T-RT-MN-004** `[test]` Given `TemporalTestZone.capture` and `TemporalTestZone.runManaged`, when monitors run inside the zone, then violations are collected in order and per-property trigger and resolution counts aggregate across monitors. Covers: R-US-RT-MN-003, R-UC-RT-MN-004.
