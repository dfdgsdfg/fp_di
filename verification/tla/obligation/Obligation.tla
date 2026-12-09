----------------------------- MODULE Obligation -----------------------------
(***************************************************************************)
(* One liveness obligation of a TemporalMonitor and its timer.             *)
(*                                                                         *)
(* A compiled LeadsTo or Eventually property opens an obligation on a      *)
(* recorded step, resolves it when the target holds, and reports a         *)
(* violation when the step bound, the duration timer, the dispose          *)
(* boundary, or quiescence ends it first. Every way out of an obligation   *)
(* must cancel its timer. Dispose reports an open obligation only when     *)
(* allowDispose is false.                                                  *)
(*                                                                         *)
(* Code correspondence (abstraction map, not a refinement proof), in       *)
(* packages/temporal_prop/lib/src/runtime/temporal_monitor.dart:           *)
(*   Record        _recordStep -> _LeadsToCompiled.evaluate or            *)
(*                 _EventuallyCompiled.evaluate for one snapshot           *)
(*   Open          _LivenessCompiled.openObligation (timer?.cancel, then   *)
(*                 Timer(within) when `within` is set)                     *)
(*   Resolve       _LivenessCompiled.resolveObligation -> clearObligation  *)
(*   StepBound     _LivenessCompiled.checkStepBound (withinSteps)          *)
(*   TimerFire     the Timer callback of _scheduleLivenessTimer            *)
(*   Dispose       TemporalMonitor.onDispose: records the dispose step,    *)
(*                 then cancels the timer and reports unless allowDispose  *)
(*   Quiescence    TemporalMonitor.checkQuiescence                         *)
(*                                                                         *)
(* Dispose is terminal: the host records no step after onDispose. Trigger  *)
(* and target values of each snapshot are chosen freely. `timers` counts   *)
(* the live Dart timers created for this obligation.                       *)
(*                                                                         *)
(* Fault selects at most one deliberate defect (negative controls).        *)
(***************************************************************************)
EXTENDS Integers

CONSTANTS
    MaxSteps,      \* recorded steps before dispose (bound of the search)
    WithinSteps,   \* the withinSteps value when the property sets one
    Kinds,         \* subset of {"leadsTo", "eventually"}
    Bounded,       \* subset of BOOLEAN: whether withinSteps is set
    Timed,         \* subset of BOOLEAN: whether `within` is set
    AllowDispose,  \* subset of BOOLEAN: the property's allowDispose
    Fault          \* "none" or one deliberate defect below

Faults == {
    "none",
    "LeakTimerOnResolve",  \* resolveObligation does not cancel the timer
    "LeakTimerOnDispose",  \* onDispose clears the obligation, not the timer
    "IgnoreStrongDispose"  \* onDispose treats allowDispose=false as true
}

ASSUME Fault \in Faults
ASSUME MaxSteps \in Nat /\ WithinSteps \in Nat
ASSUME Kinds \subseteq {"leadsTo", "eventually"}

Reasons == {"steps", "timer", "dispose", "quiescence"}

VARIABLES
    kind,              \* the compiled property: "leadsTo" | "eventually"
    bounded,           \* withinSteps is set
    timed,             \* within is set
    allowDispose,      \* the property's allowDispose
    ob,                \* the obligation: pending, openedAt, timers, satisfied
    step,              \* the next step index (_stepIndex)
    disposed,          \* onDispose ran
    reports,           \* the reasons of the violations reported so far
    pendingAtDispose   \* ghost: the obligation was open at the dispose check

cfg == <<kind, bounded, timed, allowDispose>>
vars == <<kind, bounded, timed, allowDispose, ob, step, disposed, reports,
          pendingAtDispose>>

Obligations == [pending : BOOLEAN, openedAt : -1..(MaxSteps + 1),
                timers : 0..2, satisfied : BOOLEAN]

TypeOK ==
    /\ kind \in Kinds
    /\ bounded \in BOOLEAN
    /\ timed \in BOOLEAN
    /\ allowDispose \in BOOLEAN
    /\ ob \in Obligations
    /\ step \in 0..(MaxSteps + 1)
    /\ disposed \in BOOLEAN
    /\ reports \subseteq Reasons
    /\ pendingAtDispose \in BOOLEAN

Init ==
    /\ kind \in Kinds
    /\ bounded \in Bounded
    /\ timed \in Timed
    /\ allowDispose \in AllowDispose
    /\ ob = [pending |-> FALSE, openedAt |-> -1, timers |-> 0,
             satisfied |-> FALSE]
    /\ step = 0
    /\ disposed = FALSE
    /\ reports = {}
    /\ pendingAtDispose = FALSE

\* ---- Obligation operations (pure, on a record o) -------------------------

\* clearObligation: _pending = false, _openedAtStep = -1, cancelTimer().
Clear(o) == [o EXCEPT !.pending = FALSE, !.openedAt = -1, !.timers = 0]

\* openObligation: no-op while pending; otherwise cancel the old timer and
\* schedule one new timer when `within` is set.
Open(o, i) ==
    IF o.pending THEN o
    ELSE [o EXCEPT !.pending = TRUE, !.openedAt = i,
                   !.timers = IF timed THEN 1 ELSE @]

Resolve(o) ==
    IF ~o.pending THEN o
    ELSE IF Fault = "LeakTimerOnResolve"
         THEN [o EXCEPT !.pending = FALSE, !.openedAt = -1]
         ELSE Clear(o)

NoReport(o) == [o |-> o, report |-> FALSE]

\* checkStepBound: report and clear when more than withinSteps elapsed.
StepBound(o, i) ==
    IF o.pending /\ bounded /\ i - o.openedAt > WithinSteps
    THEN [o |-> Clear(o), report |-> TRUE]
    ELSE NoReport(o)

\* _LeadsToCompiled.evaluate on one snapshot (disposed=TRUE on Dispose step).
\* StepBound runs BEFORE late resolution; weak dispose short-circuits;
\* no new obligation opens on a disposed snapshot or on the step that violated
\* withinSteps.
EvalLeadsTo(o, i, trig, reach, isDisposed) ==
    IF isDisposed /\ allowDispose THEN NoReport(o)
    ELSE LET sb == StepBound(o, i)
             o1 == sb.o
         IN IF trig
            THEN IF reach
                 THEN [o |-> Resolve(o1), report |-> sb.report]
                 ELSE IF ~isDisposed /\ ~sb.report
                      THEN [o |-> Open(o1, i), report |-> FALSE]
                      ELSE [o |-> o1, report |-> sb.report]
            ELSE IF reach /\ o1.pending
                 THEN [o |-> Resolve(o1), report |-> sb.report]
                 ELSE [o |-> o1, report |-> sb.report]

\* _EventuallyCompiled.evaluate on one snapshot.
EvalEventually(o, i, reach, isDisposed) ==
    IF isDisposed /\ allowDispose THEN NoReport(o)
    ELSE LET sb == StepBound(o, i)
             o1 == sb.o
         IN IF sb.report THEN sb
            ELSE IF o1.satisfied THEN NoReport(o1)
            ELSE IF ~o1.pending
                 THEN IF isDisposed THEN NoReport(o1)
                      ELSE IF reach THEN NoReport([o1 EXCEPT !.satisfied = TRUE])
                      ELSE NoReport(Open(o1, i))
            ELSE IF reach THEN NoReport(Resolve([o1 EXCEPT !.satisfied = TRUE]))
            ELSE NoReport(o1)

Eval(o, i, trig, reach, isDisposed) ==
    IF kind = "leadsTo" THEN EvalLeadsTo(o, i, trig, reach, isDisposed)
    ELSE EvalEventually(o, i, reach, isDisposed)

AddIf(set, cond, reason) == IF cond THEN set \cup {reason} ELSE set

\* ---- Actions --------------------------------------------------------------

\* The host records a state, event, or lifecycle snapshot.
Record ==
    /\ ~disposed
    /\ step < MaxSteps
    /\ \E trig, reach \in BOOLEAN :
         LET r == Eval(ob, step, trig, reach, FALSE) IN
         /\ ob' = r.o
         /\ reports' = AddIf(reports, r.report, "steps")
    /\ step' = step + 1
    /\ UNCHANGED <<cfg, disposed, pendingAtDispose>>

\* The duration timer fires. A timer whose obligation is gone returns.
TimerFire ==
    /\ ob.timers > 0
    /\ ob' = IF ob.pending THEN Clear(ob)
             ELSE [ob EXCEPT !.timers = @ - 1]
    /\ reports' = AddIf(reports, ob.pending, "timer")
    /\ UNCHANGED <<cfg, step, disposed, pendingAtDispose>>

\* onDispose: clear weak obligations first (unless Fault = LeakTimerOnDispose),
\* record the dispose step, then settle any remaining strong obligation.
Dispose ==
    /\ ~disposed
    /\ \E trig, reach \in BOOLEAN :
         LET pre == IF ob.pending /\ allowDispose /\ Fault /= "LeakTimerOnDispose"
                    THEN Clear(ob)
                    ELSE ob
             r == Eval(pre, step, trig, reach, TRUE)
             o == r.o
             strong == ~allowDispose /\ Fault /= "IgnoreStrongDispose"
         IN /\ pendingAtDispose' = o.pending
            /\ ob' = IF ~o.pending THEN o
                     ELSE IF Fault = "LeakTimerOnDispose"
                          THEN [o EXCEPT !.pending = FALSE, !.openedAt = -1]
                          ELSE Clear(o)
            /\ reports' = AddIf(AddIf(reports, r.report, "steps"),
                                o.pending /\ strong, "dispose")
    /\ disposed' = TRUE
    /\ step' = step + 1
    /\ UNCHANGED cfg

\* checkQuiescence with an open obligation.
Quiescence ==
    /\ ob.pending
    /\ ob' = Clear(ob)
    /\ reports' = reports \cup {"quiescence"}
    /\ UNCHANGED <<cfg, step, disposed, pendingAtDispose>>

Next == Record \/ TimerFire \/ Dispose \/ Quiescence

Spec == Init /\ [][Next]_vars

FairSpec ==
    /\ Spec
    /\ WF_vars(Record)
    /\ WF_vars(TimerFire)
    /\ WF_vars(Dispose)

\* ---- Properties -----------------------------------------------------------

\* A live timer always belongs to an open obligation of a live monitor.
NoDanglingTimerAfterResolveOrDispose ==
    ob.timers > 0 => (ob.pending /\ ~disposed)

\* openObligation cancels the previous timer before it schedules a new one.
AtMostOneActiveTimer == ob.timers <= 1

\* Only a property with `within` creates timers.
TimerOnlyWhenTimed == ob.timers > 0 => timed

\* allowDispose=true: dispose never reports the open obligation.
NoFalsePositiveOnWeakDispose == allowDispose => "dispose" \notin reports

\* allowDispose=false: dispose reports an obligation open at dispose.
StrongDisposeDetectsOpenObligation ==
    (disposed /\ ~allowDispose /\ pendingAtDispose) => "dispose" \in reports

\* Every opened obligation is eventually resolved, reported, or disposed.
ObligationEventuallySettles == ob.pending ~> ~ob.pending
=============================================================================
