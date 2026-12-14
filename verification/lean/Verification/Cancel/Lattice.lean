/-!
# Cancellation Lattice and Cancel <-> Signal Galois Connection

Models `fp_cancel`'s Boolean cancellation projection (`≡_bool`), recursive
lattice normalizer, and the `toCancelToken -| asSignal` Galois connection
with `fp_signal` (`specs/cancel/core/spec.md`, `specs/algebra/spec.md`).

Hypotheses:
- Pure Boolean trace equivalence (`isCancelled`) modulo `CancelReason` erasure.
- Discrete synchronous signal timeline `Nat → Bool`.
-/

namespace Verification.Cancel

/-- Inductive cancellation lattice expression over atomic sources `ι`. -/
inductive TokenExpr (ι : Type) where
  | never
  | cancelled
  | source (id : ι)
  | any (left right : TokenExpr ι)
  | all (left right : TokenExpr ι)

/-- Boolean cancellation semantics `evalBool e env` under source assignment `env`. -/
def evalBool {ι : Type} (env : ι → Bool) : TokenExpr ι → Bool
  | .never => false
  | .cancelled => true
  | .source id => env id
  | .any l r => evalBool env l || evalBool env r
  | .all l r => evalBool env l && evalBool env r

/-- Recursive lattice normalizer eliminating identities (`never`/`cancelled`) and annihilators. -/
def normalize {ι : Type} : TokenExpr ι → TokenExpr ι
  | .never => .never
  | .cancelled => .cancelled
  | .source id => .source id
  | .any l r =>
      match normalize l, normalize r with
      | .never, r' => r'
      | l', .never => l'
      | .cancelled, _ => .cancelled
      | _, .cancelled => .cancelled
      | l', r' => .any l' r'
  | .all l r =>
      match normalize l, normalize r with
      | .cancelled, r' => r'
      | l', .cancelled => l'
      | .never, _ => .never
      | _, .never => .never
      | l', r' => .all l' r'

theorem any_assoc {ι : Type} (env : ι → Bool) (a b c : TokenExpr ι) :
    evalBool env (.any (.any a b) c) = evalBool env (.any a (.any b c)) := by
  simp [evalBool, Bool.or_assoc]

theorem any_comm {ι : Type} (env : ι → Bool) (a b : TokenExpr ι) :
    evalBool env (.any a b) = evalBool env (.any b a) := by
  simp [evalBool, Bool.or_comm]

theorem any_idem {ι : Type} (env : ι → Bool) (a : TokenExpr ι) :
    evalBool env (.any a a) = evalBool env a := by
  simp [evalBool]

theorem all_assoc {ι : Type} (env : ι → Bool) (a b c : TokenExpr ι) :
    evalBool env (.all (.all a b) c) = evalBool env (.all a (.all b c)) := by
  simp [evalBool, Bool.and_assoc]

theorem all_comm {ι : Type} (env : ι → Bool) (a b : TokenExpr ι) :
    evalBool env (.all a b) = evalBool env (.all b a) := by
  simp [evalBool, Bool.and_comm]

theorem all_idem {ι : Type} (env : ι → Bool) (a : TokenExpr ι) :
    evalBool env (.all a a) = evalBool env a := by
  simp [evalBool]

theorem any_all_absorb {ι : Type} (env : ι → Bool) (a b : TokenExpr ι) :
    evalBool env (.any a (.all a b)) = evalBool env a := by
  simp [evalBool]
  cases evalBool env a <;> simp

theorem all_any_absorb {ι : Type} (env : ι → Bool) (a b : TokenExpr ι) :
    evalBool env (.all a (.any a b)) = evalBool env a := by
  simp [evalBool]
  cases evalBool env a <;> simp

theorem any_never_id {ι : Type} (env : ι → Bool) (a : TokenExpr ι) :
    evalBool env (.any a .never) = evalBool env a := by
  simp [evalBool]

theorem all_cancelled_id {ι : Type} (env : ι → Bool) (a : TokenExpr ι) :
    evalBool env (.all a .cancelled) = evalBool env a := by
  simp [evalBool]

theorem any_cancelled_annihil {ι : Type} (env : ι → Bool) (a : TokenExpr ι) :
    evalBool env (.any a .cancelled) = true := by
  simp [evalBool]

theorem all_never_annihil {ι : Type} (env : ι → Bool) (a : TokenExpr ι) :
    evalBool env (.all a .never) = false := by
  simp [evalBool]

theorem all_any_distrib {ι : Type} (env : ι → Bool) (a b c : TokenExpr ι) :
    evalBool env (.all a (.any b c)) = evalBool env (.any (.all a b) (.all a c)) := by
  simp [evalBool, Bool.and_or_distrib_left]

theorem any_all_distrib {ι : Type} (env : ι → Bool) (a b c : TokenExpr ι) :
    evalBool env (.any a (.all b c)) = evalBool env (.all (.any a b) (.any a c)) := by
  simp [evalBool, Bool.or_and_distrib_left]

private theorem evalBool_norm_any {ι : Type} (env : ι → Bool) (nl nr : TokenExpr ι) :
    evalBool env
        (match nl, nr with
        | .never, r' => r'
        | l', .never => l'
        | .cancelled, _ => .cancelled
        | _, .cancelled => .cancelled
        | l', r' => .any l' r') =
      (evalBool env nl || evalBool env nr) := by
  cases nl <;> cases nr <;> simp [evalBool]

private theorem evalBool_norm_all {ι : Type} (env : ι → Bool) (nl nr : TokenExpr ι) :
    evalBool env
        (match nl, nr with
        | .cancelled, r' => r'
        | l', .cancelled => l'
        | .never, _ => .never
        | _, .never => .never
        | l', r' => .all l' r') =
      (evalBool env nl && evalBool env nr) := by
  cases nl <;> cases nr <;> simp [evalBool]

/-- Normalizer soundness: simplifying identities/annihilators preserves `evalBool`. -/
theorem normalize_sound {ι : Type} (env : ι → Bool) (e : TokenExpr ι) :
    evalBool env (normalize e) = evalBool env e := by
  induction e with
  | never => rfl
  | cancelled => rfl
  | source _ => rfl
  | any l r ihl ihr =>
      simp only [normalize]
      rw [evalBool_norm_any, ihl, ihr]
      rfl
  | all l r ihl ihr =>
      simp only [normalize]
      rw [evalBool_norm_all, ihl, ihr]
      rfl

/-! ### Cancel <-> Signal Galois Connection -/

/-- A discrete time-varying boolean signal is monotone if `true` latches forever. -/
def isMonotone (s : Nat → Bool) : Prop :=
  ∀ t₁ t₂, t₁ ≤ t₂ → s t₁ = true → s t₂ = true

/-- First-hitting-time closure `Signal<bool> -> CancelToken` (`cancelTokenWhen`). -/
def toCancelToken (p : Nat → Bool) : Nat → Bool
  | 0 => p 0
  | t + 1 => toCancelToken p t || p (t + 1)

/-- Order-preserving embedding `CancelToken -> Signal<bool>` (`asSignal`). -/
def asSignal (m : Nat → Bool) : Nat → Bool := m

theorem toCancelToken_monotone (p : Nat → Bool) : isMonotone (toCancelToken p) := by
  intro t₁ t₂ hle ht1
  induction t₂ with
  | zero =>
      have : t₁ = 0 := Nat.eq_zero_of_le_zero hle
      subst this
      exact ht1
  | succ k ih =>
      cases Nat.eq_or_lt_of_le hle with
      | inl heq =>
          subst heq
          exact ht1
      | inr hlt =>
          have hk : t₁ ≤ k := Nat.le_of_lt_succ hlt
          simp [toCancelToken, ih hk]

theorem galois_extensive (p : Nat → Bool) (t : Nat) :
    p t = true → toCancelToken p t = true := by
  intro hp
  cases t with
  | zero => exact hp
  | succ k => simp [toCancelToken, hp]

theorem galois_retraction (m : Nat → Bool) (hm : isMonotone m) (t : Nat) :
    toCancelToken (asSignal m) t = m t := by
  induction t with
  | zero => rfl
  | succ k ih =>
      simp only [toCancelToken, asSignal] at ih ⊢
      rw [ih]
      cases hmk : m k with
      | false => simp
      | true =>
          have hm1 : m (k + 1) = true := hm k (k + 1) (Nat.le_succ k) hmk
          simp [hm1]

theorem galois_idempotent (p : Nat → Bool) (t : Nat) :
    toCancelToken (asSignal (toCancelToken p)) t = toCancelToken p t :=
  galois_retraction (toCancelToken p) (toCancelToken_monotone p) t

end Verification.Cancel
