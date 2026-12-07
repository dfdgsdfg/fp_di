------------------------------- MODULE Overlay ------------------------------
EXTENDS Naturals, Sequences, FiniteSets
CONSTANTS Fault, MaxRoutes
VARIABLES pending, active, issued, settled, removed, alive, disposed,
          persistentConsumed, blockingMissed
vars == <<pending, active, issued, settled, removed, alive, disposed,
          persistentConsumed, blockingMissed>>
Ids == 1..MaxRoutes
\* Route 1 targets a page; route 2 is app-wide. Lower priorities win.
Priority(id) == IF id = 1 THEN 1 ELSE 0
Init == /\ pending = <<>> /\ active = {} /\ issued = {} /\ settled = {}
        /\ removed = {} /\ alive = TRUE /\ disposed = FALSE
        /\ persistentConsumed = FALSE /\ blockingMissed = FALSE
Enqueue(id) ==
  /\ id \notin issued
  /\ issued' = issued \cup {id}
  /\ IF disposed
     THEN /\ settled' = settled \cup {id} /\ removed' = removed \cup {id}
          /\ UNCHANGED <<pending, active>>
     ELSE /\ IF active = {} /\ pending = <<>>
             THEN /\ active' = {id} /\ pending' = pending
             ELSE /\ pending' = Append(pending, id) /\ active' = active
          /\ UNCHANGED <<settled, removed>>
  /\ UNCHANGED <<alive, disposed, persistentConsumed, blockingMissed>>
Promote ==
  /\ active = {} /\ Len(pending) > 0 /\ ~disposed
  /\ LET best == CHOOSE i \in 1..Len(pending):
          \A j \in 1..Len(pending):
            Priority(pending[i]) < Priority(pending[j]) \/
            (Priority(pending[i]) = Priority(pending[j]) /\ i <= j)
     IN /\ active' = {pending[best]}
        /\ pending' = SubSeq(pending, 1, best-1) \o
                       SubSeq(pending, best+1, Len(pending))
  /\ UNCHANGED <<issued, settled, removed, alive, disposed,
                 persistentConsumed, blockingMissed>>
\* A dead page target is dismissed inline. Its future advances the scheduler.
Dismiss ==
  /\ active # {}
  /\ ~(Fault = "DeadTargetStalls" /\ active = {1} /\ ~alive)
  /\ settled' = settled \cup active /\ removed' = removed \cup active
  /\ active' = {}
  /\ UNCHANGED <<pending, issued, alive, disposed,
                 persistentConsumed, blockingMissed>>
TargetDies == /\ alive /\ alive' = FALSE
              /\ UNCHANGED <<pending, active, issued, settled, removed,
                             disposed, persistentConsumed, blockingMissed>>
ClearOrDispose ==
  /\ ~disposed
  /\ disposed' \in BOOLEAN
  /\ removed' = issued /\ settled' = issued /\ pending' = <<>> /\ active' = {}
  /\ UNCHANGED <<issued, alive, persistentConsumed, blockingMissed>>
\* The top visible lane determines back handling. Blocking modals consume
\* back even when their barriers forbid dismissal; persistent routes do not.
Back(kind, dismissible) ==
  /\ ~disposed
  /\ LET consumed == kind = "modal" \/
                       (Fault = "PersistentConsumesBack" /\ kind = "persistent")
     IN /\ persistentConsumed' = (persistentConsumed \/
                                  (kind = "persistent" /\ consumed))
        /\ blockingMissed' = (blockingMissed \/
                             (kind = "modal" /\ ~dismissible /\ ~consumed))
  /\ UNCHANGED <<pending, active, issued, settled, removed, alive, disposed>>
Next == (\E id \in Ids: Enqueue(id)) \/ Promote \/ Dismiss \/ TargetDies
        \/ ClearOrDispose \/
        (\E k \in {"persistent", "modal"}, d \in BOOLEAN: Back(k, d))
Spec == Init /\ [][Next]_vars
ProgressSpec == Spec /\ WF_vars(Promote) /\ WF_vars(Dismiss)
TypeOK == /\ pending \in Seq(Ids) /\ Len(pending) <= MaxRoutes
          /\ active \subseteq Ids /\ issued \subseteq Ids
          /\ settled \subseteq issued /\ removed \subseteq issued
          /\ alive \in BOOLEAN /\ disposed \in BOOLEAN
          /\ persistentConsumed \in BOOLEAN /\ blockingMissed \in BOOLEAN
AtMostOneScheduledActive == Cardinality(active) <= 1
PersistentNeverConsumesBack == ~persistentConsumed
BlockingModalAlwaysConsumesBack == ~blockingMissed
NoDanglingRouteFutureAfterDismissOrDispose ==
  removed \subseteq settled /\ (disposed => settled = issued)
SchedulerEventuallyDrains == \A id \in Ids: (id \in issued) ~> (id \in settled)
=============================================================================
