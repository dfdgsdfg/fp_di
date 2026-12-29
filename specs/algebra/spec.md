---
type: spec
title: "Workspace Algebraic Architecture — Spec"
description: "Central workspace map of domain algebraic structures, cross-domain morphisms, SM/VM interaction contracts, and planned Lean 4 mechanization targets."
tags: [algebra, architecture, laws, lean]
depends_on:
  - "specs/verification/formal/spec.md"
  - "specs/di/lifecycle/spec.md"
  - "specs/signal/core/spec.md"
  - "specs/cancel/core/spec.md"
  - "specs/path/core/spec.md"
  - "specs/state_machine/core/spec.md"
  - "specs/state_machine/coordination/spec.md"
  - "specs/state_machine/view_model/spec.md"
---

# Workspace Algebraic Architecture — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

Each canonical domain specification under `specs/<domain>/<topic>/spec.md` owns its local algebraic axioms, preconditions, and non-laws. This workspace meta specification defines the combined algebraic map across packages, specifies cross-domain morphisms and interaction contracts where `dangular_state_machine` and `dangular_view_model` intersect cancellation, signals, coordination, and temporal verification, and indexes the planned Lean 4 mechanization catalog.

This design fulfills [the workspace algebraic requirements](requirements.md) and records architectural ownership in [the decision log](log.md).

## Workspace Algebraic Map

```mermaid
flowchart LR
  cnl["fp_cancel: Lattice + CancelTask"]
  sig["fp_signal / fp_listenable: Selective FRP + Rank DAG"]
  pth["fp_path: Partial Prism + Indexed Monoid"]
  di["fp_di: Selective DI + Under/Over + Module"]
  tmp["temporal_prop_core / temporal_prop: ptLTL + TemporalSpec + RoseTree"]
  sm["dangular_state_machine: Context/Command Algebra + 3-Axis Coordination + CommandPlan"]
  vm["dangular_view_model: Product Channels + ValueListenable Lift"]
  rtr["dangular_router: Non-Empty Stack + Parse/Resolve/Apply"]
  ovl["dangular_overlay: Lexicographic Order + Linear Future"]
  bnd["dangular_fp_di / dangular: Session Teardown Order"]

  cnl <-->|"Galois (toCancelToken -| asSignal)"| sig
  cnl -->|"episode token"| di
  cnl -->|"lattice + CancelTask"| sm
  sig -->|"StateEmitter + SignalBatch"| sm
  sig -->|"ValueListenable nat. trans."| vm
  tmp -->|"6+2 monitor + ModelChecker"| sm
  di -->|"lifecycle + cancel bridge"| bnd
  pth -->|"RouteablePath"| rtr
  pth -->|"allowedRoutes"| ovl
  sm --> vm
  sm --> rtr
  sm --> ovl
  rtr --> bnd
  vm --> bnd
```

| Domain / Package | Carrier Types | Algebraic Structure | Equivalence (`≡`) | Owning Spec | Lean Tier |
|---|---|---|---|---|---|
| `fp_cancel` | `CancelToken`, `CancelTask<T>` | Bounded distributive lattice; Reader/Error/Cancel monad + concurrent applicative | `≡_bool` (`isCancelled` trace), `≡_reason` (cause) | [`specs/cancel/core/spec.md`](../cancel/core/spec.md#algebraic-laws) | Tier 3 |
| `fp_signal` / `fp_listenable` | `Signal<T>`, `SignalChoice`, `ValueListenable<T>` | Non-rigid Selective Applicative (`Time -> T`); static rank semilattice; equivalence quotient | Extensional equality over distinct value histories under `SignalEquals` | [`specs/signal/core/spec.md`](../signal/core/spec.md#algebraic-laws) | Tier 3 |
| `fp_path` | `PathCodec<T>`, `PatternPath<P>`, `CanonicalPath<P>` | Partial prism + invariant functor; indexed monoidal builder; strict weak order precedence | Structural `==` on `CanonicalPath<P>` and `PatternPath<P>` | [`specs/path/core/spec.md`](../path/core/spec.md#algebraic-laws) | Tier 3 |
| `fp_key` / `fp_key_flutter` | `IdentityKey`, `ValueIdentityKey<V>`, `ObjectIdentityKey`, `UniqueIdentityKey`, `ScopedIdentityKey`, `TypedIdentityKey<T>` | Free monoid (`/` with identity `IdentityKey.root`); prefix partial order (`hasPrefix`/`stripPrefix`); injective `LocalKey` embedding (excluding `GlobalKey`) | Disjoint equality species (`==` value, `identical` object/nominal, canonical list, exact `Type`); lossless `LocalKey` round-trip | [`specs/key/core/spec.md`](../key/core/spec.md#building-blocks) | Tier 3 |
| `fp_di` | `Dependency<A>`, `Component<A>`, `Module` | Non-rigid Selective Applicative; Under/Over homomorphism; free monoid + fixpoint closure; down-set rollback | Published values + shape equality + member/origin equality | [`specs/di/lifecycle/spec.md`](../di/lifecycle/spec.md#shape-algebra) | Tier 3 |
| `temporal_prop_core` / `temporal_prop` | `TemporalExpr`, `TemporalSpec`, `PastEvaluator`, `ShrinkTree`, `Gen` | Boolean + ptLTL + Safety/Response LTL; 1-bit Moore automaton; partial keyed monoid + contravariant functor; Rose-tree monad; Kripke WF/SF + stuttering refinement | Trace satisfaction (`σ ⊨ φ`), bisimulation, and distributional equivalence | [`specs/temporal/architecture/spec.md`](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/architecture/spec.md#algebraic-composition-rules) | Tier 1 & Tier 3 |
| `dangular_state_machine` (Core) | `CommandContext`, `Command`, `StateEmitter` | Reader `local` + Lens `focus` + Profunctor `Command`; three-stage runner resolution; staged/stream dual emitter | Observable state, observer events, and `CompletableEvent` settlement | [`specs/state_machine/core/spec.md`](../state_machine/core/spec.md#algebraic-laws) | Tier 2 |
| `dangular_state_machine` (Coordination) | `ExecutionLane`, `CommandCoordination`, `CommandPlan<S, E>` | Bounded partial join-semilattice + finite lane DAG; Selective-first interaction tree with `recover`, absorbing `cancel`, and `ensure` | Trace of `PlanOutcome`, side effects, and lock/cleanup intervals | [`specs/state_machine/coordination/spec.md`](../state_machine/coordination/spec.md#1-three-axis-algebraic-structure) | Tier 2 |
| `dangular_view_model` | `CommandViewModel`, `ViewCommand`, `ListenableStateEmitter` | Product channels (`State × Transition × Notification × Notifiers`); natural transformation `Signal -> ValueListenable` | Batched `ValueListenable` updates, notifications, and `TransitionStatus` | [`specs/state_machine/view_model/spec.md`](../state_machine/view_model/spec.md#algebraic-laws) | Tier 2 |
| `dangular_router` | `RouterState`, `RouteParseResult`, `RouteResolveResult`, `SessionRouterProxy` | Non-empty stack quotient (`|stack| >= 1`); sum-type pipeline; monotone authority revocation | Stack sequence + route identity + `CompletableEvent` settlement | [`specs/router/core/spec.md`](../router/core/spec.md#algebraic-invariants) | — |
| `dangular_overlay` | `OverlayNavigatorState`, `OverlayRoute<T>`, `PriorityOverlayScheduler` | Filtered lexicographic total order; single-active priority automaton; linear one-shot future | Sorted `visibleStack`/`paintStack` + exact-once `route.future` settlement | [`specs/router/overlay/spec.md`](../router/overlay/spec.md#algebraic-invariants) | — |

## Cross-Domain Morphisms and Interaction Laws

### 1. Cancel ↔ Signal Galois Connection (`fp_cancel` ↔ `fp_signal`)

Let $\mathcal{M}$ denote monotone boolean signals $s : \mathbb{N} \to \mathbb{B}$ satisfying $s(t) \implies s(t')$ for all $t \le t'$, and let $\mathcal{S}$ denote general discrete boolean signals.

- `CancelTokenSignalBridge.asSignal` defines an order-preserving embedding $\gamma : \text{CancelToken} \to \mathcal{M}$ with $\gamma(t)(\tau) = t.\text{isCancelled}(\tau)$.
- `SignalCancelBridge.toCancelToken` (`cancelTokenWhen`) defines the first-hitting-time monotone closure $\alpha : \mathcal{S} \to \text{CancelToken}$ with $\alpha(p)(\tau) = \bigvee_{u \le \tau} p(u)$.
- Under Boolean trace equivalence $\equiv_{\text{bool}}$ (`isCancelled`), $(\alpha \dashv \gamma)$ forms an adjunction (Galois reflection onto monotone latches):
  - **Retraction:** `t.asSignal().toCancelToken() ≡_bool t` for every `CancelToken` `t`.
  - **Extensivity:** `p(τ) => p.toCancelToken().asSignal()(τ)` for every `Signal<bool>` `p` and step `τ`.
  - **Idempotence:** `p.toCancelToken().asSignal().toCancelToken() ≡_bool p.toCancelToken()`.
- **Explicit non-law (reason erasure):** `asSignal().toCancelToken()` replaces the original `CancelReason` with `SignalCancelReason`, so `≡_reason` does not round-trip.

### 2. SignalBatch ↔ TemporalMonitor Commit Homomorphism (`fp_signal` × `dangular_state_machine` × `temporal_prop_core`)

When `CommandStateMachine` or `CommandViewModel` executes inside `SignalBatch.run` / `ListenableBatch.run`, state and transition updates stage through `fp_signal` Phase 1a before Phase 1b/2 listeners run.

- **Commit-before-monitor invariant:** `TemporalMonitor` and `StateMachineObserver` callbacks for `StateEmitter` and `CommandViewModel.transition` **MUST** observe committed post-Phase-1a values rather than speculative pre-commit writes.
- **Aborted-batch silence:** If `SignalBatch.run` rejects an async `Future` return and invokes `discardStaged()`, `TemporalMonitor` and observers **MUST NOT** record ghost transitions or notifications from the discarded batch.
- **Cross-channel atomicity:** Updating both `state` and `transition` inside one `SignalBatch.run` **MUST** present a consistent post-commit snapshot when cross-channel temporal invariants evaluate.

### 3. Lifecycle × Cancel Product Automaton (`fp_cancel` × `dangular_state_machine` × `dangular_view_model`)

`CommandStateMachine` composes two orthogonal state axes: `LifecyclePhase ∈ {uninitialized, initialized, disposing, disposed}` and `CancelState ∈ {active, cancelled}` driven by `parentCancelToken | _disposeCancel.token`.

```mermaid
stateDiagram-v2
  [*] --> UninitActive: construct(parentToken active)
  [*] --> UninitCancelled: construct(parentToken already cancelled)
  UninitActive --> InitActive: init()
  UninitActive --> UninitCancelled: parentToken cancels
  InitActive --> InitCancelled: parentToken cancels
  UninitCancelled --> DisposingCancelled: dispose()
  InitCancelled --> DisposingCancelled: dispose()
  InitActive --> DisposingCancelled: dispose()
  UninitActive --> DisposingCancelled: dispose()
  DisposingCancelled --> DisposedCancelled: disposers + ensure + onDispose() settle
```

- **Monotonicity:** Both `CancelState` (`active -> cancelled`) and `LifecyclePhase` (`uninitialized -> initialized -> disposing -> disposed`, or `uninitialized -> disposing -> disposed`) **MUST** transition monotonically.
- **Parent-cancel vs disposal separation:** Cancelling `parentCancelToken` **MUST** reject new dispatches, ignore new emissions, cancel in-flight commands, and halt periodic timers, **MUST NOT** close owned state/transition/notification channels synchronously inside a constructor, and **MUST NOT** emit `TemporalMonitor.onDispose()` or mark `isDisposed == true` until `dispose()` finishes cleanup.

### 4. SM / VM Three-Axis Concurrency × CommandAlgebra × CommandPlan Laws

Cross-command orchestration combines three concurrency layers (`EventPolicy` per command type, `CancelGroup` fire-and-forget generations, and `CommandCoordination` partial join-semilattice + `ExecutionLane` DAG) with `CommandAlgebra` lifting and `CommandPlan` interaction trees:

- **Cleanup-before-reuse invariant:** Whenever `EventPolicy.restartable`, `CancelGroup` rotation, `cancelAndAwaitGroups`, or `CommandPlan.ensure` cancels an active command or plan, serialized successors (same `sequential` runner, same `ExecutionLane`, or `cancelAndAwaitGroups` replacements) **MUST NOT** enter `before()` or `execute()` until the cancelled run's async `after()` and `ensure` finalizer settle.
- **Scope-boundary cancellation routing:** Command-level wrappers (`withCancelToken`, `withScopedCancel`, `withTimeout`) narrow the active run token after `bindContext` so cancellation fires `CommandObserver.onCommandCancel` and skips `execute()` and error hooks. Sub-step `CancelTask.withTimeout` or `context.withCancel` leaves the outer run token and `emit` live. `ViewCommandContextAlgebra` preserves `ViewCommandContext` channels across context projections.
- **Static DAG inspectability:** `CommandStateMachine.init()` cross-lane cycle checks **MUST** rely on statically declared `ExecutionLane` metadata (`afterLanes` and static child-lane declarations on `onPlan`) without invoking runtime event closures during `init()`.
- **Non-commutativity note:** `CommandCoordination.merge` (`+`) is a bounded partial join-semilattice that rejects conflicting distinct `ExecutionLane`s with `ArgumentError`. On `CommandPlan`, `recover` intercepts only `PlanOutcome.failed`, whereas `PlanOutcome.cancelled` and `PlanOutcome.dropped` are absorbing left-zeroes across `recover`.

### 5. Track A / Track B Trace Preservation & Quotient Soundness (`verification.dart` × `temporal_prop`)

`dangular_state_machine/verification.dart` connects live `CommandStateMachine` / `CommandViewModel` instances to `temporal_prop`:

- **Track A single-edge 0-stutter quotient (`DirectFiniteModelConfig`):** Synthesizes a 0-stutter (`allowStuttering: false`) Track B `TemporalModelBinding` via `toModelBinding()`, mapping one synchronous event dispatch onto one transition `(prevSnapshot -> nextSnapshot)` keyed by `(state, hasState, status, disposed)`. Because `StateMachineVerifier` runs unified `checkRefinement()` on synthesized Track A bindings, hidden-state divergence across multi-step traces is caught directly; overall, Track A preserves `TemporalSpec` validity **only** when:
  1. Every probed command settles synchronously without async gaps,
  2. The machine owns zero hidden state outside `state` and `currentTemporalStatus` (no unprojected `ShadowStateMixin` or private mutable fields affecting transitions), and
  3. Evaluated properties depend only on per-event settled snapshots rather than intra-command intermediate steps (`busy -> idle` transitions or multiple notifications within one event).
- **Track B refinement obligation (`TemporalModelBinding`):** Async machines, `EventPolicy` concurrency, `ShadowStateMixin` hosts, and multi-step channel sequences **MUST** use Track B (`TemporalRefinement` + `AsyncFuzzController` PBT) to relate concrete multi-snapshot traces to abstract `TemporalModel<M>` steps via stuttering simulation.

### 6. Cross-Subsystem Teardown Order & Linear Resource Settlement (`fp_di` × `ViewModel` × `Router` × `Overlay`)

When a full-stack session closes across `dangular_fp_di`, `dangular_view_model`, `dangular_router`, `dangular_overlay`, and `dangular`:

- **Session teardown partial order:**
  `SessionRouterProxy.detach()` $\prec$ `scopeListenable.value = appScope` $\prec$ `sessionScope.dispose()` $\prec$ `CancelToken.cancel(DisposedCancelReason)` $\prec$ reverse-dependency `StateMachine.dispose()` $\prec$ `ensure` cleanup $\prec$ `TemporalMonitor.onDispose()` $\prec$ `TemporalRegistry.detach()`.
- **Linear `OverlayRoute<T>.future` settlement:** Every pushed or enqueued `OverlayRoute<T>` **MUST** settle its `future` **exactly once** across normal dismissal, duplicate-id replacement, `popAll`, dead `PageOverlayTarget` skip, `OverlayScheduler.cancel`/`clear`, and machine `dispose()`.
- **Single-owner monitor invariant:** At most one `TemporalMonitor` **MAY** attach to a `ViewModel` host across `TemporalSpecifiable` and `TemporalViewModelScope`. Unmounting `TemporalViewModelScope.value` **MUST** detach only observer-owned monitors (`!vm.hasOwnTemporalMonitor`).

## Lean 4 Mechanization Catalog

Per [the formal verification Lean boundary](../verification/formal/spec.md#lean-boundary), pinned Lean 4 (`leanprover/lean4:v4.36.0`) under [`verification/lean/`](../../verification/lean/) checks verifier soundness and unbounded structural theorems via `dart run verification/check_lean.dart` ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)), while finite interleaving and fairness protocols remain verified by `temporal_prop`'s `ModelChecker` and `Differential.tla`:

| Tier | Module (`verification/lean/...`) | Status | Target Theorems | Explicit Hypotheses & Semantic Model | Complements `ModelChecker` By |
|---|---|---|---|---|---|
| **Tier 1 — Verifier Soundness** | `Verification/Temporal/PastEvaluator.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Online 1-bit `step` ≡ trace-based ptLTL `evalTrace`; `captureRestore_bisim`; `historically_duality`; `once_eq_since_true` | Finite traces over abstract snapshots; pure atomic predicates (`observe` short-circuit soundness remains planned) | Justifies `(M, PastStateKey)` product automaton for arbitrary trace lengths |
| **Tier 1 — Verifier Soundness** | `Verification/Temporal/FairScc.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Stuttering witness soundness (`stutter_witness_sound`), fair SCC lasso soundness (`fairScc_lasso_sound`), finite settling (`pigeonhole_inf_set_and_settling`), run completeness (`fair_run_completeness`), exact characterization (`fair_run_iff_stutter_or_fairScc`), `wf_prune_sound`, `sf_prune_sound_and_decreases`, and `wf_vs_sf_strict_separation` | Finite `Fin n` Kripke graphs under TLA+ `WF`/`SF` fairness constraints | Proves soundness, completeness, and termination of fair-SCC pruning beyond `Differential.tla` |
| **Tier 2 — SM/VM Interaction** | `Verification/StateMachine/LifecycleCancel.lean` | planned | Monotonicity and channel-safety invariants of `LifecyclePhase × CancelState` | Abstract 2D automaton with opaque async callbacks | Proves zero half-dead state leaks across arbitrary call orders |
| **Tier 2 — SM/VM Interaction** | `Verification/StateMachine/Coordination.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | `CommandCoordination` partial join-semilattice (`merge_none_*`, `merge_idem`, `merge_comm`, `merge_assoc`, `merge_distinct_lanes_conflict`); `Scheduler` lane DAG acyclicity (`topoOrder_implies_acyclic`), wait-for deadlock-freedom (`waitFor_acyclic`, `progress_exists_unblocked`), `LaneMutex` preservation (`step_preserves_lane_mutex`), `admission_snapshot_bounded_wait`, and lock-held barrier deadlock witness (`negative_lock_held_barrier_deadlocks`) | Decidable `Lane` identity, extensional target predicates, topological lane ranks, and admission-snapshot barriers | Proves partial monoid/semilattice laws and unbounded scheduler deadlock-freedom |
| **Tier 2 — SM/VM Interaction** | `Verification/StateMachine/CommandPlan.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Selective-first interaction tree monoid, left-zero (`cancelled`, `failed`, `dropped`), `recover` vs absorbing `cancel`/`dropped`, unconditional `ensure` cleanup; `SmallStep` mid-flight cancellation, uninterruptible `ensure` windows (`ensure_cleanup_uninterruptible`), LIFO nested cleanup (`nested_ensure_lifo_order`), and non-absorbable `TemporalViolation` (`temporal_violation_never_absorbed`, `recover_never_catches_cancel`) | Deterministic denotational trace semantics plus labeled small-step operational frames | Proves cleanup-before-reuse laws and cancellation/violation non-absorbability for arbitrary plan nesting depth |
| **Tier 2 — SM/VM Interaction** | `Verification/StateMachine/BatchTemporal.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Cross-boundary `SignalBatch` × `ExternalChannel` × `PastEvaluator` theorems: `staging_invisible_to_monitor`, `async_batch_abort_no_leak`, `commit_wave_tear_free`, `reentrant_write_isolated_to_next_wave`, `external_channel_gated_after_cancel_or_dispose`, and `batch_stream_monitor_bisim` | Unified operational `MachineStep` over `BatchMachineState` coupled to online `PastEvaluator` | Proves tear-free batch commits, gated external channels, and online-offline bisimulation |
| **Tier 3 — Foundation Laws** | `Verification/Cancel/Lattice.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Bounded distributive lattice laws under `≡_bool`; `normalize_sound`; `toCancelToken -| asSignal` Galois connection (`galois_retraction`, `galois_extensive`, `galois_idempotent`) | Pure Boolean trace lattice + discrete `Nat → Bool` signals (`≡_reason` and `CancelTask` laws remain planned) | Covers arbitrary lattice expression depth and discrete signal closures |
| **Tier 3 — Foundation Laws** | `Verification/Di/ShapeSoundness.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Arbitrary-depth selective `deriveShape` disjointness (`shape_disjoint`), under/over soundness (`under_soundness`, `over_soundness`), `branch_tighter_than_select`, `zip_shape_assoc`; `Module.requiring` / `withoutRequiring` least fixpoint (`removed_least_fixpoint`, `withoutRequiring_no_absent_keys`, `withoutRequiring_requires_subset`, `removed_monotone`) | Inductive `DepAst` combinators with relational `ExecReads` and abstract cyclic `DiModule` descriptors (`ReadAllMapStep`/`ZipAllStep` fusion and down-set rollback remain planned) | Proves shape soundness for arbitrary AST nesting and `withoutRequiring` closure for arbitrary module sizes |
| **Tier 3 — Foundation Laws** | `Verification/Di/ReconcileConfluence.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Dynamic reconciliation metatheory: unique support-set fixpoint (`supported_unique_fixpoint`), `Wf` preservation (`step_preserves_wf`, `steps_preserve_wf`), spatial ordering (`spatial_ordering_activate`, `spatial_ordering_deactivate`), LIFO journal rollback (`rollback_exact_inverse`), `quiet_characterization`, `reconcile_confluent`, `not_quiet_can_progress`, and `progress_decreases_measure` | Ranked acyclic `DepGraph`, `RevEffect` journals, and guarded lifecycle steps over arbitrary `N` (`Fin m` for bounded progress) | Generalizes confluence, rollback, and deadlock-free termination beyond fixed-size TLC models |
| **Tier 3 — Foundation Laws** | `Verification/Di/LazyHolder.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Unbounded `LazyHolder` protocol: `init_wf`, `step_preserves_wf`, `reachable_acquire_only_on_use`, `reachable_single_flight`, `reachable_at_most_one_success`, `reachable_no_acquire_after_release`, `reachable_no_creation_after_request`, `reachable_dependent_first`, `reachable_lease_accounted`, `reachable_rollback_failure_conservation`, `retry_after_failure_enabled`, `teardown_reaches_released_in_at_most_four_steps`, plus negative fault witnesses | Arbitrary caller type `C` (`[DecidableEq C]`), unbounded attempt indices `Nat`, and classical release accounting | Generalizes `Lazy.tla` and `ReportingLazy` safety, rollback accounting, and teardown termination beyond fixed caller/retry bounds |
| **Tier 3 — Foundation Laws** | `Verification/Key/IdentityKey.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Free monoid laws (`root_append`, `append_root`, `append_assoc`, `append_cancel_left`, `append_cancel_right`), `hasPrefix_append`, `stripPrefix_append`, `stripPrefix_some_iff`, pairwise disjointness across key species (`species_disjoint_*`), `typed_injective`, and `localKey_roundtrip` | Canonical flat segment model, abstract decidable values/tokens, and total `LocalKey` embedding | Proves associativity, cancellation, disjointness, and lossless Flutter `LocalKey` round-trip over arbitrary nesting depth |
| **Tier 3 — Foundation Laws** | `Verification/Signal/GlitchFreedom.lean` | verified ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005)) | Fuel-stabilized `denoteFuel_stable`, `denote_*` equations, static-rank exactness (`flush_rank_exactness`), single evaluation per wave (`at_most_one_eval_per_wave`), `selective_inactive_branch_irrelevant`, and equivalence-quotient soundness (`equality_quotient_sound`) | Arbitrary `SignalDag` with `ValidRanks` and extensional equivalence `R` over `Nat → Val` | Proves glitch-freedom and equality-quotient soundness for arbitrary selective DAG topologies |
| **Tier 3 — Foundation Laws** | `Verification/Path/Prism.lean` | planned | `PathCodec`/`PatternPath` partial prism round-trip; `imap`/alias homomorphism; strict weak order precedence determinism | Valid codec round-trip + non-empty trailing segment + unique normalized templates | Covers arbitrary segment arities and template registries |
| **Tier 3 — Foundation Laws** | `Verification/Temporal/ShrinkTree.lean` | planned | Rose-tree `ShrinkTree` monad laws; `where` predicate invariance across all subtrees | Well-founded shrink measure + pure predicates | Guarantees invariant-preserving shrinking for arbitrary `flatMap` trees |

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

- <a id="v-l-ws-alg-001"></a>**V-L-WS-ALG-001** — `[lint]` Spec triad structure and prose vocabulary compliance
  - **Layer:** lint (`validate_specs.dart --final`, `check_vocabulary.dart --prose`)
  - **Target:** `specs/algebra/` and all linked domain spec topics
  - **Files:** `agents/scripts/validate_specs.dart`, `agents/scripts/check_vocabulary.dart`
  - **Pass:** Both scripts exit 0 with zero errors and zero warnings across all committed spec topics.
  - **Evidence:** present

- <a id="v-t-ws-alg-001"></a>**V-T-WS-ALG-001** — `[test]` Domain algebraic law suites and recorded gap alignment
  - **Layer:** unit + property + model-check (Dart VM)
  - **Target:** Domain law suites across [`V-T-RT-LC-037`](../di/lifecycle/requirements.md#v-t-rt-lc-037), [`V-T-RT-LC-046`](../di/lifecycle/requirements.md#v-t-rt-lc-046), [`V-T-RT-SG-001`](../signal/core/requirements.md#v-t-rt-sg-001), [`V-T-FP-CNL-004`](../cancel/core/requirements.md#v-t-fp-cnl-004), [`V-T-FP-PTH-001`](../path/core/requirements.md#v-t-fp-pth-001), [`V-T-AR-TP-002`](https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/architecture/requirements.md#v-t-ar-tp-002), and [`V-T-SM-CORE-007`](../state_machine/core/requirements.md#v-t-sm-core-007)
  - **Files:** `packages/fp_di/test/pbt/laws_test.dart`, `packages/fp_signal/test/pbt/laws_test.dart`, `packages/fp_cancel/test/fp_cancel_pbt_test.dart`, `packages/fp_path/test/routeable_path_test.dart`, `packages/temporal_prop_core/test/temporal_spec_laws_test.dart`, `packages/dangular_state_machine/test/unit/command_algebra_test.dart`
  - **Pass:** All mapped domain law suites pass, and any verified deviation from accepted algebraic laws remains documented in the owning topic's `gap.md`.
  - **Evidence:** present

- <a id="v-l-ws-alg-002"></a>**V-L-WS-ALG-002** — `[lint]` Lean 4 mechanization boundary consistency
  - **Layer:** lint / Lean 4 verification harness ([`V-T-VR-FORM-005`](../verification/formal/requirements.md#v-t-vr-form-005))
  - **Target:** `## Lean 4 Mechanization Catalog` and [`specs/verification/formal/spec.md`](../verification/formal/spec.md#lean-boundary)
  - **Files:** `specs/algebra/spec.md`, `specs/verification/formal/spec.md`, `verification/check_lean.dart`, `verification/lean/`
  - **Pass:** Every catalog entry specifies module path, status (`verified` vs `planned`), target theorem, explicit semantic hypotheses, and clear separation from finite `ModelChecker` proofs; verified modules pass `dart run verification/check_lean.dart` with zero `sorryAx`.
  - **Evidence:** present
