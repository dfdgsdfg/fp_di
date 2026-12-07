----------------------------- MODULE FpDiSession -----------------------------
EXTENDS Naturals
CONSTANT Fault
VARIABLES phase, scope, scopeListenable, detached, badRead, lateMutation
vars == <<phase, scope, scopeListenable, detached, badRead, lateMutation>>
\* One successful open/close cycle. initialize/dispose must eventually return;
\* disposal success and failure both settle the close future in Dart.
Init == /\ phase = "idle" /\ scope = "absent" /\ scopeListenable = "app"
        /\ detached = TRUE /\ badRead = FALSE /\ lateMutation = FALSE
Open == /\ phase = "idle" /\ phase' = "initializing" /\ scope' = "initializing"
        /\ UNCHANGED <<scopeListenable, detached, badRead, lateMutation>>
Publish == /\ phase = "initializing" /\ phase' = "open" /\ scope' = "live"
           /\ scopeListenable' = "session" /\ detached' = FALSE
           /\ UNCHANGED <<badRead, lateMutation>>
\* closeSession's synchronous prefix is atomic with respect to async work.
\* Expose the faulty order as a disposal window so widget reads can interleave.
Close ==
  /\ phase = "open" /\ phase' = "closing" /\ scope' = "disposing"
  /\ scopeListenable' = IF Fault = "DisposeBeforeSwitch" THEN "session" ELSE "app"
  /\ detached' = (Fault # "NoDetach")
  /\ UNCHANGED <<badRead, lateMutation>>
WidgetRead ==
  /\ badRead' = (badRead \/ (scopeListenable = "session" /\ scope # "live"))
  /\ UNCHANGED <<phase, scope, scopeListenable, detached, lateMutation>>
ProxyDispatch ==
  /\ lateMutation' = (lateMutation \/
                      (phase \in {"closing", "closed"} /\ ~detached))
  /\ UNCHANGED <<phase, scope, scopeListenable, detached, badRead>>
FinishClose ==
  /\ phase = "closing" /\ phase' = "closed" /\ scope' = "disposed"
  /\ scopeListenable' = "app"
  /\ UNCHANGED <<detached, badRead, lateMutation>>
Next == Open \/ Publish \/ Close \/ WidgetRead \/ ProxyDispatch \/ FinishClose
Spec == Init /\ [][Next]_vars
ProgressSpec == Spec /\ WF_vars(Publish) /\ WF_vars(FinishClose)
TypeOK == /\ phase \in {"idle", "initializing", "open", "closing", "closed"}
          /\ scope \in {"absent", "initializing", "live", "disposing", "disposed"}
          /\ scopeListenable \in {"app", "session"} /\ detached \in BOOLEAN
          /\ badRead \in BOOLEAN /\ lateMutation \in BOOLEAN
WidgetNeverReadsDisposingScope == ~badRead
NoRouterMutationAfterSessionClose == ~lateMutation
ClosingSessionEventuallyFinishes == (phase = "closing") ~> (phase = "closed")
=============================================================================
