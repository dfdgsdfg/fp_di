---
type: gap
title: "State Machine Cross-Command Coordination — Known Gaps"
description: "Verified open differences between accepted coordination contracts and the current dangular_state_machine and dangular_overlay implementations."
tags: [state-machine, coordination, command-plan, overlay, temporal, gap]
---

# State Machine Cross-Command Coordination — Known Gaps

## <a id="g-sm-ord-001"></a>G-SM-ORD-001 — Unimplemented `CommandPlan`, `OverlayPlanSteps`, and coordination temporal monitoring

- Spec: [`spec.md#verification`](spec.md#verification) defines `CommandPlan<S, E>`, `onPlan`, `runPlan`, `OverlayPlanSteps`, `buildCoordinationTemporalSpec`, and `CoordinationTemporalObserver` (criteria `V-T-SM-ORD-004` through `V-T-SM-ORD-006` and `V-L-SM-ORD-001`).
- Implementation: Horizontal coordination (`ExecutionLane`, `CommandCoordination`, static DAG validation in `init()`, barriers, and busy drops) is implemented in [`command_state_machine.dart`](../../../packages/dangular_state_machine/lib/src/machine/command_state_machine.dart). Vertical `CommandPlan<S, E>`, `onPlan`, `runPlan`, `OverlayPlanSteps`, `buildCoordinationTemporalSpec`, and `CoordinationTemporalObserver` are not yet present in `packages/dangular_state_machine/` or `packages/dangular_overlay/`.
- Impact: Callers cannot declare sequential `CommandPlan` flows, bridge overlays via `OverlayPlanSteps`, or attach `CoordinationTemporalObserver` yet.
- Resolution condition: Implement `CommandPlan`, `onPlan`/`runPlan`, `OverlayPlanSteps`, `buildCoordinationTemporalSpec`, and `CoordinationTemporalObserver`, and mark `V-T-SM-ORD-004` through `V-T-SM-ORD-006` and `V-L-SM-ORD-001` evidence as `present`.
- Evidence: Verified absent under `packages/dangular_state_machine/lib/` and `packages/dangular_overlay/lib/`.
