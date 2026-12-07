---------------------------- MODULE StateMachine ----------------------------
EXTENDS Naturals, Sequences, FiniteSets
CONSTANTS Fault, MaxEvents
VARIABLES policy, nextId, active, queue, submitted, settled, cancelled,
          callbacks, parentCancelled, disposed, staleEmit, disposedEmit
vars == <<policy, nextId, active, queue, submitted, settled, cancelled,
          callbacks, parentCancelled, disposed, staleEmit, disposedEmit>>
Ids == 1..MaxEvents
Init == /\ policy \in {"sequential", "restartable", "droppable"}
        /\ nextId = 1 /\ active = {} /\ queue = <<>>
        /\ submitted = {} /\ settled = {} /\ cancelled = {} /\ callbacks = {}
        /\ parentCancelled = FALSE /\ disposed = FALSE
        /\ staleEmit = FALSE /\ disposedEmit = FALSE
\* One command type; each policy is checked from an initial state.
\* Restart cancels authority synchronously, but a Dart async callback can resume.
Dispatch ==
  /\ nextId <= MaxEvents
  /\ LET id == nextId
         inactive == parentCancelled \/ disposed
         dropping == active # {} /\ policy = "droppable"
         restarting == active # {} /\ policy = "restartable"
     IN /\ submitted' = submitted \cup {id}
        /\ nextId' = nextId + 1
        /\ settled' = IF inactive \/ (dropping /\ Fault # "DropHangsCompleter")
                      THEN settled \cup {id}
                      ELSE IF restarting THEN settled \cup active ELSE settled
        /\ cancelled' = IF restarting THEN cancelled \cup active ELSE cancelled
        /\ active' = IF inactive \/ dropping THEN active
                     ELSE IF policy = "sequential" /\ active # {}
                     THEN active ELSE {id}
        /\ queue' = IF ~inactive /\ policy = "sequential" /\ active # {}
                    THEN Append(queue, id) ELSE queue
        /\ callbacks' = IF inactive \/ dropping \/
                          (policy = "sequential" /\ active # {})
                        THEN callbacks ELSE callbacks \cup {id}
  /\ UNCHANGED <<policy, parentCancelled, disposed, staleEmit, disposedEmit>>
Finish(id) ==
  /\ id \in callbacks
  /\ callbacks' = (callbacks \ {id}) \cup
       (IF id \in active /\ Len(queue) > 0 THEN {Head(queue)} ELSE {})
  /\ settled' = settled \cup {id}
  /\ active' = IF id \in active
                THEN IF Len(queue) > 0 THEN {Head(queue)} ELSE {}
                ELSE active
  /\ queue' = IF id \in active /\ Len(queue) > 0 THEN Tail(queue) ELSE queue
  /\ staleEmit' = (staleEmit \/
       (Fault = "StaleEmit" /\ (id \in cancelled \/ parentCancelled \/ disposed)))
  /\ disposedEmit' = (disposedEmit \/ (Fault = "StaleEmit" /\ disposed))
  /\ UNCHANGED <<policy, nextId, submitted, cancelled, parentCancelled, disposed>>
CancelOrDispose ==
  /\ ~disposed
  /\ \/ /\ ~parentCancelled /\ parentCancelled' = TRUE /\ disposed' = disposed
     \/ /\ disposed' = TRUE /\ parentCancelled' = parentCancelled
  /\ cancelled' = cancelled \cup active
  /\ settled' = submitted
  /\ active' = {} /\ queue' = <<>>
  /\ UNCHANGED <<policy, nextId, submitted, callbacks, staleEmit, disposedEmit>>
Next == Dispatch \/ (\E id \in Ids: Finish(id)) \/ CancelOrDispose
Spec == Init /\ [][Next]_vars
ProgressSpec == Spec /\ WF_vars(Dispatch) /\ (\A id \in Ids: WF_vars(Finish(id)))
TypeOK == /\ nextId \in 1..(MaxEvents + 1)
          /\ active \subseteq Ids /\ queue \in Seq(Ids) /\ Len(queue) <= MaxEvents
          /\ submitted \subseteq Ids /\ settled \subseteq submitted
          /\ cancelled \subseteq Ids /\ callbacks \subseteq Ids
          /\ policy \in {"sequential", "restartable", "droppable"}
          /\ parentCancelled \in BOOLEAN /\ disposed \in BOOLEAN
          /\ staleEmit \in BOOLEAN /\ disposedEmit \in BOOLEAN
NoStaleEmitAfterCancelOrDispose == ~staleEmit
AtMostOneActiveCommand == Cardinality(active) <= 1
NoEmitAfterDispose == ~disposedEmit
AllCompletableEventuallySettle == \A id \in Ids: (id \in submitted) ~> (id \in settled)
=============================================================================
