/-!
# Arbitrary Selective DAG Static-Rank Glitch-Freedom & Equality-Quotient Soundness

Formalizes `fp_signal`'s two-phase topological flush (`specs/signal/core/spec.md`)
for arbitrary finite Selective DAGs (`source`, `map`, `combine`, `ifNode`):
1. `flush_rank_exactness`: running Phase 1a (`rank = 0`) followed by Phase 2
   (`rank = 1..R`) computes exact denotational semantics `denote` at every
   reachable node regardless of diamond sharing or simultaneous condition+branch flips.
2. `at_most_one_eval_per_wave`: each node `i` with `rank i ≤ R` is evaluated
   exactly once (and `0` times if `rank i > R`) per flush wave.
3. `selective_inactive_branch_irrelevant`: changing inactive selective branch
   sources does not alter `denote` — justifying active-branch-only listener attachment.
4. `equality_quotient_sound`: under an equivalence relation `R` and `R`-extensional
   node transforms, skipping cache writes when `R old new` preserves `R`-equivalence
   to `denote` across arbitrary DAG depth.
-/

namespace Verification.Signal

/-- Node kind in a finite Selective Signal DAG over value domain `Val`. -/
inductive NodeKind (Val : Type) where
  | source
  | map (src : Nat) (f : Val → Val)
  | combine (s1 s2 : Nat) (f : Val → Val → Val)
  | ifNode (cond onTrue onFalse : Nat) (toBool : Val → Bool)

/-- Finite signal DAG indexed by `Nat` node IDs. -/
structure SignalDag (Val : Type) where
  node : Nat → NodeKind Val

/-- Static over-approximated rank assignment (`rank = 1 + max(allStaticInputs.rank)`). -/
def ValidRanks {Val : Type} (dag : SignalDag Val) (rank : Nat → Nat) : Prop :=
  ∀ i, match dag.node i with
    | .source => rank i = 0
    | .map src _ => rank src < rank i
    | .combine s1 s2 _ => rank s1 < rank i ∧ rank s2 < rank i
    | .ifNode c t f _ => rank c < rank i ∧ rank t < rank i ∧ rank f < rank i

/-- Fuel-indexed denotational evaluation under source valuation `env`. -/
def denoteFuel {Val : Type} [Inhabited Val] (dag : SignalDag Val) (env : Nat → Val) :
    Nat → Nat → Val
  | 0, _ => default
  | fuel + 1, i =>
      match dag.node i with
      | .source => env i
      | .map src fn => fn (denoteFuel dag env fuel src)
      | .combine s1 s2 fn => fn (denoteFuel dag env fuel s1) (denoteFuel dag env fuel s2)
      | .ifNode c t f toBool =>
          if toBool (denoteFuel dag env fuel c) then
            denoteFuel dag env fuel t
          else
            denoteFuel dag env fuel f

private theorem denoteFuel_succ {Val : Type} [Inhabited Val] (dag : SignalDag Val)
    (env : Nat → Val) (fuel i : Nat) :
    denoteFuel dag env (fuel + 1) i =
      match dag.node i with
      | .source => env i
      | .map src fn => fn (denoteFuel dag env fuel src)
      | .combine s1 s2 fn => fn (denoteFuel dag env fuel s1) (denoteFuel dag env fuel s2)
      | .ifNode c t f toBool =>
          if toBool (denoteFuel dag env fuel c) then
            denoteFuel dag env fuel t
          else
            denoteFuel dag env fuel f := rfl

theorem denoteFuel_step {Val : Type} [Inhabited Val] (dag : SignalDag Val)
    (rank : Nat → Nat) (hrank : ValidRanks dag rank) (env : Nat → Val) :
    ∀ M i, rank i < M →
      denoteFuel dag env (M + 1) i = denoteFuel dag env M i := by
  intro M
  induction M with
  | zero =>
      intro i hlt
      exact False.elim (Nat.not_lt_zero _ hlt)
  | succ k ih =>
      intro i hlt
      have hnd := hrank i
      cases hnode : dag.node i with
      | source =>
          rw [denoteFuel_succ, denoteFuel_succ, hnode]
      | map src fn =>
          simp only [hnode] at hnd
          have hsrc : rank src < k := Nat.lt_of_lt_of_le hnd (Nat.lt_succ_iff.mp hlt)
          rw [denoteFuel_succ, denoteFuel_succ, hnode]
          exact congrArg fn (ih src hsrc)
      | combine s1 s2 fn =>
          simp only [hnode] at hnd
          have hs1 : rank s1 < k := Nat.lt_of_lt_of_le hnd.1 (Nat.lt_succ_iff.mp hlt)
          have hs2 : rank s2 < k := Nat.lt_of_lt_of_le hnd.2 (Nat.lt_succ_iff.mp hlt)
          rw [denoteFuel_succ, denoteFuel_succ, hnode]
          dsimp only
          rw [ih s1 hs1, ih s2 hs2]
      | ifNode c t f toBool =>
          simp only [hnode] at hnd
          have hc : rank c < k := Nat.lt_of_lt_of_le hnd.1 (Nat.lt_succ_iff.mp hlt)
          have ht : rank t < k := Nat.lt_of_lt_of_le hnd.2.1 (Nat.lt_succ_iff.mp hlt)
          have hf : rank f < k := Nat.lt_of_lt_of_le hnd.2.2 (Nat.lt_succ_iff.mp hlt)
          rw [denoteFuel_succ, denoteFuel_succ, hnode]
          dsimp only
          rw [ih c hc, ih t ht, ih f hf]

theorem denoteFuel_add {Val : Type} [Inhabited Val] (dag : SignalDag Val)
    (rank : Nat → Nat) (hrank : ValidRanks dag rank) (env : Nat → Val)
    (M d i : Nat) (hlt : rank i < M) :
    denoteFuel dag env (M + d) i = denoteFuel dag env M i := by
  induction d with
  | zero => rfl
  | succ d' ih =>
      rw [← Nat.add_assoc]
      rw [denoteFuel_step dag rank hrank env (M + d') i (Nat.lt_of_lt_of_le hlt (Nat.le_add_right M d'))]
      exact ih

theorem denoteFuel_stable {Val : Type} [Inhabited Val] (dag : SignalDag Val)
    (rank : Nat → Nat) (hrank : ValidRanks dag rank) (env : Nat → Val) :
    ∀ fuel i, rank i < fuel →
      denoteFuel dag env fuel i = denoteFuel dag env (rank i + 1) i := by
  intro fuel i hlt
  have hle : rank i + 1 ≤ fuel := Nat.succ_le_of_lt hlt
  rcases Nat.exists_eq_add_of_le hle with ⟨d, rfl⟩
  exact denoteFuel_add dag rank hrank env (rank i + 1) d i (Nat.lt_succ_self (rank i))

/-- Canonical rank-indexed denotational value of node `i`. -/
def denote {Val : Type} [Inhabited Val] (dag : SignalDag Val) (rank : Nat → Nat)
    (env : Nat → Val) (i : Nat) : Val :=
  denoteFuel dag env (rank i + 1) i

theorem denote_source {Val : Type} [Inhabited Val] {dag : SignalDag Val}
    {rank : Nat → Nat} (env : Nat → Val) {i : Nat} (h : dag.node i = .source) :
    denote dag rank env i = env i := by
  simp [denote, denoteFuel, h]

theorem denote_map {Val : Type} [Inhabited Val] {dag : SignalDag Val}
    {rank : Nat → Nat} (hrank : ValidRanks dag rank) (env : Nat → Val)
    {i src : Nat} {fn : Val → Val} (h : dag.node i = .map src fn) :
    denote dag rank env i = fn (denote dag rank env src) := by
  have hlt : rank src < rank i := by
    have := hrank i
    simpa [h] using this
  dsimp only [denote]
  rw [denoteFuel, h]
  dsimp only
  rw [denoteFuel_stable dag rank hrank env (rank i) src hlt]

theorem denote_combine {Val : Type} [Inhabited Val] {dag : SignalDag Val}
    {rank : Nat → Nat} (hrank : ValidRanks dag rank) (env : Nat → Val)
    {i s1 s2 : Nat} {fn : Val → Val → Val} (h : dag.node i = .combine s1 s2 fn) :
    denote dag rank env i = fn (denote dag rank env s1) (denote dag rank env s2) := by
  have hlt : rank s1 < rank i ∧ rank s2 < rank i := by
    have := hrank i
    simpa [h] using this
  dsimp only [denote]
  rw [denoteFuel, h]
  dsimp only
  rw [denoteFuel_stable dag rank hrank env (rank i) s1 hlt.1,
      denoteFuel_stable dag rank hrank env (rank i) s2 hlt.2]

theorem denote_ifNode {Val : Type} [Inhabited Val] {dag : SignalDag Val}
    {rank : Nat → Nat} (hrank : ValidRanks dag rank) (env : Nat → Val)
    {i c t f : Nat} {toBool : Val → Bool} (h : dag.node i = .ifNode c t f toBool) :
    denote dag rank env i =
      if toBool (denote dag rank env c) then denote dag rank env t
      else denote dag rank env f := by
  have hlt : rank c < rank i ∧ rank t < rank i ∧ rank f < rank i := by
    have := hrank i
    simpa [h] using this
  dsimp only [denote]
  rw [denoteFuel, h]
  dsimp only
  rw [denoteFuel_stable dag rank hrank env (rank i) c hlt.1,
      denoteFuel_stable dag rank hrank env (rank i) t hlt.2.1,
      denoteFuel_stable dag rank hrank env (rank i) f hlt.2.2]
  rfl

/-- Single-node evaluation against settled lower-rank `cache` values. -/
def evalFromCache {Val : Type} (dag : SignalDag Val) (env : Nat → Val)
    (cache : Nat → Val) (i : Nat) : Val :=
  match dag.node i with
  | .source => env i
  | .map src fn => fn (cache src)
  | .combine s1 s2 fn => fn (cache s1) (cache s2)
  | .ifNode c t f toBool =>
      if toBool (cache c) then cache t else cache f

/-- Evaluate all nodes at exact rank `r` simultaneously from `cache`. -/
def flushRank {Val : Type} (dag : SignalDag Val) (rank : Nat → Nat)
    (env : Nat → Val) (cache : Nat → Val) (r : Nat) : Nat → Val :=
  fun i => if rank i = r then evalFromCache dag env cache i else cache i

/-- Two-phase rank-ordered flush up to rank `R` (Phase 1a at `r = 0`, Phase 2 at `1..R`). -/
def flushUpTo {Val : Type} (dag : SignalDag Val) (rank : Nat → Nat)
    (env : Nat → Val) (cache₀ : Nat → Val) : Nat → (Nat → Val)
  | 0 => flushRank dag rank env cache₀ 0
  | R + 1 => flushRank dag rank env (flushUpTo dag rank env cache₀ R) (R + 1)

/-- Main Glitch-Freedom & Exactness Theorem:
    After flushing ranks `0..R`, every node with `rank i ≤ R` holds exact `denote`
    with zero transient intermediate states across arbitrary DAGs and selective switches. -/
theorem flush_rank_exactness {Val : Type} [Inhabited Val] (dag : SignalDag Val)
    (rank : Nat → Nat) (hrank : ValidRanks dag rank) (env : Nat → Val)
    (cache₀ : Nat → Val) (R : Nat) :
    ∀ i, rank i ≤ R → flushUpTo dag rank env cache₀ R i = denote dag rank env i := by
  induction R with
  | zero =>
      intro i hi
      have hr0 : rank i = 0 := Nat.eq_zero_of_le_zero hi
      simp only [flushUpTo, flushRank, hr0, ↓reduceIte, evalFromCache]
      have hnd := hrank i
      cases hnode : dag.node i with
      | source => exact (denote_source env hnode).symm
      | map src _ =>
          simp [hnode, hr0] at hnd
      | combine s1 s2 _ =>
          simp [hnode, hr0] at hnd
      | ifNode c t f _ =>
          simp [hnode, hr0] at hnd
  | succ k ih =>
      intro i hi
      cases Nat.eq_or_lt_of_le hi with
      | inr hlt =>
          have hle : rank i ≤ k := Nat.le_of_lt_succ hlt
          have hne : rank i ≠ k + 1 := Nat.ne_of_lt hlt
          simp [flushUpTo, flushRank, hne, ih i hle]
      | inl heq =>
          simp only [flushUpTo, flushRank, heq, ↓reduceIte]
          have hnd := hrank i
          cases hnode : dag.node i with
          | source =>
              simp only [evalFromCache, hnode]
              exact (denote_source env hnode).symm
          | map src fn =>
              simp only [evalFromCache, hnode]
              simp only [hnode, heq] at hnd
              have hsrc : rank src ≤ k := Nat.le_of_lt_succ hnd
              rw [ih src hsrc]
              exact (denote_map hrank env hnode).symm
          | combine s1 s2 fn =>
              simp only [evalFromCache, hnode]
              simp only [hnode, heq] at hnd
              have hs1 : rank s1 ≤ k := Nat.le_of_lt_succ hnd.1
              have hs2 : rank s2 ≤ k := Nat.le_of_lt_succ hnd.2
              rw [ih s1 hs1, ih s2 hs2]
              exact (denote_combine hrank env hnode).symm
          | ifNode c t f toBool =>
              simp only [evalFromCache, hnode]
              simp only [hnode, heq] at hnd
              have hc : rank c ≤ k := Nat.le_of_lt_succ hnd.1
              have ht : rank t ≤ k := Nat.le_of_lt_succ hnd.2.1
              have hf : rank f ≤ k := Nat.le_of_lt_succ hnd.2.2
              rw [ih c hc, ih t ht, ih f hf]
              exact (denote_ifNode hrank env hnode).symm

/-- Number of times node `i` is evaluated across flush passes `0..R`. -/
def evalCountUpTo (rank : Nat → Nat) (i : Nat) : Nat → Nat
  | 0 => if rank i = 0 then 1 else 0
  | R + 1 => evalCountUpTo rank i R + (if rank i = R + 1 then 1 else 0)

/-- Every node is evaluated at most once per wave (exactly 1 if `rank i ≤ R`, `0` otherwise). -/
theorem at_most_one_eval_per_wave (rank : Nat → Nat) (i R : Nat) :
    evalCountUpTo rank i R = if rank i ≤ R then 1 else 0 := by
  induction R with
  | zero =>
      simp only [evalCountUpTo]
      by_cases h : rank i = 0
      · simp [h]
      · have hgt : ¬ rank i ≤ 0 := fun hle => h (Nat.eq_zero_of_le_zero hle)
        simp [h, hgt]
  | succ k ih =>
      simp only [evalCountUpTo, ih]
      by_cases hle : rank i ≤ k
      · have hne : rank i ≠ k + 1 := Nat.ne_of_lt (Nat.lt_succ_of_le hle)
        have hle' : rank i ≤ k + 1 := Nat.le_succ_of_le hle
        simp [hle, hne, hle']
      · have hge : k + 1 ≤ rank i := Nat.lt_of_not_ge hle
        cases Nat.eq_or_lt_of_le hge with
        | inl heq =>
            have heq' : rank i = k + 1 := heq.symm
            have hle' : rank i ≤ k + 1 := Nat.le_of_eq heq'
            simp [heq']
        | inr hgt =>
            have hne : rank i ≠ k + 1 := Nat.ne_of_gt hgt
            have hnot' : ¬ rank i ≤ k + 1 := Nat.not_le_of_gt hgt
            simp [hle, hne, hnot']

/-- Active source reachability following ONLY the chosen branch at each `ifNode`. -/
inductive UsesActive {Val : Type} [Inhabited Val] (dag : SignalDag Val)
    (rank : Nat → Nat) (env : Nat → Val) : Nat → Nat → Prop
  | here (s : Nat) : dag.node s = .source → UsesActive dag rank env s s
  | map {i src s : Nat} {fn : Val → Val} :
      dag.node i = .map src fn → UsesActive dag rank env src s →
      UsesActive dag rank env i s
  | combine1 {i s1 s2 s : Nat} {fn : Val → Val → Val} :
      dag.node i = .combine s1 s2 fn → UsesActive dag rank env s1 s →
      UsesActive dag rank env i s
  | combine2 {i s1 s2 s : Nat} {fn : Val → Val → Val} :
      dag.node i = .combine s1 s2 fn → UsesActive dag rank env s2 s →
      UsesActive dag rank env i s
  | ifCond {i c t f s : Nat} {toBool : Val → Bool} :
      dag.node i = .ifNode c t f toBool → UsesActive dag rank env c s →
      UsesActive dag rank env i s
  | ifTrue {i c t f s : Nat} {toBool : Val → Bool} :
      dag.node i = .ifNode c t f toBool →
      toBool (denote dag rank env c) = true →
      UsesActive dag rank env t s →
      UsesActive dag rank env i s
  | ifFalse {i c t f s : Nat} {toBool : Val → Bool} :
      dag.node i = .ifNode c t f toBool →
      toBool (denote dag rank env c) = false →
      UsesActive dag rank env f s →
      UsesActive dag rank env i s

/-- Selective inactive-branch irrelevance: changes to detached inactive-branch sources
    cannot affect `denote`, justifying active-branch-only subscriptions. -/
theorem selective_inactive_branch_irrelevant {Val : Type} [Inhabited Val]
    (dag : SignalDag Val) (rank : Nat → Nat) (hrank : ValidRanks dag rank)
    (env₁ env₂ : Nat → Val) :
    ∀ R root, rank root ≤ R →
      (∀ s, UsesActive dag rank env₁ root s → env₁ s = env₂ s) →
      denote dag rank env₁ root = denote dag rank env₂ root := by
  intro R
  induction R with
  | zero =>
      intro root hle hagree
      have hr0 : rank root = 0 := Nat.eq_zero_of_le_zero hle
      have hnd := hrank root
      cases hnode : dag.node root with
      | source =>
          rw [denote_source env₁ hnode, denote_source env₂ hnode]
          exact hagree root (.here root hnode)
      | map src _ => simp [hnode, hr0] at hnd
      | combine s1 s2 _ => simp [hnode, hr0] at hnd
      | ifNode c t f _ => simp [hnode, hr0] at hnd
  | succ k ih =>
      intro root hle hagree
      cases Nat.eq_or_lt_of_le hle with
      | inr hlt => exact ih root (Nat.le_of_lt_succ hlt) hagree
      | inl heq =>
          have hnd := hrank root
          cases hnode : dag.node root with
          | source =>
              rw [denote_source env₁ hnode, denote_source env₂ hnode]
              exact hagree root (.here root hnode)
          | map src fn =>
              simp only [hnode, heq] at hnd
              rw [denote_map hrank env₁ hnode, denote_map hrank env₂ hnode]
              congr 1
              exact ih src (Nat.le_of_lt_succ hnd) fun s hs =>
                hagree s (.map hnode hs)
          | combine s1 s2 fn =>
              simp only [hnode, heq] at hnd
              rw [denote_combine hrank env₁ hnode, denote_combine hrank env₂ hnode]
              have e1 := ih s1 (Nat.le_of_lt_succ hnd.1) fun s hs =>
                hagree s (.combine1 hnode hs)
              have e2 := ih s2 (Nat.le_of_lt_succ hnd.2) fun s hs =>
                hagree s (.combine2 hnode hs)
              rw [e1, e2]
          | ifNode c t f toBool =>
              simp only [hnode, heq] at hnd
              rw [denote_ifNode hrank env₁ hnode, denote_ifNode hrank env₂ hnode]
              have ec := ih c (Nat.le_of_lt_succ hnd.1) fun s hs =>
                hagree s (.ifCond hnode hs)
              rw [← ec]
              cases hcond : toBool (denote dag rank env₁ c)
              · simp
                exact ih f (Nat.le_of_lt_succ hnd.2.2) fun s hs =>
                  hagree s (.ifFalse hnode hcond hs)
              · simp
                exact ih t (Nat.le_of_lt_succ hnd.2.1) fun s hs =>
                  hagree s (.ifTrue hnode hcond hs)

/-- Equivalence relation witness (`SignalEquals` precondition). -/
structure EquivRel {Val : Type} (R : Val → Val → Prop) : Prop where
  refl : ∀ x, R x x
  symm : ∀ {x y}, R x y → R y x
  trans : ∀ {x y z}, R x y → R y z → R x z

/-- Every node transform respects `R`-equivalence. -/
def ExtensionalDag {Val : Type} (dag : SignalDag Val) (R : Val → Val → Prop) : Prop :=
  ∀ i, match dag.node i with
    | .source => True
    | .map _ fn => ∀ {a b}, R a b → R (fn a) (fn b)
    | .combine _ _ fn => ∀ {a₁ a₂ b₁ b₂}, R a₁ a₂ → R b₁ b₂ → R (fn a₁ b₁) (fn a₂ b₂)
    | .ifNode _ _ _ toBool => ∀ {a b}, R a b → toBool a = toBool b

/-- Equality-filtered cache flush skipping writes when `R (cache i) newVal` holds. -/
def quotientFlushRank {Val : Type} (dag : SignalDag Val) (rank : Nat → Nat)
    (env : Nat → Val) (R : Val → Val → Prop) (decR : ∀ x y, Decidable (R x y))
    (cache : Nat → Val) (r : Nat) : Nat → Val :=
  fun i =>
    if rank i = r then
      let newVal := evalFromCache dag env cache i
      if @decide (R (cache i) newVal) (decR (cache i) newVal) then cache i else newVal
    else
      cache i

def quotientFlushUpTo {Val : Type} (dag : SignalDag Val) (rank : Nat → Nat)
    (env : Nat → Val) (R : Val → Val → Prop) (decR : ∀ x y, Decidable (R x y))
    (cache₀ : Nat → Val) : Nat → (Nat → Val)
  | 0 => quotientFlushRank dag rank env R decR cache₀ 0
  | maxR + 1 =>
      quotientFlushRank dag rank env R decR
        (quotientFlushUpTo dag rank env R decR cache₀ maxR) (maxR + 1)

private theorem quotient_keep_or_write {Val : Type} (R : Val → Val → Prop) (heqR : EquivRel R)
    (decR : ∀ x y, Decidable (R x y)) (oldVal newVal target : Val)
    (hnew : R newVal target) :
    R (if @decide (R oldVal newVal) (decR oldVal newVal) then oldVal else newVal) target := by
  by_cases h : R oldVal newVal
  · simp [h]
    exact heqR.trans h hnew
  · simp [h]
    exact hnew

/-- Equality-quotiented flush soundness: deduplication via `SignalEquals` preserves
    `R`-equivalence to exact `denote` across arbitrary DAGs. -/
theorem equality_quotient_sound {Val : Type} [Inhabited Val] (dag : SignalDag Val)
    (rank : Nat → Nat) (hrank : ValidRanks dag rank) (env : Nat → Val)
    (R : Val → Val → Prop) (heqR : EquivRel R) (hext : ExtensionalDag dag R)
    (decR : ∀ x y, Decidable (R x y)) (cache₀ : Nat → Val) (maxR : Nat) :
    ∀ i, rank i ≤ maxR →
      R (quotientFlushUpTo dag rank env R decR cache₀ maxR i) (denote dag rank env i) := by
  induction maxR with
  | zero =>
      intro i hi
      have hr0 : rank i = 0 := Nat.eq_zero_of_le_zero hi
      simp only [quotientFlushUpTo, quotientFlushRank, hr0, ↓reduceIte]
      cases hnode : dag.node i with
      | source =>
          simp only [evalFromCache, hnode]
          rw [denote_source env hnode]
          exact quotient_keep_or_write R heqR decR (cache₀ i) (env i) (env i) (heqR.refl _)
      | map src _ =>
          have hnd := hrank i
          simp [hnode, hr0] at hnd
      | combine s1 s2 _ =>
          have hnd := hrank i
          simp [hnode, hr0] at hnd
      | ifNode c t f _ =>
          have hnd := hrank i
          simp [hnode, hr0] at hnd
  | succ k ih =>
      intro i hi
      cases Nat.eq_or_lt_of_le hi with
      | inr hlt =>
          have hle : rank i ≤ k := Nat.le_of_lt_succ hlt
          have hne : rank i ≠ k + 1 := Nat.ne_of_lt hlt
          simp [quotientFlushUpTo, quotientFlushRank, hne, ih i hle]
      | inl heq =>
          simp only [quotientFlushUpTo, quotientFlushRank, heq, ↓reduceIte]
          cases hnode : dag.node i with
          | source =>
              simp only [evalFromCache, hnode]
              rw [denote_source env hnode]
              exact quotient_keep_or_write R heqR decR _ (env i) (env i) (heqR.refl _)
          | map src fn =>
              simp only [evalFromCache, hnode]
              have hnd := hrank i
              have hextI := hext i
              simp only [hnode, heq] at hnd hextI
              rw [denote_map hrank env hnode]
              have hsrc := ih src (Nat.le_of_lt_succ hnd)
              exact quotient_keep_or_write R heqR decR _ _ _ (hextI hsrc)
          | combine s1 s2 fn =>
              simp only [evalFromCache, hnode]
              have hnd := hrank i
              have hextI := hext i
              simp only [hnode, heq] at hnd hextI
              rw [denote_combine hrank env hnode]
              have hs1 := ih s1 (Nat.le_of_lt_succ hnd.1)
              have hs2 := ih s2 (Nat.le_of_lt_succ hnd.2)
              exact quotient_keep_or_write R heqR decR _ _ _ (hextI hs1 hs2)
          | ifNode c t f toBool =>
              simp only [evalFromCache, hnode]
              have hnd := hrank i
              have hextI := hext i
              simp only [hnode, heq] at hnd hextI
              rw [denote_ifNode hrank env hnode]
              have hc := ih c (Nat.le_of_lt_succ hnd.1)
              have ht := ih t (Nat.le_of_lt_succ hnd.2.1)
              have hf := ih f (Nat.le_of_lt_succ hnd.2.2)
              have hbc := hextI hc
              rw [hbc]
              cases toBool (denote dag rank env c)
              · simp only [Bool.false_eq_true, ↓reduceIte]
                exact quotient_keep_or_write R heqR decR _ _ _ hf
              · simp only [↓reduceIte]
                exact quotient_keep_or_write R heqR decR _ _ _ ht

end Verification.Signal
