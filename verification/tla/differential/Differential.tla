---------------------------- MODULE Differential ----------------------------
(***************************************************************************)
(* Shared reference models for the TLC differential check of the pure-Dart *)
(* ModelChecker (V-T-VR-FM-004).                                           *)
(*                                                                         *)
(* Each model has one state variable `s` and its own Init, Next, and named *)
(* specification. verification/test/tlc_differential_test.dart builds the  *)
(* same state graphs as Dart TemporalModel values, with the same action    *)
(* names, fairness, constraints, views, symmetry canonicalization,         *)
(* witnesses, and property names, and asserts identical verdicts, state    *)
(* counts, and witness lengths against live TLC 1.7.4.                     *)
(***************************************************************************)
EXTENDS Naturals, TLC

CONSTANTS CounterMax, Workers

VARIABLE s

\* ---- BoundedCounter ------------------------------------------------------
CounterInit == s = 0
Inc == s < CounterMax /\ s' = s + 1
Jump == s = 1 /\ s' = 4
CounterNext == Inc \/ Jump
CounterSpec == CounterInit /\ [][CounterNext]_s

CounterTypeOK == s \in 0..CounterMax
LessThan4 == s < 4
CounterBound == s <= 2
StepFromLt2 == s < 2

\* ---- RequestLifecycle ----------------------------------------------------
RequestInit == s = "idle"
Submit == s = "idle" /\ s' = "busy"
Finish == s = "busy" /\ s' = "idle"
RequestNext == Submit \/ Finish
RequestSpec == RequestInit /\ [][RequestNext]_s
RequestWeakSpec == RequestSpec /\ WF_s(Finish)

RequestTypeOK == s \in {"idle", "busy"}
BusyResolves == (s = "busy") ~> (s = "idle")

\* ---- StrongVsWeakFairness (oscillator) -----------------------------------
OscillatorInit == s = "ready"
Pause == s = "ready" /\ s' = "paused"
Resume == s = "paused" /\ s' = "ready"
Complete == s = "ready" /\ s' = "done"
OscillatorNext == Pause \/ Resume \/ Complete
OscillatorSpec == OscillatorInit /\ [][OscillatorNext]_s
OscillatorWeakSpec ==
    OscillatorSpec /\ WF_s(Complete) /\ WF_s(Pause) /\ WF_s(Resume)
OscillatorStrongSpec ==
    OscillatorSpec /\ SF_s(Complete) /\ WF_s(Pause) /\ WF_s(Resume)

OscillatorTypeOK == s \in {"ready", "paused", "done"}
ReachesDone == <>(s = "done")

\* ---- RetrySelfLoop (TLA+ <<A>>_s state-changing WF semantics) -------------
RetryInit == s = "busy"
Retry == s = "busy" /\ (s' = "busy" \/ s' = "idle")
RetryNext == Retry
RetryWeakSpec == RetryInit /\ [][RetryNext]_s /\ WF_s(Retry)

RetryTypeOK == s \in {"busy", "idle"}
ReachesIdle == <>(s = "idle")

\* ---- DeadlockDetected ----------------------------------------------------
DeadlockInit == s = "init"
DeadlockAdvance == s = "init" /\ s' = "stuck"
DeadlockSpec == DeadlockInit /\ [][DeadlockAdvance]_s
DeadlockTypeOK == s \in {"init", "stuck"}

\* ---- DeadlockFree (terminal state) ---------------------------------------
TermInit == s = "init"
TermNext == (s = "init" /\ s' = "done") \/ (s = "done" /\ UNCHANGED s)
TermSpec == TermInit /\ [][TermNext]_s
TermTypeOK == s \in {"init", "done"}

\* ---- StateView -----------------------------------------------------------
ViewInit == s = <<0, 0>>
ViewStep == s[2] < 3 /\ s' = <<(s[1] + 1) % 3, s[2] + 1>>
ViewSpec == ViewInit /\ [][ViewStep]_s
ViewTypeOK == s[1] \in 0..2 /\ s[2] \in 0..3
OnlyX == s[1]

\* ---- SymmetryReduction ---------------------------------------------------
WorkerSym == Permutations(Workers)
SymInit == s = [w \in Workers |-> "idle"]
SymNext ==
    \E w \in Workers :
        \/ (s[w] = "idle" /\ s' = [s EXCEPT ![w] = "busy"])
        \/ (s[w] = "busy" /\ s' = [s EXCEPT ![w] = "idle"])
SymSpec == SymInit /\ [][SymNext]_s
SymTypeOK == s \in [Workers -> {"idle", "busy"}]

\* ---- WitnessReachable ----------------------------------------------------
WitnessInit == s = 0
WitnessInc == s < CounterMax /\ s' = s + 1
WitnessSpec == WitnessInit /\ [][WitnessInc]_s
WitnessReached3 == s # 3
=============================================================================
