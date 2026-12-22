import Verification

-- Tier 1: Temporal PastEvaluator
#print axioms Verification.Temporal.pastEvaluator_sound
#print axioms Verification.Temporal.captureRestore_bisim
#print axioms Verification.Temporal.historically_duality
#print axioms Verification.Temporal.once_eq_since_true

-- Tier 3: Cancel Lattice & Galois Connection
#print axioms Verification.Cancel.any_assoc
#print axioms Verification.Cancel.any_comm
#print axioms Verification.Cancel.any_idem
#print axioms Verification.Cancel.all_assoc
#print axioms Verification.Cancel.all_comm
#print axioms Verification.Cancel.all_idem
#print axioms Verification.Cancel.any_all_absorb
#print axioms Verification.Cancel.all_any_absorb
#print axioms Verification.Cancel.any_never_id
#print axioms Verification.Cancel.all_cancelled_id
#print axioms Verification.Cancel.any_cancelled_annihil
#print axioms Verification.Cancel.all_never_annihil
#print axioms Verification.Cancel.all_any_distrib
#print axioms Verification.Cancel.any_all_distrib
#print axioms Verification.Cancel.normalize_sound
#print axioms Verification.Cancel.toCancelToken_monotone
#print axioms Verification.Cancel.galois_extensive
#print axioms Verification.Cancel.galois_retraction
#print axioms Verification.Cancel.galois_idempotent

-- Tier 2: State Machine Coordination
#print axioms Verification.StateMachine.Coordination.merge_none_left
#print axioms Verification.StateMachine.Coordination.merge_none_right
#print axioms Verification.StateMachine.Coordination.merge_idem
#print axioms Verification.StateMachine.Coordination.merge_comm
#print axioms Verification.StateMachine.Coordination.merge_assoc
#print axioms Verification.StateMachine.Coordination.merge_distinct_lanes_conflict

-- Tier 2: State Machine CommandPlan
#print axioms Verification.StateMachine.PlanDenot.seq_empty_left
#print axioms Verification.StateMachine.PlanDenot.seq_empty_right
#print axioms Verification.StateMachine.PlanDenot.seq_assoc
#print axioms Verification.StateMachine.PlanDenot.left_zero_cancelled
#print axioms Verification.StateMachine.PlanDenot.left_zero_failed
#print axioms Verification.StateMachine.PlanDenot.left_zero_dropped
#print axioms Verification.StateMachine.PlanDenot.recover_absorbing_cancel
#print axioms Verification.StateMachine.PlanDenot.recover_absorbing_dropped
#print axioms Verification.StateMachine.PlanDenot.recover_catches_failed
#print axioms Verification.StateMachine.PlanDenot.ensure_runs_cleanup_unconditionally
#print axioms Verification.StateMachine.PlanDenot.ensure_preserves_body_cancel_and_fail

-- Tier 2: State Machine Scheduler (DAG Deadlock-Freedom & LaneMutex)
#print axioms Verification.StateMachine.Scheduler.path_rank_lt
#print axioms Verification.StateMachine.Scheduler.topoOrder_implies_acyclic
#print axioms Verification.StateMachine.Scheduler.lexLt_trans
#print axioms Verification.StateMachine.Scheduler.lexLt_irrefl
#print axioms Verification.StateMachine.Scheduler.waitFor_decreases_measure
#print axioms Verification.StateMachine.Scheduler.waitPath_decreases_measure
#print axioms Verification.StateMachine.Scheduler.waitFor_acyclic
#print axioms Verification.StateMachine.Scheduler.progress_exists_unblocked
#print axioms Verification.StateMachine.Scheduler.step_preserves_lane_mutex
#print axioms Verification.StateMachine.Scheduler.admission_snapshot_bounded_wait
#print axioms Verification.StateMachine.Scheduler.negative_lock_held_barrier_deadlocks

-- Tier 2: State Machine CommandPlan Small-Step Operational Semantics
#print axioms Verification.StateMachine.SmallStep.ext_cancel_monotonic
#print axioms Verification.StateMachine.SmallStep.step_preserves_violation
#print axioms Verification.StateMachine.SmallStep.steps_preserve_violation
#print axioms Verification.StateMachine.SmallStep.temporal_violation_never_absorbed
#print axioms Verification.StateMachine.SmallStep.recover_never_catches_cancel
#print axioms Verification.StateMachine.SmallStep.seq_tail_pruned_on_non_completed
#print axioms Verification.StateMachine.SmallStep.ensure_cleanup_uninterruptible
#print axioms Verification.StateMachine.SmallStep.nested_ensure_lifo_order

-- Tier 3: Signal Arbitrary-DAG Static-Rank Glitch-Freedom & Quotient
#print axioms Verification.Signal.denoteFuel_stable
#print axioms Verification.Signal.denote_source
#print axioms Verification.Signal.denote_map
#print axioms Verification.Signal.denote_combine
#print axioms Verification.Signal.denote_ifNode
#print axioms Verification.Signal.flush_rank_exactness
#print axioms Verification.Signal.at_most_one_eval_per_wave
#print axioms Verification.Signal.selective_inactive_branch_irrelevant
#print axioms Verification.Signal.equality_quotient_sound

-- Tier 3: DI Arbitrary-Depth Selective Shape Soundness & Module.requiring Least Fixpoint
#print axioms Verification.Di.shape_disjoint
#print axioms Verification.Di.under_soundness
#print axioms Verification.Di.over_soundness
#print axioms Verification.Di.branch_tighter_than_select
#print axioms Verification.Di.zip_shape_assoc
#print axioms Verification.Di.removed_least_fixpoint
#print axioms Verification.Di.withoutRequiring_no_absent_keys
#print axioms Verification.Di.withoutRequiring_requires_subset
#print axioms Verification.Di.removed_monotone

-- Tier 1: Temporal FairScc (Emerson-Lei Tarjan SCC + WF/SF Completeness & Pruning)
#print axioms Verification.Temporal.FairScc.stutter_witness_sound
#print axioms Verification.Temporal.FairScc.fairScc_lasso_sound
#print axioms Verification.Temporal.FairScc.pigeonhole_inf_set_and_settling
#print axioms Verification.Temporal.FairScc.fair_run_completeness
#print axioms Verification.Temporal.FairScc.wf_prune_sound
#print axioms Verification.Temporal.FairScc.sf_prune_sound_and_decreases
#print axioms Verification.Temporal.FairScc.fair_run_iff_stutter_or_fairScc
#print axioms Verification.Temporal.FairScc.wf_vs_sf_strict_separation

-- Tier 2: State Machine Cross-Boundary BatchTemporal (SignalBatch x ExternalChannel x PastEvaluator)
#print axioms Verification.StateMachine.BatchTemporal.staging_invisible_to_monitor
#print axioms Verification.StateMachine.BatchTemporal.async_batch_abort_no_leak
#print axioms Verification.StateMachine.BatchTemporal.commit_wave_tear_free
#print axioms Verification.StateMachine.BatchTemporal.reentrant_write_isolated_to_next_wave
#print axioms Verification.StateMachine.BatchTemporal.external_channel_gated_after_cancel_or_dispose
#print axioms Verification.StateMachine.BatchTemporal.batch_stream_monitor_bisim

-- Tier 3: DI Dynamic Reconcile Preservation, Spatial/Temporal Composability, Progress & Confluence
#print axioms Verification.Di.Reconcile.supported_iff
#print axioms Verification.Di.Reconcile.supported_unique_fixpoint
#print axioms Verification.Di.Reconcile.step_preserves_wf
#print axioms Verification.Di.Reconcile.steps_preserve_wf
#print axioms Verification.Di.Reconcile.spatial_ordering_activate
#print axioms Verification.Di.Reconcile.spatial_ordering_deactivate
#print axioms Verification.Di.Reconcile.rollback_exact_inverse
#print axioms Verification.Di.Reconcile.quiet_characterization
#print axioms Verification.Di.Reconcile.reconcile_confluent
#print axioms Verification.Di.Reconcile.progressStep_is_reconcileStep
#print axioms Verification.Di.Reconcile.not_quiet_can_progress
#print axioms Verification.Di.Reconcile.progress_decreases_measure

-- Tier 3: DI LazyHolder Protocol (Unbounded Callers/Retries, Failure Routing & Bounded Teardown)
#print axioms Verification.Di.LazyHolder.init_wf
#print axioms Verification.Di.LazyHolder.step_preserves_wf
#print axioms Verification.Di.LazyHolder.steps_preserve_wf
#print axioms Verification.Di.LazyHolder.reachable_acquire_only_on_use
#print axioms Verification.Di.LazyHolder.reachable_single_flight
#print axioms Verification.Di.LazyHolder.reachable_at_most_one_success
#print axioms Verification.Di.LazyHolder.reachable_no_acquire_after_release
#print axioms Verification.Di.LazyHolder.reachable_no_creation_after_request
#print axioms Verification.Di.LazyHolder.reachable_dependent_first
#print axioms Verification.Di.LazyHolder.reachable_lease_accounted
#print axioms Verification.Di.LazyHolder.reachable_rollback_failure_conservation
#print axioms Verification.Di.LazyHolder.closed_forbids_new_attempts
#print axioms Verification.Di.LazyHolder.retry_after_failure_enabled
#print axioms Verification.Di.LazyHolder.teardown_progress_decreases_measure
#print axioms Verification.Di.LazyHolder.teardown_reaches_released_in_at_most_four_steps
#print axioms Verification.Di.LazyHolder.negative_no_settle_wait_violates_dependent_first
#print axioms Verification.Di.LazyHolder.negative_force_after_request_violates_no_creation

-- Tier 3: Boundary Identity Key Monoid & Flutter LocalKey Bridge
#print axioms Verification.Key.IdentityKey.root_append
#print axioms Verification.Key.IdentityKey.append_root
#print axioms Verification.Key.IdentityKey.append_assoc
#print axioms Verification.Key.IdentityKey.append_cancel_left
#print axioms Verification.Key.IdentityKey.append_cancel_right
#print axioms Verification.Key.IdentityKey.hasPrefix_append
#print axioms Verification.Key.IdentityKey.stripPrefix_append
#print axioms Verification.Key.IdentityKey.stripPrefix_some_iff
#print axioms Verification.Key.IdentityKey.species_disjoint_val_obj
#print axioms Verification.Key.IdentityKey.species_disjoint_val_uniq
#print axioms Verification.Key.IdentityKey.species_disjoint_obj_uniq
#print axioms Verification.Key.IdentityKey.typed_injective
#print axioms Verification.Key.IdentityKey.localKey_roundtrip
