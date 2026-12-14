namespace Verification.Di.Reconcile

/-!
Pure Lean 4 metatheory of dynamic `fp_di` lifecycle composition and confluence
(adapted from `tmp/paper.pdf` §4.4 `Preservation`, `Temporal Composability`,
`Spatial Composability`, `Progress`, and `Confluence`):
- Ranked acyclic dependency graphs over arbitrary node types `N`.
- Unique well-founded support set characterization (`supported_unique_fixpoint`, Lemma 68).
- Transactional revertible effect journal and reverse-order rollback (`rollback_exact_inverse`).
- Guarded non-deterministic lifecycle steps (`Wf` preservation, Thm 59; spatial ordering, Thm 63).
- Confluence of arbitrary interleaved executions reaching quiet states (`reconcile_confluent`, §4.4.5).
- Constructive progress (`not_quiet_can_progress`, Thm 66) and potential-measure termination
  (`progress_decreases_measure`) over finite `Fin m`.
-/

/-- Acyclic dependency graph witnessed by a strict topological `rank`. -/
structure DepGraph (N : Type) : Type where
  dep : N → N → Prop
  rank : N → Nat
  acyclic : ∀ u v : N, dep u v → rank v < rank u

/-- Lifecycle phase of a runtime node (`inactive` <-> `activating`/`deactivating` <-> `active`). -/
inductive NodePhase : Type where
  | inactive
  | activating
  | active
  | deactivating
  deriving DecidableEq, Repr

/-- Runtime phase map over nodes `N`. -/
structure RuntimeState (N : Type) : Type where
  phase : N → NodePhase

private def updatePhase {N : Type} [DecidableEq N] (st : RuntimeState N) (n : N)
    (p : NodePhase) : RuntimeState N :=
  { phase := fun x => if x = n then p else st.phase x }

/-- Inductive support set: nodes targeted AND having all transitive dependencies supported. -/
inductive Supported {N : Type} (G : DepGraph N) (target : N → Bool) : N → Prop where
  | mk {n : N} :
      target n = true →
      (∀ v : N, G.dep n v → Supported G target v) →
      Supported G target n

/-- Fixpoint unfolding of `Supported`. -/
theorem supported_iff {N : Type} (G : DepGraph N) (target : N → Bool) (n : N) :
    Supported G target n ↔ target n = true ∧ ∀ v : N, G.dep n v → Supported G target v := by
  constructor
  · intro h
    cases h with
    | mk ht hdeps => exact ⟨ht, hdeps⟩
  · rintro ⟨ht, hdeps⟩
    exact Supported.mk ht hdeps

private theorem fixpoint_implies_supported_bound {N : Type} (G : DepGraph N) (target : N → Bool)
    (Q : N → Prop) (hq : ∀ n : N, Q n → target n = true ∧ ∀ v : N, G.dep n v → Q v) :
    ∀ (k : Nat) (n : N), G.rank n ≤ k → Q n → Supported G target n := by
  intro k
  induction k with
  | zero =>
      intro n hrank hqn
      rcases hq n hqn with ⟨ht, hdeps⟩
      refine Supported.mk ht fun v hdep => ?_
      have hvlt := G.acyclic n v hdep
      exact False.elim (Nat.not_lt_zero _ (Nat.lt_of_lt_of_le hvlt hrank))
  | succ k' ih =>
      intro n hrank hqn
      rcases hq n hqn with ⟨ht, hdeps⟩
      refine Supported.mk ht fun v hdep => ?_
      have hvle : G.rank v ≤ k' := Nat.le_of_lt_succ (Nat.lt_of_lt_of_le (G.acyclic n v hdep) hrank)
      exact ih v hvle (hdeps v hdep)

/-- Unique support-set fixpoint theorem (`tmp/paper.pdf` Lemma 68):
    any predicate `Q` solving the support equation coincides with `Supported G target`. -/
theorem supported_unique_fixpoint {N : Type} (G : DepGraph N) (target : N → Bool)
    (Q : N → Prop) (hq : ∀ n : N, Q n ↔ target n = true ∧ ∀ v : N, G.dep n v → Q v) :
    ∀ n : N, Q n ↔ Supported G target n := by
  intro n
  constructor
  · intro hqn
    exact fixpoint_implies_supported_bound G target Q (fun x hx => (hq x).mp hx)
      (G.rank n) n (Nat.le_refl _) hqn
  · intro hsup
    induction hsup with
    | mk ht hdeps ih => exact (hq _).mpr ⟨ht, ih⟩

/-- Registry well-formedness (`tmp/paper.pdf` Def. 58 invariant):
    every `active` or `activating` node has all its dependencies already `active`. -/
def Wf {N : Type} (G : DepGraph N) (st : RuntimeState N) : Prop :=
  ∀ n v : N, G.dep n v →
    (st.phase n = .active ∨ st.phase n = .activating) → st.phase v = .active

/-- Concurrent non-deterministic reconciliation steps (including transient activation rollback
    and transitive unsupported withdrawal). -/
inductive ReconcileStep {N : Type} [DecidableEq N] (G : DepGraph N) (target : N → Bool) :
    RuntimeState N → RuntimeState N → Prop where
  | beginActivate (st : RuntimeState N) (n : N) :
      st.phase n = .inactive →
      target n = true →
      (∀ v : N, G.dep n v → st.phase v = .active) →
      ReconcileStep G target st (updatePhase st n .activating)
  | commitActivate (st : RuntimeState N) (n : N) :
      st.phase n = .activating →
      ReconcileStep G target st (updatePhase st n .active)
  | rollbackActivate (st : RuntimeState N) (n : N) :
      st.phase n = .activating →
      ReconcileStep G target st (updatePhase st n .inactive)
  | beginDeactivate (st : RuntimeState N) (n : N) :
      st.phase n = .active →
      ¬ Supported G target n →
      (∀ u : N, G.dep u n → st.phase u ≠ .active ∧ st.phase u ≠ .activating) →
      ReconcileStep G target st (updatePhase st n .deactivating)
  | finishDeactivate (st : RuntimeState N) (n : N) :
      st.phase n = .deactivating →
      ReconcileStep G target st (updatePhase st n .inactive)

/-- Multi-step interleaved reconciliation trace. -/
inductive ReconcileSteps {N : Type} [DecidableEq N] (G : DepGraph N) (target : N → Bool) :
    RuntimeState N → RuntimeState N → Prop where
  | refl (s : RuntimeState N) : ReconcileSteps G target s s
  | tail {s₁ s₂ s₃ : RuntimeState N} :
      ReconcileSteps G target s₁ s₂ →
      ReconcileStep G target s₂ s₃ →
      ReconcileSteps G target s₁ s₃

/-- Preservation theorem (`tmp/paper.pdf` Theorem 59):
    every lifecycle transition preserves `Wf`. -/
theorem step_preserves_wf {N : Type} [DecidableEq N] {G : DepGraph N} {target : N → Bool}
    {s s' : RuntimeState N} (hwf : Wf G s) (hstep : ReconcileStep G target s s') :
    Wf G s' := by
  intro a b hab ha
  cases hstep with
  | beginActivate n hn _ hdeps =>
      simp only [updatePhase] at ha ⊢
      by_cases han : a = n
      · subst han
        simp only [↓reduceIte] at ha
        by_cases hbn : b = a
        · exact False.elim (Nat.lt_irrefl _ (hbn ▸ G.acyclic a b hab))
        · simp only [hbn, ↓reduceIte]
          exact hdeps b hab
      · simp only [han, ↓reduceIte] at ha
        by_cases hbn : b = n
        · subst hbn
          have hbAct := hwf a b hab ha
          rw [hn] at hbAct
          cases hbAct
        · simp only [hbn, ↓reduceIte]
          exact hwf a b hab ha
  | commitActivate n hn =>
      simp only [updatePhase] at ha ⊢
      by_cases han : a = n
      · subst han
        by_cases hbn : b = a
        · subst hbn
          exact False.elim (Nat.lt_irrefl _ (G.acyclic b b hab))
        · simp only [hbn, ↓reduceIte]
          exact hwf a b hab (Or.inr hn)
      · simp only [han, ↓reduceIte] at ha
        by_cases hbn : b = n
        · simp only [hbn, ↓reduceIte]
        · simp only [hbn, ↓reduceIte]
          exact hwf a b hab ha
  | rollbackActivate n hn =>
      simp only [updatePhase] at ha ⊢
      by_cases han : a = n
      · subst han
        simp only [↓reduceIte] at ha
        rcases ha with h | h <;> cases h
      · simp only [han, ↓reduceIte] at ha
        by_cases hbn : b = n
        · subst hbn
          have hbAct := hwf a b hab ha
          rw [hn] at hbAct
          cases hbAct
        · simp only [hbn, ↓reduceIte]
          exact hwf a b hab ha
  | beginDeactivate n _ _ hguard =>
      simp only [updatePhase] at ha ⊢
      by_cases han : a = n
      · subst han
        simp only [↓reduceIte] at ha
        rcases ha with h | h <;> cases h
      · simp only [han, ↓reduceIte] at ha
        by_cases hbn : b = n
        · subst hbn
          rcases hguard a hab with ⟨hna, hnact⟩
          rcases ha with haAct | haActg
          · exact False.elim (hna haAct)
          · exact False.elim (hnact haActg)
        · simp only [hbn, ↓reduceIte]
          exact hwf a b hab ha
  | finishDeactivate n hn =>
      simp only [updatePhase] at ha ⊢
      by_cases han : a = n
      · subst han
        simp only [↓reduceIte] at ha
        rcases ha with h | h <;> cases h
      · simp only [han, ↓reduceIte] at ha
        by_cases hbn : b = n
        · subst hbn
          have hbAct := hwf a b hab ha
          rw [hn] at hbAct
          cases hbAct
        · simp only [hbn, ↓reduceIte]
          exact hwf a b hab ha

/-- Multi-step preservation of `Wf`. -/
theorem steps_preserve_wf {N : Type} [DecidableEq N] {G : DepGraph N} {target : N → Bool}
    {s₀ s : RuntimeState N} (hwf : Wf G s₀) (htr : ReconcileSteps G target s₀ s) :
    Wf G s := by
  induction htr with
  | refl => exact hwf
  | tail _ hstep ih => exact step_preserves_wf ih hstep

/-- Spatial composability upon activation (`tmp/paper.pdf` Theorem 63a):
    in any `Wf` state, every transitive dependency of an `active` or `activating` node is `active`. -/
theorem spatial_ordering_activate {N : Type} {G : DepGraph N} {st : RuntimeState N}
    (hwf : Wf G st) {n v : N} (hdep : G.dep n v)
    (hn : st.phase n = .active ∨ st.phase n = .activating) :
    st.phase v = .active :=
  hwf n v hdep hn

/-- Spatial composability upon withdrawal (`tmp/paper.pdf` Theorem 63b):
    whenever a node `n` begins or performs deactivation in a `ReconcileStep`,
    no dependent `u` of `n` is `active` or `activating`. -/
theorem spatial_ordering_deactivate {N : Type} [DecidableEq N] {G : DepGraph N}
    {target : N → Bool} {st st' : RuntimeState N}
    (hwf : Wf G st) (hstep : ReconcileStep G target st st') {n u : N}
    (hdep : G.dep u n) (hdeact : st'.phase n = .deactivating) :
    st.phase u ≠ .active ∧ st.phase u ≠ .activating := by
  have ofCurrent : st.phase n = .deactivating →
      st.phase u ≠ .active ∧ st.phase u ≠ .activating := by
    intro hdeact0
    refine ⟨?_, ?_⟩
    · intro hu
      have h := hwf u n hdep (Or.inl hu)
      rw [hdeact0] at h
      cases h
    · intro hu
      have h := hwf u n hdep (Or.inr hu)
      rw [hdeact0] at h
      cases h
  cases hstep with
  | beginActivate m _ _ _ =>
      simp only [updatePhase] at hdeact
      by_cases hnm : n = m
      · subst hnm; simp at hdeact
      · simp only [hnm, ↓reduceIte] at hdeact
        exact ofCurrent hdeact
  | commitActivate m _ =>
      simp only [updatePhase] at hdeact
      by_cases hnm : n = m
      · subst hnm; simp at hdeact
      · simp only [hnm, ↓reduceIte] at hdeact
        exact ofCurrent hdeact
  | rollbackActivate m _ =>
      simp only [updatePhase] at hdeact
      by_cases hnm : n = m
      · subst hnm; simp at hdeact
      · simp only [hnm, ↓reduceIte] at hdeact
        exact ofCurrent hdeact
  | beginDeactivate m _ _ hguard =>
      simp only [updatePhase] at hdeact
      by_cases hnm : n = m
      · subst hnm; exact hguard u hdep
      · simp only [hnm, ↓reduceIte] at hdeact
        exact ofCurrent hdeact
  | finishDeactivate m _ =>
      simp only [updatePhase] at hdeact
      by_cases hnm : n = m
      · subst hnm; simp at hdeact
      · simp only [hnm, ↓reduceIte] at hdeact
        exact ofCurrent hdeact

/-! ## Transactional Revertible Effects & Exact Reverse-Order Rollback -/

/-- A revertible context effect (`tmp/paper.pdf` §3.1) carrying its exact inverse. -/
structure RevEffect (Ctx : Type) : Type where
  apply : Ctx → Ctx
  revert : Ctx → Ctx
  inv : ∀ c : Ctx, revert (apply c) = c

/-- Forward sequential composition of staged effect actions. -/
def applyJournal {Ctx : Type} : List (RevEffect Ctx) → Ctx → Ctx
  | [], c => c
  | e :: es, c => applyJournal es (e.apply c)

/-- Reverse-order (LIFO) rollback of committed journal effects. -/
def rollbackJournal {Ctx : Type} : List (RevEffect Ctx) → Ctx → Ctx
  | [], c => c
  | e :: es, c => e.revert (rollbackJournal es c)

/-- Temporal composability (`tmp/paper.pdf` §3.1 / Thm 61):
    unwinding an arbitrary-length effect journal in reverse order restores the exact initial context. -/
theorem rollback_exact_inverse {Ctx : Type} (effs : List (RevEffect Ctx)) (c : Ctx) :
    rollbackJournal effs (applyJournal effs c) = c := by
  induction effs generalizing c with
  | nil => rfl
  | cons e es ih =>
      simp only [applyJournal, rollbackJournal]
      rw [ih (e.apply c), e.inv c]

/-! ## Quiescence & Confluence (`tmp/paper.pdf` §4.4.5) -/

/-- Quiet runtime state: zero in-flight transitions, no unsupported active node,
    and no inactive node whose target & dependencies are satisfied. -/
structure IsQuiet {N : Type} (G : DepGraph N) (target : N → Bool) (st : RuntimeState N) : Prop where
  settled : ∀ n : N, st.phase n ≠ .activating ∧ st.phase n ≠ .deactivating
  noEnable : ∀ n : N, st.phase n = .inactive →
    ¬ (target n = true ∧ ∀ v : N, G.dep n v → st.phase v = .active)
  noWithdraw : ∀ n : N, st.phase n = .active → Supported G target n

/-- Quiescence characterization (`tmp/paper.pdf` §4.4.5):
    every quiet state agrees pointwise with the unique `Supported G target` set. -/
theorem quiet_characterization {N : Type} {G : DepGraph N} {target : N → Bool}
    {st : RuntimeState N} (hq : IsQuiet G target st) (n : N) :
    st.phase n = .active ↔ Supported G target n := by
  have hsup : ∀ x : N, Supported G target x → st.phase x = .active := by
    intro x hxs
    induction hxs with
    | mk ht _ ih =>
        rcases hq.settled _ with ⟨hna, hnd⟩
        cases hx : st.phase _ with
        | active => rfl
        | inactive => exact False.elim (hq.noEnable _ hx ⟨ht, ih⟩)
        | activating => exact False.elim (hna hx)
        | deactivating => exact False.elim (hnd hx)
  exact ⟨hq.noWithdraw n, hsup n⟩

/-- Confluence theorem (`tmp/paper.pdf` §4.4.5):
    regardless of arbitrary concurrent interleavings (including transient `rollbackActivate`
    failures), any two executions from `s₀` reaching quiet states `q₁`, `q₂`
    produce the exact same phase assignment at EVERY node. -/
theorem reconcile_confluent {N : Type} [DecidableEq N] {G : DepGraph N} {target : N → Bool}
    {s₀ q₁ q₂ : RuntimeState N}
    (_htr₁ : ReconcileSteps G target s₀ q₁) (hq₁ : IsQuiet G target q₁)
    (_htr₂ : ReconcileSteps G target s₀ q₂) (hq₂ : IsQuiet G target q₂) :
    ∀ n : N, q₁.phase n = q₂.phase n := by
  intro n
  have h1 := quiet_characterization hq₁ n
  have h2 := quiet_characterization hq₂ n
  rcases hq₁.settled n with ⟨hna1, hnd1⟩
  rcases hq₂.settled n with ⟨hna2, hnd2⟩
  cases hp1 : q₁.phase n <;> cases hp2 : q₂.phase n
  · rfl
  · exact False.elim (hna2 hp2)
  · have hsup : Supported G target n := h2.mp hp2
    have hact1 := h1.mpr hsup
    rw [hp1] at hact1
    cases hact1
  · exact False.elim (hnd2 hp2)
  · exact False.elim (hna1 hp1)
  · exact False.elim (hna1 hp1)
  · exact False.elim (hna1 hp1)
  · exact False.elim (hna1 hp1)
  · have hsup : Supported G target n := h1.mp hp1
    have hact2 := h2.mpr hsup
    rw [hp2] at hact2
    cases hact2
  · exact False.elim (hna2 hp2)
  · rfl
  · exact False.elim (hnd2 hp2)
  · exact False.elim (hnd1 hp1)
  · exact False.elim (hnd1 hp1)
  · exact False.elim (hnd1 hp1)
  · exact False.elim (hnd1 hp1)

/-! ## Constructive Progress & Bounded Termination (`Fin m`, Paper Theorem 66) -/

/-- Support-aware progress transitions modeling `fp_di` reconciled scheduling
    (only activates nodes in `Supported G target`, deactivates unsupported nodes, commits/finishes). -/
inductive ProgressStep {N : Type} [DecidableEq N] (G : DepGraph N) (target : N → Bool) :
    RuntimeState N → RuntimeState N → Prop where
  | beginActivate (st : RuntimeState N) (n : N) :
      st.phase n = .inactive →
      Supported G target n →
      (∀ v : N, G.dep n v → st.phase v = .active) →
      ProgressStep G target st (updatePhase st n .activating)
  | commitActivate (st : RuntimeState N) (n : N) :
      st.phase n = .activating →
      Supported G target n →
      ProgressStep G target st (updatePhase st n .active)
  | rollbackUnsupported (st : RuntimeState N) (n : N) :
      st.phase n = .activating →
      ¬ Supported G target n →
      ProgressStep G target st (updatePhase st n .inactive)
  | beginDeactivate (st : RuntimeState N) (n : N) :
      st.phase n = .active →
      ¬ Supported G target n →
      (∀ u : N, G.dep u n → st.phase u ≠ .active ∧ st.phase u ≠ .activating) →
      ProgressStep G target st (updatePhase st n .deactivating)
  | finishDeactivate (st : RuntimeState N) (n : N) :
      st.phase n = .deactivating →
      ProgressStep G target st (updatePhase st n .inactive)

/-- Every `ProgressStep` is a valid `ReconcileStep` (so `Wf` and Confluence apply). -/
theorem progressStep_is_reconcileStep {N : Type} [DecidableEq N] {G : DepGraph N}
    {target : N → Bool} {s s' : RuntimeState N} (hp : ProgressStep G target s s') :
    ReconcileStep G target s s' := by
  cases hp with
  | beginActivate n hn hsup hdeps =>
      exact ReconcileStep.beginActivate s n hn ((supported_iff G target n).mp hsup).1 hdeps
  | commitActivate n hn _ =>
      exact ReconcileStep.commitActivate s n hn
  | rollbackUnsupported n hn _ =>
      exact ReconcileStep.rollbackActivate s n hn
  | beginDeactivate n hn hnsup hguard =>
      exact ReconcileStep.beginDeactivate s n hn hnsup hguard
  | finishDeactivate n hn =>
      exact ReconcileStep.finishDeactivate s n hn

private theorem list_exists_min_score {α : Type} (xs : List α) (score : α → Nat) :
    xs ≠ [] → ∃ m ∈ xs, ∀ y ∈ xs, score m ≤ score y := by
  intro hne
  induction xs with
  | nil => exact False.elim (hne rfl)
  | cons hd tl ih =>
      cases tl with
      | nil =>
          refine ⟨hd, by simp, fun y hy => ?_⟩
          simp at hy
          subst hy
          exact Nat.le_refl _
      | cons t1 ts =>
          rcases ih (by simp) with ⟨m, hmMem, hmMin⟩
          by_cases hle : score hd ≤ score m
          · refine ⟨hd, by simp, fun y hy => ?_⟩
            rcases List.mem_cons.mp hy with rfl | htl
            · exact Nat.le_refl _
            · exact Nat.le_trans hle (hmMin y htl)
          · refine ⟨m, by simp [hmMem], fun y hy => ?_⟩
            rcases List.mem_cons.mp hy with rfl | htl
            · exact Nat.le_of_not_ge hle
            · exact hmMin y htl

private theorem list_exists_max_score {α : Type} (xs : List α) (score : α → Nat) :
    xs ≠ [] → ∃ m ∈ xs, ∀ y ∈ xs, score y ≤ score m := by
  intro hne
  induction xs with
  | nil => exact False.elim (hne rfl)
  | cons hd tl ih =>
      cases tl with
      | nil =>
          refine ⟨hd, by simp, fun y hy => ?_⟩
          simp at hy
          subst hy
          exact Nat.le_refl _
      | cons t1 ts =>
          rcases ih (by simp) with ⟨m, hmMem, hmMax⟩
          by_cases hle : score m ≤ score hd
          · refine ⟨hd, by simp, fun y hy => ?_⟩
            rcases List.mem_cons.mp hy with rfl | htl
            · exact Nat.le_refl _
            · exact Nat.le_trans (hmMax y htl) hle
          · refine ⟨m, by simp [hmMem], fun y hy => ?_⟩
            rcases List.mem_cons.mp hy with rfl | htl
            · exact Nat.le_of_not_ge hle
            · exact hmMax y htl

/-- Deadlock-free Progress (`tmp/paper.pdf` Theorem 66):
    every non-quiet well-formed state over `Fin m` admits at least one enabled `ProgressStep`. -/
theorem not_quiet_can_progress {m : Nat} (G : DepGraph (Fin m)) (target : Fin m → Bool)
    {st : RuntimeState (Fin m)} (_hwf : Wf G st) (hnq : ¬ IsQuiet G target st) :
    ∃ st' : RuntimeState (Fin m), ProgressStep G target st st' := by
  classical
  by_cases hactg : ∃ n : Fin m, st.phase n = .activating
  · rcases hactg with ⟨n, hn⟩
    by_cases hsup : Supported G target n
    · exact ⟨_, ProgressStep.commitActivate st n hn hsup⟩
    · exact ⟨_, ProgressStep.rollbackUnsupported st n hn hsup⟩
  · by_cases hdeactg : ∃ n : Fin m, st.phase n = .deactivating
    · rcases hdeactg with ⟨n, hn⟩
      exact ⟨_, ProgressStep.finishDeactivate st n hn⟩
    · have hsettled : ∀ n : Fin m, st.phase n ≠ .activating ∧ st.phase n ≠ .deactivating :=
        fun n => ⟨fun h => hactg ⟨n, h⟩, fun h => hdeactg ⟨n, h⟩⟩
      by_cases hunsupAct : ∃ n : Fin m, st.phase n = .active ∧ ¬ Supported G target n
      · let cands := (List.finRange m).filter (fun x =>
          decide (st.phase x = .active ∧ ¬ Supported G target x))
        have hne : cands ≠ [] := by
          rcases hunsupAct with ⟨n0, hn0a, hn0u⟩
          intro hnil
          have hmem : n0 ∈ cands := by
            simp [cands, List.mem_filter, hn0a, hn0u]
          rw [hnil] at hmem
          nomatch hmem
        rcases list_exists_max_score cands G.rank hne with ⟨n, hnMem, hnMax⟩
        simp only [cands, List.mem_filter, decide_eq_true_eq] at hnMem
        rcases hnMem.2 with ⟨hnAct, hnUnsup⟩
        refine ⟨_, ProgressStep.beginDeactivate st n hnAct hnUnsup ?_⟩
        intro u hun
        refine ⟨fun huAct => ?_, fun huActg => hactg ⟨u, huActg⟩⟩
        have huUnsup : ¬ Supported G target u := by
          intro huSup
          exact hnUnsup (((supported_iff G target u).mp huSup).2 n hun)
        have huMem : u ∈ cands := by
          simp [cands, List.mem_filter, huAct, huUnsup]
        have hle := hnMax u huMem
        have hlt := G.acyclic u n hun
        exact Nat.not_lt_of_ge hle hlt
      · have hnoWithdraw : ∀ n : Fin m, st.phase n = .active → Supported G target n := by
          intro n hnAct
          exact Classical.byContradiction fun hns => hunsupAct ⟨n, hnAct, hns⟩
        by_cases hsupInact : ∃ n : Fin m, st.phase n = .inactive ∧ Supported G target n
        · let cands := (List.finRange m).filter (fun x =>
            decide (st.phase x = .inactive ∧ Supported G target x))
          have hne : cands ≠ [] := by
            rcases hsupInact with ⟨n0, hn0i, hn0s⟩
            intro hnil
            have hmem : n0 ∈ cands := by
              simp [cands, List.mem_filter, hn0i, hn0s]
            rw [hnil] at hmem
            nomatch hmem
          rcases list_exists_min_score cands G.rank hne with ⟨n, hnMem, hnMin⟩
          simp only [cands, List.mem_filter, decide_eq_true_eq] at hnMem
          rcases hnMem.2 with ⟨hnInact, hnSup⟩
          refine ⟨_, ProgressStep.beginActivate st n hnInact hnSup ?_⟩
          intro v hnv
          have hvSup : Supported G target v := ((supported_iff G target n).mp hnSup).2 v hnv
          rcases hsettled v with ⟨hvna, hvnd⟩
          cases hvph : st.phase v with
          | active => rfl
          | activating => exact False.elim (hvna hvph)
          | deactivating => exact False.elim (hvnd hvph)
          | inactive =>
              have hvMem : v ∈ cands := by
                simp [cands, List.mem_filter, hvph, hvSup]
              have hle := hnMin v hvMem
              have hlt := G.acyclic n v hnv
              exact False.elim (Nat.not_lt_of_ge hle hlt)
        · exfalso
          apply hnq
          refine ⟨hsettled, ?_, hnoWithdraw⟩
          intro n hnInact ⟨ht, hdeps⟩
          apply hsupInact
          refine ⟨n, hnInact, Supported.mk ht ?_⟩
          intro v hnv
          exact hnoWithdraw v (hdeps v hnv)

/-- Per-node potential cost strictly decreasing on every `ProgressStep`. -/
noncomputable def nodeCost {N : Type} (G : DepGraph N) (target : N → Bool)
    (st : RuntimeState N) (n : N) : Nat :=
  let _ := Classical.propDecidable (Supported G target n)
  if Supported G target n then
    match st.phase n with
    | .active => 0
    | .activating => 1
    | .inactive => 2
    | .deactivating => 3
  else
    match st.phase n with
    | .inactive => 0
    | .deactivating => 1
    | .active => 2
    | .activating => 3

/-- Global reconciliation measure over `Fin m`. -/
noncomputable def reconcileMeasure {m : Nat} (G : DepGraph (Fin m)) (target : Fin m → Bool)
    (st : RuntimeState (Fin m)) : Nat :=
  ((List.finRange m).map (nodeCost G target st)).sum

private theorem sum_map_le_of_pointwise {α : Type} (xs : List α) (f g : α → Nat)
    (hle : ∀ x : α, f x ≤ g x) :
    (xs.map f).sum ≤ (xs.map g).sum := by
  induction xs with
  | nil => simp
  | cons y ys ih =>
      simp only [List.map_cons, List.sum_cons]
      exact Nat.add_le_add (hle y) ih

private theorem sum_map_lt_of_pointwise {α : Type} (xs : List α) (f g : α → Nat)
    (hle : ∀ x : α, f x ≤ g x) {x₀ : α} (hx₀ : x₀ ∈ xs) (hlt : f x₀ < g x₀) :
    (xs.map f).sum < (xs.map g).sum := by
  induction xs with
  | nil => nomatch hx₀
  | cons hd tl ih =>
      rcases List.mem_cons.mp hx₀ with rfl | htl
      · simp only [List.map_cons, List.sum_cons]
        have htlLe := sum_map_le_of_pointwise tl f g hle
        omega
      · have ihLt := ih htl
        have hdLe := hle hd
        simp only [List.map_cons, List.sum_cons]
        omega

/-- Bounded termination theorem (`tmp/paper.pdf` Theorem 66):
    every `ProgressStep` strictly decreases `reconcileMeasure` by at least `1`. -/
theorem progress_decreases_measure {m : Nat} (G : DepGraph (Fin m)) (target : Fin m → Bool)
    {st st' : RuntimeState (Fin m)} (hstep : ProgressStep G target st st') :
    reconcileMeasure G target st' < reconcileMeasure G target st := by
  have helper : ∀ (n : Fin m) (p : NodePhase),
      nodeCost G target (updatePhase st n p) n < nodeCost G target st n →
      reconcileMeasure G target (updatePhase st n p) < reconcileMeasure G target st := by
    intro n p hlt
    apply sum_map_lt_of_pointwise (List.finRange m) (nodeCost G target (updatePhase st n p))
      (nodeCost G target st)
    · intro x
      by_cases hxn : x = n
      · subst hxn
        exact Nat.le_of_lt hlt
      · have heq : nodeCost G target (updatePhase st n p) x = nodeCost G target st x := by
          simp [nodeCost, updatePhase, hxn]
        exact Nat.le_of_eq heq
    · exact List.mem_finRange n
    · exact hlt
  cases hstep with
  | beginActivate n hn hsup _ =>
      apply helper n .activating
      simp [nodeCost, updatePhase, hn, hsup]
  | commitActivate n hn hsup =>
      apply helper n .active
      simp [nodeCost, updatePhase, hn, hsup]
  | rollbackUnsupported n hn hnsup =>
      apply helper n .inactive
      simp [nodeCost, updatePhase, hn, hnsup]
  | beginDeactivate n hn hnsup _ =>
      apply helper n .deactivating
      simp [nodeCost, updatePhase, hn, hnsup]
  | finishDeactivate n hn =>
      apply helper n .inactive
      by_cases hsup : Supported G target n
      · simp [nodeCost, updatePhase, hn, hsup]
      · simp [nodeCost, updatePhase, hn, hsup]

end Verification.Di.Reconcile
