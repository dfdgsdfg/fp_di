---
type: log
title: "Workspace Algebraic Architecture — Decision Log"
description: "Accepted decisions governing workspace algebraic specification ownership, cross-domain interaction contracts, and the Lean 4 mechanization boundary."
tags: [algebra, decisions, log]
---

# Workspace Algebraic Architecture — Decision Log

[Requirements](requirements.md) · [Spec](spec.md)

Append accepted decisions only. Newest at the bottom.

## [2026-12-14] decision | Centralize cross-domain algebraic morphisms in specs/algebra while keeping domain axioms local and Lean 4 deferred

- Context: Algebraic structures across `fp_di`, `fp_signal`, `fp_cancel`, `fp_path`, `temporal_prop`, `dangular_state_machine`, `dangular_view_model`, `dangular_router`, and `dangular_overlay` evolved across separate topics. Some domain specs omitted axioms and non-laws, and cross-domain interactions in SM and VM (signal batching vs temporal monitoring, parent cancellation vs disposal, three-axis concurrency vs `CommandPlan`, and Track A quotient bounds) lacked one unifying specification.
- Decision: Create `specs/algebra/` (`WS-ALG`) to own the workspace algebraic map, cross-domain morphisms and interaction contracts, and the planned 3-tier Lean 4 theorem catalog, while keeping each domain's local axioms and non-laws in its owning `spec.md` and tracking verified implementation divergences in each owning topic's `gap.md`. Keep Lean 4 toolchain installation and `.lean` proof authoring deferred until specifications settle.
- Consequences: Domain topics avoid cross-cutting duplication, SM/VM interaction hazards become explicit contracts with traceable `gap.md` entries, and future Lean 4 proofs have well-scoped hypotheses separated cleanly from `temporal_prop` finite model checking.
- References: [Workspace algebraic spec](spec.md), [Formal verification Lean boundary](../verification/formal/spec.md#lean-boundary).
