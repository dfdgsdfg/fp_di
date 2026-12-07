---------------------------- MODULE Differential ----------------------------
(***************************************************************************)
(* Shared reference models for the TLC differential check of the pure-Dart *)
(* ModelChecker (V-T-VR-FM-004).                                           *)
(*                                                                         *)
(* Each model has one state variable `s` and its own Init, Next, and named *)
(* specification. verification/test/tlc_differential_test.dart builds the  *)
(* same state graphs as Dart TemporalModel values, with the same action    *)
(* names, fairness, and property names, and asserts identical verdicts.    *)
(*                                                                         *)
(*   BoundedCounter      safety: Jump reaches 4 and violates LessThan4     *)
(*   RequestLifecycle    BusyResolves fails by stuttering without fairness *)
(*                       and passes under WF(Finish)                       *)
(*   StrongVsWeakFairness  ReachesDone fails under WF(Complete), because   *)
(*                       Complete is disabled in "paused", and passes      *)
(*                       under SF(Complete)                                *)
(*   RetrySelfLoop       ReachesIdle passes under WF(Retry) because        *)
(*                       TLA+ <<Retry>>_s requires state-changing steps    *)
(*                                                                         *)
(* The models use separate specifications so that integer and string      *)
(* states are never compared.                                              *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT CounterMax  \* the counter's upper bound (Dart: guard s < 5)

VARIABLE s

\* ---- BoundedCounter ------------------------------------------------------
CounterInit == s = 0
Inc == s < CounterMax /\ s' = s + 1
Jump == s = 1 /\ s' = 4
CounterNext == Inc \/ Jump
CounterSpec == CounterInit /\ [][CounterNext]_s

CounterTypeOK == s \in 0..CounterMax
LessThan4 == s < 4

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
=============================================================================
