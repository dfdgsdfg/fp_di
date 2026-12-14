namespace Verification.Di

/-!
Pure Lean 4 formalization of arbitrary-depth selective dependency shapes
(`packages/fp_di/lib/src/model/dependency.dart` `_deriveShape`) and transitive
`Module.requiring` / `withoutRequiring` pruning
(`packages/fp_di/lib/src/model/module.dart`).
-/

private theorem or_and_not_of_or {A B : Prop} (h : A ∨ B) : A ∨ (B ∧ ¬ A) := by
  by_cases ha : A
  · exact Or.inl ha
  · cases h with
    | inl ha' => exact Or.inl ha'
    | inr hb => exact Or.inr ⟨hb, ha⟩

/-- Inductive AST mirroring `DependencyStep` combinators at arbitrary nesting depth. -/
inductive DepAst (K CK : Type) : Type where
  | pure : DepAst K CK
  | read : K → DepAst K CK
  | maybeRead : K → DepAst K CK
  | readCollection : CK → Bool → DepAst K CK
  | map : DepAst K CK → DepAst K CK
  | lazy : DepAst K CK → DepAst K CK
  | zip : DepAst K CK → DepAst K CK → DepAst K CK
  | select : DepAst K CK → DepAst K CK → DepAst K CK
  | branch : DepAst K CK → DepAst K CK → DepAst K CK → DepAst K CK

/-- Static shape summary distinguishing must-read, conditional, and optional reads. -/
structure Shape (K CK : Type) : Type where
  req : K → Prop
  condReq : K → Prop
  opt : K → Prop
  coll : CK → Prop
  condColl : CK → Prop
  optColl : CK → Prop

/-- Empty static shape. -/
def emptyShape {K CK : Type} : Shape K CK :=
  { req := fun _ => False
    condReq := fun _ => False
    opt := fun _ => False
    coll := fun _ => False
    condColl := fun _ => False
    optColl := fun _ => False }

/-- Over-approximation of strictly required keys (`req ∪ condReq`). -/
def Shape.overReq {K CK : Type} (s : Shape K CK) (k : K) : Prop :=
  s.req k ∨ s.condReq k

/-- Over-approximation of strictly required collection keys (`coll ∪ condColl`). -/
def Shape.overColl {K CK : Type} (s : Shape K CK) (ck : CK) : Prop :=
  s.coll ck ∨ s.condColl ck

/-- `_zipShape`: product combinator unions must-reads and subtracts them from conditional reads. -/
def zipShape {K CK : Type} (l r : Shape K CK) : Shape K CK :=
  let req := fun k => l.req k ∨ r.req k
  let coll := fun ck => l.coll ck ∨ r.coll ck
  { req := req
    condReq := fun k => (l.condReq k ∨ r.condReq k) ∧ ¬ req k
    opt := fun k => l.opt k ∨ r.opt k
    coll := coll
    condColl := fun ck => (l.condColl ck ∨ r.condColl ck) ∧ ¬ coll ck
    optColl := fun ck => l.optColl ck ∨ r.optColl ck }

/-- `_selectShape`: only `source` is guaranteed; `onLeft` contributes to `condReq`/`condColl`. -/
def selectShape {K CK : Type} (src onLeft : Shape K CK) : Shape K CK :=
  let req := src.req
  let coll := src.coll
  { req := req
    condReq := fun k =>
      (src.condReq k ∨ onLeft.req k ∨ onLeft.condReq k) ∧ ¬ req k
    opt := fun k => src.opt k ∨ onLeft.opt k
    coll := coll
    condColl := fun ck =>
      (src.condColl ck ∨ onLeft.coll ck ∨ onLeft.condColl ck) ∧ ¬ coll ck
    optColl := fun ck => src.optColl ck ∨ onLeft.optColl ck }

/-- `_branchShape`: common must-reads across BOTH branches promote into `req`/`coll`. -/
def branchShape {K CK : Type} (src l r : Shape K CK) : Shape K CK :=
  let req := fun k => src.req k ∨ (l.req k ∧ r.req k)
  let coll := fun ck => src.coll ck ∨ (l.coll ck ∧ r.coll ck)
  { req := req
    condReq := fun k =>
      (src.condReq k ∨ l.req k ∨ r.req k ∨ l.condReq k ∨ r.condReq k) ∧ ¬ req k
    opt := fun k => src.opt k ∨ l.opt k ∨ r.opt k
    coll := coll
    condColl := fun ck =>
      (src.condColl ck ∨ l.coll ck ∨ r.coll ck ∨ l.condColl ck ∨ r.condColl ck) ∧ ¬ coll ck
    optColl := fun ck => src.optColl ck ∨ l.optColl ck ∨ r.optColl ck }

/-- Static shape derivation matching `DependencyStep._deriveShape`. -/
def deriveShape {K CK : Type} : DepAst K CK → Shape K CK
  | .pure => emptyShape
  | .read k =>
      { emptyShape with req := fun x => x = k }
  | .maybeRead k =>
      { emptyShape with opt := fun x => x = k }
  | .readCollection ck true =>
      { emptyShape with coll := fun c => c = ck }
  | .readCollection ck false =>
      { emptyShape with optColl := fun c => c = ck }
  | .map src => deriveShape src
  | .lazy src => deriveShape src
  | .zip l r => zipShape (deriveShape l) (deriveShape r)
  | .select src onLeft => selectShape (deriveShape src) (deriveShape onLeft)
  | .branch src l r => branchShape (deriveShape src) (deriveShape l) (deriveShape r)

/-- Relational dynamic execution reads across arbitrary runtime branch choices. -/
inductive ExecReads {K CK : Type} :
    DepAst K CK → (K → Prop) → (CK → Prop) → Prop where
  | pure :
      ExecReads .pure (fun _ => False) (fun _ => False)
  | read (k : K) :
      ExecReads (.read k) (fun x => x = k) (fun _ => False)
  | maybeRead (k : K) :
      ExecReads (.maybeRead k) (fun _ => False) (fun _ => False)
  | readCollectionStrict (ck : CK) :
      ExecReads (.readCollection ck true) (fun _ => False) (fun c => c = ck)
  | readCollectionOpt (ck : CK) :
      ExecReads (.readCollection ck false) (fun _ => False) (fun _ => False)
  | map {src : DepAst K CK} {rk : K → Prop} {rck : CK → Prop} :
      ExecReads src rk rck → ExecReads (.map src) rk rck
  | lazy {src : DepAst K CK} {rk : K → Prop} {rck : CK → Prop} :
      ExecReads src rk rck → ExecReads (.lazy src) rk rck
  | zip {l r : DepAst K CK} {lk rk : K → Prop} {lck rck : CK → Prop} :
      ExecReads l lk lck → ExecReads r rk rck →
      ExecReads (.zip l r) (fun x => lk x ∨ rk x) (fun c => lck c ∨ rck c)
  | selectRight {src onLeft : DepAst K CK} {sk : K → Prop} {sck : CK → Prop} :
      ExecReads src sk sck →
      ExecReads (.select src onLeft) sk sck
  | selectLeft {src onLeft : DepAst K CK} {sk lk : K → Prop} {sck lck : CK → Prop} :
      ExecReads src sk sck → ExecReads onLeft lk lck →
      ExecReads (.select src onLeft) (fun x => sk x ∨ lk x) (fun c => sck c ∨ lck c)
  | branchLeft {src l r : DepAst K CK} {sk lk : K → Prop} {sck lck : CK → Prop} :
      ExecReads src sk sck → ExecReads l lk lck →
      ExecReads (.branch src l r) (fun x => sk x ∨ lk x) (fun c => sck c ∨ lck c)
  | branchRight {src l r : DepAst K CK} {sk rk : K → Prop} {sck rck : CK → Prop} :
      ExecReads src sk sck → ExecReads r rk rck →
      ExecReads (.branch src l r) (fun x => sk x ∨ rk x) (fun c => sck c ∨ rck c)

/-- Must-read and conditional-read sets are pairwise disjoint for every derived shape. -/
theorem shape_disjoint {K CK : Type} (d : DepAst K CK) :
    (∀ k, ¬ ((deriveShape d).req k ∧ (deriveShape d).condReq k)) ∧
    (∀ ck, ¬ ((deriveShape d).coll ck ∧ (deriveShape d).condColl ck)) := by
  induction d with
  | pure =>
      exact ⟨fun _ h => h.1, fun _ h => h.1⟩
  | read _ =>
      exact ⟨fun _ h => h.2, fun _ h => h.1⟩
  | maybeRead _ =>
      exact ⟨fun _ h => h.1, fun _ h => h.1⟩
  | readCollection _ strict =>
      cases strict <;> exact ⟨fun _ h => h.1, fun _ h => by simp [deriveShape, emptyShape] at h⟩
  | map _ ih => exact ih
  | lazy _ ih => exact ih
  | zip _ _ _ _ =>
      exact ⟨fun _ h => h.2.2 h.1, fun _ h => h.2.2 h.1⟩
  | select _ _ _ _ =>
      exact ⟨fun _ h => h.2.2 h.1, fun _ h => h.2.2 h.1⟩
  | branch _ _ _ _ _ _ =>
      exact ⟨fun _ h => h.2.2 h.1, fun _ h => h.2.2 h.1⟩

/-- Under-approximation soundness: every key in `req`/`coll` is read in EVERY execution. -/
theorem under_soundness {K CK : Type} {d : DepAst K CK} {rk : K → Prop} {rck : CK → Prop}
    (hexec : ExecReads d rk rck) :
    (∀ k, (deriveShape d).req k → rk k) ∧
    (∀ ck, (deriveShape d).coll ck → rck ck) := by
  induction hexec with
  | pure =>
      exact ⟨fun _ h => False.elim h, fun _ h => False.elim h⟩
  | read _ =>
      exact ⟨fun _ h => h, fun _ h => False.elim h⟩
  | maybeRead _ =>
      exact ⟨fun _ h => False.elim h, fun _ h => False.elim h⟩
  | readCollectionStrict _ =>
      exact ⟨fun _ h => False.elim h, fun _ h => h⟩
  | readCollectionOpt _ =>
      exact ⟨fun _ h => False.elim h, fun _ h => False.elim h⟩
  | map _ ih => exact ih
  | lazy _ ih => exact ih
  | zip _ _ ihl ihr =>
      refine ⟨fun k h => ?_, fun ck h => ?_⟩
      · cases h with
        | inl hl => exact Or.inl (ihl.1 k hl)
        | inr hr => exact Or.inr (ihr.1 k hr)
      · cases h with
        | inl hl => exact Or.inl (ihl.2 ck hl)
        | inr hr => exact Or.inr (ihr.2 ck hr)
  | selectRight _ ihs => exact ihs
  | selectLeft _ _ ihs _ =>
      exact ⟨fun k h => Or.inl (ihs.1 k h), fun ck h => Or.inl (ihs.2 ck h)⟩
  | branchLeft _ _ ihs ihl =>
      refine ⟨fun k h => ?_, fun ck h => ?_⟩
      · cases h with
        | inl hs => exact Or.inl (ihs.1 k hs)
        | inr hlr => exact Or.inr (ihl.1 k hlr.1)
      · cases h with
        | inl hs => exact Or.inl (ihs.2 ck hs)
        | inr hlr => exact Or.inr (ihl.2 ck hlr.1)
  | branchRight _ _ ihs ihr =>
      refine ⟨fun k h => ?_, fun ck h => ?_⟩
      · cases h with
        | inl hs => exact Or.inl (ihs.1 k hs)
        | inr hlr => exact Or.inr (ihr.1 k hlr.2)
      · cases h with
        | inl hs => exact Or.inl (ihs.2 ck hs)
        | inr hlr => exact Or.inr (ihr.2 ck hlr.2)

/-- Over-approximation soundness: every actual execution read lies in `req ∪ condReq` (`coll ∪ condColl`). -/
theorem over_soundness {K CK : Type} {d : DepAst K CK} {rk : K → Prop} {rck : CK → Prop}
    (hexec : ExecReads d rk rck) :
    (∀ k, rk k → (deriveShape d).overReq k) ∧
    (∀ ck, rck ck → (deriveShape d).overColl ck) := by
  induction hexec with
  | pure =>
      exact ⟨fun _ h => False.elim h, fun _ h => False.elim h⟩
  | read _ =>
      exact ⟨fun _ h => Or.inl h, fun _ h => False.elim h⟩
  | maybeRead _ =>
      exact ⟨fun _ h => False.elim h, fun _ h => False.elim h⟩
  | readCollectionStrict _ =>
      exact ⟨fun _ h => False.elim h, fun _ h => Or.inl h⟩
  | readCollectionOpt _ =>
      exact ⟨fun _ h => False.elim h, fun _ h => False.elim h⟩
  | map _ ih => exact ih
  | lazy _ ih => exact ih
  | @zip l r lk rk' lck rck' _ _ ihl ihr =>
      refine ⟨fun k hk => or_and_not_of_or ?_, fun ck hck => or_and_not_of_or ?_⟩
      · cases hk with
        | inl hl =>
            cases ihl.1 k hl with
            | inl hreq => exact Or.inl (Or.inl hreq)
            | inr hcond => exact Or.inr (Or.inl hcond)
        | inr hr =>
            cases ihr.1 k hr with
            | inl hreq => exact Or.inl (Or.inr hreq)
            | inr hcond => exact Or.inr (Or.inr hcond)
      · cases hck with
        | inl hl =>
            cases ihl.2 ck hl with
            | inl hcoll => exact Or.inl (Or.inl hcoll)
            | inr hcond => exact Or.inr (Or.inl hcond)
        | inr hr =>
            cases ihr.2 ck hr with
            | inl hcoll => exact Or.inl (Or.inr hcoll)
            | inr hcond => exact Or.inr (Or.inr hcond)
  | @selectRight src onLeft sk sck _ ihs =>
      refine ⟨fun k hk => or_and_not_of_or ?_, fun ck hck => or_and_not_of_or ?_⟩
      · cases ihs.1 k hk with
        | inl hreq => exact Or.inl hreq
        | inr hcond => exact Or.inr (Or.inl hcond)
      · cases ihs.2 ck hck with
        | inl hcoll => exact Or.inl hcoll
        | inr hcond => exact Or.inr (Or.inl hcond)
  | @selectLeft src onLeft sk lk sck lck _ _ ihs ihl =>
      refine ⟨fun k hk => or_and_not_of_or ?_, fun ck hck => or_and_not_of_or ?_⟩
      · cases hk with
        | inl hs =>
            cases ihs.1 k hs with
            | inl hreq => exact Or.inl hreq
            | inr hcond => exact Or.inr (Or.inl hcond)
        | inr hl =>
            cases ihl.1 k hl with
            | inl hlreq => exact Or.inr (Or.inr (Or.inl hlreq))
            | inr hlcond => exact Or.inr (Or.inr (Or.inr hlcond))
      · cases hck with
        | inl hs =>
            cases ihs.2 ck hs with
            | inl hcoll => exact Or.inl hcoll
            | inr hcond => exact Or.inr (Or.inl hcond)
        | inr hl =>
            cases ihl.2 ck hl with
            | inl hlcoll => exact Or.inr (Or.inr (Or.inl hlcoll))
            | inr hlcond => exact Or.inr (Or.inr (Or.inr hlcond))
  | @branchLeft src l r sk lk sck lck _ _ ihs ihl =>
      refine ⟨fun k hk => or_and_not_of_or ?_, fun ck hck => or_and_not_of_or ?_⟩
      · cases hk with
        | inl hs =>
            cases ihs.1 k hs with
            | inl hreq => exact Or.inl (Or.inl hreq)
            | inr hcond => exact Or.inr (Or.inl hcond)
        | inr hl =>
            cases ihl.1 k hl with
            | inl hlreq => exact Or.inr (Or.inr (Or.inl hlreq))
            | inr hlcond => exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inl hlcond))))
      · cases hck with
        | inl hs =>
            cases ihs.2 ck hs with
            | inl hcoll => exact Or.inl (Or.inl hcoll)
            | inr hcond => exact Or.inr (Or.inl hcond)
        | inr hl =>
            cases ihl.2 ck hl with
            | inl hlcoll => exact Or.inr (Or.inr (Or.inl hlcoll))
            | inr hlcond => exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inl hlcond))))
  | @branchRight src l r sk rk' sck rck' _ _ ihs ihr =>
      refine ⟨fun k hk => or_and_not_of_or ?_, fun ck hck => or_and_not_of_or ?_⟩
      · cases hk with
        | inl hs =>
            cases ihs.1 k hs with
            | inl hreq => exact Or.inl (Or.inl hreq)
            | inr hcond => exact Or.inr (Or.inl hcond)
        | inr hr =>
            cases ihr.1 k hr with
            | inl hrreq => exact Or.inr (Or.inr (Or.inr (Or.inl hrreq)))
            | inr hrcond => exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inr hrcond))))
      · cases hck with
        | inl hs =>
            cases ihs.2 ck hs with
            | inl hcoll => exact Or.inl (Or.inl hcoll)
            | inr hcond => exact Or.inr (Or.inl hcond)
        | inr hr =>
            cases ihr.2 ck hr with
            | inl hrcoll => exact Or.inr (Or.inr (Or.inr (Or.inl hrcoll)))
            | inr hrcond => exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inr hrcond))))

/-- `branch` strictly tightens the under-approximation relative to `select`:
    every `select` requirement is preserved, AND common branch keys promote into `req`. -/
theorem branch_tighter_than_select {K CK : Type} (src l r : DepAst K CK) (k₀ : K) :
    (∀ k, (deriveShape (.select src l)).req k → (deriveShape (.branch src l r)).req k) ∧
    ((¬ (deriveShape src).req k₀ ∧ (deriveShape l).req k₀ ∧ (deriveShape r).req k₀) →
      ¬ (deriveShape (.select src l)).req k₀ ∧ (deriveShape (.branch src l r)).req k₀) := by
  refine ⟨fun k h => Or.inl h, fun h => ?_⟩
  exact ⟨h.1, Or.inr ⟨h.2.1, h.2.2⟩⟩

/-- `zipShape` is associative up to pointwise logical equivalence across `req`, `condReq`,
    `overReq`, `coll`, `condColl`, and `overColl`. -/
theorem zip_shape_assoc {K CK : Type} (a b c : Shape K CK) :
    (∀ k, (zipShape (zipShape a b) c).req k ↔ (zipShape a (zipShape b c)).req k) ∧
    (∀ k, (zipShape (zipShape a b) c).condReq k ↔ (zipShape a (zipShape b c)).condReq k) ∧
    (∀ k, (zipShape (zipShape a b) c).overReq k ↔ (zipShape a (zipShape b c)).overReq k) ∧
    (∀ ck, (zipShape (zipShape a b) c).coll ck ↔ (zipShape a (zipShape b c)).coll ck) ∧
    (∀ ck, (zipShape (zipShape a b) c).condColl ck ↔ (zipShape a (zipShape b c)).condColl ck) ∧
    (∀ ck, (zipShape (zipShape a b) c).overColl ck ↔ (zipShape a (zipShape b c)).overColl ck) := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro k; simp [zipShape, or_assoc]
  · intro k
    simp only [zipShape]
    constructor
    · intro ⟨h1, h2⟩
      refine ⟨?_, fun h => h2 (by cases h with | inl ha => exact Or.inl (Or.inl ha) | inr hbc => exact hbc.elim (fun hb => Or.inl (Or.inr hb)) Or.inr)⟩
      cases h1 with
      | inl hab => exact hab.1.elim Or.inl (fun hb => Or.inr ⟨Or.inl hb, fun hbc => h2 (hbc.elim (fun hb' => Or.inl (Or.inr hb')) Or.inr)⟩)
      | inr hc => exact Or.inr ⟨Or.inr hc, fun hbc => h2 (hbc.elim (fun hb => Or.inl (Or.inr hb)) Or.inr)⟩
    · intro ⟨h1, h2⟩
      refine ⟨?_, fun h => h2 (by cases h with | inl hab => exact hab.elim Or.inl (fun hb => Or.inr (Or.inl hb)) | inr hc => exact Or.inr (Or.inr hc))⟩
      cases h1 with
      | inl ha => exact Or.inl ⟨Or.inl ha, fun hab => h2 (hab.elim Or.inl (fun hb => Or.inr (Or.inl hb)))⟩
      | inr hbc => exact hbc.1.elim (fun hb => Or.inl ⟨Or.inr hb, fun hab => h2 (hab.elim Or.inl (fun hb' => Or.inr (Or.inl hb')))⟩) Or.inr
  · intro k
    simp only [Shape.overReq, zipShape]
    constructor
    · intro h
      by_cases ha : a.req k ∨ b.req k ∨ c.req k
      · exact Or.inl ha
      · cases h with
        | inl hab => exact False.elim (ha (hab.elim (fun h' => h'.elim Or.inl (fun hb => Or.inr (Or.inl hb))) (fun hc => Or.inr (Or.inr hc))))
        | inr hcond =>
            refine Or.inr ⟨?_, ha⟩
            cases hcond.1 with
            | inl hab => exact hab.1.elim Or.inl (fun hb => Or.inr ⟨Or.inl hb, fun hbc => ha (Or.inr hbc)⟩)
            | inr hc => exact Or.inr ⟨Or.inr hc, fun hbc => ha (Or.inr hbc)⟩
    · intro h
      by_cases habc : (a.req k ∨ b.req k) ∨ c.req k
      · exact Or.inl habc
      · cases h with
        | inl hreq => exact False.elim (habc (hreq.elim (fun ha => Or.inl (Or.inl ha)) (fun hbc => hbc.elim (fun hb => Or.inl (Or.inr hb)) Or.inr)))
        | inr hcond =>
            refine Or.inr ⟨?_, habc⟩
            cases hcond.1 with
            | inl ha => exact Or.inl ⟨Or.inl ha, fun hab => habc (Or.inl hab)⟩
            | inr hbc => exact hbc.1.elim (fun hb => Or.inl ⟨Or.inr hb, fun hab => habc (Or.inl hab)⟩) Or.inr
  · intro ck; simp [zipShape, or_assoc]
  · intro ck
    simp only [zipShape]
    constructor
    · intro ⟨h1, h2⟩
      refine ⟨?_, fun h => h2 (by cases h with | inl ha => exact Or.inl (Or.inl ha) | inr hbc => exact hbc.elim (fun hb => Or.inl (Or.inr hb)) Or.inr)⟩
      cases h1 with
      | inl hab => exact hab.1.elim Or.inl (fun hb => Or.inr ⟨Or.inl hb, fun hbc => h2 (hbc.elim (fun hb' => Or.inl (Or.inr hb')) Or.inr)⟩)
      | inr hc => exact Or.inr ⟨Or.inr hc, fun hbc => h2 (hbc.elim (fun hb => Or.inl (Or.inr hb)) Or.inr)⟩
    · intro ⟨h1, h2⟩
      refine ⟨?_, fun h => h2 (by cases h with | inl hab => exact hab.elim Or.inl (fun hb => Or.inr (Or.inl hb)) | inr hc => exact Or.inr (Or.inr hc))⟩
      cases h1 with
      | inl ha => exact Or.inl ⟨Or.inl ha, fun hab => h2 (hab.elim Or.inl (fun hb => Or.inr (Or.inl hb)))⟩
      | inr hbc => exact hbc.1.elim (fun hb => Or.inl ⟨Or.inr hb, fun hab => h2 (hab.elim Or.inl (fun hb' => Or.inr (Or.inl hb')))⟩) Or.inr
  · intro ck
    simp only [Shape.overColl, zipShape]
    constructor
    · intro h
      by_cases ha : a.coll ck ∨ b.coll ck ∨ c.coll ck
      · exact Or.inl ha
      · cases h with
        | inl hab => exact False.elim (ha (hab.elim (fun h' => h'.elim Or.inl (fun hb => Or.inr (Or.inl hb))) (fun hc => Or.inr (Or.inr hc))))
        | inr hcond =>
            refine Or.inr ⟨?_, ha⟩
            cases hcond.1 with
            | inl hab => exact hab.1.elim Or.inl (fun hb => Or.inr ⟨Or.inl hb, fun hbc => ha (Or.inr hbc)⟩)
            | inr hc => exact Or.inr ⟨Or.inr hc, fun hbc => ha (Or.inr hbc)⟩
    · intro h
      by_cases habc : (a.coll ck ∨ b.coll ck) ∨ c.coll ck
      · exact Or.inl habc
      · cases h with
        | inl hcoll => exact False.elim (habc (hcoll.elim (fun ha => Or.inl (Or.inl ha)) (fun hbc => hbc.elim (fun hb => Or.inl (Or.inr hb)) Or.inr)))
        | inr hcond =>
            refine Or.inr ⟨?_, habc⟩
            cases hcond.1 with
            | inl ha => exact Or.inl ⟨Or.inl ha, fun hab => habc (Or.inl hab)⟩
            | inr hbc => exact hbc.1.elim (fun hb => Or.inl ⟨Or.inr hb, fun hab => habc (Or.inl hab)⟩) Or.inr

/-! ## Part B: `Module.requiring` / `withoutRequiring` Least Fixpoint -/

/-- Abstract component descriptor: keys published (single or set) and keys strictly required. -/
structure Comp (K : Type) : Type where
  publishes : K → Prop
  requires : K → Prop

/-- Abstract DI module: component membership and component descriptors (may contain cycles). -/
structure DiModule (Id K : Type) : Type where
  has : Id → Prop
  comp : Id → Comp K

/-- Transitive removal relation computed by `Module._requiring` (`withoutRequiring` complement). -/
inductive Removed {Id K : Type} (m : DiModule Id K) (absent : K → Prop) : Id → Prop where
  | direct {c : Id} {k : K} :
      m.has c → absent k → (m.comp c).requires k → Removed m absent c
  | propagate {c dep : Id} {k : K} :
      m.has c → m.has dep → Removed m absent dep →
      (m.comp dep).publishes k → (m.comp c).requires k → Removed m absent c

/-- Closure property for the one-step fixpoint operator on missing-key propagation. -/
def ClosedUnderPropagation {Id K : Type} (m : DiModule Id K) (absent : K → Prop)
    (S : Id → Prop) : Prop :=
  (∀ c k, m.has c → absent k → (m.comp c).requires k → S c) ∧
  (∀ c dep k, m.has c → m.has dep → S dep → (m.comp dep).publishes k → (m.comp c).requires k → S c)

/-- Surviving components kept by `withoutRequiring`. -/
def Surviving {Id K : Type} (m : DiModule Id K) (absent : K → Prop) (c : Id) : Prop :=
  m.has c ∧ ¬ Removed m absent c

/-- `Removed` is the least fixpoint (smallest subset closed under direct missing keys and propagation). -/
theorem removed_least_fixpoint {Id K : Type} (m : DiModule Id K) (absent : K → Prop) :
    ClosedUnderPropagation m absent (Removed m absent) ∧
    ∀ S, ClosedUnderPropagation m absent S → ∀ c, Removed m absent c → S c := by
  refine ⟨⟨?_, ?_⟩, ?_⟩
  · intro c k hc habs hreq
    exact Removed.direct hc habs hreq
  · intro c dep k hc hdep hrem hpub hreq
    exact Removed.propagate hc hdep hrem hpub hreq
  · intro S hclosed c hrem
    induction hrem with
    | direct hc habs hreq => exact hclosed.1 _ _ hc habs hreq
    | propagate hc hdep _ hpub hreq ih => exact hclosed.2 _ _ _ hc hdep ih hpub hreq

/-- Every surviving component in `withoutRequiring` requires no absent key. -/
theorem withoutRequiring_no_absent_keys {Id K : Type} (m : DiModule Id K) (absent : K → Prop)
    {c : Id} {k : K} (hsurv : Surviving m absent c) (hreq : (m.comp c).requires k) :
    ¬ absent k := by
  intro habs
  exact hsurv.2 (Removed.direct hsurv.1 habs hreq)

/-- `withoutRequiring` preserves dependency closure: any in-module publisher required by a
    surviving component also survives (valid even for cyclic modules). -/
theorem withoutRequiring_requires_subset {Id K : Type} (m : DiModule Id K) (absent : K → Prop)
    {c dep : Id} {k : K} (hsurv : Surviving m absent c) (hreq : (m.comp c).requires k)
    (hdep : m.has dep) (hpub : (m.comp dep).publishes k) :
    Surviving m absent dep := by
  refine ⟨hdep, ?_⟩
  intro hrem
  exact hsurv.2 (Removed.propagate hsurv.1 hdep hrem hpub hreq)

/-- `Removed` is monotone in the set of absent keys. -/
theorem removed_monotone {Id K : Type} (m : DiModule Id K) {a₁ a₂ : K → Prop}
    (hsub : ∀ k, a₁ k → a₂ k) {c : Id} (hrem : Removed m a₁ c) :
    Removed m a₂ c := by
  induction hrem with
  | direct hc habs hreq => exact Removed.direct hc (hsub _ habs) hreq
  | propagate hc hdep _ hpub hreq ih => exact Removed.propagate hc hdep ih hpub hreq

end Verification.Di
