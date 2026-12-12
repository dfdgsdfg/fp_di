---
type: gap
title: "Algebraic ValueListenable Composition — Known Gaps"
description: "Verified open differences between the accepted fp_listenable spec and its implementation."
tags: [runtime, listenable, algebra, gap]
---

# Algebraic ValueListenable Composition — Known Gaps

[Requirements](requirements.md) · [Design](spec.md) · [Decision log](log.md)

## <a id="g-rt-vl-002"></a>G-RT-VL-002 — Selective ValueListenable subclasses and extensions are not yet implemented

- Spec: [`R-UC-RT-VL-007`](requirements.md#r-uc-rt-vl-007), [`V-T-RT-VL-010`](requirements.md#v-t-rt-vl-010), and [`spec.md#3-concrete-derived-valuelistenable-classes-packagefp_listenablefp_listenabledart`](spec.md#3-concrete-derived-valuelistenable-classes-packagefp_listenablefp_listenabledart) require `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, `OrElseValueListenable`, re-exported `SignalChoice` (`SignalLeft`, `SignalRight`), and `.select` / `.branch` / `.choose` / `.when` / `.orElse` chaining over [`G-RT-SG-001`](../core/gap.md#g-rt-sg-001).
- Implementation: `packages/fp_listenable/lib/fp_listenable.dart`, `packages/fp_listenable/lib/src/combinators.dart`, and `packages/fp_listenable/lib/src/extensions.dart` expose only `MapValueListenable`, `DistinctValueListenable`, and `CombiningValueListenable2..8`.
- Impact: Flutter callers cannot compose short-circuiting conditional `ValueListenable` graphs that detach inactive Flutter listenable branches automatically.
- Resolution condition: `fp_signal` resolves [`G-RT-SG-001`](../core/gap.md#g-rt-sg-001), `fp_listenable` implements the selective adapter subclasses, re-exports, and extensions, and satisfies [`V-T-RT-VL-010`](requirements.md#v-t-rt-vl-010).
- Evidence: Inspected `packages/fp_listenable/lib/fp_listenable.dart`, `packages/fp_listenable/lib/src/combinators.dart`, and `packages/fp_listenable/lib/src/extensions.dart`.
