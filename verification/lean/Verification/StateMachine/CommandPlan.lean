/-!
# CommandPlan Selective-First Interaction Tree Laws

Models the denotational semantics of `CommandPlan<S, E>`
(`specs/state_machine/coordination/spec.md`) including:
- Monoid (`empty`, `seq`)
- Left-zero short-circuiting (`cancelled`, `failed`, `dropped`)
- Failure recovery (`recover`) vs absorbing cancellation (`cancelled`, `dropped`)
- Uninterruptible finalization (`ensure`) preserving `body`'s failed/cancelled
  outcome when `cleanup` succeeds.

Hypotheses:
- Pure deterministic trace model parameterized by action type `Act` and
  execution context `Ctx` carrying a cancellation flag (`cancelled : Bool`).
- `ensure` enters cleanup with `cancelled := false` (uninterruptible window).
-/

namespace Verification.StateMachine

/-- Terminal settlement classification matching `PlanOutcome`. -/
inductive PlanOutcome where
  | completed
  | dropped
  | cancelled
  | failed
  deriving DecidableEq, Repr

/-- Execution result recording terminal outcome and executed action trace. -/
structure PlanTrace (Act : Type) where
  outcome : PlanOutcome
  trace : List Act
  deriving DecidableEq, Repr

/-- A denotational plan takes `(ctx, isCancelled)` and produces a `PlanTrace`. -/
abbrev PlanDenot (Ctx Act : Type) := Ctx → Bool → PlanTrace Act

namespace PlanDenot

/-- `CommandPlan.empty()` -/
def empty {Ctx Act : Type} : PlanDenot Ctx Act :=
  fun _ _ => ⟨.completed, []⟩

/-- Static failed step -/
def fail {Ctx Act : Type} : PlanDenot Ctx Act :=
  fun _ _ => ⟨.failed, []⟩

/-- Static cancelled step -/
def cancel {Ctx Act : Type} : PlanDenot Ctx Act :=
  fun _ _ => ⟨.cancelled, []⟩

/-- Static dropped step -/
def drop {Ctx Act : Type} : PlanDenot Ctx Act :=
  fun _ _ => ⟨.dropped, []⟩

/-- Sequential composition `a >> b` with Left-Zero short-circuiting. -/
def seq {Ctx Act : Type} (a b : PlanDenot Ctx Act) : PlanDenot Ctx Act :=
  fun ctx c =>
    let ra := a ctx c
    match ra.outcome with
    | .completed =>
        let rb := b ctx c
        ⟨rb.outcome, ra.trace ++ rb.trace⟩
    | other => ⟨other, ra.trace⟩

/-- Selective static choice `when(pred, thenPlan, elsePlan)` checking cancellation first. -/
def when {Ctx Act : Type} (pred : Ctx → Bool) (thenP elseP : PlanDenot Ctx Act) :
    PlanDenot Ctx Act :=
  fun ctx c =>
    if c then ⟨.cancelled, []⟩
    else if pred ctx then thenP ctx c else elseP ctx c

/-- `CommandPlan.recover(body, fallback)`: catches ONLY `.failed`, never `.cancelled` or `.dropped`. -/
def recover {Ctx Act : Type} (body fallback : PlanDenot Ctx Act) : PlanDenot Ctx Act :=
  fun ctx c =>
    let rb := body ctx c
    match rb.outcome with
    | .failed =>
        let rf := fallback ctx c
        ⟨rf.outcome, rb.trace ++ rf.trace⟩
    | other => ⟨other, rb.trace⟩

/-- `CommandPlan.ensure(body, cleanup)`: runs `cleanup` under `cancelled := false` unconditionally. -/
def ensure {Ctx Act : Type} (body cleanup : PlanDenot Ctx Act) : PlanDenot Ctx Act :=
  fun ctx c =>
    let rb := body ctx c
    let rc := cleanup ctx false
    let finalOutcome :=
      match rb.outcome, rc.outcome with
      | .completed, o => o
      | .dropped, .completed => .dropped
      | .dropped, o => o
      | .cancelled, _ => .cancelled
      | .failed, _ => .failed
    ⟨finalOutcome, rb.trace ++ rc.trace⟩

theorem seq_empty_left {Ctx Act : Type} (p : PlanDenot Ctx Act) (ctx : Ctx) (c : Bool) :
    seq empty p ctx c = p ctx c := by
  simp [seq, empty]

theorem seq_empty_right {Ctx Act : Type} (p : PlanDenot Ctx Act) (ctx : Ctx) (c : Bool) :
    seq p empty ctx c = p ctx c := by
  simp [seq, empty]
  rcases p ctx c with ⟨o, t⟩
  cases o <;> rfl

theorem seq_assoc {Ctx Act : Type} (a b d : PlanDenot Ctx Act) (ctx : Ctx) (c : Bool) :
    seq (seq a b) d ctx c = seq a (seq b d) ctx c := by
  simp [seq]
  cases ha : (a ctx c).outcome with
  | completed =>
      cases hb : (b ctx c).outcome <;> simp [List.append_assoc]
  | dropped => simp
  | cancelled => simp
  | failed => simp

theorem left_zero_cancelled {Ctx Act : Type} (a b : PlanDenot Ctx Act) (ctx : Ctx) (c : Bool)
    (h : (a ctx c).outcome = .cancelled) :
    seq a b ctx c = a ctx c := by
  rcases htrace : a ctx c with ⟨o, t⟩
  simp [htrace] at h
  subst h
  simp [seq, htrace]

theorem left_zero_failed {Ctx Act : Type} (a b : PlanDenot Ctx Act) (ctx : Ctx) (c : Bool)
    (h : (a ctx c).outcome = .failed) :
    seq a b ctx c = a ctx c := by
  rcases htrace : a ctx c with ⟨o, t⟩
  simp [htrace] at h
  subst h
  simp [seq, htrace]

theorem left_zero_dropped {Ctx Act : Type} (a b : PlanDenot Ctx Act) (ctx : Ctx) (c : Bool)
    (h : (a ctx c).outcome = .dropped) :
    seq a b ctx c = a ctx c := by
  rcases htrace : a ctx c with ⟨o, t⟩
  simp [htrace] at h
  subst h
  simp [seq, htrace]

theorem recover_absorbing_cancel {Ctx Act : Type} (body fallback : PlanDenot Ctx Act)
    (ctx : Ctx) (c : Bool) (h : (body ctx c).outcome = .cancelled) :
    recover body fallback ctx c = body ctx c := by
  rcases htrace : body ctx c with ⟨o, t⟩
  simp [htrace] at h
  subst h
  simp [recover, htrace]

theorem recover_absorbing_dropped {Ctx Act : Type} (body fallback : PlanDenot Ctx Act)
    (ctx : Ctx) (c : Bool) (h : (body ctx c).outcome = .dropped) :
    recover body fallback ctx c = body ctx c := by
  rcases htrace : body ctx c with ⟨o, t⟩
  simp [htrace] at h
  subst h
  simp [recover, htrace]

theorem recover_catches_failed {Ctx Act : Type} (body fallback : PlanDenot Ctx Act)
    (ctx : Ctx) (c : Bool) (h : (body ctx c).outcome = .failed) :
    recover body fallback ctx c = ⟨(fallback ctx c).outcome, (body ctx c).trace ++ (fallback ctx c).trace⟩ := by
  simp [recover, h]

theorem ensure_runs_cleanup_unconditionally {Ctx Act : Type} (body cleanup : PlanDenot Ctx Act)
    (ctx : Ctx) (c : Bool) :
    (ensure body cleanup ctx c).trace = (body ctx c).trace ++ (cleanup ctx false).trace := by
  rfl

theorem ensure_preserves_body_cancel_and_fail {Ctx Act : Type} (body cleanup : PlanDenot Ctx Act)
    (ctx : Ctx) (c : Bool) :
    ((body ctx c).outcome = .cancelled → (ensure body cleanup ctx c).outcome = .cancelled) ∧
    ((body ctx c).outcome = .failed → (ensure body cleanup ctx c).outcome = .failed) := by
  constructor <;> intro h <;> simp [ensure, h]

end PlanDenot
end Verification.StateMachine
