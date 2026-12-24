namespace Verification.Key.IdentityKey

/-!
Pure Lean 4 verification of `fp_key` (`IdentityKey` free monoid, disjoint
equality species, and phantom type preservation) and `fp_key_flutter`
(`LocalKey` bidirectional round-trip).
-/

/-- Canonical atomic segment of `IdentityKey`. -/
inductive Atom (V O U T : Type) : Type where
  | val : V → Atom V O U T
  | obj : O → Atom V O U T
  | uniq : U → Atom V O U T
  | typed : T → List (Atom V O U T) → Atom V O U T

/-- Canonical flat-segment carrier for `IdentityKey`. -/
abbrev IdentityKey (V O U T : Type) : Type := List (Atom V O U T)

/-- Identity element `IdentityKey.root`. -/
def root {V O U T : Type} : IdentityKey V O U T := []

/-- Hierarchical `/` composition as canonical list concatenation. -/
def append {V O U T : Type} (a b : IdentityKey V O U T) : IdentityKey V O U T :=
  a ++ b

def ofVal {V O U T : Type} (v : V) : IdentityKey V O U T := [.val v]
def ofObj {V O U T : Type} (o : O) : IdentityKey V O U T := [.obj o]
def ofUniq {V O U T : Type} (u : U) : IdentityKey V O U T := [.uniq u]
def ofTyped {V O U T : Type} (t : T) (k : IdentityKey V O U T) : IdentityKey V O U T :=
  [.typed t k]

/-- Structural prefix relation (`hasPrefix`). -/
def hasPrefix {V O U T : Type} (p k : IdentityKey V O U T) : Prop :=
  ∃ rest : IdentityKey V O U T, k = append p rest

section ClassicalPrefix

open Classical

/-- Structural `stripPrefix` returning remaining suffix after [p], or `none`. -/
noncomputable def stripPrefix {V O U T : Type} :
    IdentityKey V O U T → IdentityKey V O U T → Option (IdentityKey V O U T)
  | [], k => some k
  | _ :: _, [] => none
  | x :: xs, y :: ys => if x = y then stripPrefix xs ys else none

theorem stripPrefix_append {V O U T : Type} (p k : IdentityKey V O U T) :
    stripPrefix p (append p k) = some k := by
  induction p with
  | nil => rfl
  | cons x xs ih =>
      simpa [append, stripPrefix] using ih

theorem stripPrefix_some_iff {V O U T : Type} (p k r : IdentityKey V O U T) :
    stripPrefix p k = some r ↔ k = append p r := by
  induction p generalizing k with
  | nil =>
      constructor
      · intro h
        simp [stripPrefix] at h
        simpa [append] using h
      · intro h
        simpa [stripPrefix, append] using h
  | cons x xs ih =>
      cases k with
      | nil =>
          simp [stripPrefix, append]
      | cons y ys =>
          by_cases hxy : x = y
          · subst hxy
            simpa [stripPrefix, append] using ih ys
          · simp [stripPrefix, append, hxy]
            intro hyx
            exact False.elim (hxy hyx.symm)

end ClassicalPrefix

/-! ## Free Monoid & Prefix Laws -/

theorem root_append {V O U T : Type} (k : IdentityKey V O U T) :
    append root k = k := rfl

theorem append_root {V O U T : Type} (k : IdentityKey V O U T) :
    append k root = k := List.append_nil k

theorem append_assoc {V O U T : Type} (a b c : IdentityKey V O U T) :
    append (append a b) c = append a (append b c) := List.append_assoc a b c

theorem append_cancel_left {V O U T : Type} (p a b : IdentityKey V O U T) :
    append p a = append p b → a = b := List.append_cancel_left

theorem append_cancel_right {V O U T : Type} (a b p : IdentityKey V O U T) :
    append a p = append b p → a = b := List.append_cancel_right

theorem hasPrefix_append {V O U T : Type} (p k : IdentityKey V O U T) :
    hasPrefix p (append p k) := ⟨k, rfl⟩

/-! ## Disjoint Species & Phantom Type Injectivity -/

theorem species_disjoint_val_obj {V O U T : Type} (v : V) (o : O) :
    (ofVal v : IdentityKey V O U T) ≠ ofObj o := by
  simp [ofVal, ofObj]

theorem species_disjoint_val_uniq {V O U T : Type} (v : V) (u : U) :
    (ofVal v : IdentityKey V O U T) ≠ ofUniq u := by
  simp [ofVal, ofUniq]

theorem species_disjoint_obj_uniq {V O U T : Type} (o : O) (u : U) :
    (ofObj o : IdentityKey V O U T) ≠ ofUniq u := by
  simp [ofObj, ofUniq]

theorem typed_injective {V O U T : Type} {t₁ t₂ : T} {k₁ k₂ : IdentityKey V O U T} :
    ofTyped t₁ k₁ = ofTyped t₂ k₂ → t₁ = t₂ ∧ k₁ = k₂ := by
  intro h
  injection h with hhead _
  injection hhead with ht hk
  exact ⟨ht, hk⟩

/-! ## Phantom-Typed Bimodule Monoid Actions (`typed`, `scoped`, `under`) -/

/-- Phantom-typed handle preserving tag `T` across monoid scoping actions. -/
structure TypedKey (V O U T : Type) : Type where
  tag : T
  inner : IdentityKey V O U T

/-- `IdentityKey.typed<T>()`. -/
def typed {V O U T : Type} (t : T) (k : IdentityKey V O U T) : TypedKey V O U T :=
  ⟨t, k⟩

/-- Right monoid action `TypedIdentityKey.scoped(qualifier)`. -/
def scopedTyped {V O U T : Type} (k : TypedKey V O U T) (q : IdentityKey V O U T) :
    TypedKey V O U T :=
  ⟨k.tag, append k.inner q⟩

/-- Left monoid action `TypedIdentityKey.under(prefix)`. -/
def underTyped {V O U T : Type} (k : TypedKey V O U T) (p : IdentityKey V O U T) :
    TypedKey V O U T :=
  ⟨k.tag, append p k.inner⟩

theorem scopedTyped_root {V O U T : Type} (k : TypedKey V O U T) :
    scopedTyped k root = k := by
  cases k
  simp [scopedTyped, append_root]

theorem scopedTyped_append {V O U T : Type} (k : TypedKey V O U T)
    (a b : IdentityKey V O U T) :
    scopedTyped (scopedTyped k a) b = scopedTyped k (append a b) := by
  simp [scopedTyped, append_assoc]

theorem underTyped_root {V O U T : Type} (k : TypedKey V O U T) :
    underTyped k root = k := by
  cases k
  simp [underTyped, root_append]

theorem underTyped_append {V O U T : Type} (k : TypedKey V O U T)
    (a b : IdentityKey V O U T) :
    underTyped (underTyped k a) b = underTyped k (append b a) := by
  simp [underTyped, append_assoc]

theorem underTyped_scopedTyped_comm {V O U T : Type} (k : TypedKey V O U T)
    (a b : IdentityKey V O U T) :
    scopedTyped (underTyped k a) b = underTyped (scopedTyped k b) a := by
  simp [scopedTyped, underTyped, append_assoc]

theorem typed_append_eq_scoped {V O U T : Type} (t : T)
    (a b : IdentityKey V O U T) :
    typed t (append a b) = scopedTyped (typed t a) b := rfl

theorem typed_append_eq_under {V O U T : Type} (t : T)
    (a b : IdentityKey V O U T) :
    typed t (append a b) = underTyped (typed t b) a := rfl

/-! ## Flutter LocalKey Projection & Unwrapping (`toLocalKey`, `tryToIdentityKey`) -/

/-- Flutter `LocalKey` carrier model (explicitly excluding `GlobalKey`):
    external Flutter `LocalKey`s (`ext`) plus private `_IdentityLocalKey` (`wrapped`). -/
inductive LocalKey (V O U T L : Type) : Type where
  | ext : L → LocalKey V O U T L
  | wrapped : IdentityKey V O U T → LocalKey V O U T L

/-- Projects an `IdentityKey` onto a private Flutter `LocalKey` carrier. -/
def toLocalKey {V O U T L : Type} (k : IdentityKey V O U T) : LocalKey V O U T L :=
  .wrapped k

/-- Unwraps a `LocalKey` created by `toLocalKey`, returning `none` for external `LocalKey`s. -/
def tryToIdentityKey {V O U T L : Type} : LocalKey V O U T L → Option (IdentityKey V O U T)
  | .ext _ => none
  | .wrapped k => some k

theorem localKey_roundtrip {V O U T L : Type} (k : IdentityKey V O U T) :
    tryToIdentityKey (toLocalKey k : LocalKey V O U T L) = some k := rfl

theorem external_localKey_none {V O U T L : Type} (l : L) :
    tryToIdentityKey (.ext l : LocalKey V O U T L) = none := rfl

theorem toLocalKey_injective {V O U T L : Type} {a b : IdentityKey V O U T}
    (h : (toLocalKey a : LocalKey V O U T L) = toLocalKey b) : a = b := by
  injection h

end Verification.Key.IdentityKey
