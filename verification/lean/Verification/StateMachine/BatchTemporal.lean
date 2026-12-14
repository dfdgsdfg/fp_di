import Verification.Temporal.PastEvaluator

namespace Verification.StateMachine.BatchTemporal

open Verification.Temporal

/-!
Pure Lean 4 cross-boundary metatheory uniting:
- `fp_signal` two-phase `SignalBatch` (`batch_scope.dart`)
- `dangular_state_machine` `StateEmitter` + `ExternalChannelMixin`
  (`state_emitter.dart`, `external_channel_mixin.dart`)
- `temporal_prop_core` `PastEvaluator` (`past_evaluator.dart`)

Proves that staging and async batch aborts never leak to `TemporalMonitor`,
Phase 1a -> Phase 1b commits are tear-free across arbitrary channels,
re-entrant writes during flush isolate to `nextWave`, external events are gated
after cancellation or dispose, and live online monitoring bisimulates
offline trace semantics across arbitrarily interleaved batch + stream traces.
-/

/-- Lifecycle phase matching `CommandStateMachine` (`active -> disposing -> disposed`). -/
inductive Lifecycle : Type where
  | active
  | disposing
  | disposed
  deriving DecidableEq, Repr

/-- Atomic committed observation delivered to `TemporalMonitor` at Phase 1b or stream boundary. -/
structure Snapshot (Ch Val ExtEv : Type) : Type where
  channels : Ch → Val
  extEvent : Option ExtEv

/-- Atomic Phase 1a overlay of staged writes onto committed channel values. -/
def applyStaged {Ch Val : Type} (committed : Ch → Val) (staged : Ch → Option Val) :
    Ch → Val :=
  fun ch =>
    match staged ch with
    | some v => v
    | none => committed ch

/-- Trace view of chronological `obsLog` with fallback `dflt`. -/
def traceOf {α : Type} (dflt : α) (xs : List α) (i : Nat) : α :=
  match xs[i]? with
  | some x => x
  | none => dflt

/-- Unified machine configuration coupling `SignalBatch`, `ExternalChannelMixin`, and `PastEvaluator`. -/
structure BatchMachineState (Ch Val ExtEv : Type) : Type where
  committed : Ch → Val
  staged : Ch → Option Val
  nextWave : Ch → Option Val
  batchDepth : Nat
  isFlushing : Bool
  lifecycle : Lifecycle
  cancelled : Bool
  obsLog : List (Snapshot Ch Val ExtEv)
  pastVerdict : Bool
  pastState : PastState (Snapshot Ch Val ExtEv)

/-- Synchronized initial state before any observations arrive. -/
def initMachineState {Ch Val ExtEv : Type} (e : PastExpr (Snapshot Ch Val ExtEv))
    (initCommitted : Ch → Val) : BatchMachineState Ch Val ExtEv :=
  { committed := initCommitted
    staged := fun _ => none
    nextWave := fun _ => none
    batchDepth := 0
    isFlushing := false
    lifecycle := .active
    cancelled := false
    obsLog := []
    pastVerdict := true
    pastState := initState e }

private def updateCh {Ch Val : Type} [DecidableEq Ch] (f : Ch → Option Val)
    (ch : Ch) (v : Val) : Ch → Option Val :=
  fun x => if x = ch then some v else f x

/-- Phase 1a commit + Phase 1b `PastEvaluator` step upon exiting the outermost batch. -/
def commitWaveState {Ch Val ExtEv : Type} (e : PastExpr (Snapshot Ch Val ExtEv))
    (st : BatchMachineState Ch Val ExtEv) : BatchMachineState Ch Val ExtEv :=
  let committed' := applyStaged st.committed st.staged
  let snap : Snapshot Ch Val ExtEv := ⟨committed', none⟩
  let res := stepExpr e st.pastState snap
  { st with
    committed := committed'
    staged := fun _ => none
    batchDepth := 0
    isFlushing := true
    obsLog := st.obsLog ++ [snap]
    pastVerdict := res.1
    pastState := res.2 }

/-- Promote re-entrant next-wave writes after a flush wave finishes. -/
def finishFlushPromoteState {Ch Val ExtEv : Type} (e : PastExpr (Snapshot Ch Val ExtEv))
    (st : BatchMachineState Ch Val ExtEv) : BatchMachineState Ch Val ExtEv :=
  let committed' := applyStaged st.committed st.nextWave
  let snap : Snapshot Ch Val ExtEv := ⟨committed', none⟩
  let res := stepExpr e st.pastState snap
  { st with
    committed := committed'
    nextWave := fun _ => none
    isFlushing := false
    obsLog := st.obsLog ++ [snap]
    pastVerdict := res.1
    pastState := res.2 }

/-- Deliver an external event/notification snapshot to `obsLog` and `PastEvaluator`. -/
def emitExternalState {Ch Val ExtEv : Type} (e : PastExpr (Snapshot Ch Val ExtEv))
    (st : BatchMachineState Ch Val ExtEv) (ev : ExtEv) : BatchMachineState Ch Val ExtEv :=
  let snap : Snapshot Ch Val ExtEv := ⟨st.committed, some ev⟩
  let res := stepExpr e st.pastState snap
  { st with
    obsLog := st.obsLog ++ [snap]
    pastVerdict := res.1
    pastState := res.2 }

/-- Operational semantics covering `SignalBatch`, `ExternalChannelMixin`, `CancelToken`, and dispose. -/
inductive MachineStep {Ch Val ExtEv : Type} [DecidableEq Ch]
    (e : PastExpr (Snapshot Ch Val ExtEv)) :
    BatchMachineState Ch Val ExtEv → BatchMachineState Ch Val ExtEv → Prop where
  | enterBatch (st : BatchMachineState Ch Val ExtEv) :
      st.isFlushing = false →
      MachineStep e st { st with batchDepth := st.batchDepth + 1 }
  | stageWrite (st : BatchMachineState Ch Val ExtEv) (ch : Ch) (v : Val) :
      0 < st.batchDepth → st.isFlushing = false →
      MachineStep e st { st with staged := updateCh st.staged ch v }
  | stageNextWave (st : BatchMachineState Ch Val ExtEv) (ch : Ch) (v : Val) :
      st.isFlushing = true →
      MachineStep e st { st with nextWave := updateCh st.nextWave ch v }
  | abortAsyncBatch (st : BatchMachineState Ch Val ExtEv) :
      st.batchDepth = 1 → st.isFlushing = false →
      MachineStep e st
        { st with
          batchDepth := 0
          staged := fun _ => none }
  | exitInnerBatch (st : BatchMachineState Ch Val ExtEv) :
      1 < st.batchDepth →
      MachineStep e st { st with batchDepth := st.batchDepth - 1 }
  | commitWave (st : BatchMachineState Ch Val ExtEv) :
      st.batchDepth = 1 → st.isFlushing = false →
      MachineStep e st (commitWaveState e st)
  | finishFlushPromote (st : BatchMachineState Ch Val ExtEv) :
      st.isFlushing = true →
      MachineStep e st (finishFlushPromoteState e st)
  | finishFlushIdle (st : BatchMachineState Ch Val ExtEv) :
      st.isFlushing = true →
      (∀ ch : Ch, st.nextWave ch = none) →
      MachineStep e st { st with isFlushing := false }
  | emitExternal (st : BatchMachineState Ch Val ExtEv) (ev : ExtEv) :
      st.lifecycle = .active → st.cancelled = false → st.isFlushing = false →
      st.batchDepth = 0 →
      MachineStep e st (emitExternalState e st ev)
  | cancelMachine (st : BatchMachineState Ch Val ExtEv) :
      MachineStep e st { st with cancelled := true }
  | beginDispose (st : BatchMachineState Ch Val ExtEv) :
      st.lifecycle = .active →
      MachineStep e st { st with lifecycle := .disposing, cancelled := true }
  | finishDispose (st : BatchMachineState Ch Val ExtEv) :
      st.lifecycle = .disposing →
      MachineStep e st { st with lifecycle := .disposed }

/-- Multi-step reflexive-transitive closure of `MachineStep`. -/
inductive MachineSteps {Ch Val ExtEv : Type} [DecidableEq Ch]
    (e : PastExpr (Snapshot Ch Val ExtEv)) :
    BatchMachineState Ch Val ExtEv → BatchMachineState Ch Val ExtEv → Prop where
  | refl (s : BatchMachineState Ch Val ExtEv) : MachineSteps e s s
  | tail {s₁ s₂ s₃ : BatchMachineState Ch Val ExtEv} :
      MachineSteps e s₁ s₂ → MachineStep e s₂ s₃ → MachineSteps e s₁ s₃

/-- Staging inside a batch (`enterBatch`, `stageWrite`, `exitInnerBatch`) is completely
    invisible to `committed`, `obsLog`, `pastVerdict`, and `pastState`. -/
theorem staging_invisible_to_monitor {Ch Val ExtEv : Type} [DecidableEq Ch]
    {s s' : BatchMachineState Ch Val ExtEv}
    (hkind : s' = { s with batchDepth := s.batchDepth + 1 } ∨
             (∃ ch v, s' = { s with staged := updateCh s.staged ch v }) ∨
             s' = { s with batchDepth := s.batchDepth - 1 }) :
    s'.committed = s.committed ∧
    s'.obsLog = s.obsLog ∧
    s'.pastVerdict = s.pastVerdict ∧
    s'.pastState = s.pastState := by
  rcases hkind with rfl | ⟨ch, v, rfl⟩ | rfl <;>
    exact ⟨rfl, rfl, rfl, rfl⟩

/-- Aborting an async batch callback (`abortAsyncBatch`) discards all staged writes
    and leaks nothing into `committed`, `obsLog`, `pastVerdict`, or `pastState`. -/
theorem async_batch_abort_no_leak {Ch Val ExtEv : Type}
    (s : BatchMachineState Ch Val ExtEv)
    (h1 : s.batchDepth = 1) (h2 : s.isFlushing = false) :
    let s' : BatchMachineState Ch Val ExtEv := { s with batchDepth := 0, staged := fun _ => none }
    (∀ ch, s'.staged ch = none) ∧
    s'.batchDepth = 0 ∧
    s'.committed = s.committed ∧
    s'.obsLog = s.obsLog ∧
    s'.pastVerdict = s.pastVerdict ∧
    s'.pastState = s.pastState := by
  have _ := h1
  have _ := h2
  exact ⟨fun _ => rfl, rfl, rfl, rfl, rfl, rfl⟩

/-- Cross-channel transactional invariant predicate: atomic wave commit preserves `P`. -/
def AtomicWavePreserves {Ch Val : Type} (P : (Ch → Val) → Prop) : Prop :=
  ∀ (c : Ch → Val) (staged : Ch → Option Val), P c → P (applyStaged c staged)

/-- Tear-freedom theorem: if `P` is preserved across atomic multi-channel commits,
    every snapshot ever observed in `obsLog` across ANY mixed trace of staging,
    aborts, flushes, and external stream events satisfies `P`. -/
theorem commit_wave_tear_free {Ch Val ExtEv : Type} [DecidableEq Ch]
    {e : PastExpr (Snapshot Ch Val ExtEv)} (P : (Ch → Val) → Prop)
    (hpres : AtomicWavePreserves P)
    {s₀ s : BatchMachineState Ch Val ExtEv} (htr : MachineSteps e s₀ s)
    (hP₀ : P s₀.committed) (hLog₀ : ∀ snap ∈ s₀.obsLog, P snap.channels) :
    P s.committed ∧ ∀ snap ∈ s.obsLog, P snap.channels := by
  induction htr with
  | refl => exact ⟨hP₀, hLog₀⟩
  | tail htr' hstep ih =>
      rcases ih with ⟨hPc, hLog⟩
      cases hstep with
      | enterBatch _ => exact ⟨hPc, hLog⟩
      | stageWrite _ _ _ => exact ⟨hPc, hLog⟩
      | stageNextWave _ _ _ => exact ⟨hPc, hLog⟩
      | abortAsyncBatch _ _ => exact ⟨hPc, hLog⟩
      | exitInnerBatch _ => exact ⟨hPc, hLog⟩
      | commitWave _ _ =>
          refine ⟨hpres _ _ hPc, fun snap hs => ?_⟩
          simp only [commitWaveState, List.mem_append, List.mem_cons, List.not_mem_nil,
            or_false] at hs
          rcases hs with hsOld | rfl
          · exact hLog snap hsOld
          · exact hpres _ _ hPc
      | finishFlushPromote _ =>
          refine ⟨hpres _ _ hPc, fun snap hs => ?_⟩
          simp only [finishFlushPromoteState, List.mem_append, List.mem_cons, List.not_mem_nil,
            or_false] at hs
          rcases hs with hsOld | rfl
          · exact hLog snap hsOld
          · exact hpres _ _ hPc
      | finishFlushIdle _ _ => exact ⟨hPc, hLog⟩
      | emitExternal _ _ _ _ _ =>
          refine ⟨hPc, fun snap hs => ?_⟩
          simp only [emitExternalState, List.mem_append, List.mem_cons, List.not_mem_nil,
            or_false] at hs
          rcases hs with hsOld | rfl
          · exact hLog snap hsOld
          · exact hPc
      | cancelMachine => exact ⟨hPc, hLog⟩
      | beginDispose _ => exact ⟨hPc, hLog⟩
      | finishDispose _ => exact ⟨hPc, hLog⟩

/-- Any re-entrant write occurring while `isFlushing = true` isolates exclusively to
    `nextWave` and never mutates the current wave's `committed`, `staged`, or monitor state. -/
theorem reentrant_write_isolated_to_next_wave {Ch Val ExtEv : Type} [DecidableEq Ch]
    (s : BatchMachineState Ch Val ExtEv) (ch : Ch) (v : Val) :
    let s' : BatchMachineState Ch Val ExtEv := { s with nextWave := updateCh s.nextWave ch v }
    s'.nextWave ch = some v ∧
    s'.committed = s.committed ∧
    s'.staged = s.staged ∧
    s'.obsLog = s.obsLog ∧
    s'.pastState = s.pastState := by
  refine ⟨?_, rfl, rfl, rfl, rfl⟩
  simp [updateCh]

/-- Cancellation and disposal gate external streams permanently: once cancelled or
    non-active, NO external event observation can enter `obsLog`, AND cancelled/disposed status is monotonic. -/
theorem external_channel_gated_after_cancel_or_dispose {Ch Val ExtEv : Type} [DecidableEq Ch]
    {e : PastExpr (Snapshot Ch Val ExtEv)} {s s' : BatchMachineState Ch Val ExtEv}
    (hgate : s.cancelled = true ∨ s.lifecycle ≠ .active)
    (hstep : MachineStep e s s') :
    (s'.cancelled = true ∨ s'.lifecycle ≠ .active) ∧
    (∀ snap ∈ s'.obsLog, snap.extEvent.isSome → snap ∈ s.obsLog) := by
  constructor
  · cases hstep with
    | cancelMachine => exact Or.inl rfl
    | beginDispose _ => exact Or.inl rfl
    | finishDispose _ => exact Or.inr (fun h => by cases h)
    | enterBatch _ => exact hgate
    | stageWrite _ _ _ => exact hgate
    | stageNextWave _ _ _ => exact hgate
    | abortAsyncBatch _ _ => exact hgate
    | exitInnerBatch _ => exact hgate
    | commitWave _ _ => exact hgate
    | finishFlushPromote _ => exact hgate
    | finishFlushIdle _ _ => exact hgate
    | emitExternal _ hact hnc _ _ =>
        rcases hgate with hcan | hnact
        · rw [hcan] at hnc
          cases hnc
        · exact False.elim (hnact hact)
  · cases hstep with
    | emitExternal _ hact hnc _ _ =>
        rcases hgate with hcan | hnact
        · rw [hcan] at hnc; cases hnc
        · exact False.elim (hnact hact)
    | commitWave _ _ =>
        intro snap hs hsome
        simp only [commitWaveState, List.mem_append, List.mem_cons, List.not_mem_nil,
          or_false] at hs
        rcases hs with hsOld | rfl
        · exact hsOld
        · simp at hsome
    | finishFlushPromote _ =>
        intro snap hs hsome
        simp only [finishFlushPromoteState, List.mem_append, List.mem_cons, List.not_mem_nil,
          or_false] at hs
        rcases hs with hsOld | rfl
        · exact hsOld
        · simp at hsome
    | enterBatch _ => exact fun _ h _ => h
    | stageWrite _ _ _ => exact fun _ h _ => h
    | stageNextWave _ _ _ => exact fun _ h _ => h
    | abortAsyncBatch _ _ => exact fun _ h _ => h
    | exitInnerBatch _ => exact fun _ h _ => h
    | finishFlushIdle _ _ => exact fun _ h _ => h
    | cancelMachine => exact fun _ h _ => h
    | beginDispose _ => exact fun _ h _ => h
    | finishDispose _ => exact fun _ h _ => h

private theorem runTrace_ext {α : Type} (e : PastExpr α) (σ₁ σ₂ : Nat → α) (n : Nat)
    (hagree : ∀ i : Nat, i ≤ n → σ₁ i = σ₂ i) :
    runTrace e σ₁ n = runTrace e σ₂ n := by
  induction n with
  | zero =>
      simp only [runTrace, hagree 0 (Nat.le_refl 0)]
  | succ k ih =>
      have hk := ih (fun i hi => hagree i (Nat.le_succ_of_le hi))
      simp only [runTrace, hk, hagree (k + 1) (Nat.le_refl (k + 1))]

private theorem traceOf_append_prefix {α : Type} (dflt x : α) (xs : List α) (i : Nat)
    (hi : i < xs.length) :
    traceOf dflt (xs ++ [x]) i = traceOf dflt xs i := by
  simp only [traceOf, List.getElem?_append_left hi]

private theorem traceOf_append_last {α : Type} (dflt x : α) (xs : List α) :
    traceOf dflt (xs ++ [x]) xs.length = x := by
  simp [traceOf]

def MonitorSync {Ch Val ExtEv : Type} (e : PastExpr (Snapshot Ch Val ExtEv))
    (dflt : Snapshot Ch Val ExtEv) (s : BatchMachineState Ch Val ExtEv) : Prop :=
  (s.obsLog = [] → s.pastState = initState e ∧ s.pastVerdict = true) ∧
  (∀ k : Nat, s.obsLog.length = k + 1 →
    (s.pastVerdict, s.pastState) = runTrace e (traceOf dflt s.obsLog) k)

private theorem monitorSync_append {Ch Val ExtEv : Type}
    {e : PastExpr (Snapshot Ch Val ExtEv)} {dflt : Snapshot Ch Val ExtEv}
    {s : BatchMachineState Ch Val ExtEv} (hsync : MonitorSync e dflt s)
    (snap : Snapshot Ch Val ExtEv) :
    let res := stepExpr e s.pastState snap
    MonitorSync e dflt { s with obsLog := s.obsLog ++ [snap], pastVerdict := res.1, pastState := res.2 } := by
  refine ⟨?_, ?_⟩
  · intro hnil
    simp at hnil
  · intro k hk
    simp only [List.length_append, List.length_cons, List.length_nil, Nat.zero_add,
      Nat.add_right_cancel_iff] at hk
    cases hlog : s.obsLog with
    | nil =>
        rw [hlog] at hk
        simp only [List.length_nil] at hk
        subst hk
        rcases hsync.1 hlog with ⟨hpst, _⟩
        simp only [runTrace, List.nil_append]
        have htr0 : traceOf dflt [snap] 0 = snap := by simp [traceOf]
        rw [htr0, hpst]
    | cons x₀ xs =>
        have hlen : s.obsLog.length = xs.length + 1 := by simp [hlog]
        have hkEq : k = xs.length + 1 := by rw [← hk, hlen]
        subst hkEq
        have hprev := hsync.2 xs.length hlen
        have hstEq : s.pastState = (runTrace e (traceOf dflt s.obsLog) xs.length).2 := by
          rw [← hprev]
        have hext : runTrace e (traceOf dflt (s.obsLog ++ [snap])) xs.length =
            runTrace e (traceOf dflt s.obsLog) xs.length := by
          apply runTrace_ext
          intro i hi
          apply traceOf_append_prefix
          omega
        have hlast : traceOf dflt (s.obsLog ++ [snap]) (xs.length + 1) = snap := by
          have := traceOf_append_last dflt snap s.obsLog
          simpa [hlen] using this
        have hexpr : (runTrace e (traceOf dflt (s.obsLog ++ [snap])) (xs.length + 1)) =
            stepExpr e (runTrace e (traceOf dflt (s.obsLog ++ [snap])) xs.length).2
              (traceOf dflt (s.obsLog ++ [snap]) (xs.length + 1)) := rfl
        have hstepEq : (stepExpr e s.pastState snap).1 =
            (runTrace e (traceOf dflt (s.obsLog ++ [snap])) (xs.length + 1)).1 ∧
            (stepExpr e s.pastState snap).2 =
            (runTrace e (traceOf dflt (s.obsLog ++ [snap])) (xs.length + 1)).2 := by
          rw [hexpr, hext, ← hstEq, hlast]
          exact ⟨rfl, rfl⟩
        dsimp only
        rw [hlog] at hstepEq
        exact Prod.ext hstepEq.1 hstepEq.2

/-- End-to-end Bisimulation (`SignalBatch` × `ExternalChannelMixin` × `PastEvaluator`):
    Across ANY arbitrary mixed execution trace starting from `initMachineState`,
    whenever at least one committed or stream observation has occurred,
    `TemporalMonitor`'s live `pastVerdict` equals offline ptLTL `evalTrace`
    over the exact committed snapshot log `s.obsLog`. -/
theorem batch_stream_monitor_bisim {Ch Val ExtEv : Type} [DecidableEq Ch]
    {e : PastExpr (Snapshot Ch Val ExtEv)} (initCommitted : Ch → Val)
    (dflt : Snapshot Ch Val ExtEv) {s : BatchMachineState Ch Val ExtEv}
    (htr : MachineSteps e (initMachineState e initCommitted) s) :
    MonitorSync e dflt s ∧
    ∀ k : Nat, s.obsLog.length = k + 1 →
      s.pastVerdict = evalTrace e (traceOf dflt s.obsLog) k := by
  have hsync0 : MonitorSync e dflt (initMachineState e initCommitted) := by
    refine ⟨fun _ => ⟨rfl, rfl⟩, fun k hk => ?_⟩
    simp [initMachineState] at hk
  have hsync : MonitorSync e dflt s := by
    induction htr with
    | refl => exact hsync0
    | tail _ hstep ih =>
        cases hstep with
        | enterBatch _ => exact ih
        | stageWrite _ _ _ => exact ih
        | stageNextWave _ _ _ => exact ih
        | abortAsyncBatch _ _ => exact ih
        | exitInnerBatch _ => exact ih
        | commitWave _ _ => exact monitorSync_append ih _
        | finishFlushPromote _ => exact monitorSync_append ih _
        | finishFlushIdle _ _ => exact ih
        | emitExternal _ _ _ _ => exact monitorSync_append ih _
        | cancelMachine => exact ih
        | beginDispose _ => exact ih
        | finishDispose _ => exact ih
  refine ⟨hsync, fun k hk => ?_⟩
  have heq := hsync.2 k hk
  have hfst : s.pastVerdict = (runTrace e (traceOf dflt s.obsLog) k).1 :=
    congrArg Prod.fst heq
  rw [hfst]
  exact pastEvaluator_sound e (traceOf dflt s.obsLog) k

end Verification.StateMachine.BatchTemporal
