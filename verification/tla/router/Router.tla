------------------------------- MODULE Router -------------------------------
EXTENDS Naturals, Sequences, FiniteSets
CONSTANTS Fault, MaxEvents
VARIABLES stack, queue, active, nextId, submitted, settled, detached,
          detachedMutation, duplicateAdded
vars == <<stack, queue, active, nextId, submitted, settled, detached,
          detachedMutation, duplicateAdded>>
Ids == 1..MaxEvents
Init == /\ stack = <<"root">> /\ queue = <<>> /\ active = 0 /\ nextId = 1
        /\ submitted = {} /\ settled = {} /\ detached = FALSE
        /\ detachedMutation = FALSE /\ duplicateAdded = FALSE
\* Events accepted before detach retain root-router authority. Only dispatch
\* through an already detached proxy must be a settled no-op.
Enqueue(op, path) ==
  /\ nextId <= MaxEvents
  /\ submitted' = submitted \cup {nextId} /\ nextId' = nextId + 1
  /\ IF detached /\ Fault # "DetachedMutates"
     THEN /\ settled' = settled \cup {nextId} /\ queue' = queue
     ELSE /\ queue' = Append(queue, [id |-> nextId, op |-> op,
                                     path |-> path, late |-> detached])
          /\ settled' = settled
  /\ UNCHANGED <<stack, active, detached, detachedMutation, duplicateAdded>>
Apply ==
  /\ active = 0 /\ Len(queue) > 0 /\ Len(stack) > 0
  /\ LET e == Head(queue)
         push == e.op = "push" /\ stack[Len(stack)] # e.path
         pop == e.op = "pop" /\ (Len(stack) > 1 \/ Fault = "EmptyPop")
         updated == IF push THEN Append(stack, e.path)
                    ELSE IF pop THEN SubSeq(stack, 1, Len(stack)-1) ELSE stack
     IN /\ stack' = updated /\ active' = e.id
        /\ detachedMutation' = (detachedMutation \/ (e.late /\ updated # stack))
        /\ duplicateAdded' = (duplicateAdded \/
             (e.op = "push" /\ e.path = stack[Len(stack)] /\ updated # stack))
  /\ queue' = Tail(queue)
  /\ UNCHANGED <<nextId, submitted, settled, detached>>
Finish == /\ active # 0 /\ settled' = settled \cup {active} /\ active' = 0
          /\ UNCHANGED <<stack, queue, nextId, submitted, detached,
                         detachedMutation, duplicateAdded>>
Detach == /\ ~detached /\ detached' = TRUE
          /\ UNCHANGED <<stack, queue, active, nextId, submitted, settled,
                         detachedMutation, duplicateAdded>>
Next == (\E op \in {"push", "pop"}, path \in {"root", "page"}: Enqueue(op, path))
        \/ Apply \/ Finish \/ Detach
Spec == Init /\ [][Next]_vars
ProgressSpec == Spec /\ WF_vars(Apply) /\ WF_vars(Finish)
TypeOK == /\ stack \in Seq({"root", "page"}) /\ Len(stack) <= MaxEvents + 1
          /\ active \in 0..MaxEvents /\ nextId \in 1..(MaxEvents + 1)
          /\ submitted \subseteq Ids /\ settled \subseteq submitted
          /\ queue \in Seq([id: Ids, op: {"push", "pop"},
                             path: {"root", "page"}, late: BOOLEAN])
          /\ Len(queue) <= MaxEvents /\ detached \in BOOLEAN
          /\ detachedMutation \in BOOLEAN /\ duplicateAdded \in BOOLEAN
StackNeverEmpty == Len(stack) > 0
DetachedProxyNeverMutatesStack == ~detachedMutation
TopDuplicateSuppressed == ~duplicateAdded
AllQueuedRouterEventsSettle == \A id \in Ids: (id \in submitted) ~> (id \in settled)
=============================================================================
