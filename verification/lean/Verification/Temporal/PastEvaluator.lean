/-!
# PastEvaluator Soundness and Capture/Restore Bisimulation

Models the past-time LTL fragment of `temporal_prop_core`
(`packages/temporal_prop_core/lib/src/runtime/past_evaluator.dart`)
and proves:
1. `pastEvaluator_sound`: online 1-bit state transitions equal denotational
   trace semantics `evalTrace` for arbitrary finite traces.
2. `captureRestore_bisim`: capturing `PastState` at step `k` and resuming
   from `k + 1` matches uninterrupted evaluation from step `0`.
3. `historically_duality` and `once_eq_since_true`: ptLTL operator identities.

Hypotheses: pure atomic predicates (`α → Bool`) evaluated at every step `0..n`.
-/

namespace Verification.Temporal

/-- Past-time LTL formula AST over abstract snapshot type `α`. -/
inductive PastExpr (α : Type) where
  | const (b : Bool)
  | atom (pred : α → Bool)
  | not (p : PastExpr α)
  | and (p q : PastExpr α)
  | or (p q : PastExpr α)
  | implies (p q : PastExpr α)
  | once (p : PastExpr α)
  | historically (p : PastExpr α)
  | previously (p : PastExpr α)
  | since (p q : PastExpr α)

/-- Denotational trace semantics `evalTrace e σ n` at step `n` of trace `σ`. -/
def evalTrace {α : Type} : PastExpr α → (Nat → α) → Nat → Bool
  | .const b, _, _ => b
  | .atom pred, σ, n => pred (σ n)
  | .not p, σ, n => !(evalTrace p σ n)
  | .and p q, σ, n => evalTrace p σ n && evalTrace q σ n
  | .or p q, σ, n => evalTrace p σ n || evalTrace q σ n
  | .implies p q, σ, n => !(evalTrace p σ n) || evalTrace q σ n
  | .once p, σ, 0 => evalTrace p σ 0
  | .once p, σ, n + 1 => evalTrace p σ (n + 1) || evalTrace (.once p) σ n
  | .historically p, σ, 0 => evalTrace p σ 0
  | .historically p, σ, n + 1 => evalTrace p σ (n + 1) && evalTrace (.historically p) σ n
  | .previously _, _, 0 => false
  | .previously p, σ, n + 1 => evalTrace p σ n
  | .since _ q, σ, 0 => evalTrace q σ 0
  | .since p q, σ, n + 1 => evalTrace q σ (n + 1) || (evalTrace p σ (n + 1) && evalTrace (.since p q) σ n)

/-- Online evaluator state mirrored structurally on `PastExpr` (1 bit per past op). -/
inductive PastState (α : Type) where
  | const
  | atom
  | not (s : PastState α)
  | and (s1 s2 : PastState α)
  | or (s1 s2 : PastState α)
  | implies (s1 s2 : PastState α)
  | once (seen : Bool) (s : PastState α)
  | historically (all : Bool) (s : PastState α)
  | previously (prev : Bool) (s : PastState α)
  | since (hold : Bool) (s1 s2 : PastState α)

/-- Initial online state matching `specs/temporal/monitor/spec.md`. -/
def initState {α : Type} : PastExpr α → PastState α
  | .const _ => .const
  | .atom _ => .atom
  | .not p => .not (initState p)
  | .and p q => .and (initState p) (initState q)
  | .or p q => .or (initState p) (initState q)
  | .implies p q => .implies (initState p) (initState q)
  | .once p => .once false (initState p)
  | .historically p => .historically true (initState p)
  | .previously p => .previously false (initState p)
  | .since p q => .since false (initState p) (initState q)

/-- Single-step online evaluation returning `(verdict, nextState)`. -/
def stepExpr {α : Type} : (e : PastExpr α) → PastState α → α → Bool × PastState α
  | .const b, .const, _ => (b, .const)
  | .atom pred, .atom, x => (pred x, .atom)
  | .not p, .not s, x =>
      let (v, s') := stepExpr p s x
      (!v, .not s')
  | .and p q, .and s1 s2, x =>
      let (v1, s1') := stepExpr p s1 x
      let (v2, s2') := stepExpr q s2 x
      (v1 && v2, .and s1' s2')
  | .or p q, .or s1 s2, x =>
      let (v1, s1') := stepExpr p s1 x
      let (v2, s2') := stepExpr q s2 x
      (v1 || v2, .or s1' s2')
  | .implies p q, .implies s1 s2, x =>
      let (v1, s1') := stepExpr p s1 x
      let (v2, s2') := stepExpr q s2 x
      (!v1 || v2, .implies s1' s2')
  | .once p, .once seen s, x =>
      let (v, s') := stepExpr p s x
      let nextSeen := v || seen
      (nextSeen, .once nextSeen s')
  | .historically p, .historically all s, x =>
      let (v, s') := stepExpr p s x
      let nextAll := v && all
      (nextAll, .historically nextAll s')
  | .previously p, .previously prev s, x =>
      let (v, s') := stepExpr p s x
      (prev, .previously v s')
  | .since p q, .since hold s1 s2, x =>
      let (vp, s1') := stepExpr p s1 x
      let (vq, s2') := stepExpr q s2 x
      let nextHold := vq || (vp && hold)
      (nextHold, .since nextHold s1' s2')
  -- Structural mismatch fallback (unreachable for well-shaped `PastState`).
  | e, _, _ => (false, initState e)

/-- Run steps `0..n` starting from `initState e`, returning `(verdict_n, state_n)`. -/
def runTrace {α : Type} (e : PastExpr α) (σ : Nat → α) : Nat → Bool × PastState α
  | 0 => stepExpr e (initState e) (σ 0)
  | n + 1 => stepExpr e (runTrace e σ n).2 (σ (n + 1))

/-- Resume online evaluation for `m + 1` steps from an intermediate `PastState`. -/
def runFrom {α : Type} (e : PastExpr α) (s : PastState α) (σ : Nat → α) (offset : Nat) :
    Nat → Bool × PastState α
  | 0 => stepExpr e s (σ offset)
  | m + 1 => stepExpr e (runFrom e s σ offset m).2 (σ (offset + m + 1))

/-- Well-formedness invariant connecting `PastState` to `PastExpr` at trace index `n`. -/
inductive StateMatches {α : Type} (σ : Nat → α) : Nat → PastExpr α → PastState α → Prop
  | const (n : Nat) (b : Bool) :
      StateMatches σ n (.const b) .const
  | atom (n : Nat) (pred : α → Bool) :
      StateMatches σ n (.atom pred) .atom
  | not {n : Nat} {p : PastExpr α} {s : PastState α} :
      StateMatches σ n p s →
      StateMatches σ n (.not p) (.not s)
  | and {n : Nat} {p q : PastExpr α} {s1 s2 : PastState α} :
      StateMatches σ n p s1 → StateMatches σ n q s2 →
      StateMatches σ n (.and p q) (.and s1 s2)
  | or {n : Nat} {p q : PastExpr α} {s1 s2 : PastState α} :
      StateMatches σ n p s1 → StateMatches σ n q s2 →
      StateMatches σ n (.or p q) (.or s1 s2)
  | implies {n : Nat} {p q : PastExpr α} {s1 s2 : PastState α} :
      StateMatches σ n p s1 → StateMatches σ n q s2 →
      StateMatches σ n (.implies p q) (.implies s1 s2)
  | once {n : Nat} {p : PastExpr α} {seen : Bool} {s : PastState α} :
      StateMatches σ n p s →
      seen = evalTrace (.once p) σ n →
      StateMatches σ n (.once p) (.once seen s)
  | historically {n : Nat} {p : PastExpr α} {all : Bool} {s : PastState α} :
      StateMatches σ n p s →
      all = evalTrace (.historically p) σ n →
      StateMatches σ n (.historically p) (.historically all s)
  | previously {n : Nat} {p : PastExpr α} {prev : Bool} {s : PastState α} :
      StateMatches σ n p s →
      prev = evalTrace p σ n →
      StateMatches σ n (.previously p) (.previously prev s)
  | since {n : Nat} {p q : PastExpr α} {hold : Bool} {s1 s2 : PastState α} :
      StateMatches σ n p s1 → StateMatches σ n q s2 →
      hold = evalTrace (.since p q) σ n →
      StateMatches σ n (.since p q) (.since hold s1 s2)

private theorem stepExpr_init_correct {α : Type} (e : PastExpr α) (σ : Nat → α) :
    (stepExpr e (initState e) (σ 0)).1 = evalTrace e σ 0 ∧
      StateMatches σ 0 e (stepExpr e (initState e) (σ 0)).2 := by
  induction e with
  | const b =>
      refine ⟨?_, .const 0 b⟩
      simp [initState, stepExpr, evalTrace]
  | atom pred =>
      refine ⟨?_, .atom 0 pred⟩
      simp [initState, stepExpr, evalTrace]
  | not p ih =>
      rcases ih with ⟨hv, hm⟩
      simp [initState, stepExpr, evalTrace, hv]
      exact .not hm
  | and p q ihp ihq =>
      rcases ihp with ⟨hvp, hmp⟩
      rcases ihq with ⟨hvq, hmq⟩
      simp [initState, stepExpr, evalTrace, hvp, hvq]
      exact .and hmp hmq
  | or p q ihp ihq =>
      rcases ihp with ⟨hvp, hmp⟩
      rcases ihq with ⟨hvq, hmq⟩
      simp [initState, stepExpr, evalTrace, hvp, hvq]
      exact .or hmp hmq
  | implies p q ihp ihq =>
      rcases ihp with ⟨hvp, hmp⟩
      rcases ihq with ⟨hvq, hmq⟩
      simp [initState, stepExpr, evalTrace, hvp, hvq]
      exact .implies hmp hmq
  | once p ih =>
      rcases ih with ⟨hv, hm⟩
      simp [initState, stepExpr, evalTrace, hv]
      exact .once hm (by simp [evalTrace])
  | historically p ih =>
      rcases ih with ⟨hv, hm⟩
      simp [initState, stepExpr, evalTrace, hv]
      exact .historically hm (by simp [evalTrace])
  | previously p ih =>
      rcases ih with ⟨hv, hm⟩
      simp [initState, stepExpr, evalTrace]
      exact .previously hm hv
  | since p q ihp ihq =>
      rcases ihp with ⟨_, hmp⟩
      rcases ihq with ⟨hvq, hmq⟩
      simp [initState, stepExpr, evalTrace, hvq]
      exact .since hmp hmq (by simp [evalTrace])

private theorem stepExpr_step_correct {α : Type} (e : PastExpr α) (σ : Nat → α) (n : Nat)
    {s : PastState α} (hm : StateMatches σ n e s) :
    (stepExpr e s (σ (n + 1))).1 = evalTrace e σ (n + 1) ∧
      StateMatches σ (n + 1) e (stepExpr e s (σ (n + 1))).2 := by
  induction hm with
  | const b =>
      refine ⟨?_, .const (n + 1) b⟩
      simp [stepExpr, evalTrace]
  | atom pred =>
      refine ⟨?_, .atom (n + 1) pred⟩
      simp [stepExpr, evalTrace]
  | not _ ih =>
      rcases ih with ⟨hv, hm'⟩
      simp [stepExpr, evalTrace, hv]
      exact .not hm'
  | and _ _ ihp ihq =>
      rcases ihp with ⟨hvp, hmp'⟩
      rcases ihq with ⟨hvq, hmq'⟩
      simp [stepExpr, evalTrace, hvp, hvq]
      exact .and hmp' hmq'
  | or _ _ ihp ihq =>
      rcases ihp with ⟨hvp, hmp'⟩
      rcases ihq with ⟨hvq, hmq'⟩
      simp [stepExpr, evalTrace, hvp, hvq]
      exact .or hmp' hmq'
  | implies _ _ ihp ihq =>
      rcases ihp with ⟨hvp, hmp'⟩
      rcases ihq with ⟨hvq, hmq'⟩
      simp [stepExpr, evalTrace, hvp, hvq]
      exact .implies hmp' hmq'
  | once _ hseen ih =>
      rcases ih with ⟨hv, hm'⟩
      simp [stepExpr, evalTrace, hv, hseen]
      exact .once hm' (by simp [evalTrace])
  | historically _ hall ih =>
      rcases ih with ⟨hv, hm'⟩
      simp [stepExpr, evalTrace, hv, hall]
      exact .historically hm' (by simp [evalTrace])
  | previously _ hprev ih =>
      rcases ih with ⟨hv, hm'⟩
      simp [stepExpr, evalTrace, hprev]
      exact .previously hm' hv
  | since _ _ hhold ihp ihq =>
      rcases ihp with ⟨hvp, hmp'⟩
      rcases ihq with ⟨hvq, hmq'⟩
      simp [stepExpr, evalTrace, hvp, hvq, hhold]
      exact .since hmp' hmq' (by simp [evalTrace])

private theorem runTrace_invariant {α : Type} (e : PastExpr α) (σ : Nat → α) (n : Nat) :
    (runTrace e σ n).1 = evalTrace e σ n ∧ StateMatches σ n e (runTrace e σ n).2 := by
  induction n with
  | zero =>
      exact stepExpr_init_correct e σ
  | succ k ih =>
      exact stepExpr_step_correct e σ k ih.2

/-- Soundness: online 1-bit `runTrace` equals denotational `evalTrace` at every step `n`. -/
theorem pastEvaluator_sound {α : Type} (e : PastExpr α) (σ : Nat → α) (n : Nat) :
    (runTrace e σ n).1 = evalTrace e σ n :=
  (runTrace_invariant e σ n).1

/-- Capture/restore bisimulation: resuming from captured state at `k` matches `runTrace` at `k + 1 + m`. -/
theorem captureRestore_bisim {α : Type} (e : PastExpr α) (σ : Nat → α) (k m : Nat) :
    runFrom e (runTrace e σ k).2 σ (k + 1) m = runTrace e σ (k + 1 + m) := by
  induction m with
  | zero =>
      simp [runFrom, runTrace]
  | succ m' ih =>
      simp [runFrom, runTrace, ih, Nat.add_assoc]

/-- Duality: `historically P ≡ ¬ once (¬ P)` across all finite traces. -/
theorem historically_duality {α : Type} (p : PastExpr α) (σ : Nat → α) (n : Nat) :
    evalTrace (.historically p) σ n = evalTrace (.not (.once (.not p))) σ n := by
  induction n with
  | zero =>
      simp [evalTrace]
  | succ k ih =>
      simp [evalTrace] at ih ⊢
      rw [ih]

/-- Reduction: `once P ≡ since true P` across all finite traces. -/
theorem once_eq_since_true {α : Type} (p : PastExpr α) (σ : Nat → α) (n : Nat) :
    evalTrace (.once p) σ n = evalTrace (.since (.const true) p) σ n := by
  induction n with
  | zero =>
      simp [evalTrace]
  | succ k ih =>
      simp [evalTrace, ih]

end Verification.Temporal
