-------------------------- MODULE AdapterLifecycle --------------------------
(***************************************************************************)
(* The Flutter adapter of one TemporalWidgetScope and one                  *)
(* TemporalAsyncZone.                                                      *)
(*                                                                         *)
(* The scope mounts with a TemporalWidgetObserver, builds, changes its     *)
(* param, may retarget to a new host (a new observer), and unmounts. Each  *)
(* build schedules a post-frame callback that can run after its observer   *)
(* was detached. The zone counts the timers it creates; firing and         *)
(* cancelling each settle a timer at most once.                            *)
(*                                                                         *)
(* Code correspondence (abstraction map, not a refinement proof):          *)
(*   packages/temporal_prop_flutter/lib/src/temporal_widget_observer.dart  *)
(*     Mount         _TemporalWidgetScopeState.initState -> attach         *)
(*     BuildStart    onBuildStart + addPostFrameCallback                   *)
(*     BuildEnd      onBuildEnd (persistentCallbacks -> building, or idle) *)
(*     PostFrame(o)  the post-frame callback with its                     *)
(*                   `!_attached || isDisposed` guards (postFrame -> idle) *)
(*     UpdateParam   didUpdateWidget, same host -> onDidUpdateWidget      *)
(*     Retarget      didUpdateWidget, new host -> detach old, attach new  *)
(*     Unmount       _TemporalWidgetScopeState.dispose -> detach          *)
(*   packages/temporal_prop_flutter/lib/src/temporal_async_zone.dart       *)
(*     TimerCreate   createTimer: activeTimers++                           *)
(*     TimerFire(t)  the wrapped callback: settle once, activeTimers--     *)
(*     TimerCancel(t) _TrackedTimer.cancel -> onCancel: settle once        *)
(*                                                                         *)
(* Flutter scheduling is abstracted to these interleaved transitions.     *)
(* `registered` is WidgetsBinding's observer list membership.              *)
(*                                                                         *)
(* Fault selects at most one deliberate defect (negative controls).        *)
(***************************************************************************)
EXTENDS Integers, FiniteSets

CONSTANTS
    NumObservers,  \* observers created by mount and retargets
    MaxBuilds,     \* build() calls of the scope
    MaxTimers,     \* timers created in the zone
    Params,        \* paramKey values
    Fault          \* "none" or one deliberate defect below

Faults == {
    "none",
    "PostFrameAfterDispose",  \* the post-frame callback omits its guards
    "DoubleCancelTimer",      \* onCancel decrements without the settled flag
    "LeakObserverOnDetach"    \* detach does not call removeObserver
}

ASSUME Fault \in Faults
ASSUME NumObservers \in Nat /\ MaxBuilds \in Nat /\ MaxTimers \in Nat

Obs == 1..NumObservers
Tms == 1..MaxTimers
Phases == {"unmounted", "initState", "building", "postFrame", "idle",
           "disposed"}

VARIABLES
    scope,         \* "unmounted" | "mounted" | "disposed"
    current,       \* the scope's observer, 0 when none
    nextObs,       \* the next observer to create
    life,          \* [Obs -> "new" | "attached" | "detached"] (_attached)
    registered,    \* [Obs -> BOOLEAN] in WidgetsBinding's observer list
    phase,         \* [Obs -> Phases] the observer's snapshot render phase
    callbacks,     \* [Obs -> Nat] pending post-frame callbacks
    builds,        \* build() calls so far
    param,         \* the current paramKey
    tstate,        \* [Tms -> "unused" | "active" | "fired" | "canceled"]
    settled,       \* [Tms -> BOOLEAN] the zone's `settled` flag
    activeTimers,  \* the zone's activeTimers counter
    nextTimer      \* the next timer to create

widgetVars == <<scope, current, nextObs, life, registered, phase, callbacks,
                builds, param>>
zoneVars == <<tstate, settled, activeTimers, nextTimer>>
vars == <<widgetVars, zoneVars>>

TypeOK ==
    /\ scope \in {"unmounted", "mounted", "disposed"}
    /\ current \in 0..NumObservers
    /\ nextObs \in 1..(NumObservers + 1)
    /\ life \in [Obs -> {"new", "attached", "detached"}]
    /\ registered \in [Obs -> BOOLEAN]
    /\ phase \in [Obs -> Phases]
    /\ callbacks \in [Obs -> 0..MaxBuilds]
    /\ builds \in 0..MaxBuilds
    /\ param \in Params
    /\ tstate \in [Tms -> {"unused", "active", "fired", "canceled"}]
    /\ settled \in [Tms -> BOOLEAN]
    /\ activeTimers \in Int
    /\ nextTimer \in 1..(MaxTimers + 1)

Init ==
    /\ scope = "unmounted"
    /\ current = 0
    /\ nextObs = 1
    /\ life = [o \in Obs |-> "new"]
    /\ registered = [o \in Obs |-> FALSE]
    /\ phase = [o \in Obs |-> "unmounted"]
    /\ callbacks = [o \in Obs |-> 0]
    /\ builds = 0
    /\ param \in Params
    /\ tstate = [t \in Tms |-> "unused"]
    /\ settled = [t \in Tms |-> FALSE]
    /\ activeTimers = 0
    /\ nextTimer = 1

\* ---- Widget observer ------------------------------------------------------

\* detach: _attached = false, removeObserver, snapshot -> disposed.
KeepRegistered == Fault = "LeakObserverOnDetach"

Mount ==
    /\ scope = "unmounted"
    /\ nextObs <= NumObservers
    /\ scope' = "mounted"
    /\ current' = nextObs
    /\ nextObs' = nextObs + 1
    /\ life' = [life EXCEPT ![nextObs] = "attached"]
    /\ registered' = [registered EXCEPT ![nextObs] = TRUE]
    /\ phase' = [phase EXCEPT ![nextObs] = "initState"]
    /\ UNCHANGED <<callbacks, builds, param, zoneVars>>

BuildStart ==
    /\ scope = "mounted"
    /\ builds < MaxBuilds
    /\ builds' = builds + 1
    /\ phase' = [phase EXCEPT ![current] = "building"]
    /\ callbacks' = [callbacks EXCEPT ![current] = @ + 1]
    /\ UNCHANGED <<scope, current, nextObs, life, registered, param,
                   zoneVars>>

BuildEnd ==
    /\ scope = "mounted"
    /\ phase[current] /= "disposed"
    /\ \E p \in {"building", "idle"} :
         phase' = [phase EXCEPT ![current] = p]
    /\ UNCHANGED <<scope, current, nextObs, life, registered, callbacks,
                   builds, param, zoneVars>>

\* The post-frame callback of an earlier build of observer o.
PostFrame(o) ==
    /\ callbacks[o] > 0
    /\ callbacks' = [callbacks EXCEPT ![o] = @ - 1]
    /\ phase' =
         IF Fault = "PostFrameAfterDispose"
            \/ (life[o] = "attached" /\ phase[o] /= "disposed")
         THEN [phase EXCEPT ![o] = "idle"]  \* postFrame, then idle
         ELSE phase
    /\ UNCHANGED <<scope, current, nextObs, life, registered, builds, param,
                   zoneVars>>

UpdateParam ==
    /\ scope = "mounted"
    /\ \E p \in Params \ {param} : param' = p
    /\ UNCHANGED <<scope, current, nextObs, life, registered, phase,
                   callbacks, builds, zoneVars>>

\* didUpdateWidget with a new host: detach the old observer, attach a new one.
Retarget ==
    /\ scope = "mounted"
    /\ nextObs <= NumObservers
    /\ current' = nextObs
    /\ nextObs' = nextObs + 1
    /\ life' = [life EXCEPT ![current] = "detached", ![nextObs] = "attached"]
    /\ registered' = [registered EXCEPT ![current] = KeepRegistered,
                                        ![nextObs] = TRUE]
    /\ phase' = [phase EXCEPT ![current] = "disposed",
                              ![nextObs] = "initState"]
    /\ UNCHANGED <<scope, callbacks, builds, param, zoneVars>>

Unmount ==
    /\ scope = "mounted"
    /\ scope' = "disposed"
    /\ current' = 0
    /\ life' = [life EXCEPT ![current] = "detached"]
    /\ registered' = [registered EXCEPT ![current] = KeepRegistered]
    /\ phase' = [phase EXCEPT ![current] = "disposed"]
    /\ UNCHANGED <<nextObs, callbacks, builds, param, zoneVars>>

\* ---- Async zone -----------------------------------------------------------

TimerCreate ==
    /\ nextTimer <= MaxTimers
    /\ tstate' = [tstate EXCEPT ![nextTimer] = "active"]
    /\ activeTimers' = activeTimers + 1
    /\ nextTimer' = nextTimer + 1
    /\ UNCHANGED <<settled, widgetVars>>

\* The inner timer fires: settle once, then run the user callback.
TimerFire(t) ==
    /\ tstate[t] = "active"
    /\ tstate' = [tstate EXCEPT ![t] = "fired"]
    /\ settled' = [settled EXCEPT ![t] = TRUE]
    /\ activeTimers' = IF settled[t] THEN activeTimers ELSE activeTimers - 1
    /\ UNCHANGED <<nextTimer, widgetVars>>

\* Timer.cancel(), possibly again or after the timer fired.
TimerCancel(t) ==
    /\ tstate[t] /= "unused"
    /\ tstate' = [tstate EXCEPT ![t] = IF @ = "active" THEN "canceled" ELSE @]
    /\ settled' = [settled EXCEPT ![t] = TRUE]
    /\ activeTimers' =
         IF settled[t] /\ Fault /= "DoubleCancelTimer"
         THEN activeTimers
         ELSE activeTimers - 1
    /\ UNCHANGED <<nextTimer, widgetVars>>

Next ==
    \/ Mount \/ BuildStart \/ BuildEnd \/ UpdateParam \/ Retarget \/ Unmount
    \/ \E o \in Obs : PostFrame(o)
    \/ TimerCreate
    \/ \E t \in Tms : TimerFire(t) \/ TimerCancel(t)

Spec == Init /\ [][Next]_vars

FairSpec ==
    /\ Spec
    /\ \A o \in Obs : WF_vars(PostFrame(o))
    /\ \A t \in Tms : WF_vars(TimerFire(t))

\* ---- Properties -----------------------------------------------------------

\* A detached observer is no longer in WidgetsBinding's observer list, and
\* only an attached observer is in it.
NoObserverLeakAfterDetach ==
    \A o \in Obs : registered[o] <=> life[o] = "attached"

\* A late post-frame callback never updates a detached observer.
NoPostFrameUpdateAfterDispose ==
    \A o \in Obs : life[o] = "detached" => phase[o] = "disposed"

\* activeTimers is never negative and counts exactly the unsettled timers.
TimerCountNonNegativeAndAccurate ==
    /\ activeTimers >= 0
    /\ activeTimers = Cardinality({t \in Tms : tstate[t] = "active"})

\* Pending post-frame callbacks and active timers always drain.
Busy ==
    \/ \E o \in Obs : callbacks[o] > 0
    \/ \E t \in Tms : tstate[t] = "active"
AdapterSettles == Busy ~> ~Busy
=============================================================================
