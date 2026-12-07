---
type: log
title: "Runtime Temporal Monitor — Decision Log"
description: "Accepted decisions for online ptLTL evaluation, short-circuiting, and finite-trace liveness boundaries."
tags: [runtime, monitor, log]
---

# Runtime Temporal Monitor — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-03] decision | Use past-aware short-circuiting in PastEvaluator and AlwaysProperty.when

- Context: Unconditional eager evaluation caused null-check failures on idiomatic Dart guards such as `when: (s) => s.externalNotification is PlayMediaExtNotif, holds: (s) => (s.externalNotification! as PlayMediaExtNotif)...`, while unconditional short-circuiting skipped updating nested `once(...)` or `previously(...)` state bits when an antecedent was false.
- Decision: Inspect `TemporalExpr.hasPastOperators` at compile time. Short-circuit purely propositional right branches (`!hasPastOperators`) and advance right branches containing past-time operators on every step.
- Consequences: Both Dart type-narrowed safety guards and nested past-time temporal formulas work accurately without defensive null checks in user code.

## [2026-12-03] decision | Separate Weak (allowDispose=true) and Strong (allowDispose=false) runtime liveness

- Context: Finite UI tests and user navigation frequently dispose a ViewModel while an async request is still `busy`. Treating every open `LeadsTo` obligation at `dispose()` as a failure creates false positives, while ignoring all open obligations misses resource-cleanup leaks.
- Decision: Require each `LeadsTo` and `Eventually` property to declare `allowDispose` (defaulting to `false`), clearing obligations on `dispose()` only when `allowDispose == true` while still enforcing `checkQuiescence()`, `withinSteps`, and Zone-aware `within` timers.
- Consequences: UI loading states use `allowDispose: true` without flaky widget unmounts, while teardown obligations (locks, native handles, timers) remain strictly enforced.
