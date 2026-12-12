---
type: gap
title: "Algebraic Signal Composition — Known Gaps"
description: "Verified open differences between the accepted fp_signal spec and its implementation."
tags: [runtime, signal, algebra, gap]
---

# Algebraic Signal Composition — Known Gaps

[Requirements](requirements.md) · [Design](spec.md) · [Decision log](log.md)

## <a id="g-rt-sg-001"></a>G-RT-SG-001 — Selective Applicative combinators and active-branch-only subscriptions are not yet implemented

- Spec: [`R-UC-RT-SG-007`](requirements.md#r-uc-rt-sg-007), [`V-T-RT-SG-009`](requirements.md#v-t-rt-sg-009), and [`spec.md#internal-push-pull-engine-contracts`](spec.md#internal-push-pull-engine-contracts) require `SignalChoice` (`SignalLeft`, `SignalRight`), `SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`, `.select` / `.branch` / `.choose` / `.when` / `.orElse`, static rank/shape over-approximation, and active-branch-only attach/detach.
- Implementation: `packages/fp_signal/lib/fp_signal.dart`, `packages/fp_signal/lib/src/runtime/combinators.dart`, `packages/fp_signal/lib/src/runtime/extensions.dart`, and `packages/fp_signal/lib/src/runtime/derived_node.dart` expose only `MapSignal`, `DistinctSignal`, and `CombiningSignal2..8`, and attach unconditionally to every parent in `_uniqueParents`.
- Impact: Consumers cannot express short-circuiting conditional signals that keep inactive branches unsubscribed and unevaluated without falling back to eager `.zip.mapN` combinations.
- Resolution condition: `fp_signal` implements the Selective Applicative API, active-branch-only lifecycle, and static `SignalShapeGraph` over-approximation, and satisfies [`V-T-RT-SG-009`](requirements.md#v-t-rt-sg-009).
- Evidence: Inspected `packages/fp_signal/lib/fp_signal.dart`, `packages/fp_signal/lib/src/runtime/combinators.dart`, `packages/fp_signal/lib/src/runtime/extensions.dart`, and `packages/fp_signal/lib/src/runtime/derived_node.dart`.
