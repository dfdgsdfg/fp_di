namespace Verification.Temporal.FairScc

/-!
Pure Lean 4 verification of `packages/temporal_prop/lib/src/model_checker/model_checker.dart`:
soundness and completeness of Stuttering Witness + Emerson-Lei Tarjan Fair-SCC pruning
wrt TLA+ weak fairness (`WF`) and strong fairness (`SF`) over finite Kripke graphs.
-/

/-- A labeled directed transition in a finite graph over `Fin n`. -/
structure Edge (n : Nat) (A : Type) : Type where
  src : Fin n
  act : A
  dst : Fin n
  deriving DecidableEq, Repr

/-- Finite directed graph of states `Fin n` and labeled edges. -/
structure FinGraph (n : Nat) (A : Type) : Type where
  edges : List (Edge n A)

/-- Fairness quantifier kind mirroring `FairnessKind.weak` / `FairnessKind.strong`. -/
inductive FairKind : Type where
  | wf
  | sf
  deriving DecidableEq, Repr

/-- A fairness constraint `WF(A)` or `SF(A)` matching `FairnessConstraint`. -/
structure FairRule (n : Nat) (A : Type) : Type where
  kind : FairKind
  enabled : Fin n → Bool
  matchesAct : A → Bool

/-- TLA+ `WF` / `SF` condition for rule `r` along an infinite behavior `(state, stepAct)`. -/
def FairRuleHolds {n : Nat} {A : Type} (r : FairRule n A)
    (state : Nat → Fin n) (stepAct : Nat → Option A) : Prop :=
  match r.kind with
  | .wf =>
      (∀ t : Nat, ∃ k : Nat, t ≤ k ∧ r.enabled (state k) = false) ∨
      (∀ t : Nat, ∃ k : Nat, t ≤ k ∧ state k ≠ state (k + 1) ∧
        ∃ a : A, stepAct k = some a ∧ r.matchesAct a = true)
  | .sf =>
      (∃ N : Nat, ∀ k : Nat, N ≤ k → r.enabled (state k) = false) ∨
      (∀ t : Nat, ∃ k : Nat, t ≤ k ∧ state k ≠ state (k + 1) ∧
        ∃ a : A, stepAct k = some a ∧ r.matchesAct a = true)

/-- An infinite behavior remaining inside bad region `B` and satisfying all `rules`. -/
structure FairRun {n : Nat} {A : Type} (G : FinGraph n A) (B : Fin n → Bool)
    (rules : List (FairRule n A)) : Type where
  state : Nat → Fin n
  stepAct : Nat → Option A
  inBad : ∀ t : Nat, B (state t) = true
  validStep : ∀ t : Nat,
    (stepAct t = none ∧ state (t + 1) = state t) ∨
    (∃ a : A, stepAct t = some a ∧ Edge.mk (state t) a (state (t + 1)) ∈ G.edges)
  fair : ∀ r ∈ rules, FairRuleHolds r state stepAct

/-- Phase 3a witness: reachable `¬target` state where NO fair action is enabled. -/
def HasStutterWitness {n : Nat} {A : Type} (B : Fin n → Bool)
    (rules : List (FairRule n A)) : Prop :=
  ∃ s : Fin n, B s = true ∧ ∀ r ∈ rules, r.enabled s = false

/-- Non-empty directed path inside vertex subset `C`. -/
inductive PathIn {n : Nat} {A : Type} (G : FinGraph n A) (C : Fin n → Bool) :
    Fin n → Fin n → Type where
  | single {e : Edge n A} :
      e ∈ G.edges → C e.src = true → C e.dst = true → PathIn G C e.src e.dst
  | cons {e : Edge n A} {z : Fin n} :
      e ∈ G.edges → C e.src = true → C e.dst = true →
      PathIn G C e.dst z → PathIn G C e.src z

/-- Zero-or-more step chain inside `C`, represented by its edge list. -/
def ValidChain {n : Nat} {A : Type} (G : FinGraph n A) (C : Fin n → Bool) :
    Fin n → Fin n → List (Edge n A) → Prop
  | u, v, [] => u = v ∧ C u = true
  | u, v, e :: es =>
      e ∈ G.edges ∧ e.src = u ∧ C e.src = true ∧ C e.dst = true ∧
      ValidChain G C e.dst v es

theorem validChain_append {n : Nat} {A : Type} {G : FinGraph n A} {C : Fin n → Bool}
    {u v w : Fin n} {xs ys : List (Edge n A)} :
    ValidChain G C u v xs → ValidChain G C v w ys → ValidChain G C u w (xs ++ ys) := by
  intro hx hy
  induction xs generalizing u with
  | nil =>
      rcases hx with ⟨rfl, _⟩
      exact hy
  | cons e es ih =>
      rcases hx with ⟨he, hsrc, hcu, hcd, hrest⟩
      exact ⟨he, hsrc, hcu, hcd, ih hrest⟩

theorem validChain_of_pathIn {n : Nat} {A : Type} {G : FinGraph n A} {C : Fin n → Bool}
    {u v : Fin n} (p : PathIn G C u v) :
    ∃ es : List (Edge n A), es ≠ [] ∧ ValidChain G C u v es := by
  induction p with
  | single he hcu hcd =>
      refine ⟨[_], by simp, he, rfl, hcu, hcd, rfl, hcd⟩
  | cons he hcu hcd _ ih =>
      rcases ih with ⟨es, _, hchain⟩
      refine ⟨_ :: es, by simp, he, rfl, hcu, hcd, hchain⟩

/-- Subset `C ⊆ B` is a non-empty, strongly connected, non-trivial subgraph of `G`. -/
structure NonTrivialScc {n : Nat} {A : Type} (G : FinGraph n A) (B C : Fin n → Bool) : Prop where
  nonempty : ∃ u : Fin n, C u = true
  subBad : ∀ u : Fin n, C u = true → B u = true
  scc : ∀ u v : Fin n, C u = true → C v = true → u = v ∨ Nonempty (PathIn G C u v)
  hasEdge : ∃ e ∈ G.edges, C e.src = true ∧ C e.dst = true

/-- State-changing internal action edge inside `C` matching `r` (TLA+ `<<A>>_s`). -/
def takenInScc {n : Nat} {A : Type} (G : FinGraph n A) (C : Fin n → Bool)
    (r : FairRule n A) : Prop :=
  ∃ e ∈ G.edges, C e.src = true ∧ C e.dst = true ∧ e.src ≠ e.dst ∧ r.matchesAct e.act = true

/-- Emerson-Lei fairness acceptance on an SCC `C` matching `model_checker.dart`. -/
def SatisfiesRule {n : Nat} {A : Type} (G : FinGraph n A) (C : Fin n → Bool)
    (r : FairRule n A) : Prop :=
  match r.kind with
  | .wf => takenInScc G C r ∨ ∃ u : Fin n, C u = true ∧ r.enabled u = false
  | .sf => takenInScc G C r ∨ ∀ u : Fin n, C u = true → r.enabled u = false

/-- A non-trivial SCC inside `B` accepting every rule in `rules`. -/
def FairNonTrivialScc {n : Nat} {A : Type} (G : FinGraph n A) (B : Fin n → Bool)
    (rules : List (FairRule n A)) (C : Fin n → Bool) : Prop :=
  NonTrivialScc G B C ∧ ∀ r ∈ rules, SatisfiesRule G C r

/-- Cardinality of a `Bool`-valued subset of `Fin n`. -/
def cardSubset {n : Nat} (S : Fin n → Bool) : Nat :=
  ((List.finRange n).filter S).length

/-- Infinitely-often visited predicate along a sequence `f : Nat → α`. -/
def InfSet {α : Type} (f : Nat → α) (x : α) : Prop :=
  ∀ t : Nat, ∃ k : Nat, t ≤ k ∧ f k = x

/-- Soundness of Phase 3a: every stuttering witness yields a valid `FairRun`. -/
theorem stutter_witness_sound {n : Nat} {A : Type} {G : FinGraph n A} {B : Fin n → Bool}
    {rules : List (FairRule n A)} (hw : HasStutterWitness B rules) :
    Nonempty (FairRun G B rules) := by
  rcases hw with ⟨s, hsB, hsDis⟩
  refine ⟨⟨fun _ => s, fun _ => none, fun _ => hsB, fun _ => Or.inl ⟨rfl, rfl⟩, ?_⟩⟩
  intro r hr
  have hdis := hsDis r hr
  cases hk : r.kind
  · simp only [FairRuleHolds, hk]
    exact Or.inl fun t => ⟨t, Nat.le_refl t, hdis⟩
  · simp only [FairRuleHolds, hk]
    exact Or.inl ⟨0, fun _ _ => hdis⟩

private theorem reachChain {n : Nat} {A : Type} {G : FinGraph n A} {B C : Fin n → Bool}
    (hscc : NonTrivialScc G B C) {u v : Fin n} (hu : C u = true) (hv : C v = true) :
    ∃ es : List (Edge n A), ValidChain G C u v es := by
  cases hscc.scc u v hu hv with
  | inl heq =>
      subst heq
      exact ⟨[], rfl, hu⟩
  | inr hnp =>
      rcases hnp with ⟨p⟩
      rcases validChain_of_pathIn p with ⟨es, _, hc⟩
      exact ⟨es, hc⟩

private theorem tourVertices {n : Nat} {A : Type} {G : FinGraph n A} {B C : Fin n → Bool}
    (hscc : NonTrivialScc G B C) (u₀ : Fin n) (hu₀ : C u₀ = true) (vs : List (Fin n)) :
    (∀ v ∈ vs, C v = true) →
    ∃ w : List (Edge n A), ValidChain G C u₀ u₀ w ∧
      ∀ v ∈ vs, (∃ e ∈ w, e.src = v) ∨ v = u₀ := by
  intro hvs
  induction vs with
  | nil =>
      exact ⟨[], ⟨rfl, hu₀⟩, fun _ h => nomatch h⟩
  | cons v rest ih =>
      have hv : C v = true := hvs v (by simp)
      rcases ih (fun x hx => hvs x (by simp [hx])) with ⟨w₁, hw₁, hvis₁⟩
      by_cases hvu : v = u₀
      · refine ⟨w₁, hw₁, fun x hx => ?_⟩
        rcases List.mem_cons.mp hx with rfl | hrest
        · exact Or.inr hvu
        · exact hvis₁ x hrest
      · rcases reachChain hscc hu₀ hv with ⟨p1, hp1⟩
        cases hscc.scc v u₀ hv hu₀ with
        | inl heq => exact False.elim (hvu heq)
        | inr hnp =>
            rcases hnp with ⟨p2raw⟩
            rcases validChain_of_pathIn p2raw with ⟨p2, hp2ne, hp2⟩
            refine ⟨w₁ ++ (p1 ++ p2), validChain_append hw₁ (validChain_append hp1 hp2), ?_⟩
            intro x hx
            rcases List.mem_cons.mp hx with rfl | hrest
            · cases hp2_cases : p2 with
              | nil => exact False.elim (hp2ne hp2_cases)
              | cons e₀ _ =>
                  subst hp2_cases
                  exact Or.inl ⟨e₀, by simp, hp2.2.1⟩
            · cases hvis₁ x hrest with
              | inl hex =>
                  rcases hex with ⟨e, hew, hesrc⟩
                  exact Or.inl ⟨e, by simp [hew], hesrc⟩
              | inr heq => exact Or.inr heq

private theorem tourEdges {n : Nat} {A : Type} {G : FinGraph n A} {B C : Fin n → Bool}
    (hscc : NonTrivialScc G B C) (u₀ : Fin n) (hu₀ : C u₀ = true) (es : List (Edge n A)) :
    (∀ e ∈ es, e ∈ G.edges ∧ C e.src = true ∧ C e.dst = true) →
    ∃ w : List (Edge n A), ValidChain G C u₀ u₀ w ∧ ∀ e ∈ es, e ∈ w := by
  intro hes
  induction es with
  | nil => exact ⟨[], ⟨rfl, hu₀⟩, fun _ h => nomatch h⟩
  | cons e rest ih =>
      have heAll := hes e (by simp)
      rcases ih (fun x hx => hes x (by simp [hx])) with ⟨w₁, hw₁, hc₁⟩
      rcases reachChain hscc hu₀ heAll.2.1 with ⟨p1, hp1⟩
      rcases reachChain hscc heAll.2.2 hu₀ with ⟨p2, hp2⟩
      have heChain : ValidChain G C e.src e.dst [e] :=
        ⟨heAll.1, rfl, heAll.2.1, heAll.2.2, rfl, heAll.2.2⟩
      refine ⟨w₁ ++ (p1 ++ ([e] ++ p2)),
        validChain_append hw₁ (validChain_append hp1 (validChain_append heChain hp2)), ?_⟩
      intro x hx
      rcases List.mem_cons.mp hx with rfl | hrest
      · exact by simp
      · exact by simp [hc₁ x hrest]

private def chainSrcAt {n : Nat} {A : Type} (u₀ : Fin n) :
    List (Edge n A) → Nat → Fin n
  | [], _ => u₀
  | e :: _, 0 => e.src
  | e :: es, k + 1 => chainSrcAt e.dst es k

private theorem chain_step_props {n : Nat} {A : Type} {G : FinGraph n A} {C : Fin n → Bool}
    {u v : Fin n} (w : List (Edge n A)) (hwne : w ≠ []) (hch : ValidChain G C u v w)
    (k : Nat) (hk : k < w.length) :
    let e := w[k]'hk
    e ∈ G.edges ∧ C e.src = true ∧ C e.dst = true ∧
    chainSrcAt u w k = e.src ∧
    (if k + 1 < w.length then chainSrcAt u w (k + 1) else v) = e.dst := by
  induction w generalizing u k with
  | nil => exact False.elim (hwne rfl)
  | cons e es ih =>
      rcases hch with ⟨he, hsrc, hcu, hcd, hrest⟩
      cases k with
      | zero =>
          cases es with
          | nil =>
              rcases hrest with ⟨hvu, _⟩
              refine ⟨he, hcu, hcd, ?_, ?_⟩
              · simp only [chainSrcAt, List.getElem_cons_zero]
              · simp only [List.length_cons, List.length_nil, Nat.zero_add, Nat.lt_irrefl,
                  ↓reduceIte, List.getElem_cons_zero]
                exact hvu.symm
          | cons e2 es2 =>
              refine ⟨he, hcu, hcd, ?_, ?_⟩
              · simp only [chainSrcAt, List.getElem_cons_zero]
              · rcases hrest with ⟨_, hsrc2, _⟩
                have hlt1 : 0 + 1 < (e :: e2 :: es2).length := by simp
                simp only [hlt1, ↓reduceIte, chainSrcAt, List.getElem_cons_zero]
                exact hsrc2
      | succ k' =>
          cases es with
          | nil =>
              simp at hk
          | cons e2 es2 =>
              have hk' : k' < (e2 :: es2).length := Nat.lt_of_succ_lt_succ hk
              rcases ih (by simp) hrest k' hk' with ⟨he', hc1', hc2', hs', hd'⟩
              refine ⟨he', hc1', hc2', ?_, ?_⟩
              · simpa [chainSrcAt, List.getElem_cons_succ] using hs'
              · simp only [List.length_cons, Nat.add_lt_add_iff_right] at *
                simpa [chainSrcAt, List.getElem_cons_succ] using hd'

private theorem mem_edge_index {α : Type} :
    ∀ (xs : List α) {x : α}, x ∈ xs → ∃ k : Nat, ∃ hk : k < xs.length, xs[k]'hk = x := by
  intro xs x hx
  induction xs with
  | nil => nomatch hx
  | cons a as ih =>
      rcases List.mem_cons.mp hx with rfl | has
      · exact ⟨0, by simp, rfl⟩
      · rcases ih has with ⟨k, hk, heq⟩
        exact ⟨k + 1, Nat.succ_lt_succ hk, heq⟩

private theorem chainSrcAt_C {n : Nat} {A : Type} {G : FinGraph n A} {C : Fin n → Bool}
    {u v : Fin n} (w : List (Edge n A)) (hch : ValidChain G C u v w) (k : Nat) :
    C (chainSrcAt u w k) = true := by
  induction w generalizing u k with
  | nil => exact hch.2
  | cons e es ih =>
      cases k with
      | zero => simpa [chainSrcAt, hch.2.1] using hch.2.2.1
      | succ k' => exact ih hch.2.2.2.2 k'

private theorem getElem_congr {α : Type} {xs : List α} {i j : Nat}
    (hi : i < xs.length) (hj : j < xs.length) (h : i = j) : xs[i]'hi = xs[j]'hj := by
  subst h
  rfl

private theorem succ_mod_eq (t L : Nat) (hL : 0 < L) :
    (t + 1) % L = if t % L + 1 < L then t % L + 1 else 0 := by
  have hmod : t % L < L := Nat.mod_lt t hL
  by_cases h1 : L = 1
  · subst h1
    simp only [Nat.mod_one, Nat.zero_add, Nat.lt_irrefl, ↓reduceIte]
  · have hgt : 1 < L := Nat.lt_of_le_of_ne hL (Ne.symm h1)
    rw [Nat.add_mod, Nat.mod_eq_of_lt hgt]
    split
    · rename_i hlt
      exact Nat.mod_eq_of_lt hlt
    · rename_i hge
      have heq : t % L + 1 = L :=
        Nat.le_antisymm (Nat.succ_le_of_lt hmod) (Nat.le_of_not_lt hge)
      rw [heq, Nat.mod_self]

private theorem cycle_index_ge {t idx L : Nat} (hL : 0 < L) (hidx : idx < L) :
    let stepK := (t / L + 1) * L + idx
    t ≤ stepK ∧ stepK % L = idx := by
  intro stepK
  constructor
  · have h1 : t < (t / L + 1) * L := by
      have hdiv := Nat.div_add_mod t L
      have hmod := Nat.mod_lt t hL
      rw [Nat.add_mul, Nat.one_mul, Nat.mul_comm (t / L) L]
      omega
    omega
  · dsimp only [stepK]
    rw [Nat.add_comm, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hidx]

/-- Soundness of Phase 3b: every fair non-trivial SCC in `B` yields a valid `FairRun`. -/
theorem fairScc_lasso_sound {n : Nat} {A : Type} {G : FinGraph n A} {B C : Fin n → Bool}
    {rules : List (FairRule n A)} (hfair : FairNonTrivialScc G B rules C) :
    Nonempty (FairRun G B rules) := by
  rcases hfair with ⟨hscc, hrules⟩
  rcases hscc.hasEdge with ⟨e₀, he₀G, he₀Src, he₀Dst⟩
  let u₀ : Fin n := e₀.src
  let allVs : List (Fin n) := (List.finRange n).filter (fun v => C v)
  let allEs : List (Edge n A) := G.edges.filter (fun e => C e.src && C e.dst)
  have hallVs : ∀ v ∈ allVs, C v = true := by
    intro v hv
    simp [allVs, List.mem_filter] at hv
    exact hv
  have hallEs : ∀ e ∈ allEs, e ∈ G.edges ∧ C e.src = true ∧ C e.dst = true := by
    intro e he
    simp [allEs, List.mem_filter, Bool.and_eq_true] at he
    exact ⟨he.1, he.2.1, he.2.2⟩
  rcases tourVertices hscc u₀ he₀Src allVs hallVs with ⟨wV, hwV, hvisitV⟩
  rcases tourEdges hscc u₀ he₀Src allEs hallEs with ⟨wE, hwE, hvisitE⟩
  let w : List (Edge n A) := wV ++ wE
  have hwChain : ValidChain G C u₀ u₀ w := validChain_append hwV hwE
  have he₀All : e₀ ∈ allEs := by
    simp [allEs, List.mem_filter, he₀G, he₀Src, he₀Dst]
  have he₀InW : e₀ ∈ w := by simp [w, hvisitE e₀ he₀All]
  have hwne : w ≠ [] := by
    intro hnil
    rw [hnil] at he₀InW
    nomatch he₀InW
  have hlenPos : 0 < w.length := List.length_pos_iff.mpr hwne
  let stateFn : Nat → Fin n := fun t => chainSrcAt u₀ w (t % w.length)
  let actFn : Nat → Option A := fun t => some (w[t % w.length]'(Nat.mod_lt _ hlenPos)).act
  have hw0src : chainSrcAt u₀ w 0 = u₀ := by
    cases hw_cases : w with
    | nil => exact False.elim (hwne hw_cases)
    | cons e₁ es₁ =>
        have hch₁ : ValidChain G C u₀ u₀ (e₁ :: es₁) := hw_cases ▸ hwChain
        exact hch₁.2.1
  have hnextAt : ∀ (k : Nat) (hk : k < w.length),
      chainSrcAt u₀ w k = (w[k]'hk).src ∧
      chainSrcAt u₀ w (if k + 1 < w.length then k + 1 else 0) = (w[k]'hk).dst := by
    intro k hk
    have hp := chain_step_props w hwne hwChain k hk
    refine ⟨hp.2.2.2.1, ?_⟩
    split
    · rename_i hlt1
      have hnxt := hp.2.2.2.2
      simp only [hlt1, ↓reduceIte] at hnxt
      exact hnxt
    · rename_i hge1
      have hnxt := hp.2.2.2.2
      simp only [hge1, ↓reduceIte] at hnxt
      rw [hw0src]
      exact hnxt
  have takenWitness : ∀ {r : FairRule n A}, takenInScc G C r →
      ∀ t : Nat, ∃ k : Nat, t ≤ k ∧ stateFn k ≠ stateFn (k + 1) ∧
        ∃ a : A, actFn k = some a ∧ r.matchesAct a = true := by
    intro r htaken t
    rcases htaken with ⟨e, heG, heSrc, heDst, hne, hmatch⟩
    have heAll : e ∈ allEs := by simp [allEs, List.mem_filter, heG, heSrc, heDst]
    have heInW : e ∈ w := by simp [w, hvisitE e heAll]
    rcases mem_edge_index w heInW with ⟨idx, hidx, heEq⟩
    rcases cycle_index_ge hlenPos hidx with ⟨hkge, hmodK⟩
    let stepK : Nat := (t / w.length + 1) * w.length + idx
    have hn := hnextAt idx hidx
    have hstK : stateFn stepK = e.src := by
      dsimp only [stateFn]
      rw [hmodK, hn.1, heEq]
    have hstNext : stateFn (stepK + 1) = e.dst := by
      dsimp only [stateFn]
      rw [succ_mod_eq stepK w.length hlenPos, hmodK, hn.2, heEq]
    refine ⟨stepK, hkge, ?_, e.act, ?_, hmatch⟩
    · rw [hstK, hstNext]
      exact hne
    · dsimp only [actFn]
      rw [getElem_congr (Nat.mod_lt stepK hlenPos) hidx hmodK, heEq]
  refine ⟨⟨stateFn, actFn, ?_, ?_, ?_⟩⟩
  · intro t
    exact hscc.subBad _ (chainSrcAt_C w hwChain _)
  · intro t
    have hlt : t % w.length < w.length := Nat.mod_lt t hlenPos
    have hp := chain_step_props w hwne hwChain (t % w.length) hlt
    have hn := hnextAt (t % w.length) hlt
    refine Or.inr ⟨(w[t % w.length]'hlt).act, rfl, ?_⟩
    have hst : stateFn t = (w[t % w.length]'hlt).src := by
      dsimp only [stateFn]
      exact hp.2.2.2.1
    have hdst : stateFn (t + 1) = (w[t % w.length]'hlt).dst := by
      dsimp only [stateFn]
      rw [succ_mod_eq t w.length hlenPos]
      exact hn.2
    rw [hst, hdst]
    exact hp.1
  · intro r hr
    have hsat := hrules r hr
    cases hk : r.kind with
    | wf =>
        simp only [FairRuleHolds, hk]
        simp only [SatisfiesRule, hk] at hsat
        rcases hsat with htaken | ⟨u, huC, huDis⟩
        · exact Or.inr (takenWitness htaken)
        · refine Or.inl fun t => ?_
          have huAll : u ∈ allVs := by simp [allVs, List.mem_filter, huC]
          cases hvisitV u huAll with
          | inl hex =>
              rcases hex with ⟨e, heV, heSrc⟩
              have heInW : e ∈ w := by simp [w, heV]
              rcases mem_edge_index w heInW with ⟨idx, hidx, heEq⟩
              rcases cycle_index_ge hlenPos hidx with ⟨hkge, hmodK⟩
              let stepK : Nat := (t / w.length + 1) * w.length + idx
              have hpK := chain_step_props w hwne hwChain idx hidx
              refine ⟨stepK, hkge, ?_⟩
              have hstK : stateFn stepK = u := by
                dsimp only [stateFn]
                rw [hmodK, hpK.2.2.2.1, heEq, heSrc]
              rw [hstK]
              exact huDis
          | inr hvu =>
              let stepK : Nat := (t / w.length + 1) * w.length
              have hkge : t ≤ stepK := (cycle_index_ge hlenPos hlenPos).1
              have hmodK : stepK % w.length = 0 := Nat.mul_mod_left _ _
              refine ⟨stepK, hkge, ?_⟩
              have hstK : stateFn stepK = u₀ := by
                dsimp only [stateFn]
                rw [hmodK]
                exact hw0src
              rw [hstK, ← hvu]
              exact huDis
    | sf =>
        simp only [FairRuleHolds, hk]
        simp only [SatisfiesRule, hk] at hsat
        rcases hsat with htaken | hallDis
        · exact Or.inr (takenWitness htaken)
        · refine Or.inl ⟨0, fun k _ => hallDis _ (chainSrcAt_C w hwChain _)⟩

private theorem length_filter_erase_lt {α : Type} [DecidableEq α] (xs : List α) {x : α}
    (hx : x ∈ xs) : (xs.filter (fun y => decide (y ≠ x))).length < xs.length := by
  induction xs with
  | nil => nomatch hx
  | cons hd tl ih =>
      rcases List.mem_cons.mp hx with rfl | htl
      · simp only [List.filter_cons, ne_eq, not_true_eq_false, decide_false, Bool.false_eq_true,
          ↓reduceIte, List.length_cons]
        exact Nat.lt_succ_of_le (List.length_filter_le _ _)
      · have hih := ih htl
        by_cases h : hd = x
        · subst h
          simp only [List.filter_cons, ne_eq, not_true_eq_false, decide_false, Bool.false_eq_true,
            ↓reduceIte, List.length_cons]
          exact Nat.lt_trans hih (Nat.lt_succ_self _)
        · simp only [List.filter_cons, ne_eq, h, not_false_eq_true, decide_true, ↓reduceIte,
            List.length_cons]
          exact Nat.succ_lt_succ hih

private theorem list_settling_aux {α : Type} [DecidableEq α] (f : Nat → α) :
    ∀ (m : Nat) (ys : List α) (_hlen : ys.length ≤ m) (T : Nat),
      (∀ k : Nat, T ≤ k → f k ∈ ys) →
      ∃ T' : Nat, T ≤ T' ∧ ∀ k : Nat, T' ≤ k → f k ∈ ys ∧ InfSet f (f k) := by
  intro m
  induction m with
  | zero =>
      intro ys hlen T hmem
      have hnil : ys = [] := List.eq_nil_of_length_eq_zero (Nat.eq_zero_of_le_zero hlen)
      subst hnil
      have hbad := hmem T (Nat.le_refl T)
      nomatch hbad
  | succ m' ih =>
      intro ys hlen T hmem
      by_cases hall : ∀ x ∈ ys, InfSet f x
      · exact ⟨T, Nat.le_refl T, fun k hk => ⟨hmem k hk, hall _ (hmem k hk)⟩⟩
      · have hexNot : ∃ x ∈ ys, ¬ InfSet f x :=
          Classical.byContradiction fun h => hall fun x hx =>
            Classical.byContradiction fun hn => h ⟨x, hx, hn⟩
        rcases hexNot with ⟨x, hxMem, hxNotInf⟩
        have hxBound : ∃ Tx : Nat, ∀ k : Nat, Tx ≤ k → f k ≠ x :=
          Classical.byContradiction fun h => hxNotInf fun t =>
            Classical.byContradiction fun hn => h ⟨t, fun k hk heq => hn ⟨k, hk, heq⟩⟩
        rcases hxBound with ⟨Tx, hTx⟩
        let ys' := ys.filter (fun y => decide (y ≠ x))
        have hlt : ys'.length < ys.length := length_filter_erase_lt ys hxMem
        have hlen' : ys'.length ≤ m' := Nat.le_of_lt_succ (Nat.lt_of_lt_of_le hlt hlen)
        let T1 := max T Tx
        have hmem' : ∀ k : Nat, T1 ≤ k → f k ∈ ys' := by
          intro k hk
          have hkT : T ≤ k := Nat.le_trans (Nat.le_max_left T Tx) hk
          have hkTx : Tx ≤ k := Nat.le_trans (Nat.le_max_right T Tx) hk
          simp [ys', List.mem_filter, hmem k hkT, hTx k hkTx]
        rcases ih ys' hlen' T1 hmem' with ⟨T', hT1T', hres⟩
        refine ⟨T', Nat.le_trans (Nat.le_max_left T Tx) hT1T', fun k hk => ?_⟩
        rcases hres k hk with ⟨hiny', hinf⟩
        simp only [ys', List.mem_filter] at hiny'
        exact ⟨hiny'.1, hinf⟩

/-- Finite pigeonhole & settling theorem over `Fin n` (pure Lean 4 core). -/
theorem pigeonhole_inf_set_and_settling {n : Nat} (f : Nat → Fin n) :
    (∃ s : Fin n, InfSet f s) ∧ (∃ T : Nat, ∀ k : Nat, T ≤ k → InfSet f (f k)) := by
  let ys := List.finRange n
  have hmem : ∀ k : Nat, 0 ≤ k → f k ∈ ys := fun k _ => List.mem_finRange (f k)
  rcases list_settling_aux f ys.length ys (Nat.le_refl _) 0 hmem with ⟨T, _, hsettled⟩
  exact ⟨⟨f T, (hsettled T (Nat.le_refl T)).2⟩, ⟨T, fun k hk => (hsettled k hk).2⟩⟩

private theorem pathIn_of_trace_segment {n : Nat} {A : Type} {G : FinGraph n A} {B : Fin n → Bool}
    {rules : List (FairRule n A)} (r : FairRun G B rules) (C : Fin n → Bool) (T : Nat)
    (hsettled : ∀ t : Nat, T ≤ t → C (r.state t) = true) :
    ∀ (d k₁ : Nat), T ≤ k₁ → r.state k₁ ≠ r.state (k₁ + d) →
      Nonempty (PathIn G C (r.state k₁) (r.state (k₁ + d))) := by
  intro d
  induction d with
  | zero =>
      intro k₁ _ hne
      exact False.elim (hne rfl)
  | succ d' ih =>
      intro k₁ hk₁ hne
      have hk1C : C (r.state k₁) = true := hsettled k₁ hk₁
      have hk1NextC : C (r.state (k₁ + 1)) = true := hsettled (k₁ + 1) (Nat.le_succ_of_le hk₁)
      by_cases hstEq : r.state k₁ = r.state (k₁ + 1)
      · have hne' : r.state (k₁ + 1) ≠ r.state ((k₁ + 1) + d') := by
          rw [← hstEq]
          simpa [Nat.add_assoc, Nat.add_comm 1 d'] using hne
        rcases ih (k₁ + 1) (Nat.le_succ_of_le hk₁) hne' with ⟨p⟩
        refine ⟨?_⟩
        rw [hstEq]
        simpa [Nat.add_assoc, Nat.add_comm 1 d'] using p
      · have hstep : ∃ a : A, r.stepAct k₁ = some a ∧
            Edge.mk (r.state k₁) a (r.state (k₁ + 1)) ∈ G.edges := by
          cases r.validStep k₁ with
          | inl hstut => exact False.elim (hstEq hstut.2.symm)
          | inr hedge => exact hedge
        rcases hstep with ⟨a, _, hedge⟩
        by_cases hrestEq : r.state (k₁ + 1) = r.state (k₁ + 1 + d')
        · refine ⟨?_⟩
          have hp := PathIn.single (C := C) hedge hk1C hk1NextC
          have hfin : r.state (k₁ + 1) = r.state (k₁ + (d' + 1)) := by
            simpa [Nat.add_assoc, Nat.add_comm 1 d'] using hrestEq
          rw [← hfin]
          exact hp
        · rcases ih (k₁ + 1) (Nat.le_succ_of_le hk₁) (by simpa [Nat.add_assoc] using hrestEq) with ⟨p⟩
          refine ⟨?_⟩
          have hp := PathIn.cons (C := C) hedge hk1C hk1NextC p
          simpa [Nat.add_assoc, Nat.add_comm 1 d'] using hp

private theorem validStep_edge_of_act {n : Nat} {A : Type} {G : FinGraph n A} {B : Fin n → Bool}
    {rules : List (FairRule n A)} (r : FairRun G B rules) {k : Nat}
    (hne : r.state k ≠ r.state (k + 1)) {a : A} (hactEq : r.stepAct k = some a) :
    Edge.mk (r.state k) a (r.state (k + 1)) ∈ G.edges := by
  cases r.validStep k with
  | inl hstut => exact False.elim (hne hstut.2.symm)
  | inr hex =>
      rcases hex with ⟨a', ha', he'⟩
      have haEq : a' = a := Option.some.inj (ha'.symm.trans hactEq)
      subst haEq
      exact he'

/-- Completeness of Phases 3a + 3b: every `FairRun` yields a Stutter Witness or a Fair Non-Trivial SCC. -/
theorem fair_run_completeness {n : Nat} {A : Type} {G : FinGraph n A} {B : Fin n → Bool}
    {rules : List (FairRule n A)} (r : FairRun G B rules) :
    HasStutterWitness B rules ∨ ∃ C : Fin n → Bool, FairNonTrivialScc G B rules C := by
  classical
  rcases pigeonhole_inf_set_and_settling r.state with ⟨_, ⟨T, hsettled⟩⟩
  by_cases hmove : ∀ t : Nat, T ≤ t → r.state t = r.state T
  · refine Or.inl ⟨r.state T, r.inBad T, fun rule hr => ?_⟩
    have hfair := r.fair rule hr
    cases hk : rule.kind with
    | wf =>
        simp only [FairRuleHolds, hk] at hfair
        rcases hfair with hdis | hact
        · rcases hdis T with ⟨k, hkT, hkd⟩
          rwa [hmove k hkT] at hkd
        · rcases hact T with ⟨k, hkT, hne, _⟩
          exfalso
          exact hne (by rw [hmove k hkT, hmove (k + 1) (Nat.le_succ_of_le hkT)])
    | sf =>
        simp only [FairRuleHolds, hk] at hfair
        rcases hfair with ⟨N, hdis⟩ | hact
        · have hdisK := hdis (max T N) (Nat.le_max_right T N)
          rwa [hmove (max T N) (Nat.le_max_left T N)] at hdisK
        · rcases hact T with ⟨k, hkT, hne, _⟩
          exfalso
          exact hne (by rw [hmove k hkT, hmove (k + 1) (Nat.le_succ_of_le hkT)])
  · have hdiff : ∃ k : Nat, T ≤ k ∧ r.state k ≠ r.state (k + 1) := by
      apply Classical.byContradiction
      intro hno
      apply hmove
      intro t ht
      have hdiff0 : ∀ d : Nat, r.state (T + d) = r.state T := by
        intro d
        induction d with
        | zero => rfl
        | succ d' ih =>
            have hstepEq : r.state (T + d') = r.state (T + d' + 1) :=
              Classical.byContradiction fun hne => hno ⟨T + d', Nat.le_add_right T d', hne⟩
            rw [← Nat.add_assoc, ← hstepEq, ih]
      have : t = T + (t - T) := (Nat.add_sub_of_le ht).symm
      rw [this]
      exact hdiff0 (t - T)
    rcases hdiff with ⟨kMove, hkMoveT, hkMoveNe⟩
    let C : Fin n → Bool := fun u => decide (InfSet r.state u)
    have hCsettled : ∀ t : Nat, T ≤ t → C (r.state t) = true := by
      intro t ht
      simp [C, hsettled t ht]
    have hstepMove : ∃ a : A, r.stepAct kMove = some a ∧
        Edge.mk (r.state kMove) a (r.state (kMove + 1)) ∈ G.edges := by
      cases r.validStep kMove with
      | inl hstut => exact False.elim (hkMoveNe hstut.2.symm)
      | inr hedge => exact hedge
    rcases hstepMove with ⟨aMove, _, heMove⟩
    refine Or.inr ⟨C, ⟨⟨r.state T, hCsettled T (Nat.le_refl T)⟩, ?_, ?_, ?_⟩, ?_⟩
    · intro u huC
      have huInf : InfSet r.state u := by simpa [C] using huC
      rcases huInf T with ⟨k, _, rfl⟩
      exact r.inBad k
    · intro u v huC hvC
      by_cases huv : u = v
      · exact Or.inl huv
      · refine Or.inr ?_
        have huInf : InfSet r.state u := by simpa [C] using huC
        have hvInf : InfSet r.state v := by simpa [C] using hvC
        rcases huInf T with ⟨k₁, hk₁T, hk₁Eq⟩
        rcases hvInf k₁ with ⟨k₂, hk₂ge, hk₂Eq⟩
        have hdEq : k₁ + (k₂ - k₁) = k₂ := Nat.add_sub_of_le hk₂ge
        have hneSeg : r.state k₁ ≠ r.state (k₁ + (k₂ - k₁)) := by
          rw [hk₁Eq, hdEq, hk₂Eq]
          exact huv
        rcases pathIn_of_trace_segment r C T hCsettled (k₂ - k₁) k₁ hk₁T hneSeg with ⟨p⟩
        refine ⟨?_⟩
        rw [hk₁Eq, hdEq, hk₂Eq] at p
        exact p
    · exact ⟨Edge.mk (r.state kMove) aMove (r.state (kMove + 1)), heMove,
        hCsettled kMove hkMoveT, hCsettled (kMove + 1) (Nat.le_succ_of_le hkMoveT)⟩
    · intro rule hr
      have hfair := r.fair rule hr
      cases hk : rule.kind with
      | wf =>
          simp only [FairRuleHolds, hk] at hfair
          simp only [SatisfiesRule, hk]
          rcases hfair with hdis | hact
          · rcases hdis T with ⟨k, hkT, hkDis⟩
            exact Or.inr ⟨r.state k, hCsettled k hkT, hkDis⟩
          · rcases hact T with ⟨k, hkT, hne, a, hactEq, hmatch⟩
            exact Or.inl ⟨Edge.mk (r.state k) a (r.state (k + 1)),
              validStep_edge_of_act r hne hactEq,
              hCsettled k hkT, hCsettled (k + 1) (Nat.le_succ_of_le hkT), hne, hmatch⟩
      | sf =>
          simp only [FairRuleHolds, hk] at hfair
          simp only [SatisfiesRule, hk]
          rcases hfair with ⟨N, hdis⟩ | hact
          · refine Or.inr fun u huC => ?_
            have huInf : InfSet r.state u := by simpa [C] using huC
            rcases huInf N with ⟨k, hkN, rfl⟩
            exact hdis k hkN
          · rcases hact T with ⟨k, hkT, hne, a, hactEq, hmatch⟩
            exact Or.inl ⟨Edge.mk (r.state k) a (r.state (k + 1)),
              validStep_edge_of_act r hne hactEq,
              hCsettled k hkT, hCsettled (k + 1) (Nat.le_succ_of_le hkT), hne, hmatch⟩

/-- Exactness equivalence matching `model_checker.dart` Phases 3a + 3b. -/
theorem fair_run_iff_stutter_or_fairScc {n : Nat} {A : Type} (G : FinGraph n A)
    (B : Fin n → Bool) (rules : List (FairRule n A)) :
    Nonempty (FairRun G B rules) ↔
      HasStutterWitness B rules ∨ ∃ C : Fin n → Bool, FairNonTrivialScc G B rules C := by
  constructor
  · rintro ⟨r⟩
    exact fair_run_completeness r
  · rintro (hw | ⟨C, hc⟩)
    · exact stutter_witness_sound hw
    · exact fairScc_lasso_sound hc

/-- Soundness of Emerson-Lei `WF` elimination:
    if no internal state-changing `r`-edge occurs in `C` and `r` is enabled on ALL of `C`,
    then NO sub-SCC `C' ⊆ C` can satisfy `FairNonTrivialScc`. -/
theorem wf_prune_sound {n : Nat} {A : Type} {G : FinGraph n A} {B C : Fin n → Bool}
    {rules : List (FairRule n A)} {r : FairRule n A}
    (hr : r ∈ rules) (hwf : r.kind = .wf)
    (hnotTaken : ¬ takenInScc G C r) (henabled : ∀ u : Fin n, C u = true → r.enabled u = true)
    (C' : Fin n → Bool) (hsub : ∀ u : Fin n, C' u = true → C u = true) :
    ¬ FairNonTrivialScc G B rules C' := by
  rintro ⟨_, hrules⟩
  have hsat := hrules r hr
  simp only [SatisfiesRule, hwf] at hsat
  rcases hsat with htaken' | ⟨u, huC', huDis⟩
  · rcases htaken' with ⟨e, heG, hsrc, hdst, hne, hmatch⟩
    exact hnotTaken ⟨e, heG, hsub _ hsrc, hsub _ hdst, hne, hmatch⟩
  · have htru := henabled u (hsub _ huC')
    rw [htru] at huDis
    cases huDis

private theorem filter_length_le_of_sub {α : Type} (xs : List α) (S₁ S₂ : α → Bool)
    (hsub : ∀ x : α, S₁ x = true → S₂ x = true) :
    (xs.filter S₁).length ≤ (xs.filter S₂).length := by
  induction xs with
  | nil => simp
  | cons y ys ih =>
      simp only [List.filter_cons]
      by_cases hy1 : S₁ y = true
      · simp only [hy1, hsub y hy1, ↓reduceIte, List.length_cons]
        exact Nat.succ_le_succ ih
      · have hy1f : S₁ y = false := Bool.eq_false_iff.mpr hy1
        by_cases hy2 : S₂ y = true
        · simp [hy1f, hy2]
          exact Nat.le_succ_of_le ih
        · have hy2f : S₂ y = false := Bool.eq_false_iff.mpr hy2
          simp [hy1f, hy2f]
          exact ih

private theorem filter_length_lt_of_sub {α : Type} (xs : List α) (S₁ S₂ : α → Bool)
    (hsub : ∀ x : α, S₁ x = true → S₂ x = true) {x₀ : α}
    (hx₀ : x₀ ∈ xs) (hx₂ : S₂ x₀ = true) (hx₁ : S₁ x₀ = false) :
    (xs.filter S₁).length < (xs.filter S₂).length := by
  induction xs with
  | nil => nomatch hx₀
  | cons hd tl ih =>
      rcases List.mem_cons.mp hx₀ with rfl | htl
      · simp only [List.filter_cons, hx₁, hx₂, Bool.false_eq_true, ↓reduceIte, List.length_cons]
        exact Nat.lt_succ_of_le (filter_length_le_of_sub tl S₁ S₂ hsub)
      · have hih := ih htl
        simp only [List.filter_cons]
        by_cases h1 : S₁ hd = true
        · simp [h1, hsub hd h1, hih]
        · have h1f : S₁ hd = false := Bool.eq_false_iff.mpr h1
          by_cases h2 : S₂ hd = true
          · simp [h1f, h2]
            exact Nat.lt_trans hih (Nat.lt_succ_self _)
          · have h2f : S₂ hd = false := Bool.eq_false_iff.mpr h2
            simp [h1f, h2f, hih]

/-- Soundness and termination measure decrease for Emerson-Lei `SF` pruning:
    every fair sub-SCC `C' ⊆ C` must avoid all `r`-enabled nodes in `C`,
    and removing them strictly shrinks `cardSubset C` (hence ≤ `n` iterations). -/
theorem sf_prune_sound_and_decreases {n : Nat} {A : Type} {G : FinGraph n A} {B C : Fin n → Bool}
    {rules : List (FairRule n A)} {r : FairRule n A}
    (hr : r ∈ rules) (hsf : r.kind = .sf)
    (hnotTaken : ¬ takenInScc G C r) (henEx : ∃ u₀ : Fin n, C u₀ = true ∧ r.enabled u₀ = true) :
    let C_red : Fin n → Bool := fun u => C u && !r.enabled u
    (∀ C' : Fin n → Bool, (∀ u : Fin n, C' u = true → C u = true) →
      FairNonTrivialScc G B rules C' → ∀ u : Fin n, C' u = true → C_red u = true) ∧
    cardSubset C_red < cardSubset C := by
  intro C_red
  refine ⟨?_, ?_⟩
  · intro C' hsub ⟨_, hrules⟩ u huC'
    have hsat := hrules r hr
    simp only [SatisfiesRule, hsf] at hsat
    rcases hsat with htaken' | hallDis
    · rcases htaken' with ⟨e, heG, hsrc, hdst, hne, hmatch⟩
      exact False.elim (hnotTaken ⟨e, heG, hsub _ hsrc, hsub _ hdst, hne, hmatch⟩)
    · have hdis := hallDis u huC'
      simp [C_red, hsub u huC', hdis]
  · rcases henEx with ⟨u₀, hu₀C, hu₀En⟩
    have hsubRed : ∀ u : Fin n, C_red u = true → C u = true := by
      intro u hu
      simp [C_red, Bool.and_eq_true] at hu
      exact hu.1
    have hfalse : C_red u₀ = false := by simp [C_red, hu₀C, hu₀En]
    exact filter_length_lt_of_sub (List.finRange n) C_red C hsubRed
      (List.mem_finRange u₀) hu₀C hfalse

/-- Concrete 2-state separation proving `WF` vs `SF` cannot be conflated:
    cycle `0 → 1 → 0` over action `false` (governed by `WF(false)` so it cannot stutter at `1`),
    and action `true` enabled ONLY at `0`:
    `[WF(false), WF(true)]` admits a fair run, whereas `[WF(false), SF(true)]` admits NONE. -/
theorem wf_vs_sf_strict_separation :
    let s0 : Fin 2 := ⟨0, by omega⟩
    let s1 : Fin 2 := ⟨1, by omega⟩
    let G : FinGraph 2 Bool := ⟨[⟨s0, false, s1⟩, ⟨s1, false, s0⟩]⟩
    let B : Fin 2 → Bool := fun _ => true
    let stepWf : FairRule 2 Bool :=
      { kind := .wf, enabled := fun _ => true, matchesAct := fun a => !a }
    let mkTarget : FairKind → FairRule 2 Bool := fun k =>
      { kind := k, enabled := fun s => s == s0, matchesAct := fun a => a }
    Nonempty (FairRun G B [stepWf, mkTarget .wf]) ∧
    ¬ Nonempty (FairRun G B [stepWf, mkTarget .sf]) := by
  intro s0 s1 G B stepWf mkTarget
  constructor
  · let st : Nat → Fin 2 := fun t => if t % 2 = 0 then s0 else s1
    let ac : Nat → Option Bool := fun _ => some false
    refine ⟨⟨st, ac, fun _ => rfl, ?_, ?_⟩⟩
    · intro t
      refine Or.inr ⟨false, rfl, ?_⟩
      by_cases hpar : t % 2 = 0
      · have hpar1 : (t + 1) % 2 = 1 := by omega
        simp [st, hpar, hpar1, G]
      · have hpar0 : (t + 1) % 2 = 0 := by omega
        simp [st, hpar, hpar0, G]
    · intro r hr
      rcases List.mem_cons.mp hr with rfl | hr2
      · refine Or.inr fun t => ?_
        refine ⟨t, Nat.le_refl t, ?_, false, rfl, rfl⟩
        by_cases hpar : t % 2 = 0
        · have hpar1 : (t + 1) % 2 = 1 := by omega
          simp [st, hpar, hpar1, s0, s1]
        · have hpar0 : (t + 1) % 2 = 0 := by omega
          simp [st, hpar, hpar0, s0, s1]
      · simp at hr2
        subst hr2
        refine Or.inl fun t => ⟨2 * t + 1, by omega, ?_⟩
        have hodd : (2 * t + 1) % 2 ≠ 0 := by omega
        simp only [st, hodd, ↓reduceIte, mkTarget]
        decide
  · rintro ⟨run⟩
    have hwfStep := run.fair stepWf (by simp)
    have hsfTgt := run.fair (mkTarget .sf) (by simp)
    simp only [FairRuleHolds] at hwfStep hsfTgt
    rcases hwfStep with hdisStep | hactStep
    · rcases hdisStep 0 with ⟨k, _, hkDis⟩
      simp [stepWf] at hkDis
    · rcases hsfTgt with ⟨N, hdisTgt⟩ | hactTgt
      · rcases hactStep N with ⟨k, hkN, hne, a, hactEq, hmatch⟩
        rcases run.validStep k with ⟨_, hstut⟩ | ⟨a', ha', hedge⟩
        · exact hne hstut.symm
        · have haEq : a' = a := Option.some.inj (ha'.symm.trans hactEq)
          subst haEq
          have hfalse : a' = false := by
            cases a' <;> simp [stepWf] at hmatch ⊢
          subst hfalse
          simp [G] at hedge
          rcases hedge with ⟨hsL, _⟩ | ⟨_, hsR⟩
          · have h0 := hdisTgt k hkN
            simp [mkTarget, hsL] at h0
          · have h0 := hdisTgt (k + 1) (Nat.le_succ_of_le hkN)
            simp [mkTarget, hsR] at h0
      · rcases hactTgt 0 with ⟨k, _, hne, a, hactEq, hmatch⟩
        rcases run.validStep k with ⟨_, hstut⟩ | ⟨a', ha', hedge⟩
        · exact hne hstut.symm
        · have haEq : a' = a := Option.some.inj (ha'.symm.trans hactEq)
          subst haEq
          have htru : a' = true := by
            cases a' <;> simp [mkTarget] at hmatch ⊢
          subst htru
          simp [G] at hedge

end Verification.Temporal.FairScc
