---
type: requirement
title: "Workspace Algebraic Architecture — Requirements"
description: "Requirements for centralizing workspace algebraic structures, cross-domain morphisms, SM/VM interaction laws, and the planned Lean 4 theorem boundary."
tags: [algebra, architecture, laws, verification]
id_prefix: "WS-ALG"
---

# Workspace Algebraic Architecture — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

The workspace composes several algebraic abstractions across packages: selective dependency graphs (`fp_di`), synchronous reactive signals (`fp_signal`), cooperative cancellation lattices (`fp_cancel`), typed route prisms (`fp_path`), temporal logic specifications (`temporal_prop_core`), and command-driven state machines (`dangular_state_machine`, `dangular_view_model`). When these structures intersect inside `CommandStateMachine`, `CommandViewModel`, and `CommandPlan`, undocumented side conditions and cross-domain interactions create subtle semantic mismatches.

A central meta specification maps each algebraic domain, defines cross-domain interaction laws, and states the planned Lean 4 theorem boundary without duplicating domain-local axioms.

## Scope

- Central workspace inventory mapping every algebraic type family to its carrier, equivalence relation, owning domain spec, and planned Lean 4 tier.
- Cross-domain morphisms and interaction contracts across `fp_cancel`, `fp_signal`, `fp_di`, `temporal_prop_core`, `temporal_prop`, `dangular_state_machine`, `dangular_view_model`, `dangular_router`, and `dangular_overlay`.
- Explicit classification of planned Lean 4 mechanization targets versus finite `temporal_prop` model-checking suites.
- Normative authoring rules requiring every domain spec with algebraic combinators to document axioms, preconditions, and explicit non-laws.

## Out of Scope

- Implementing Dart runtime changes or fixing code gaps inside this specification effort.
- Installing Lean 4 / `elan` or authoring `.lean` proof artifacts in this effort.
- Replacing or duplicating domain-local laws owned by individual `specs/<domain>/<topic>/spec.md` documents.

## User Stories

- <a id="r-us-ws-alg-001"></a>**R-US-WS-ALG-001** — As a workspace maintainer, I want one canonical map of every algebraic structure, its equivalence relation, and its owning spec, so that composition assumptions stay explicit across packages.
- <a id="r-us-ws-alg-002"></a>**R-US-WS-ALG-002** — As a state machine and view model maintainer, I want explicit interaction laws across cancellation, signals, coordination, and temporal monitors, so that cross-cutting compositions preserve behavioral guarantees.
- <a id="r-us-ws-alg-003"></a>**R-US-WS-ALG-003** — As a verification maintainer, I want a clear boundary between finite `temporal_prop` model checking and planned Lean 4 theorems, so that each verification technique proves what fits its formal strength.

## Use Cases

- <a id="r-uc-ws-alg-001"></a>**R-UC-WS-ALG-001** — Author and classify domain algebraic laws
  - Actor: spec author
  - Trigger: adding or revising an algebraic type family in any workspace domain
  - Preconditions: canonical domain spec triad under `specs/<domain>/<topic>/`
  - Main flow: The owning domain `spec.md` **MUST** state the algebraic carrier, operations, equivalence relation, required preconditions, algebraic laws, and explicit non-laws. `specs/algebra/spec.md` **MUST** register the domain in the workspace map without duplicating local domain axioms.
  - Alternative flows: Known implementation divergences from accepted algebraic laws **MUST** be recorded in the owning topic's `gap.md` with exact code evidence and resolution conditions.
  - Postcondition: Every algebraic type family has one canonical owner and observable law boundary.

- <a id="r-uc-ws-alg-002"></a>**R-UC-WS-ALG-002** — Specify cross-domain morphisms and SM/VM interaction laws
  - Actor: architecture maintainer
  - Trigger: composing two or more algebraic domains across package boundaries
  - Preconditions: domain specs for each participating package
  - Main flow: `specs/algebra/spec.md` **MUST** specify the cross-domain morphisms and interaction contracts: the `CancelToken` ↔ `Signal<bool>` Galois connection, the `SignalBatch` ↔ `TemporalMonitor` commit homomorphism, the `LifecyclePhase × CancelState` product automaton, the three-axis SM/VM concurrency plus `CommandPlan` laws, the Track A/B trace preservation quotient bounds, and the cross-subsystem teardown and linear settlement order.
  - Alternative flows: Any current implementation mismatch against a cross-domain interaction contract **MUST** link to its owning `gap.md` entry.
  - Postcondition: Cross-domain boundaries specify exact invariants and non-laws across SM, VM, DI, Signal, Cancel, Temporal, Router, and Overlay.

- <a id="r-uc-ws-alg-003"></a>**R-UC-WS-ALG-003** — Bind planned Lean 4 mechanization targets
  - Actor: formal verification maintainer
  - Trigger: scoping unbounded structural theorems or verifier-soundness proofs
  - Preconditions: formal verification boundary in [`R-UC-VR-FORM-003`](../verification/formal/requirements.md#r-uc-vr-form-003)
  - Main flow: The Lean 4 catalog **MUST** list each planned theorem's module boundary, target claim, explicit semantic hypotheses, and separation from finite `ModelChecker` obligations.
  - Alternative flows: While Lean toolchains remain absent, planned theorems **MUST NOT** be claimed as verified evidence.
  - Postcondition: Finite protocol checks and unbounded Lean 4 obligations stay cleanly separated and auditable.

## Verification

- <a id="v-l-ws-alg-001"></a>**V-L-WS-ALG-001** `[lint]` Given `specs/algebra/` and every linked domain spec topic, when `dart run agents/scripts/validate_specs.dart --final` and `dart run agents/scripts/check_vocabulary.dart --prose` execute, then both validators exit 0 with zero errors and zero warnings. Covers: `R-US-WS-ALG-001`, `R-UC-WS-ALG-001`.
- <a id="v-t-ws-alg-001"></a>**V-T-WS-ALG-001** `[test]` Given the algebraic law and temporal verification suites across `fp_di`, `fp_signal`, `fp_cancel`, `fp_path`, `temporal_prop_core`, `temporal_prop`, and `dangular_state_machine`, when each owning domain runs its mapped verification criteria, then conforming invariants pass and every verified implementation divergence remains recorded in the owning topic's `gap.md`. Covers: `R-US-WS-ALG-001`, `R-US-WS-ALG-002`, `R-UC-WS-ALG-001`, `R-UC-WS-ALG-002`.
- <a id="v-l-ws-alg-002"></a>**V-L-WS-ALG-002** `[lint]` Given the Lean 4 mechanization catalog in `specs/algebra/spec.md`, when reviewed against [`specs/verification/formal/spec.md`](../verification/formal/spec.md#lean-boundary), then every entry declares its domain, semantic hypotheses, and planned boundary while preserving that Lean proofs remain absent until mechanized. Covers: `R-US-WS-ALG-003`, `R-UC-WS-ALG-003`.
