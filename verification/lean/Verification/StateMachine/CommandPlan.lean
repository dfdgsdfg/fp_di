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

/-!
## Small-Step CommandPlan Operational Semantics (Mid-Flight Cancel, Nested `ensure` LIFO, `TemporalViolation`)

Models arbitrary-depth `CommandPlan` execution with evaluation frames,
asynchronous external cancellation at any step boundary, uninterruptible
`ensure` cleanup windows, and non-absorbable `TemporalViolation`.
-/

namespace Verification.StateMachine.SmallStep

/-- Effect outcome of an atomic step (`dispatch`, `guard`, `awaitEffect`). -/
inductive StepEffect (Err : Type) where
  | ok
  | dropped
  | domainErr (e : Err)
  | temporalViolation

/-- Arbitrary-depth CommandPlan AST. -/
inductive Plan (Act Err : Type) where
  | empty
  | atomic (act : Act) (eff : StepEffect Err)
  | seq (first second : Plan Act Err)
  | when (cond : Bool) (thenP elseP : Plan Act Err)
  | recover (body : Plan Act Err) (handler : Err → Plan Act Err)
  | ensure (body cleanup : Plan Act Err)

/-- Exit classification propagated along the evaluation frame stack. -/
inductive ExitKind (Err : Type) where
  | completed
  | dropped
  | cancelled
  | domainErr (e : Err)
  | temporalViolation

/-- Continuation frame on the execution stack. -/
inductive Frame (Act Err : Type) where
  | seqF (tail : Plan Act Err)
  | recoverF (handler : Err → Plan Act Err)
  | ensureBodyF (cleanup : Plan Act Err)
  | ensureCleanupF (savedExit : ExitKind Err)

/-- Machine mode: evaluating a sub-plan or unwinding an exit through frames. -/
inductive Mode (Act Err : Type) where
  | eval (p : Plan Act Err)
  | ret (exit : ExitKind Err)

/-- Small-step machine configuration. -/
structure Config (Act Err : Type) where
  mode : Mode Act Err
  frames : List (Frame Act Err)
  extCancelled : Bool
  trace : List Act

/-- Whether execution is currently inside an uninterruptible `ensure` cleanup window. -/
def inCleanupWindow {Act Err : Type} (frames : List (Frame Act Err)) : Bool :=
  frames.any fun f => match f with
    | .ensureCleanupF _ => true
    | _ => false

/-- Exit outcome merge rule for `ensure(body, cleanup)`.
    `temporalViolation` dominates unconditionally; `cancelled`/`domainErr`
    from `body` are preserved unless `cleanup` raises `temporalViolation`. -/
def combineEnsureExit {Err : Type} : ExitKind Err → ExitKind Err → ExitKind Err
  | .temporalViolation, _ => .temporalViolation
  | _, .temporalViolation => .temporalViolation
  | .cancelled, _ => .cancelled
  | .domainErr e, _ => .domainErr e
  | .dropped, .completed => .dropped
  | .dropped, o => o
  | .completed, o => o

/-- Map an atomic step effect to its exit classification. -/
def effectToExit {Err : Type} : StepEffect Err → ExitKind Err
  | .ok => .completed
  | .dropped => .dropped
  | .domainErr e => .domainErr e
  | .temporalViolation => .temporalViolation

/-- Small-step operational transition relation `Step cfg cfg'`. -/
inductive Step {Act Err : Type} : Config Act Err → Config Act Err → Prop
  | externalCancel (cfg : Config Act Err) :
      cfg.extCancelled = false →
      Step cfg { cfg with extCancelled := true }
  | evalCancelled (p : Plan Act Err) (frames : List (Frame Act Err)) (tr : List Act) :
      inCleanupWindow frames = false →
      Step ⟨.eval p, frames, true, tr⟩ ⟨.ret .cancelled, frames, true, tr⟩
  | evalEmpty (frames : List (Frame Act Err)) (c : Bool) (tr : List Act) :
      (c = false ∨ inCleanupWindow frames = true) →
      Step ⟨.eval .empty, frames, c, tr⟩ ⟨.ret .completed, frames, c, tr⟩
  | evalAtomic (a : Act) (eff : StepEffect Err) (frames : List (Frame Act Err))
      (c : Bool) (tr : List Act) :
      (c = false ∨ inCleanupWindow frames = true) →
      Step ⟨.eval (.atomic a eff), frames, c, tr⟩
           ⟨.ret (effectToExit eff), frames, c, tr ++ [a]⟩
  | evalSeq (p q : Plan Act Err) (frames : List (Frame Act Err)) (c : Bool) (tr : List Act) :
      (c = false ∨ inCleanupWindow frames = true) →
      Step ⟨.eval (.seq p q), frames, c, tr⟩ ⟨.eval p, .seqF q :: frames, c, tr⟩
  | evalWhenTrue (t e : Plan Act Err) (frames : List (Frame Act Err)) (c : Bool) (tr : List Act) :
      (c = false ∨ inCleanupWindow frames = true) →
      Step ⟨.eval (.when true t e), frames, c, tr⟩ ⟨.eval t, frames, c, tr⟩
  | evalWhenFalse (t e : Plan Act Err) (frames : List (Frame Act Err)) (c : Bool) (tr : List Act) :
      (c = false ∨ inCleanupWindow frames = true) →
      Step ⟨.eval (.when false t e), frames, c, tr⟩ ⟨.eval e, frames, c, tr⟩
  | evalRecover (b : Plan Act Err) (h : Err → Plan Act Err) (frames : List (Frame Act Err))
      (c : Bool) (tr : List Act) :
      (c = false ∨ inCleanupWindow frames = true) →
      Step ⟨.eval (.recover b h), frames, c, tr⟩ ⟨.eval b, .recoverF h :: frames, c, tr⟩
  | evalEnsure (b cl : Plan Act Err) (frames : List (Frame Act Err)) (c : Bool) (tr : List Act) :
      (c = false ∨ inCleanupWindow frames = true) →
      Step ⟨.eval (.ensure b cl), frames, c, tr⟩ ⟨.eval b, .ensureBodyF cl :: frames, c, tr⟩
  | retSeqCompleted (q : Plan Act Err) (rest : List (Frame Act Err)) (c : Bool) (tr : List Act) :
      Step ⟨.ret .completed, .seqF q :: rest, c, tr⟩ ⟨.eval q, rest, c, tr⟩
  | retSeqAbort (ex : ExitKind Err) (q : Plan Act Err) (rest : List (Frame Act Err))
      (c : Bool) (tr : List Act) :
      ex ≠ .completed →
      Step ⟨.ret ex, .seqF q :: rest, c, tr⟩ ⟨.ret ex, rest, c, tr⟩
  | retRecoverErr (e : Err) (h : Err → Plan Act Err) (rest : List (Frame Act Err))
      (c : Bool) (tr : List Act) :
      Step ⟨.ret (.domainErr e), .recoverF h :: rest, c, tr⟩ ⟨.eval (h e), rest, c, tr⟩
  | retRecoverPass (ex : ExitKind Err) (h : Err → Plan Act Err) (rest : List (Frame Act Err))
      (c : Bool) (tr : List Act) :
      (∀ e, ex ≠ .domainErr e) →
      Step ⟨.ret ex, .recoverF h :: rest, c, tr⟩ ⟨.ret ex, rest, c, tr⟩
  | retEnsureBody (ex : ExitKind Err) (cl : Plan Act Err) (rest : List (Frame Act Err))
      (c : Bool) (tr : List Act) :
      Step ⟨.ret ex, .ensureBodyF cl :: rest, c, tr⟩
           ⟨.eval cl, .ensureCleanupF ex :: rest, c, tr⟩
  | retEnsureCleanup (saved ex : ExitKind Err) (rest : List (Frame Act Err))
      (c : Bool) (tr : List Act) :
      Step ⟨.ret ex, .ensureCleanupF saved :: rest, c, tr⟩
           ⟨.ret (combineEnsureExit saved ex), rest, c, tr⟩

/-- Multi-step execution closure. -/
inductive Steps {Act Err : Type} : Config Act Err → Config Act Err → Prop
  | refl (cfg : Config Act Err) : Steps cfg cfg
  | tail {a b c : Config Act Err} : Steps a b → Step b c → Steps a c

theorem ext_cancel_monotonic {Act Err : Type} {a b : Config Act Err}
    (h : Steps a b) (ha : a.extCancelled = true) : b.extCancelled = true := by
  induction h with
  | refl => exact ha
  | tail _ hstep ih =>
      cases hstep with
      | externalCancel _ _ => rfl
      | _ => exact ih

/-- Invariant: `temporalViolation` is currently active in `ret` or saved in an `ensureCleanupF` frame. -/
def ViolationLive {Act Err : Type} (cfg : Config Act Err) : Prop :=
  cfg.mode = .ret .temporalViolation ∨
    ∃ f ∈ cfg.frames, f = .ensureCleanupF .temporalViolation

private theorem combineEnsureExit_violation_left {Err : Type} (ex : ExitKind Err) :
    combineEnsureExit .temporalViolation ex = .temporalViolation := by
  cases ex <;> rfl

private theorem combineEnsureExit_violation_right {Err : Type} (saved : ExitKind Err) :
    combineEnsureExit saved .temporalViolation = .temporalViolation := by
  cases saved <;> rfl

theorem step_preserves_violation {Act Err : Type} {a b : Config Act Err}
    (hviol : ViolationLive a) (hstep : Step a b) : ViolationLive b := by
  cases hstep with
  | externalCancel _ _ => exact hviol
  | evalCancelled _ frames tr _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · exact Or.inr ⟨.ensureCleanupF .temporalViolation, hf, rfl⟩
  | evalEmpty frames _ _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · exact Or.inr ⟨.ensureCleanupF .temporalViolation, hf, rfl⟩
  | evalAtomic _ _ frames _ _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · exact Or.inr ⟨.ensureCleanupF .temporalViolation, hf, rfl⟩
  | evalSeq _ q frames _ _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · exact Or.inr ⟨.ensureCleanupF .temporalViolation, by simp [hf], rfl⟩
  | evalWhenTrue _ _ frames _ _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · exact Or.inr ⟨.ensureCleanupF .temporalViolation, hf, rfl⟩
  | evalWhenFalse _ _ frames _ _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · exact Or.inr ⟨.ensureCleanupF .temporalViolation, hf, rfl⟩
  | evalRecover _ h frames _ _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · exact Or.inr ⟨.ensureCleanupF .temporalViolation, by simp [hf], rfl⟩
  | evalEnsure _ cl frames _ _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · exact Or.inr ⟨.ensureCleanupF .temporalViolation, by simp [hf], rfl⟩
  | retSeqCompleted _ rest _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · simp at hf
        exact Or.inr ⟨.ensureCleanupF .temporalViolation, hf, rfl⟩
  | retSeqAbort ex q rest _ _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
        exact Or.inl rfl
      · simp at hf
        exact Or.inr ⟨.ensureCleanupF .temporalViolation, hf, rfl⟩
  | retRecoverErr _ _ rest _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
      · simp at hf
        exact Or.inr ⟨.ensureCleanupF .temporalViolation, hf, rfl⟩
  | retRecoverPass ex h rest _ _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
        exact Or.inl rfl
      · simp at hf
        exact Or.inr ⟨.ensureCleanupF .temporalViolation, hf, rfl⟩
  | retEnsureBody ex cl rest _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
        exact Or.inr ⟨.ensureCleanupF .temporalViolation, by simp, rfl⟩
      · simp at hf
        exact Or.inr ⟨.ensureCleanupF .temporalViolation, by simp [hf], rfl⟩
  | retEnsureCleanup saved ex rest _ _ =>
      rcases hviol with hmode | ⟨f, hf, rfl⟩
      · cases hmode
        exact Or.inl (by simp [combineEnsureExit_violation_right])
      · simp at hf
        rcases hf with hsaved | hfRest
        · cases hsaved
          exact Or.inl (by simp [combineEnsureExit_violation_left])
        · exact Or.inr ⟨.ensureCleanupF .temporalViolation, hfRest, rfl⟩

theorem steps_preserve_violation {Act Err : Type} {a b : Config Act Err}
    (hviol : ViolationLive a) (hsteps : Steps a b) : ViolationLive b := by
  induction hsteps with
  | refl => exact hviol
  | tail _ hstep ih => exact step_preserves_violation ih hstep

/-- Neither `recover`, `seq`, nor `ensure` can ever absorb or overwrite `TemporalViolation`. -/
theorem temporal_violation_never_absorbed {Act Err : Type} {a b : Config Act Err}
    (hviol : ViolationLive a) (hsteps : Steps a b) (hsettled : b.frames = []) :
    b.mode = .ret .temporalViolation := by
  have hlive := steps_preserve_violation hviol hsteps
  rcases hlive with hmode | ⟨f, hf, _⟩
  · exact hmode
  · rw [hsettled] at hf
    simp at hf

/-- Mid-flight unwinding across `recoverF` on `.cancelled` never invokes `handler`. -/
theorem recover_never_catches_cancel {Act Err : Type} {h : Err → Plan Act Err}
    {rest : List (Frame Act Err)} {c : Bool} {tr : List Act} {next : Config Act Err}
    (hstep : Step ⟨.ret .cancelled, .recoverF h :: rest, c, tr⟩ next)
    (hnotExt : next.extCancelled = c) :
    next = ⟨.ret .cancelled, rest, c, tr⟩ := by
  cases hstep with
  | externalCancel _ hc =>
      simp at hnotExt
      rw [hnotExt] at hc
      cases hc
  | retRecoverPass => rfl

/-- Left-Zero unwinding across `seqF` on non-completed exit discards `tail`. -/
theorem seq_tail_pruned_on_non_completed {Act Err : Type} {ex : ExitKind Err}
    (hne : ex ≠ .completed) {tail : Plan Act Err} {rest : List (Frame Act Err)}
    {c : Bool} {tr : List Act} {next : Config Act Err}
    (hstep : Step ⟨.ret ex, .seqF tail :: rest, c, tr⟩ next)
    (hnotExt : next.extCancelled = c) :
    next = ⟨.ret ex, rest, c, tr⟩ := by
  cases hstep with
  | externalCancel _ hc =>
      simp at hnotExt
      rw [hnotExt] at hc
      cases hc
  | retSeqCompleted => exact False.elim (hne rfl)
  | retSeqAbort => rfl

/-- Once `ensure` enters `cleanup`, `inCleanupWindow` disables `evalCancelled` even if `extCancelled = true`. -/
theorem ensure_cleanup_uninterruptible {Act Err : Type} (saved : ExitKind Err)
    (rest : List (Frame Act Err)) :
    inCleanupWindow (Act := Act) (.ensureCleanupF saved :: rest) = true := by
  simp [inCleanupWindow]

/-- Nested `ensure (ensure body c1) c2` places inner `c1` cleanup strictly above outer `c2`
    in LIFO frame order so outer settlement cannot bypass inner cleanup. -/
theorem nested_ensure_lifo_order {Act Err : Type} (body c₁ c₂ : Plan Act Err)
    (rest : List (Frame Act Err)) (c : Bool) (hc : c = false ∨ inCleanupWindow rest = true)
    (tr : List Act) :
    ∃ mid₁ mid₂,
      Step ⟨.eval (.ensure (.ensure body c₁) c₂), rest, c, tr⟩ mid₁ ∧
      Step mid₁ mid₂ ∧
      mid₂ = ⟨.eval body, .ensureBodyF c₁ :: .ensureBodyF c₂ :: rest, c, tr⟩ := by
  refine ⟨⟨.eval (.ensure body c₁), .ensureBodyF c₂ :: rest, c, tr⟩,
          ⟨.eval body, .ensureBodyF c₁ :: .ensureBodyF c₂ :: rest, c, tr⟩,
          .evalEnsure (.ensure body c₁) c₂ rest c tr hc,
          .evalEnsure body c₁ (.ensureBodyF c₂ :: rest) c tr ?_,
          rfl⟩
  rcases hc with rfl | hwin
  · exact Or.inl rfl
  · refine Or.inr ?_
    simp [inCleanupWindow] at hwin ⊢
    exact hwin

end Verification.StateMachine.SmallStep
