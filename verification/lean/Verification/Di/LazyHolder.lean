namespace Verification.Di.LazyHolder

/-!
Pure Lean 4 verification of `fp_di`'s `LazyHolder<A>` concurrency,
lifecycle, and rollback-failure routing protocol
(`packages/fp_di/lib/src/runtime/model/lease.dart`, `Lazy.tla`, and
`ReportingLazy`).

Generalizes the finite TLC/`ModelChecker` scenarios (`numCallers = 2..3`,
`maxAttempts = 2..3`) to:
- Arbitrary caller index type `C : Type` with `[DecidableEq C]`,
- Unbounded retry attempts `Nat`, and
- Explicit rollback failure conservation across caller reports vs. holder release
  reports.
-/

/-- Lifecycle phase of the owning component node / `LazyHolder`. -/
inductive OwnerPhase : Type where
  | active
  | releasing
  | holderDone
  | released
  deriving DecidableEq, Repr

/-- Per-caller state matching `Lazy.tla`'s caller protocol. -/
inductive CallerPhase : Type where
  | idle
  | waiting
  | got
  | rejected
  | failed
  deriving DecidableEq, Repr

/-- Protocol state of `LazyHolder` parameterized by caller identifier type `C`. -/
structure LazyState (C : Type) : Type where
  owner : OwnerPhase
  released : Bool
  requested : Bool
  depReleased : Bool
  forceCalled : Bool
  attempts : Nat
  inflight : Nat → Prop
  succeeded : Nat → Prop
  live : Nat → Prop
  releaseCount : Nat → Nat
  callers : C → CallerPhase
  lateStart : Bool
  lateCreate : Bool
  totalRollbackFailures : Nat
  callerReportedFailures : Nat
  releaseBufferedFailures : Nat
  releaseReportedFailures : Nat

/-- Whether any acquisition attempt is currently in flight (`_acquiring`). -/
def HasInflight {C : Type} (st : LazyState C) : Prop :=
  ∃ i : Nat, st.inflight i

/-- Whether any acquired lease is currently live (`_lease != null`). -/
def HasLive {C : Type} (st : LazyState C) : Prop :=
  ∃ i : Nat, st.live i

/-- Updates a single caller entry `c` in `callers`. -/
def updateCaller {C : Type} [DecidableEq C] (f : C → CallerPhase) (c : C)
    (v : CallerPhase) : C → CallerPhase :=
  fun x => if x = c then v else f x

/-- Resolves all callers currently in `.waiting` with terminal outcome `out`. -/
def settleWaiting {C : Type} (f : C → CallerPhase) (out : CallerPhase) :
    C → CallerPhase :=
  fun x => match f x with
  | .waiting => out
  | other => other

/-- Initial state before any `Lazy.force`, request, or disposal. -/
def initState (C : Type) : LazyState C where
  owner := .active
  released := false
  requested := false
  depReleased := false
  forceCalled := false
  attempts := 0
  inflight := fun _ => False
  succeeded := fun _ => False
  live := fun _ => False
  releaseCount := fun _ => 0
  callers := fun _ => .idle
  lateStart := false
  lateCreate := false
  totalRollbackFailures := 0
  callerReportedFailures := 0
  releaseBufferedFailures := 0
  releaseReportedFailures := 0

section ClassicalHelpers

open Classical

/-- Small-step transition relation of `LazyHolder` and its owner teardown. -/
inductive LazyStep {C : Type} [DecidableEq C] : LazyState C → LazyState C → Prop where
  | forceRejected (c : C) {st : LazyState C} :
      st.callers c = .idle →
      (st.released = true ∨ st.requested = true) →
      LazyStep st { st with
        callers := updateCaller st.callers c .rejected
        forceCalled := true
      }
  | forceMemoHit (c : C) {st : LazyState C} :
      st.callers c = .idle →
      st.released = false →
      st.requested = false →
      HasLive st →
      LazyStep st { st with
        callers := updateCaller st.callers c .got
        forceCalled := true
      }
  | forceJoinInflight (c : C) {st : LazyState C} :
      st.callers c = .idle →
      st.released = false →
      st.requested = false →
      ¬ HasLive st →
      HasInflight st →
      LazyStep st { st with
        callers := updateCaller st.callers c .waiting
        forceCalled := true
      }
  | forceStartAcquire (c : C) {st : LazyState C} :
      st.callers c = .idle →
      st.released = false →
      st.requested = false →
      ¬ HasLive st →
      ¬ HasInflight st →
      LazyStep st { st with
        attempts := st.attempts + 1
        inflight := fun j => st.inflight j ∨ j = st.attempts
        callers := updateCaller st.callers c .waiting
        forceCalled := true
        lateStart := st.lateStart || st.released
        lateCreate := st.lateCreate || st.requested
      }
  | resetCaller (c : C) {st : LazyState C} :
      (st.callers c = .got ∨ st.callers c = .rejected ∨ st.callers c = .failed) →
      LazyStep st { st with
        callers := updateCaller st.callers c .idle
      }
  | acquireSucceed (i : Nat) {st : LazyState C} :
      st.inflight i →
      LazyStep st { st with
        inflight := fun j => st.inflight j ∧ j ≠ i
        succeeded := fun j => st.succeeded j ∨ j = i
        live := fun j => st.live j ∨ j = i
        callers := settleWaiting st.callers (if st.released then .rejected else .got)
      }
  | acquireFail (i : Nat) (rbFails : Nat) {st : LazyState C} :
      st.inflight i →
      LazyStep st { st with
        inflight := fun j => st.inflight j ∧ j ≠ i
        callers := settleWaiting st.callers (if st.released then .rejected else .failed)
        totalRollbackFailures := st.totalRollbackFailures + rbFails
        callerReportedFailures :=
          if st.released then st.callerReportedFailures else st.callerReportedFailures + rbFails
        releaseBufferedFailures :=
          if st.released then st.releaseBufferedFailures + rbFails else st.releaseBufferedFailures
      }
  | requestOwner {st : LazyState C} :
      st.owner = .active →
      st.requested = false →
      LazyStep st { st with
        requested := true
      }
  | beginRelease {st : LazyState C} :
      st.owner = .active →
      LazyStep st { st with
        owner := .releasing
        released := true
      }
  | finishHolderRelease {st : LazyState C} :
      st.owner = .releasing →
      ¬ HasInflight st →
      LazyStep st { st with
        owner := .holderDone
        live := fun _ => False
        releaseCount := fun j => if st.live j then st.releaseCount j + 1 else st.releaseCount j
        releaseReportedFailures := st.releaseReportedFailures + st.releaseBufferedFailures
        releaseBufferedFailures := 0
      }
  | releaseDep {st : LazyState C} :
      st.owner = .holderDone →
      LazyStep st { st with
        owner := .released
        depReleased := true
      }

/-- Reflexive-transitive closure of `LazyStep`. -/
inductive LazySteps {C : Type} [DecidableEq C] : LazyState C → LazyState C → Prop where
  | refl (st : LazyState C) : LazySteps st st
  | step {s₁ s₂ s₃ : LazyState C} : LazyStep s₁ s₂ → LazySteps s₂ s₃ → LazySteps s₁ s₃

theorem lazySteps_trans {C : Type} [DecidableEq C] {s₁ s₂ s₃ : LazyState C}
    (h₁₂ : LazySteps s₁ s₂) (h₂₃ : LazySteps s₂ s₃) : LazySteps s₁ s₃ := by
  induction h₁₂ with
  | refl _ => exact h₂₃
  | step h hs ih => exact LazySteps.step h (ih h₂₃)

theorem lazySteps_single {C : Type} [DecidableEq C] {s₁ s₂ : LazyState C}
    (h : LazyStep s₁ s₂) : LazySteps s₁ s₂ :=
  LazySteps.step h (LazySteps.refl _)

/-- Inductive protocol invariant characterizing all safe states of `LazyHolder`. -/
structure Wf {C : Type} (st : LazyState C) : Prop where
  inflight_lt : ∀ i, st.inflight i → i < st.attempts
  succeeded_lt : ∀ i, st.succeeded i → i < st.attempts
  live_sub_succeeded : ∀ i, st.live i → st.succeeded i
  inflight_disjoint_succeeded : ∀ i, ¬ (st.inflight i ∧ st.succeeded i)
  inflight_unique : ∀ i j, st.inflight i → st.inflight j → i = j
  succeeded_unique : ∀ i j, st.succeeded i → st.succeeded j → i = j
  no_inflight_when_succeeded : ∀ i j, st.succeeded i → ¬ st.inflight j
  acquire_only_on_use : st.attempts > 0 → st.forceCalled = true
  no_late_start : st.lateStart = false
  no_late_create : st.lateCreate = false
  released_iff_not_active : st.released = true ↔ st.owner ≠ .active
  dep_released_iff : st.depReleased = true ↔ st.owner = .released
  release_count_le_one : ∀ i, st.releaseCount i ≤ 1
  release_count_implies_succeeded : ∀ i, st.releaseCount i > 0 → st.succeeded i
  live_iff_unreleased_succeeded :
      (st.owner = .active ∨ st.owner = .releasing) →
      ∀ i, (st.live i ↔ st.succeeded i) ∧ st.releaseCount i = 0
  holder_done_clean :
      (st.owner = .holderDone ∨ st.owner = .released) →
      (∀ i, ¬ st.live i) ∧
      (∀ i, ¬ st.inflight i) ∧
      (∀ i, st.succeeded i → st.releaseCount i = 1) ∧
      st.releaseBufferedFailures = 0
  rollback_conservation :
      st.callerReportedFailures + st.releaseBufferedFailures + st.releaseReportedFailures =
        st.totalRollbackFailures

theorem init_wf (C : Type) : Wf (initState C) where
  inflight_lt _ h := False.elim h
  succeeded_lt _ h := False.elim h
  live_sub_succeeded _ h := False.elim h
  inflight_disjoint_succeeded _ h := False.elim h.1
  inflight_unique _ _ h₁ _ := False.elim h₁
  succeeded_unique _ _ h₁ _ := False.elim h₁
  no_inflight_when_succeeded _ _ h₁ _ := False.elim h₁
  acquire_only_on_use h := by simp [initState] at h
  no_late_start := rfl
  no_late_create := rfl
  released_iff_not_active := by simp [initState]
  dep_released_iff := by simp [initState]
  release_count_le_one _ := by simp [initState]
  release_count_implies_succeeded _ h := by simp [initState] at h
  live_iff_unreleased_succeeded _ _ := by simp [initState]
  holder_done_clean h := by cases h <;> simp [initState] at *
  rollback_conservation := by simp [initState]

theorem step_preserves_wf {C : Type} [DecidableEq C] {st st' : LazyState C}
    (hwf : Wf st) (hstep : LazyStep st st') : Wf st' := by
  cases hstep with
  | forceRejected c _ _ =>
      exact {
        inflight_lt := hwf.inflight_lt
        succeeded_lt := hwf.succeeded_lt
        live_sub_succeeded := hwf.live_sub_succeeded
        inflight_disjoint_succeeded := hwf.inflight_disjoint_succeeded
        inflight_unique := hwf.inflight_unique
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := hwf.no_inflight_when_succeeded
        acquire_only_on_use := fun _ => rfl
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := hwf.released_iff_not_active
        dep_released_iff := hwf.dep_released_iff
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := hwf.release_count_implies_succeeded
        live_iff_unreleased_succeeded := hwf.live_iff_unreleased_succeeded
        holder_done_clean := hwf.holder_done_clean
        rollback_conservation := hwf.rollback_conservation
      }
  | forceMemoHit c _ _ _ _ =>
      exact {
        inflight_lt := hwf.inflight_lt
        succeeded_lt := hwf.succeeded_lt
        live_sub_succeeded := hwf.live_sub_succeeded
        inflight_disjoint_succeeded := hwf.inflight_disjoint_succeeded
        inflight_unique := hwf.inflight_unique
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := hwf.no_inflight_when_succeeded
        acquire_only_on_use := fun _ => rfl
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := hwf.released_iff_not_active
        dep_released_iff := hwf.dep_released_iff
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := hwf.release_count_implies_succeeded
        live_iff_unreleased_succeeded := hwf.live_iff_unreleased_succeeded
        holder_done_clean := hwf.holder_done_clean
        rollback_conservation := hwf.rollback_conservation
      }
  | forceJoinInflight c _ _ _ _ =>
      exact {
        inflight_lt := hwf.inflight_lt
        succeeded_lt := hwf.succeeded_lt
        live_sub_succeeded := hwf.live_sub_succeeded
        inflight_disjoint_succeeded := hwf.inflight_disjoint_succeeded
        inflight_unique := hwf.inflight_unique
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := hwf.no_inflight_when_succeeded
        acquire_only_on_use := fun _ => rfl
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := hwf.released_iff_not_active
        dep_released_iff := hwf.dep_released_iff
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := hwf.release_count_implies_succeeded
        live_iff_unreleased_succeeded := hwf.live_iff_unreleased_succeeded
        holder_done_clean := hwf.holder_done_clean
        rollback_conservation := hwf.rollback_conservation
      }
  | forceStartAcquire c _ hrel hreq hnolive hnoinf =>
      have hact : st.owner = .active := by
        by_cases h : st.owner = .active
        · exact h
        · exact absurd (hwf.released_iff_not_active.mpr h) (by simp [hrel])
      have hnosucc : ∀ i, ¬ st.succeeded i := by
        intro i hsuc
        have hlive := (hwf.live_iff_unreleased_succeeded (Or.inl hact) i).1.mpr hsuc
        exact hnolive ⟨i, hlive⟩
      have hnoinf' : ∀ i, ¬ st.inflight i := fun i hinf => hnoinf ⟨i, hinf⟩
      refine {
        inflight_lt := ?_
        succeeded_lt := ?_
        live_sub_succeeded := hwf.live_sub_succeeded
        inflight_disjoint_succeeded := ?_
        inflight_unique := ?_
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := ?_
        acquire_only_on_use := fun _ => rfl
        no_late_start := ?_
        no_late_create := ?_
        released_iff_not_active := hwf.released_iff_not_active
        dep_released_iff := hwf.dep_released_iff
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := hwf.release_count_implies_succeeded
        live_iff_unreleased_succeeded := hwf.live_iff_unreleased_succeeded
        holder_done_clean := ?_
        rollback_conservation := hwf.rollback_conservation
      }
      · intro i hi
        rcases hi with hi' | rfl
        · exact False.elim (hnoinf' i hi')
        · exact Nat.lt_succ_self _
      · intro i hi
        exact Nat.lt_succ_of_lt (hwf.succeeded_lt i hi)
      · intro i h
        exact hnosucc i h.2
      · intro i j hi hj
        rcases hi with hi' | rfl <;> rcases hj with hj' | rfl
        · exact False.elim (hnoinf' i hi')
        · exact False.elim (hnoinf' i hi')
        · exact False.elim (hnoinf' j hj')
        · rfl
      · intro i j hs _
        exact hnosucc i hs
      · simp [hwf.no_late_start, hrel]
      · simp [hwf.no_late_create, hreq]
      · intro hdone
        rcases hdone with h1 | h2
        · simp only at h1
          exact absurd (hact.symm.trans h1) (by decide)
        · simp only at h2
          exact absurd (hact.symm.trans h2) (by decide)
  | resetCaller c _ =>
      exact {
        inflight_lt := hwf.inflight_lt
        succeeded_lt := hwf.succeeded_lt
        live_sub_succeeded := hwf.live_sub_succeeded
        inflight_disjoint_succeeded := hwf.inflight_disjoint_succeeded
        inflight_unique := hwf.inflight_unique
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := hwf.no_inflight_when_succeeded
        acquire_only_on_use := hwf.acquire_only_on_use
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := hwf.released_iff_not_active
        dep_released_iff := hwf.dep_released_iff
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := hwf.release_count_implies_succeeded
        live_iff_unreleased_succeeded := hwf.live_iff_unreleased_succeeded
        holder_done_clean := hwf.holder_done_clean
        rollback_conservation := hwf.rollback_conservation
      }
  | acquireSucceed i hinf =>
      have hnotdone : st.owner = .active ∨ st.owner = .releasing := by
        cases ho : st.owner with
        | active => exact Or.inl rfl
        | releasing => exact Or.inr rfl
        | holderDone => exact False.elim ((hwf.holder_done_clean (Or.inl ho)).2.1 i hinf)
        | released => exact False.elim ((hwf.holder_done_clean (Or.inr ho)).2.1 i hinf)
      refine {
        inflight_lt := ?_
        succeeded_lt := ?_
        live_sub_succeeded := ?_
        inflight_disjoint_succeeded := ?_
        inflight_unique := ?_
        succeeded_unique := ?_
        no_inflight_when_succeeded := ?_
        acquire_only_on_use := hwf.acquire_only_on_use
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := hwf.released_iff_not_active
        dep_released_iff := hwf.dep_released_iff
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := ?_
        live_iff_unreleased_succeeded := ?_
        holder_done_clean := ?_
        rollback_conservation := hwf.rollback_conservation
      }
      · intro j hj
        exact hwf.inflight_lt j hj.1
      · intro j hj
        rcases hj with hj | heq
        · exact hwf.succeeded_lt j hj
        · rw [heq]
          exact hwf.inflight_lt i hinf
      · intro j hj
        rcases hj with hj | heq
        · exact Or.inl (hwf.live_sub_succeeded j hj)
        · exact Or.inr heq
      · intro j hj
        have hnone := hwf.inflight_unique j i hj.1.1 hinf
        exact hj.1.2 hnone
      · intro j k hj hk
        exact hwf.inflight_unique j k hj.1 hk.1
      · intro j k hj hk
        rcases hj with hj | heq1 <;> rcases hk with hk | heq2
        · exact hwf.succeeded_unique j k hj hk
        · rw [heq2]
          exact False.elim (hwf.no_inflight_when_succeeded j i hj hinf)
        · rw [heq1]
          exact False.elim (hwf.no_inflight_when_succeeded k i hk hinf)
        · exact heq1.trans heq2.symm
      · intro j k _ hk
        have hkeq := hwf.inflight_unique k i hk.1 hinf
        exact hk.2 hkeq
      · intro j hj
        exact Or.inl (hwf.release_count_implies_succeeded j hj)
      · intro ho j
        have hold := hwf.live_iff_unreleased_succeeded ho j
        refine ⟨?_, hold.2⟩
        constructor
        · intro h
          rcases h with h | heq
          · exact Or.inl (hold.1.mp h)
          · exact Or.inr heq
        · intro h
          rcases h with h | heq
          · exact Or.inl (hold.1.mpr h)
          · exact Or.inr heq
      · intro hdone
        rcases hdone with h1 | h2 <;> rcases hnotdone with hact | hrel
        · simp [hact] at h1
        · simp [hrel] at h1
        · simp [hact] at h2
        · simp [hrel] at h2
  | acquireFail i rb hinf =>
      refine {
        inflight_lt := fun j hj => hwf.inflight_lt j hj.1
        succeeded_lt := hwf.succeeded_lt
        live_sub_succeeded := hwf.live_sub_succeeded
        inflight_disjoint_succeeded := fun j hj => hwf.inflight_disjoint_succeeded j ⟨hj.1.1, hj.2⟩
        inflight_unique := fun j k hj hk => hwf.inflight_unique j k hj.1 hk.1
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := fun j k hs hk => hwf.no_inflight_when_succeeded j k hs hk.1
        acquire_only_on_use := hwf.acquire_only_on_use
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := hwf.released_iff_not_active
        dep_released_iff := hwf.dep_released_iff
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := hwf.release_count_implies_succeeded
        live_iff_unreleased_succeeded := hwf.live_iff_unreleased_succeeded
        holder_done_clean := ?_
        rollback_conservation := ?_
      }
      · intro hdone
        exact False.elim ((hwf.holder_done_clean hdone).2.1 i hinf)
      · have hcons := hwf.rollback_conservation
        cases hrel : st.released <;> simp <;> omega
  | requestOwner hact _ =>
      exact {
        inflight_lt := hwf.inflight_lt
        succeeded_lt := hwf.succeeded_lt
        live_sub_succeeded := hwf.live_sub_succeeded
        inflight_disjoint_succeeded := hwf.inflight_disjoint_succeeded
        inflight_unique := hwf.inflight_unique
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := hwf.no_inflight_when_succeeded
        acquire_only_on_use := hwf.acquire_only_on_use
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := hwf.released_iff_not_active
        dep_released_iff := hwf.dep_released_iff
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := hwf.release_count_implies_succeeded
        live_iff_unreleased_succeeded := hwf.live_iff_unreleased_succeeded
        holder_done_clean := hwf.holder_done_clean
        rollback_conservation := hwf.rollback_conservation
      }
  | beginRelease hact =>
      refine {
        inflight_lt := hwf.inflight_lt
        succeeded_lt := hwf.succeeded_lt
        live_sub_succeeded := hwf.live_sub_succeeded
        inflight_disjoint_succeeded := hwf.inflight_disjoint_succeeded
        inflight_unique := hwf.inflight_unique
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := hwf.no_inflight_when_succeeded
        acquire_only_on_use := hwf.acquire_only_on_use
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := ?_
        dep_released_iff := ?_
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := hwf.release_count_implies_succeeded
        live_iff_unreleased_succeeded := ?_
        holder_done_clean := ?_
        rollback_conservation := hwf.rollback_conservation
      }
      · simp
      · have hndep : st.depReleased = false := by
          by_cases hd : st.depReleased = true
          · exact absurd (hwf.dep_released_iff.mp hd) (by simp [hact])
          · simp_all
        simp [hndep]
      · intro _ i
        exact hwf.live_iff_unreleased_succeeded (Or.inl hact) i
      · intro hdone
        cases hdone with
        | inl h => simp at h
        | inr h => simp at h
  | finishHolderRelease hrel hnoinf =>
      have hlive_old : ∀ i, (st.live i ↔ st.succeeded i) ∧ st.releaseCount i = 0 :=
        hwf.live_iff_unreleased_succeeded (Or.inr hrel)
      have hnoinf' : ∀ i, ¬ st.inflight i := fun i hi => hnoinf ⟨i, hi⟩
      refine {
        inflight_lt := hwf.inflight_lt
        succeeded_lt := hwf.succeeded_lt
        live_sub_succeeded := fun _ h => False.elim h
        inflight_disjoint_succeeded := hwf.inflight_disjoint_succeeded
        inflight_unique := hwf.inflight_unique
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := hwf.no_inflight_when_succeeded
        acquire_only_on_use := hwf.acquire_only_on_use
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := ?_
        dep_released_iff := ?_
        release_count_le_one := ?_
        release_count_implies_succeeded := ?_
        live_iff_unreleased_succeeded := ?_
        holder_done_clean := ?_
        rollback_conservation := ?_
      }
      · have hrelb : st.released = true := hwf.released_iff_not_active.mpr (by simp [hrel])
        simp [hrelb]
      · have hndep : st.depReleased = false := by
          by_cases hd : st.depReleased = true
          · exact absurd (hwf.dep_released_iff.mp hd) (by simp [hrel])
          · simp_all
        simp [hndep]
      · intro i
        by_cases hl : st.live i
        · have h0 := (hlive_old i).2
          simp [hl, h0]
        · simp [hl, hwf.release_count_le_one i]
      · intro i hi
        by_cases hl : st.live i
        · exact hwf.live_sub_succeeded i hl
        · simp [hl] at hi
          exact hwf.release_count_implies_succeeded i hi
      · intro ho
        cases ho with
        | inl h => simp at h
        | inr h => simp at h
      · intro _
        refine ⟨fun _ h => False.elim h, hnoinf', ?_, rfl⟩
        intro i hsuc
        have hl : st.live i := (hlive_old i).1.mpr hsuc
        have h0 := (hlive_old i).2
        simp [hl, h0]
      · have hcons := hwf.rollback_conservation
        dsimp
        omega
  | releaseDep hhd =>
      have hclean := hwf.holder_done_clean (Or.inl hhd)
      refine {
        inflight_lt := hwf.inflight_lt
        succeeded_lt := hwf.succeeded_lt
        live_sub_succeeded := hwf.live_sub_succeeded
        inflight_disjoint_succeeded := hwf.inflight_disjoint_succeeded
        inflight_unique := hwf.inflight_unique
        succeeded_unique := hwf.succeeded_unique
        no_inflight_when_succeeded := hwf.no_inflight_when_succeeded
        acquire_only_on_use := hwf.acquire_only_on_use
        no_late_start := hwf.no_late_start
        no_late_create := hwf.no_late_create
        released_iff_not_active := ?_
        dep_released_iff := by simp
        release_count_le_one := hwf.release_count_le_one
        release_count_implies_succeeded := hwf.release_count_implies_succeeded
        live_iff_unreleased_succeeded := ?_
        holder_done_clean := fun _ => hclean
        rollback_conservation := hwf.rollback_conservation
      }
      · have hrelb : st.released = true := hwf.released_iff_not_active.mpr (by simp [hhd])
        simp [hrelb]
      · intro ho
        cases ho with
        | inl h => simp at h
        | inr h => simp at h

theorem steps_preserve_wf {C : Type} [DecidableEq C] {st st' : LazyState C}
    (hwf : Wf st) (hsteps : LazySteps st st') : Wf st' := by
  induction hsteps with
  | refl _ => exact hwf
  | step h hs ih => exact ih (step_preserves_wf hwf h)

/-! ## Named Safety and Accounting Corollaries -/

theorem reachable_acquire_only_on_use {C : Type} [DecidableEq C] {st : LazyState C}
    (hreach : LazySteps (initState C) st) :
    st.attempts > 0 → st.forceCalled = true :=
  (steps_preserve_wf (init_wf C) hreach).acquire_only_on_use

theorem reachable_single_flight {C : Type} [DecidableEq C] {st : LazyState C}
    (hreach : LazySteps (initState C) st) :
    ∀ i j, st.inflight i → st.inflight j → i = j :=
  (steps_preserve_wf (init_wf C) hreach).inflight_unique

theorem reachable_at_most_one_success {C : Type} [DecidableEq C] {st : LazyState C}
    (hreach : LazySteps (initState C) st) :
    ∀ i j, st.succeeded i → st.succeeded j → i = j :=
  (steps_preserve_wf (init_wf C) hreach).succeeded_unique

theorem reachable_no_acquire_after_release {C : Type} [DecidableEq C] {st : LazyState C}
    (hreach : LazySteps (initState C) st) :
    st.lateStart = false :=
  (steps_preserve_wf (init_wf C) hreach).no_late_start

theorem reachable_no_creation_after_request {C : Type} [DecidableEq C] {st : LazyState C}
    (hreach : LazySteps (initState C) st) :
    st.lateCreate = false :=
  (steps_preserve_wf (init_wf C) hreach).no_late_create

theorem reachable_dependent_first {C : Type} [DecidableEq C] {st : LazyState C}
    (hreach : LazySteps (initState C) st) :
    st.depReleased = true → (∀ i, ¬ st.live i) ∧ (∀ i, ¬ st.inflight i) := by
  intro hdep
  have hwf := steps_preserve_wf (init_wf C) hreach
  have hclean := hwf.holder_done_clean (Or.inr (hwf.dep_released_iff.mp hdep))
  exact ⟨hclean.1, hclean.2.1⟩

theorem reachable_lease_accounted {C : Type} [DecidableEq C] {st : LazyState C}
    (hreach : LazySteps (initState C) st) :
    st.owner = .released →
      (∀ i, ¬ st.live i) ∧
      (∀ i, st.succeeded i → st.releaseCount i = 1) ∧
      (∀ i, st.releaseCount i > 0 → st.succeeded i) := by
  intro ho
  have hwf := steps_preserve_wf (init_wf C) hreach
  have hclean := hwf.holder_done_clean (Or.inr ho)
  exact ⟨hclean.1, hclean.2.2.1, hwf.release_count_implies_succeeded⟩

theorem reachable_rollback_failure_conservation {C : Type} [DecidableEq C]
    {st : LazyState C} (hreach : LazySteps (initState C) st) :
    (st.callerReportedFailures + st.releaseBufferedFailures + st.releaseReportedFailures =
      st.totalRollbackFailures) ∧
    (st.owner = .released →
      st.callerReportedFailures + st.releaseReportedFailures = st.totalRollbackFailures) := by
  have hwf := steps_preserve_wf (init_wf C) hreach
  refine ⟨hwf.rollback_conservation, ?_⟩
  intro ho
  have hbuf := (hwf.holder_done_clean (Or.inr ho)).2.2.2
  have hcons := hwf.rollback_conservation
  omega

/-- Once released or owner-disposal-requested, no step increases `attempts` or reopens the holder. -/
theorem closed_forbids_new_attempts {C : Type} [DecidableEq C] {st st' : LazyState C}
    (_hwf : Wf st) (hclosed : st.released = true ∨ st.requested = true)
    (hstep : LazyStep st st') :
    st'.attempts = st.attempts ∧
    (st.released = true → st'.released = true) ∧
    (st.requested = true → st'.requested = true) := by
  cases hstep with
  | forceStartAcquire c _ hrel hreq _ _ =>
      rcases hclosed with hr | hq <;> simp_all
  | forceRejected c _ _ => exact ⟨rfl, fun h => h, fun h => h⟩
  | forceMemoHit c _ _ _ _ => exact ⟨rfl, fun h => h, fun h => h⟩
  | forceJoinInflight c _ _ _ _ => exact ⟨rfl, fun h => h, fun h => h⟩
  | resetCaller c _ => exact ⟨rfl, fun h => h, fun h => h⟩
  | acquireSucceed i _ => exact ⟨rfl, fun h => h, fun h => h⟩
  | acquireFail i rb _ => exact ⟨rfl, fun h => h, fun h => h⟩
  | requestOwner _ _ => exact ⟨rfl, fun h => h, fun _ => rfl⟩
  | beginRelease _ => exact ⟨rfl, fun _ => rfl, fun h => h⟩
  | finishHolderRelease _ _ => exact ⟨rfl, fun h => h, fun h => h⟩
  | releaseDep _ => exact ⟨rfl, fun h => h, fun h => h⟩

/-! ## Retry After Failure & Bounded Teardown Termination -/

/-- Failing an active non-requested acquisition immediately permits an idle caller to retry. -/
theorem retry_after_failure_enabled {C : Type} [DecidableEq C]
    {st : LazyState C} (hwf : Wf st) (hact : st.owner = .active)
    (hnotreq : st.requested = false) {i : Nat} (hinf : st.inflight i) (rb : Nat)
    {c : C} (hwaiting : st.callers c = .waiting) :
    ∃ st₁ st₂ st₃ : LazyState C,
      LazyStep st st₁ ∧
      LazyStep st₁ st₂ ∧
      LazyStep st₂ st₃ ∧
      st₃.attempts = st.attempts + 1 ∧
      st₃.inflight st.attempts := by
  have hrel : st.released = false := by
    by_cases hr : st.released = true
    · exact absurd (hwf.released_iff_not_active.mp hr) (by simp [hact])
    · simp_all
  have hnosucc : ∀ k, ¬ st.succeeded k := fun k hs => hwf.no_inflight_when_succeeded k i hs hinf
  let st₁ : LazyState C := { st with
      inflight := fun j => st.inflight j ∧ j ≠ i
      callers := settleWaiting st.callers (if st.released then .rejected else .failed)
      totalRollbackFailures := st.totalRollbackFailures + rb
      callerReportedFailures :=
        if st.released then st.callerReportedFailures else st.callerReportedFailures + rb
      releaseBufferedFailures :=
        if st.released then st.releaseBufferedFailures + rb else st.releaseBufferedFailures
    }
  have hstep1 : LazyStep st st₁ := LazyStep.acquireFail i rb hinf
  have hc1 : st₁.callers c = .failed := by
    simp [st₁, settleWaiting, hwaiting, hrel]
  let st₂ : LazyState C := { st₁ with callers := updateCaller st₁.callers c .idle }
  have hstep2 : LazyStep st₁ st₂ := LazyStep.resetCaller c (Or.inr (Or.inr hc1))
  have hc2 : st₂.callers c = .idle := by
    simp [st₂, updateCaller]
  have hnolive2 : ¬ HasLive st₂ := by
    rintro ⟨k, hk⟩
    exact hnosucc k (hwf.live_sub_succeeded k hk)
  have hnoinf2 : ¬ HasInflight st₂ := by
    rintro ⟨k, hk1, hk2⟩
    exact hk2 (hwf.inflight_unique k i hk1 hinf)
  let st₃ : LazyState C := { st₂ with
      attempts := st₂.attempts + 1
      inflight := fun j => st₂.inflight j ∨ j = st₂.attempts
      callers := updateCaller st₂.callers c .waiting
      forceCalled := true
      lateStart := st₂.lateStart || st₂.released
      lateCreate := st₂.lateCreate || st₂.requested
    }
  have hstep3 : LazyStep st₂ st₃ :=
    LazyStep.forceStartAcquire c hc2 hrel hnotreq hnolive2 hnoinf2
  refine ⟨st₁, st₂, st₃, hstep1, hstep2, hstep3, ?_, ?_⟩
  · simp [st₃, st₂, st₁]
  · exact Or.inr rfl

/-- Bounded teardown measure (`≤ 4`) reaching `.released` strictly decreasing per step. -/
noncomputable def releaseMeasure {C : Type} (st : LazyState C) : Nat :=
  match st.owner with
  | .active => 4
  | .releasing => if HasInflight st then 3 else 2
  | .holderDone => 1
  | .released => 0

theorem releaseMeasure_le_four {C : Type} (st : LazyState C) :
    releaseMeasure st ≤ 4 := by
  cases ho : st.owner with
  | active => simp [releaseMeasure, ho]
  | releasing =>
      simp only [releaseMeasure, ho]
      split <;> omega
  | holderDone => simp [releaseMeasure, ho]
  | released => simp [releaseMeasure, ho]

private theorem releaseMeasure_releasing_neg {C : Type} (st : LazyState C)
    (ho : st.owner = .releasing) (h : ¬ HasInflight st) :
    releaseMeasure st = 2 := by
  simp [releaseMeasure, ho, h]

private theorem releaseMeasure_releasing_pos {C : Type} (st : LazyState C)
    (ho : st.owner = .releasing) (h : HasInflight st) :
    releaseMeasure st = 3 := by
  simp [releaseMeasure, ho, h]

theorem teardown_progress_decreases_measure {C : Type} [DecidableEq C]
    {st : LazyState C} (hwf : Wf st)
    (_htrig : st.requested = true ∨ st.owner ≠ .active)
    (hnrel : st.owner ≠ .released) :
    ∃ st' : LazyState C, LazyStep st st' ∧ releaseMeasure st' < releaseMeasure st := by
  cases ho : st.owner with
  | active =>
      let st' : LazyState C := { st with owner := .releasing, released := true }
      refine ⟨st', LazyStep.beginRelease ho, ?_⟩
      simp only [releaseMeasure, ho, st']
      split <;> omega
  | releasing =>
      by_cases hinf : HasInflight st
      · rcases hinf with ⟨i, hi⟩
        let st' : LazyState C := { st with
            inflight := fun j => st.inflight j ∧ j ≠ i
            callers := settleWaiting st.callers (if st.released then .rejected else .failed)
            totalRollbackFailures := st.totalRollbackFailures + 0
            callerReportedFailures :=
              if st.released then st.callerReportedFailures else st.callerReportedFailures + 0
            releaseBufferedFailures :=
              if st.released then st.releaseBufferedFailures + 0 else st.releaseBufferedFailures
          }
        refine ⟨st', LazyStep.acquireFail i 0 hi, ?_⟩
        have hnoinf' : ¬ HasInflight st' := by
          rintro ⟨j, hj1, hj2⟩
          exact hj2 (hwf.inflight_unique j i hj1 hi)
        rw [releaseMeasure_releasing_neg st' (by simp [st', ho]) hnoinf',
            releaseMeasure_releasing_pos st ho ⟨i, hi⟩]
        decide
      · let st' : LazyState C := { st with
            owner := .holderDone
            live := fun _ => False
            releaseCount := fun j => if st.live j then st.releaseCount j + 1 else st.releaseCount j
            releaseReportedFailures := st.releaseReportedFailures + st.releaseBufferedFailures
            releaseBufferedFailures := 0
          }
        refine ⟨st', LazyStep.finishHolderRelease ho hinf, ?_⟩
        simp only [releaseMeasure, ho, st']
        split
        · exact False.elim (hinf ‹_›)
        · omega
  | holderDone =>
      refine ⟨_, LazyStep.releaseDep ho, ?_⟩
      simp [releaseMeasure, ho]
  | released =>
      exact absurd ho hnrel

theorem teardown_reaches_released_in_at_most_four_steps {C : Type} [DecidableEq C]
    {st : LazyState C} (hwf : Wf st) (htrig : st.requested = true ∨ st.owner ≠ .active) :
    ∃ st' : LazyState C, LazySteps st st' ∧ st'.owner = .released := by
  have aux : ∀ (k : Nat) (s : LazyState C), Wf s →
      (s.requested = true ∨ s.owner ≠ .active) → releaseMeasure s ≤ k →
      ∃ s', LazySteps s s' ∧ s'.owner = .released := by
    intro k
    induction k with
    | zero =>
        intro s _ _ hle
        have hsrel : s.owner = .released := by
          cases ho : s.owner with
          | active => simp [releaseMeasure, ho] at hle
          | releasing =>
              simp only [releaseMeasure, ho] at hle
              split at hle <;> omega
          | holderDone => simp [releaseMeasure, ho] at hle
          | released => rfl
        exact ⟨s, LazySteps.refl _, hsrel⟩
    | succ k ih =>
        intro s hwf_s htrig_s hle
        by_cases hdone : s.owner = .released
        · exact ⟨s, LazySteps.refl _, hdone⟩
        · rcases teardown_progress_decreases_measure hwf_s htrig_s hdone with ⟨s₁, hstep, hdec⟩
          have hwf₁ := step_preserves_wf hwf_s hstep
          have htrig₁ : s₁.requested = true ∨ s₁.owner ≠ .active := by
            cases htrig_s with
            | inl hreq =>
                have hno : s.released = true ∨ s.requested = true := Or.inr hreq
                exact Or.inl ((closed_forbids_new_attempts hwf_s hno hstep).2.2 hreq)
            | inr hnact =>
                have hrel : s.released = true := hwf_s.released_iff_not_active.mpr hnact
                have hrel₁ := (closed_forbids_new_attempts hwf_s (Or.inl hrel) hstep).2.1 hrel
                exact Or.inr (hwf₁.released_iff_not_active.mp hrel₁)
          rcases ih s₁ hwf₁ htrig₁ (by omega) with ⟨s', hsteps, hfin⟩
          exact ⟨s', LazySteps.step hstep hsteps, hfin⟩
  exact aux 4 st hwf htrig (releaseMeasure_le_four st)

end ClassicalHelpers

/-! ## Negative Fault Witnesses (`NoSettleWait` & `ForceAfterRequest`) -/

/-- Faulty `Lazy.tla` transition omitting `¬ HasInflight st` in `FinishHolderRelease`. -/
def faultyFinishReleaseNoSettleWait {C : Type} (st : LazyState C) : LazyState C :=
  { st with
    owner := .holderDone
    live := fun _ => False
  }

/-- Ignoring `¬ HasInflight` in `release` lets `depReleased = true` overlap an inflight attempt. -/
theorem negative_no_settle_wait_violates_dependent_first :
    let base : LazyState Unit := {
      initState Unit with
      owner := .releasing
      released := true
      forceCalled := true
      attempts := 1
      inflight := fun j => j = 0
    }
    let afterBadFinish := faultyFinishReleaseNoSettleWait base
    let afterDep := { afterBadFinish with owner := .released, depReleased := true }
    LazyStep afterBadFinish afterDep ∧
      afterDep.depReleased = true ∧ HasInflight afterDep := by
  dsimp [faultyFinishReleaseNoSettleWait]
  refine ⟨LazyStep.releaseDep rfl, rfl, ⟨0, rfl⟩⟩

/-- Faulty `ForceAfterRequest` transition ignoring `st.requested = false`. -/
def faultyForceAfterRequest {C : Type} [DecidableEq C] (st : LazyState C) (c : C) :
    LazyState C :=
  { st with
    attempts := st.attempts + 1
    inflight := fun j => st.inflight j ∨ j = st.attempts
    callers := updateCaller st.callers c .waiting
    forceCalled := true
    lateCreate := st.lateCreate || st.requested
  }

/-- Omitting `ownerDisposalRequested` from `Lazy.force()` triggers `lateCreate = true`. -/
theorem negative_force_after_request_violates_no_creation :
    let reqSt : LazyState Unit := { initState Unit with requested := true }
    let bad := faultyForceAfterRequest reqSt ()
    bad.lateCreate = true ∧ bad.attempts = 1 := by
  simp [faultyForceAfterRequest, initState]

end Verification.Di.LazyHolder
