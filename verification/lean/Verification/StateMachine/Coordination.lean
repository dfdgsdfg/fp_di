/-!
# Horizontal Coordination Partial Join-Semilattice

Models `CommandCoordination` (`specs/state_machine/coordination/spec.md`) as a
bounded partial join-semilattice over optional `ExecutionLane` identity plus
five target-set predicates, and proves identity, commutativity, associativity,
idempotence, and distinct-lane conflict rejection.

Hypotheses:
- `Lane` has decidable equality (`BEq` / `DecidableEq`).
- Target sets are modeled extensionally as predicates `(Lane → Prop)` and
  `(Group → Prop)` (`Equiv`).
-/

namespace Verification.StateMachine

/-- Abstract horizontal coordination metadata over lanes `L` and groups `G`. -/
structure Coordination (L G : Type) where
  lane : Option L
  afterLanes : L → Prop
  afterGroups : G → Prop
  cancelAndAwaitGroups : G → Prop
  dropWhileLanes : L → Prop
  dropWhileGroups : G → Prop

namespace Coordination

/-- Identity element `CommandCoordination.none()`. -/
def none {L G : Type} : Coordination L G where
  lane := Option.none
  afterLanes := fun _ => False
  afterGroups := fun _ => False
  cancelAndAwaitGroups := fun _ => False
  dropWhileLanes := fun _ => False
  dropWhileGroups := fun _ => False

/-- Extensional equivalence comparing `lane` and all five target sets. -/
def Equiv {L G : Type} (a b : Coordination L G) : Prop :=
  a.lane = b.lane ∧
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

/-- Partial `CommandCoordination.merge` returning `Option.none` on lane conflict. -/
def merge {L G : Type} [DecidableEq L] (a b : Coordination L G) :
    Option (Coordination L G) :=
  match mergeLane a.lane b.lane with
  | Option.none => Option.none
  | Option.some mergedLane =>
      Option.some {
        lane := mergedLane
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
  ⟨rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun _ => Iff.rfl⟩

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
