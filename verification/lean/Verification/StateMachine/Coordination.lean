/-!
# Horizontal Coordination Partial Join-Semilattice

Models `DispatchPolicy` (`specs/state_machine/coordination/spec.md`) as a
bounded partial join-semilattice over optional `CommandLane` identity plus
seven target-set predicates, and proves identity, commutativity, associativity,
idempotence, and distinct-lane conflict rejection.

Hypotheses:
- `Lane` has decidable equality (`BEq` / `DecidableEq`).
- Target sets are modeled extensionally as predicates `(Lane → Prop)` and
  `(Group → Prop)` (`Equiv`).
-/

namespace Verification.StateMachine

/-- Abstract dispatch policy metadata over lanes `L` and groups `G`. -/
structure Coordination (L G : Type) where
  lane : Option L
  cancelGroups : G → Prop
  cancelsGroups : G → Prop
  afterLanes : L → Prop
  afterGroups : G → Prop
  cancelAndAwaitGroups : G → Prop
  dropWhileLanes : L → Prop
  dropWhileGroups : G → Prop

namespace Coordination

/-- Identity element `DispatchPolicy.none()`. -/
def none {L G : Type} : Coordination L G where
  lane := Option.none
  cancelGroups := fun _ => False
  cancelsGroups := fun _ => False
  afterLanes := fun _ => False
  afterGroups := fun _ => False
  cancelAndAwaitGroups := fun _ => False
  dropWhileLanes := fun _ => False
  dropWhileGroups := fun _ => False

/-- Extensional equivalence comparing `lane` and all seven target sets. -/
def Equiv {L G : Type} (a b : Coordination L G) : Prop :=
  a.lane = b.lane ∧
    (∀ g, a.cancelGroups g ↔ b.cancelGroups g) ∧
    (∀ g, a.cancelsGroups g ↔ b.cancelsGroups g) ∧
    (∀ l, a.afterLanes l ↔ b.afterLanes l) ∧
    (∀ g, a.afterGroups g ↔ b.afterGroups g) ∧
    (∀ g, a.cancelAndAwaitGroups g ↔ b.cancelAndAwaitGroups g) ∧
    (∀ l, a.dropWhileLanes l ↔ b.dropWhileLanes l) ∧
    (∀ g, a.dropWhileGroups g ↔ b.dropWhileGroups g)

/-- Option-level partial join returning `Option.none` on distinct non-null lanes. -/
def mergeLane {L : Type} [DecidableEq L] : Option L → Option L → Option (Option L)
  | Option.none, x => Option.some x
  | x, Option.none => Option.some x
  | Option.some l₁, Option.some l₂ =>
      if l₁ = l₂ then Option.some (Option.some l₁) else Option.none

/-- Partial `DispatchPolicy.merge` returning `Option.none` on lane conflict. -/
def merge {L G : Type} [DecidableEq L] (a b : Coordination L G) :
    Option (Coordination L G) :=
  match mergeLane a.lane b.lane with
  | Option.none => Option.none
  | Option.some mergedLane =>
      Option.some {
        lane := mergedLane
        cancelGroups := fun g => a.cancelGroups g ∨ b.cancelGroups g
        cancelsGroups := fun g => a.cancelsGroups g ∨ b.cancelsGroups g
        afterLanes := fun l => a.afterLanes l ∨ b.afterLanes l
        afterGroups := fun g => a.afterGroups g ∨ b.afterGroups g
        cancelAndAwaitGroups := fun g => a.cancelAndAwaitGroups g ∨ b.cancelAndAwaitGroups g
        dropWhileLanes := fun l => a.dropWhileLanes l ∨ b.dropWhileLanes l
        dropWhileGroups := fun g => a.dropWhileGroups g ∨ b.dropWhileGroups g
      }

/-- Lifting of `Equiv` to `Option (Coordination L G)`. -/
def OptEquiv {L G : Type} : Option (Coordination L G) → Option (Coordination L G) → Prop
  | Option.none, Option.none => True
  | Option.some a, Option.some b => Equiv a b
  | _, _ => False

/-- Associative Kleisli bind on `Option (Coordination L G)` preserving `OptEquiv`. -/
def bindMerge {L G : Type} [DecidableEq L] (oa : Option (Coordination L G))
    (b : Coordination L G) : Option (Coordination L G) :=
  match oa with
  | Option.none => Option.none
  | Option.some a => merge a b

def mergeBind {L G : Type} [DecidableEq L] (a : Coordination L G)
    (ob : Option (Coordination L G)) : Option (Coordination L G) :=
  match ob with
  | Option.none => Option.none
  | Option.some b => merge a b

theorem equiv_refl {L G : Type} (a : Coordination L G) : Equiv a a :=
  ⟨rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun _ => Iff.rfl⟩

theorem merge_none_left {L G : Type} [DecidableEq L] (a : Coordination L G) :
    OptEquiv (merge (none : Coordination L G) a) (Option.some a) := by
  cases ha : a.lane with
  | none =>
      simp [merge, mergeLane, none, OptEquiv, Equiv, ha]
  | some l =>
      simp [merge, mergeLane, none, OptEquiv, Equiv, ha]

theorem merge_none_right {L G : Type} [DecidableEq L] (a : Coordination L G) :
    OptEquiv (merge a (none : Coordination L G)) (Option.some a) := by
  cases ha : a.lane with
  | none =>
      simp [merge, mergeLane, none, OptEquiv, Equiv, ha]
  | some l =>
      simp [merge, mergeLane, none, OptEquiv, Equiv, ha]

theorem merge_idem {L G : Type} [DecidableEq L] (a : Coordination L G) :
    OptEquiv (merge a a) (Option.some a) := by
  cases ha : a.lane with
  | none =>
      simp [merge, mergeLane, OptEquiv, Equiv, ha]
  | some l =>
      simp [merge, mergeLane, OptEquiv, Equiv, ha]

theorem merge_comm {L G : Type} [DecidableEq L] (a b : Coordination L G) :
    OptEquiv (merge a b) (merge b a) := by
  cases ha : a.lane <;> cases hb : b.lane
  · simp [merge, mergeLane, OptEquiv, Equiv, ha, hb, or_comm]
  · simp [merge, mergeLane, OptEquiv, Equiv, ha, hb, or_comm]
  · simp [merge, mergeLane, OptEquiv, Equiv, ha, hb, or_comm]
  · rename_i l₁ l₂
    by_cases h : l₁ = l₂
    · subst h
      simp [merge, mergeLane, OptEquiv, Equiv, ha, hb, or_comm]
    · have h' : l₂ ≠ l₁ := fun hEq => h hEq.symm
      simp [merge, mergeLane, ha, hb, h, h', OptEquiv]

private def bindMergeLane {L : Type} [DecidableEq L] : Option (Option L) → Option L → Option (Option L)
  | Option.none, _ => Option.none
  | Option.some l₁, l₂ => mergeLane l₁ l₂

private def mergeLaneBind {L : Type} [DecidableEq L] : Option L → Option (Option L) → Option (Option L)
  | _, Option.none => Option.none
  | l₁, Option.some l₂ => mergeLane l₁ l₂

private theorem mergeLane_assoc {L : Type} [DecidableEq L] (a b c : Option L) :
    bindMergeLane (mergeLane a b) c = mergeLaneBind a (mergeLane b c) := by
  cases a with
  | none =>
      cases b with
      | none => cases c <;> simp [bindMergeLane, mergeLaneBind, mergeLane]
      | some y =>
          cases c with
          | none => simp [bindMergeLane, mergeLaneBind, mergeLane]
          | some z => by_cases hyz : y = z <;> simp [bindMergeLane, mergeLaneBind, mergeLane, hyz]
  | some x =>
      cases b with
      | none => cases c <;> simp [bindMergeLane, mergeLaneBind, mergeLane]
      | some y =>
          cases c with
          | none =>
              by_cases hxy : x = y <;> simp [bindMergeLane, mergeLaneBind, mergeLane, hxy]
          | some z =>
              by_cases hxy : x = y <;> by_cases hyz : y = z
              · subst hxy; subst hyz; simp [bindMergeLane, mergeLaneBind, mergeLane]
              · subst hxy; simp [bindMergeLane, mergeLaneBind, mergeLane, hyz]
              · subst hyz; simp [bindMergeLane, mergeLaneBind, mergeLane, hxy]
              · simp [bindMergeLane, mergeLaneBind, mergeLane, hxy, hyz]

theorem merge_assoc {L G : Type} [DecidableEq L] (a b c : Coordination L G) :
    OptEquiv (bindMerge (merge a b) c) (mergeBind a (merge b c)) := by
  have hL := mergeLane_assoc a.lane b.lane c.lane
  dsimp only [bindMerge, mergeBind, merge]
  cases hmab : mergeLane a.lane b.lane with
  | none =>
      cases hmbc : mergeLane b.lane c.lane with
      | none => simp [OptEquiv]
      | some lbc =>
          simp [bindMergeLane, mergeLaneBind, hmab, hmbc] at hL
          simp [← hL, OptEquiv]
  | some lab =>
      cases hmbc : mergeLane b.lane c.lane with
      | none =>
          simp [bindMergeLane, mergeLaneBind, hmab, hmbc] at hL
          simp [hL, OptEquiv]
      | some lbc =>
          simp [bindMergeLane, mergeLaneBind, hmab, hmbc] at hL
          cases h1 : mergeLane lab c.lane with
          | none =>
              rw [h1] at hL
              simp [h1, ← hL, OptEquiv]
          | some lfinal =>
              rw [h1] at hL
              simp [h1, ← hL, OptEquiv, Equiv, or_assoc]

theorem merge_distinct_lanes_conflict {L G : Type} [DecidableEq L]
    (a b : Coordination L G) {l₁ l₂ : L}
    (ha : a.lane = Option.some l₁) (hb : b.lane = Option.some l₂) (hne : l₁ ≠ l₂) :
    merge a b = Option.none := by
  simp [merge, mergeLane, ha, hb, hne]

end Coordination
end Verification.StateMachine

/-!
## Small-Step Coordination Scheduler, Lane Mutual Exclusion & Deadlock Freedom

Models multi-job, multi-lane scheduling from `specs/state_machine/coordination/spec.md`:
- Jobs progress through `waitingBarriers -> queuedInLane -> running -> settled`.
- A job in `waitingBarriers` holds NO lane lock while awaiting snapshotted `deps`.
- `LaneGraph` captures `afterLanes` and declared cross-lane `planLane -> childLane` edges.
- `WaitMeasure` proves acyclicity of `WaitsFor` and existential progress on finite active sets.
- `negative_lock_held_barrier_deadlocks` constructs an explicit 2-job deadlock when a
  waiting barrier holds its destination lane lock.
-/

namespace Verification.StateMachine.Scheduler

/-- Directed static lane dependency graph (`afterLanes` and declared nested plan lanes). -/
structure LaneGraph (L : Type) where
  edge : L → L → Prop

/-- Non-empty directed path in `LaneGraph`. -/
inductive LanePath {L : Type} (G : LaneGraph L) : L → L → Prop
  | single {x y : L} : G.edge x y → LanePath G x y
  | step {x y z : L} : G.edge x y → LanePath G y z → LanePath G x z

/-- Witness that `G` admits a strict topological ranking (`rank y < rank x` on every edge). -/
def HasTopoOrder {L : Type} (G : LaneGraph L) : Prop :=
  ∃ rank : L → Nat, ∀ x y, G.edge x y → rank y < rank x

theorem path_rank_lt {L : Type} {G : LaneGraph L} (rank : L → Nat)
    (hrank : ∀ x y, G.edge x y → rank y < rank x)
    {x y : L} (hp : LanePath G x y) : rank y < rank x := by
  induction hp with
  | single he => exact hrank _ _ he
  | step he _ ih => exact Nat.lt_trans ih (hrank _ _ he)

theorem topoOrder_implies_acyclic {L : Type} (G : LaneGraph L)
    (htopo : HasTopoOrder G) (x : L) : ¬ LanePath G x x := by
  rcases htopo with ⟨rank, hrank⟩
  intro hcyc
  exact Nat.lt_irrefl (rank x) (path_rank_lt rank hrank hcyc)

/-- Execution phase of job `j : J` targeting lanes in `L`. -/
inductive JobPhase (J L : Type) where
  | waitingBarriers (deps : List J) (targetLane : Option L)
  | queuedInLane (l : L) (pos : Nat)
  | running (heldLane : Option L) (nestedChild : Option J) (ancestors : List J)
  | settled

/-- Scheduler configuration over job identifiers `J` and lanes `L`. -/
structure SchedState (J L : Type) where
  phase : J → JobPhase J L
  admissionOrder : J → Nat

/-- Effective lane associated with a job's current phase. -/
def phaseLane {J L : Type} : JobPhase J L → Option L
  | .waitingBarriers _ tl => tl
  | .queuedInLane l _ => some l
  | .running hl _ _ => hl
  | .settled => none

/-- Direct wait-for edge `WaitsFor st j₁ j₂` (`j₁` is blocked on `j₂`). -/
inductive WaitsFor {J L : Type} (st : SchedState J L) : J → J → Prop
  | barrier {j₁ j₂ : J} {deps : List J} {tl : Option L} :
      st.phase j₁ = .waitingBarriers deps tl →
      j₂ ∈ deps →
      st.phase j₂ ≠ .settled →
      WaitsFor st j₁ j₂
  | laneHolder {j₁ j₂ : J} {l : L} {pos₁ : Nat} {nc : Option J} {anc : List J} :
      st.phase j₁ = .queuedInLane l pos₁ →
      st.phase j₂ = .running (some l) nc anc →
      j₁ ∉ anc →
      WaitsFor st j₁ j₂
  | laneFifo {j₁ j₂ : J} {l : L} {pos₁ pos₂ : Nat} :
      st.phase j₁ = .queuedInLane l pos₁ →
      st.phase j₂ = .queuedInLane l pos₂ →
      pos₂ < pos₁ →
      WaitsFor st j₁ j₂
  | nestedPlan {j₁ j₂ : J} {l₁ : L} {anc : List J} :
      st.phase j₁ = .running (some l₁) (some j₂) anc →
      st.phase j₂ ≠ .settled →
      WaitsFor st j₁ j₂

/-- Non-empty wait-for path in `st`. -/
inductive WaitPath {J L : Type} (st : SchedState J L) : J → J → Prop
  | single {j₁ j₂ : J} : WaitsFor st j₁ j₂ → WaitPath st j₁ j₂
  | step {j₁ j₂ j₃ : J} : WaitsFor st j₁ j₂ → WaitPath st j₂ j₃ → WaitPath st j₁ j₃

/-- Strict lexicographic order on `(Nat × Nat × Nat)`. -/
def LexLt (a b : Nat × Nat × Nat) : Prop :=
  a.1 < b.1 ∨ (a.1 = b.1 ∧ (a.2.1 < b.2.1 ∨ (a.2.1 = b.2.1 ∧ a.2.2 < b.2.2)))

instance (a b : Nat × Nat × Nat) : Decidable (LexLt a b) :=
  inferInstanceAs
    (Decidable (a.1 < b.1 ∨ (a.1 = b.1 ∧ (a.2.1 < b.2.1 ∨ (a.2.1 = b.2.1 ∧ a.2.2 < b.2.2)))))

theorem lexLt_trans {a b c : Nat × Nat × Nat} (hab : LexLt a b) (hbc : LexLt b c) :
    LexLt a c := by
  rcases hab with h1 | ⟨e1, h2 | ⟨e2, h3⟩⟩ <;> rcases hbc with h1' | ⟨e1', h2' | ⟨e2', h3'⟩⟩
  · exact Or.inl (Nat.lt_trans h1 h1')
  · exact Or.inl (e1' ▸ h1)
  · exact Or.inl (e1' ▸ h1)
  · exact Or.inl (e1.symm ▸ h1')
  · exact Or.inr ⟨e1.trans e1', Or.inl (Nat.lt_trans h2 h2')⟩
  · exact Or.inr ⟨e1.trans e1', Or.inl (e2' ▸ h2)⟩
  · exact Or.inl (e1.symm ▸ h1')
  · exact Or.inr ⟨e1.trans e1', Or.inl (e2.symm ▸ h2')⟩
  · exact Or.inr ⟨e1.trans e1', Or.inr ⟨e2.trans e2', Nat.lt_trans h3 h3'⟩⟩

theorem lexLt_irrefl (a : Nat × Nat × Nat) : ¬ LexLt a a := by
  intro h
  rcases h with h1 | ⟨_, h2 | ⟨_, h3⟩⟩
  · exact Nat.lt_irrefl _ h1
  · exact Nat.lt_irrefl _ h2
  · exact Nat.lt_irrefl _ h3

/-- Lane rank component (`rank l + 1`, or `0` for lane-free / settled). -/
def effLaneRank {J L : Type} (rank : L → Nat) (st : SchedState J L) (j : J) : Nat :=
  match phaseLane (st.phase j) with
  | none => 0
  | some l => rank l + 1

/-- Coarse phase score (`settled = 0 < running = 1 < queued = 2 < waitingBarriers = 3`). -/
def phaseScore {J L : Type} : JobPhase J L → Nat
  | .settled => 0
  | .running _ _ _ => 1
  | .queuedInLane _ _ => 2
  | .waitingBarriers _ _ => 3

/-- Tie-breaker score within the same `(effLaneRank, phaseScore)` bucket. -/
def tieScore {J L : Type} (st : SchedState J L) (j : J) : Nat :=
  match st.phase j with
  | .queuedInLane _ pos => pos
  | .waitingBarriers _ _ => st.admissionOrder j
  | _ => 0

/-- 3-component lexicographic measure proved to decrease along every `WaitsFor` edge. -/
def waitMeasure {J L : Type} (rank : L → Nat) (st : SchedState J L) (j : J) :
    Nat × Nat × Nat :=
  (effLaneRank rank st j, phaseScore (st.phase j), tieScore st j)

/-- Structural scheduler invariant enforced by `init()` DAG check + admission snapshots. -/
structure WellFormed {J L : Type} (G : LaneGraph L) (rank : L → Nat) (st : SchedState J L) : Prop where
  topo : ∀ x y, G.edge x y → rank y < rank x
  nestedCrossLane : ∀ {j₁ j₂ : J} {l₁ : L} {anc : List J},
      st.phase j₁ = .running (some l₁) (some j₂) anc →
      ∃ l₂, phaseLane (st.phase j₂) = some l₂ ∧ G.edge l₁ l₂
  barrierOrder : ∀ {j₁ j₂ : J} {deps : List J} {tl : Option L},
      st.phase j₁ = .waitingBarriers deps tl →
      j₂ ∈ deps →
      st.phase j₂ ≠ .settled →
      effLaneRank rank st j₂ < effLaneRank rank st j₁ ∨
        (effLaneRank rank st j₂ = effLaneRank rank st j₁ ∧
          (phaseScore (st.phase j₂) < 3 ∨ st.admissionOrder j₂ < st.admissionOrder j₁))

theorem waitFor_decreases_measure {J L : Type} {G : LaneGraph L} {rank : L → Nat}
    {st : SchedState J L} (hwf : WellFormed G rank st)
    {j₁ j₂ : J} (hw : WaitsFor st j₁ j₂) :
    LexLt (waitMeasure rank st j₂) (waitMeasure rank st j₁) := by
  cases hw with
  | barrier hph₁ hmem hns =>
      rcases hwf.barrierOrder hph₁ hmem hns with hlt | ⟨heq, hsub⟩
      · exact Or.inl hlt
      · refine Or.inr ⟨heq, ?_⟩
        rcases hsub with hps | hadm
        · refine Or.inl ?_
          simpa [waitMeasure, phaseScore, hph₁] using hps
        · cases hph₂ : st.phase j₂ with
          | settled => exact False.elim (hns hph₂)
          | running _ _ _ =>
              refine Or.inl ?_
              simp [waitMeasure, phaseScore, hph₁, hph₂]
          | queuedInLane _ _ =>
              refine Or.inl ?_
              simp [waitMeasure, phaseScore, hph₁, hph₂]
          | waitingBarriers _ _ =>
              refine Or.inr ⟨?_, ?_⟩
              · simp [waitMeasure, phaseScore, hph₁, hph₂]
              · simpa [waitMeasure, tieScore, hph₁, hph₂] using hadm
  | laneHolder hph₁ hph₂ _ =>
      refine Or.inr ⟨?_, Or.inl ?_⟩
      · simp [waitMeasure, effLaneRank, phaseLane, hph₁, hph₂]
      · simp [waitMeasure, phaseScore, hph₁, hph₂]
  | laneFifo hph₁ hph₂ hpos =>
      refine Or.inr ⟨?_, Or.inr ⟨?_, ?_⟩⟩
      · simp [waitMeasure, effLaneRank, phaseLane, hph₁, hph₂]
      · simp [waitMeasure, phaseScore, hph₁, hph₂]
      · simpa [waitMeasure, tieScore, hph₁, hph₂] using hpos
  | nestedPlan hph₁ _ =>
      rcases hwf.nestedCrossLane hph₁ with ⟨l₂, hpl₂, hedge⟩
      have hlt : rank l₂ < rank _ := hwf.topo _ _ hedge
      refine Or.inl ?_
      simp [waitMeasure, effLaneRank, hpl₂]
      simp [phaseLane, hph₁]
      exact hlt

theorem waitPath_decreases_measure {J L : Type} {G : LaneGraph L} {rank : L → Nat}
    {st : SchedState J L} (hwf : WellFormed G rank st)
    {j₁ j₂ : J} (hp : WaitPath st j₁ j₂) :
    LexLt (waitMeasure rank st j₂) (waitMeasure rank st j₁) := by
  induction hp with
  | single hw => exact waitFor_decreases_measure hwf hw
  | step hw _ ih => exact lexLt_trans ih (waitFor_decreases_measure hwf hw)

/-- Deadlock freedom: no `WellFormed` scheduler state admits any wait-for cycle. -/
theorem waitFor_acyclic {J L : Type} {G : LaneGraph L} {rank : L → Nat}
    {st : SchedState J L} (hwf : WellFormed G rank st) (j : J) :
    ¬ WaitPath st j j := by
  intro hcyc
  exact lexLt_irrefl (waitMeasure rank st j) (waitPath_decreases_measure hwf hcyc)

/-- Every non-empty closed active job list contains at least one unblocked job. -/
theorem progress_exists_unblocked {J L : Type} {G : LaneGraph L} {rank : L → Nat}
    {st : SchedState J L} (hwf : WellFormed G rank st)
    (active : List J) (hne : active ≠ [])
    (hclosed : ∀ j₁ ∈ active, ∀ j₂, WaitsFor st j₁ j₂ → j₂ ∈ active) :
    ∃ j ∈ active, ∀ j' ∈ active, ¬ WaitsFor st j j' := by
  -- Pick an active job whose `waitMeasure` is minimal among `active`.
  have aux : ∀ (xs : List J), xs ≠ [] → (∀ j₁ ∈ xs, ∀ j₂, WaitsFor st j₁ j₂ → j₂ ∈ xs) →
      ∃ j ∈ xs, ∀ j' ∈ xs, ¬ WaitsFor st j j' := by
    intro xs hne_xs hcl
    have existsMin : ∀ (ys : List J), ys ≠ [] →
        ∃ m ∈ ys, ∀ y ∈ ys, ¬ LexLt (waitMeasure rank st y) (waitMeasure rank st m) := by
      intro ys hys
      induction ys with
      | nil => exact False.elim (hys rfl)
      | cons head tail ih =>
          cases tail with
          | nil =>
              refine ⟨head, by simp, ?_⟩
              intro y hy
              simp at hy
              subst hy
              exact lexLt_irrefl _
          | cons t₁ tRest =>
              have htne : t₁ :: tRest ≠ [] := by simp
              rcases ih htne with ⟨m, hmMem, hmMin⟩
              by_cases hhm : LexLt (waitMeasure rank st head) (waitMeasure rank st m)
              · refine ⟨head, by simp, ?_⟩
                intro y hy
                rcases List.mem_cons.mp hy with rfl | hyTail
                · exact lexLt_irrefl _
                · intro hyHead
                  exact hmMin y hyTail (lexLt_trans hyHead hhm)
              · refine ⟨m, by simp [hmMem], ?_⟩
                intro y hy
                rcases List.mem_cons.mp hy with rfl | hyTail
                · exact hhm
                · exact hmMin y hyTail
    rcases existsMin xs hne_xs with ⟨m, hmMem, hmMin⟩
    refine ⟨m, hmMem, ?_⟩
    intro j' _ hwm
    exact hmMin j' (hcl m hmMem j' hwm) (waitFor_decreases_measure hwf hwm)
  exact aux active hne hclosed

/-- Lane mutual exclusion: at most one root job (not listed as an ancestor) holds lane `l`. -/
def LaneMutex {J L : Type} (st : SchedState J L) : Prop :=
  ∀ l j₁ j₂ nc₁ anc₁ nc₂ anc₂,
    st.phase j₁ = .running (some l) nc₁ anc₁ →
    st.phase j₂ = .running (some l) nc₂ anc₂ →
    j₁ ∉ anc₂ →
    j₂ ∉ anc₁ →
    j₁ = j₂

/-- Small-step scheduler transitions preserving `LaneMutex`. -/
inductive SchedStep {J L : Type} [DecidableEq J] [DecidableEq L] :
    SchedState J L → SchedState J L → Prop
  | startFast {st : SchedState J L} (j : J) (l : Option L) (anc : List J) :
      (match l with
       | none => True
       | some lane => ∀ k nc' anc', st.phase k = .running (some lane) nc' anc' → k ∈ anc) →
      SchedStep st { st with phase := fun x => if x = j then .running l none anc else st.phase x }
  | promoteHead {st : SchedState J L} (j : J) (l : L) (anc : List J) :
      st.phase j = .queuedInLane l 0 →
      (∀ k nc' anc', st.phase k = .running (some l) nc' anc' → k ∈ anc) →
      SchedStep st { st with phase := fun x => if x = j then .running (some l) none anc else st.phase x }
  | settle {st : SchedState J L} (j : J) :
      SchedStep st { st with phase := fun x => if x = j then .settled else st.phase x }
  | evictQueued {st : SchedState J L} (j : J) (l : L) (pos : Nat) :
      st.phase j = .queuedInLane l pos →
      SchedStep st { st with phase := fun x => if x = j then .settled else st.phase x }

theorem step_preserves_lane_mutex {J L : Type} [DecidableEq J] [DecidableEq L]
    {st st' : SchedState J L} (hmut : LaneMutex st) (hstep : SchedStep st st') :
    LaneMutex st' := by
  cases hstep with
  | startFast j l anc hfree =>
      intro l₀ a b nca anca ncb ancb ha hb hna hnb
      by_cases haj : a = j <;> by_cases hbj : b = j
      · exact haj.trans hbj.symm
      · subst haj
        simp at ha hb
        simp [hbj] at hb
        cases l with
        | none => simp at ha
        | some lane =>
            simp at ha
            rcases ha with ⟨rfl, rfl, rfl⟩
            exact False.elim (hnb (hfree b ncb ancb hb))
      · subst hbj
        simp at ha hb
        simp [haj] at ha
        cases l with
        | none => simp at hb
        | some lane =>
            simp at hb
            rcases hb with ⟨rfl, rfl, rfl⟩
            exact False.elim (hna (hfree a nca anca ha))
      · simp [haj, hbj] at ha hb
        exact hmut l₀ a b nca anca ncb ancb ha hb hna hnb
  | promoteHead j l anc _ hfree =>
      intro l₀ a b nca anca ncb ancb ha hb hna hnb
      by_cases haj : a = j <;> by_cases hbj : b = j
      · exact haj.trans hbj.symm
      · subst haj
        simp at ha
        simp [hbj] at hb
        rcases ha with ⟨rfl, rfl, rfl⟩
        exact False.elim (hnb (hfree b ncb ancb hb))
      · subst hbj
        simp at hb
        simp [haj] at ha
        rcases hb with ⟨rfl, rfl, rfl⟩
        exact False.elim (hna (hfree a nca anca ha))
      · simp [haj, hbj] at ha hb
        exact hmut l₀ a b nca anca ncb ancb ha hb hna hnb
  | settle j =>
      intro l₀ a b nca anca ncb ancb ha hb hna hnb
      by_cases haj : a = j
      · subst haj; simp at ha
      · by_cases hbj : b = j
        · subst hbj; simp at hb
        · simp [haj, hbj] at ha hb
          exact hmut l₀ a b nca anca ncb ancb ha hb hna hnb
  | evictQueued j l pos _ =>
      intro l₀ a b nca anca ncb ancb ha hb hna hnb
      by_cases haj : a = j
      · subst haj; simp at ha
      · by_cases hbj : b = j
        · subst hbj; simp at hb
        · simp [haj, hbj] at ha hb
          exact hmut l₀ a b nca anca ncb ancb ha hb hna hnb

/-- Evicting a queued waiter never changes any currently running lane holder. -/
theorem evictQueued_preserves_running_holders {J L : Type} [DecidableEq J]
    (st : SchedState J L) (j k : J) (l : L) (pos : Nat)
    (hqueued : st.phase j = .queuedInLane l pos)
    (held : Option L) (nc : Option J) (anc : List J)
    (hrunning : st.phase k = .running held nc anc) :
    (if k = j then JobPhase.settled else st.phase k) = .running held nc anc := by
  have hne : k ≠ j := by
    intro hk
    subst hk
    rw [hqueued] at hrunning
    cases hrunning
  simp [hne, hrunning]

/-- Admission snapshot invariance: new unrelated jobs cannot enlarge `deps` or its unsettled count. -/
theorem admission_snapshot_bounded_wait {J L : Type} [DecidableEq J]
    (st : SchedState J L) (deps : List J) (newJob : J) (newPhase : JobPhase J L)
    (hnotIn : newJob ∉ deps) :
    deps.countP (fun d => decide (¬ (match (if d = newJob then newPhase else st.phase d) with | .settled => true | _ => false) = true)) =
      deps.countP (fun d => decide (¬ (match st.phase d with | .settled => true | _ => false) = true)) := by
  induction deps with
  | nil => rfl
  | cons hd tl ih =>
      simp only [List.mem_cons, not_or] at hnotIn
      rcases hnotIn with ⟨hne, htl⟩
      have hne' : hd ≠ newJob := fun h => hne h.symm
      rw [List.countP_cons, List.countP_cons]
      simp only [hne', ↓reduceIte]
      exact congrArg (· + _) (ih htl)

/-- Negative control: if a job waiting on a barrier ALSO held its lane lock, a 2-job deadlock forms. -/
inductive UnsafeWaits (waitingOnBarrier waitingOnLane : Fin 2 → Bool) : Fin 2 → Fin 2 → Prop
  | barrier : waitingOnBarrier 0 = true → UnsafeWaits waitingOnBarrier waitingOnLane 0 1
  | laneLock : waitingOnLane 1 = true → UnsafeWaits waitingOnBarrier waitingOnLane 1 0

theorem negative_lock_held_barrier_deadlocks :
    ∃ (wb wl : Fin 2 → Bool),
      UnsafeWaits wb wl 0 1 ∧ UnsafeWaits wb wl 1 0 := by
  refine ⟨(fun _ => true), (fun _ => true), .barrier rfl, .laneLock rfl⟩

end Verification.StateMachine.Scheduler
