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
