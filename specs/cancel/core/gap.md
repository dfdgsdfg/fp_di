---
type: gap
title: "Algebraic Cooperative Cancellation — Known Gaps"
description: "Verified open differences between the accepted fp_cancel algebraic contract and the current implementation."
tags: [cancellation, fp_cancel, gap]
---

# Algebraic Cooperative Cancellation — Known Gaps

## <a id="g-fp-cnl-001"></a>G-FP-CNL-001 — `CancelToken.all` diverges between `CancelToken.cancelled` and already-cancelled `CancelSource` tokens

- Spec: [`spec.md#algebraic-laws`](spec.md#algebraic-laws) requires `CancelToken.cancelled(r)` to compose identically to an already-cancelled `CancelSource` token under `CancelToken.all`.
- Implementation: In [`cancel_token.dart`](../../../packages/fp_cancel/lib/src/cancel_token.dart#L235-L245) and [`cancel_token.dart`](../../../packages/fp_cancel/lib/src/cancel_token.dart#L294-L308), `CancelToken.all` strips `is _CancelledToken` instances while keeping only `lastCancelledReason` in the initial pass, whereas already-cancelled `CancelSource.token` instances pass into `flat` and assemble `CombinedCancelReason([r1, r2])`. Consequently, `CancelToken.all([CancelToken.cancelled(r1), CancelToken.cancelled(r2)])` yields `r2` only, and `CancelToken.all([CancelToken.cancelled(r1), s2.token])` yields `r2` when `s2` cancels instead of `CombinedCancelReason([r1, r2])`.
- Impact: `CancelToken.cancelled(r)` and an already-cancelled `CancelSource.token` are not observationally equivalent under `CancelToken.all` when `CancelReason` provenance is inspected.
- Resolution condition: `CancelToken.all` treats `_CancelledToken` and already-cancelled tokens uniformly when collecting `CombinedCancelReason` (or normalizes single vs multi-token reason rules consistently), and a matching test verifies equivalence.
- Evidence: Inspected `CancelToken.all` in `packages/fp_cancel/lib/src/cancel_token.dart` lines 233–256 and 294–308.
