----------------------------- MODULE Listenable -----------------------------
(***************************************************************************)
(* Two-phase rank-ordered push-pull engine, ref-counted attach/detach,     *)
(* detached multi-hop memoization, mid-flush pull, re-entrant next-wave    *)
(* scheduling, and exception-safe flush recovery for fp_listenable.        *)
(*                                                                         *)
(* Topology:                                                               *)
(*   Rank 0 (Sources):  S1, S2                                             *)
(*   Rank 1 (Derived):  L = S1 + 1,  R = S1 + S2                           *)
(*   Rank 2 (Derived):  Z = L + R                                          *)
(*                                                                         *)
(* Code correspondence (abstraction map, not a refinement proof):          *)
(*   EnterBatch / ExitBatch     ListenableBatch.run                        *)
(*   WriteSource                BatchValueNotifier.value= / schedule       *)
(*   DisposeSource              BatchValueNotifier.dispose                 *)
(*   Phase1Commit               BatchValueNotifier.flushBatch              *)
(*   StartPhase2 / Phase2Eval   _Scheduler._flushAllWaves / _flushEvaluate *)
(*   MidFlushPullRead           _DerivedValueListenable._pullIfStaleDuringFlush *)
(*   FinishWave                 _Scheduler wave promotion                  *)
(*   FlushAbortException        _Scheduler._flushAllWaves finally cleanup  *)
(*   AddExtListener             _DerivedValueListenable.addListener        *)
(*   RemoveExtListener          _DerivedValueListenable.removeListener     *)
(*   DetachedRead               _DerivedValueListenable._ensureFreshDetached *)
(*                                                                         *)
(* Fault selects at most one deliberate defect (negative controls).        *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS
    MaxVal,         \* source values in 0..MaxVal
    MaxWrites,      \* bound on source writes to keep state space finite
    MaxBatchDepth,  \* bound on ListenableBatch.run nesting depth
    AllowAbort,     \* BOOLEAN: allow FlushAbortException during flush
    Fault           \* "none" or one deliberate defect below

Faults == {
    "none",
    "NoRankOrder",       \* Phase 2 ignores ascending rank order
    "NoDetach",          \* last listener removal leaves parentSubs subscribed
    "DirectParentOnly",  \* detached read checks only direct parent versions
    "FlushInPlace",      \* re-entrant write jumps back to phase1 mid-wave
    "DirtyQueueOnAbort", \* flush exception leaves dirty queues/flags dirty
    "NoPromoteNextWave"  \* FinishWave drops nextWaveSources instead of looping
}

ASSUME Fault \in Faults
ASSUME MaxVal \in Nat /\ MaxVal >= 1
ASSUME MaxWrites \in Nat /\ MaxWrites >= 1
ASSUME MaxBatchDepth \in Nat /\ MaxBatchDepth >= 1
ASSUME AllowAbort \in BOOLEAN

Sources == {"S1", "S2"}
Derived == {"L", "R", "Z"}
Nodes == Sources \cup Derived
MaxDerivedVal == 4 * MaxVal + 1

Rank(n) ==
    CASE n \in Sources -> 0
      [] n \in {"L", "R"} -> 1
      [] OTHER -> 2

Parents(d) ==
    CASE d = "L" -> {"S1"}
      [] d = "R" -> {"S1", "S2"}
      [] OTHER -> {"L", "R"}

Children(n) == {d \in Derived : n \in Parents(d)}

\* Pure mathematical reference value of node n given source map sv.
RefVal(n, sv) ==
    CASE n = "S1" -> sv["S1"]
      [] n = "S2" -> sv["S2"]
      [] n = "L" -> sv["S1"] + 1
      [] n = "R" -> sv["S1"] + sv["S2"]
      [] OTHER -> (sv["S1"] + 1) + (sv["S1"] + sv["S2"])

VARIABLES
    \* Rank-0 sources (BatchValueNotifier)
    srcVal,         \* [Sources -> 0..MaxVal] committed value
    stagedVal,      \* [Sources -> 0..MaxVal] staged value
    hasStaged,      \* [Sources -> BOOLEAN]
    srcVer,         \* [Sources -> 0..MaxWrites]
    disposed,       \* [Sources -> BOOLEAN]
    \* Derived nodes (_DerivedValueListenable)
    extListeners,   \* [Derived -> BOOLEAN] whether >= 1 external listener
    parentSubs,     \* [Derived -> SUBSET Nodes] active upstream subscriptions
    hasValue,       \* [Derived -> BOOLEAN]
    cachedVal,      \* [Derived -> {-1} \cup (0..MaxDerivedVal)]
    derVer,         \* [Derived -> 0..(MaxWrites * 2)]
    lastParentVer,  \* [Derived -> [Nodes -> -1..(MaxWrites * 2)]]
    pendingNotify,  \* [Derived -> BOOLEAN]
    \* Scheduler (_Scheduler)
    batchDepth,     \* 0..MaxBatchDepth
    flushPhase,     \* "idle" | "phase1" | "phase2"
    pendingSources, \* SUBSET Sources
    phase1ToNotify, \* SUBSET Sources (Phase 1a committed, pending Phase 1b notify)
    nextWaveSources,\* SUBSET Sources
    dirtyDerived,   \* SUBSET Derived
    evalCountInWave,\* [Derived -> 0..MaxWrites]
    notifyCountInWave, \* [Derived -> 0..MaxWrites]
    writes,         \* 0..MaxWrites
    \* Verification observers
    glitched,
    readStale,
    aborted,
    sawMidFlushPull,
    sawNextWave,
    sawDetachedMultiHop

vars == <<
    srcVal, stagedVal, hasStaged, srcVer, disposed,
    extListeners, parentSubs, hasValue, cachedVal, derVer,
    lastParentVer, pendingNotify,
    batchDepth, flushPhase, pendingSources, phase1ToNotify, nextWaveSources,
    dirtyDerived, evalCountInWave, notifyCountInWave, writes,
    glitched, readStale, aborted,
    sawMidFlushPull, sawNextWave, sawDetachedMultiHop
>>

\* Effective attachment given an external-listener map ext.
AttachedWith(d, ext) ==
    CASE d = "Z" -> ext["Z"]
      [] d \in {"L", "R"} -> ext[d] \/ ext["Z"]
      [] OTHER -> FALSE

Attached(d) == AttachedWith(d, extListeners)

\* Effective visible value of source s (read-your-own-writes inside batch).
VisibleSrcVal ==
    [s \in Sources |-> IF hasStaged[s] THEN stagedVal[s] ELSE srcVal[s]]

NodeVer(n, sv, dv) ==
    IF n \in Sources THEN sv[n] ELSE dv[n]

\* Recursive bottom-up pull/validation for a subset D of Derived nodes.
\* Returns [hv, cv, dv, lpv, ec, pn] after evaluating stale nodes in D.
EvalOrder == <<"L", "R", "Z">>

RECURSIVE EvalNodes(_, _, _, _, _, _, _, _, _)
EvalNodes(idx, targetSet, stampVersions, curSrc, hv, cv, dv, lpv, ec) ==
    IF idx > 3
    THEN [hv |-> hv, cv |-> cv, dv |-> dv, lpv |-> lpv, ec |-> ec]
    ELSE LET d == EvalOrder[idx]
         IN IF d \notin targetSet
            THEN EvalNodes(idx + 1, targetSet, stampVersions, curSrc,
                           hv, cv, dv, lpv, ec)
            ELSE LET need ==
                         ~hv[d] \/
                         (\E p \in Parents(d) :
                             lpv[d][p] # NodeVer(p, srcVer, dv))
                 IN IF ~need
                    THEN EvalNodes(idx + 1, targetSet, stampVersions, curSrc,
                                   hv, cv, dv, lpv, ec)
                    ELSE LET val ==
                                 CASE d = "L" -> curSrc["S1"] + 1
                                   [] d = "R" -> curSrc["S1"] + curSrc["S2"]
                                   [] OTHER ->
                                      (IF hv["L"] THEN cv["L"] ELSE curSrc["S1"] + 1)
                                      + (IF hv["R"] THEN cv["R"] ELSE curSrc["S1"] + curSrc["S2"])
                             changed == ~hv[d] \/ val # cv[d]
                             hv2 == [hv EXCEPT ![d] = TRUE]
                             cv2 == [cv EXCEPT ![d] = IF changed THEN val ELSE cv[d]]
                             dv2 == [dv EXCEPT ![d] = IF changed THEN dv[d] + 1 ELSE dv[d]]
                             lpv2 == [lpv EXCEPT ![d] =
                                       [p \in Nodes |->
                                         IF stampVersions /\ p \in Parents(d)
                                         THEN NodeVer(p, srcVer, dv)
                                         ELSE -1]]
                             ec2 == [ec EXCEPT ![d] = ec[d] + 1]
                         IN EvalNodes(idx + 1, targetSet, stampVersions, curSrc,
                                      hv2, cv2, dv2, lpv2, ec2)

\* Ancestors of derived node d within Derived, including d.
Closure(d) ==
    CASE d = "Z" -> {"L", "R", "Z"}
      [] OTHER -> {d}

Init ==
    /\ srcVal = [s \in Sources |-> 0]
    /\ stagedVal = [s \in Sources |-> 0]
    /\ hasStaged = [s \in Sources |-> FALSE]
    /\ srcVer = [s \in Sources |-> 0]
    /\ disposed = [s \in Sources |-> FALSE]
    /\ extListeners = [d \in Derived |-> FALSE]
    /\ parentSubs = [d \in Derived |-> {}]
    /\ hasValue = [d \in Derived |-> FALSE]
    /\ cachedVal = [d \in Derived |-> -1]
    /\ derVer = [d \in Derived |-> 0]
    /\ lastParentVer = [d \in Derived |-> [n \in Nodes |-> -1]]
    /\ pendingNotify = [d \in Derived |-> FALSE]
    /\ batchDepth = 0
    /\ flushPhase = "idle"
    /\ pendingSources = {}
    /\ phase1ToNotify = {}
    /\ nextWaveSources = {}
    /\ dirtyDerived = {}
    /\ evalCountInWave = [d \in Derived |-> 0]
    /\ notifyCountInWave = [d \in Derived |-> 0]
    /\ writes = 0
    /\ glitched = FALSE
    /\ readStale = FALSE
    /\ aborted = FALSE
    /\ sawMidFlushPull = FALSE
    /\ sawNextWave = FALSE
    /\ sawDetachedMultiHop = FALSE

\* ---------------------------------------------------------------------------
\* Actions
\* ---------------------------------------------------------------------------

EnterBatch ==
    /\ flushPhase = "idle"
    /\ batchDepth < MaxBatchDepth
    /\ batchDepth' = batchDepth + 1
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        extListeners, parentSubs, hasValue, cachedVal, derVer,
        lastParentVer, pendingNotify,
        flushPhase, pendingSources, phase1ToNotify, nextWaveSources,
        dirtyDerived, evalCountInWave, notifyCountInWave, writes,
        glitched, readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

ExitBatch ==
    /\ flushPhase = "idle"
    /\ batchDepth > 0
    /\ batchDepth' = batchDepth - 1
    /\ IF batchDepth - 1 = 0
       THEN IF pendingSources # {}
            THEN flushPhase' = "phase1"
            ELSE IF dirtyDerived # {}
                 THEN flushPhase' = "phase2"
                 ELSE flushPhase' = flushPhase
       ELSE flushPhase' = flushPhase
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        extListeners, parentSubs, hasValue, cachedVal, derVer,
        lastParentVer, pendingNotify,
        pendingSources, phase1ToNotify, nextWaveSources, dirtyDerived,
        evalCountInWave, notifyCountInWave, writes,
        glitched, readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

WriteSource(s, v) ==
    /\ writes < MaxWrites
    /\ ~disposed[s]
    /\ stagedVal' = [stagedVal EXCEPT ![s] = v]
    /\ hasStaged' = [hasStaged EXCEPT ![s] = TRUE]
    /\ writes' = writes + 1
    /\ IF flushPhase = "idle"
       THEN /\ pendingSources' = pendingSources \cup {s}
            /\ flushPhase' = IF batchDepth = 0 THEN "phase1" ELSE "idle"
            /\ UNCHANGED nextWaveSources
       ELSE IF Fault = "FlushInPlace"
            THEN /\ pendingSources' = pendingSources \cup {s}
                 /\ flushPhase' = "phase1"
                 /\ UNCHANGED nextWaveSources
            ELSE /\ nextWaveSources' = nextWaveSources \cup {s}
                 /\ UNCHANGED <<pendingSources, flushPhase>>
    /\ UNCHANGED <<
        srcVal, srcVer, disposed,
        extListeners, parentSubs, hasValue, cachedVal, derVer,
        lastParentVer, pendingNotify,
        batchDepth, phase1ToNotify, dirtyDerived, evalCountInWave,
        notifyCountInWave, glitched, readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

DisposeSource(s) ==
    /\ ~disposed[s]
    /\ disposed' = [disposed EXCEPT ![s] = TRUE]
    /\ hasStaged' = [hasStaged EXCEPT ![s] = FALSE]
    /\ UNCHANGED <<
        srcVal, stagedVal, srcVer,
        extListeners, parentSubs, hasValue, cachedVal, derVer,
        lastParentVer, pendingNotify,
        batchDepth, flushPhase, pendingSources, phase1ToNotify,
        nextWaveSources, dirtyDerived,
        evalCountInWave, notifyCountInWave, writes,
        glitched, readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

Phase1Commit(s) ==
    /\ flushPhase = "phase1"
    /\ s \in pendingSources
    /\ pendingSources' = pendingSources \ {s}
    /\ IF ~disposed[s] /\ hasStaged[s]
       THEN LET next == stagedVal[s]
                changed == next # srcVal[s]
            IN /\ hasStaged' = [hasStaged EXCEPT ![s] = FALSE]
               /\ IF changed
                  THEN /\ srcVal' = [srcVal EXCEPT ![s] = next]
                       /\ srcVer' = [srcVer EXCEPT ![s] = srcVer[s] + 1]
                       /\ phase1ToNotify' = phase1ToNotify \cup {s}
                  ELSE UNCHANGED <<srcVal, srcVer, phase1ToNotify>>
       ELSE /\ hasStaged' = [hasStaged EXCEPT ![s] = FALSE]
            /\ UNCHANGED <<srcVal, srcVer, phase1ToNotify>>
    /\ UNCHANGED <<
        stagedVal, disposed,
        extListeners, parentSubs, hasValue, cachedVal, derVer,
        lastParentVer, pendingNotify,
        batchDepth, flushPhase, nextWaveSources, dirtyDerived,
        evalCountInWave, notifyCountInWave, writes,
        glitched, readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

Phase1Notify(s) ==
    /\ flushPhase = "phase1"
    /\ pendingSources = {}
    /\ s \in phase1ToNotify
    /\ phase1ToNotify' = phase1ToNotify \ {s}
    /\ dirtyDerived' = dirtyDerived \cup
         {d \in Children(s) : s \in parentSubs[d]}
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        extListeners, parentSubs, hasValue, cachedVal, derVer,
        lastParentVer, pendingNotify,
        batchDepth, flushPhase, pendingSources, nextWaveSources,
        evalCountInWave, notifyCountInWave, writes,
        glitched, readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

StartPhase2 ==
    /\ flushPhase = "phase1"
    /\ pendingSources = {}
    /\ phase1ToNotify = {}
    /\ flushPhase' = "phase2"
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        extListeners, parentSubs, hasValue, cachedVal, derVer,
        lastParentVer, pendingNotify,
        batchDepth, pendingSources, phase1ToNotify, nextWaveSources,
        dirtyDerived, evalCountInWave, notifyCountInWave, writes,
        glitched, readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

\* Mid-flush direct read on an attached node pulls dirty ancestors on demand
\* once all Phase-1 commits have completed (canPullMidFlush).
MidFlushPullRead(d) ==
    /\ (flushPhase = "phase1" /\ pendingSources = {}) \/ flushPhase = "phase2"
    /\ Attached(d)
    /\ LET target == {x \in Closure(d) : Attached(x)}
           res == EvalNodes(1, target, TRUE, srcVal,
                            hasValue, cachedVal, derVer,
                            lastParentVer, evalCountInWave)
           changedSet == {x \in target : res.dv[x] # derVer[x]}
       IN /\ res.ec # evalCountInWave
          /\ hasValue' = res.hv
          /\ cachedVal' = res.cv
          /\ derVer' = res.dv
          /\ lastParentVer' = res.lpv
          /\ evalCountInWave' = res.ec
          /\ pendingNotify' = [x \in Derived |->
                IF x \in changedSet THEN TRUE ELSE pendingNotify[x]]
          /\ dirtyDerived' = dirtyDerived \cup changedSet
          /\ sawMidFlushPull' = TRUE
          /\ glitched' = (glitched \/ ("Z" \in changedSet /\ res.cv["Z"] # RefVal("Z", srcVal)))
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        extListeners, parentSubs,
        batchDepth, flushPhase, pendingSources, phase1ToNotify,
        nextWaveSources, notifyCountInWave, writes,
        readStale, aborted, sawNextWave, sawDetachedMultiHop>>

Phase2Eval(d) ==
    /\ flushPhase = "phase2"
    /\ d \in dirtyDerived
    /\ IF Fault = "NoRankOrder"
       THEN TRUE
       ELSE \A other \in dirtyDerived : Rank(d) <= Rank(other)
    /\ LET rest == dirtyDerived \ {d}
       IN IF ~Attached(d)
          THEN /\ dirtyDerived' = rest
               /\ pendingNotify' = [pendingNotify EXCEPT ![d] = FALSE]
               /\ UNCHANGED <<
                    hasValue, cachedVal, derVer, lastParentVer,
                    evalCountInWave, notifyCountInWave, glitched>>
          ELSE LET target == IF Fault = "NoRankOrder"
                             THEN {d}
                             ELSE {x \in Closure(d) : Attached(x)}
                   res == EvalNodes(1, target, TRUE, srcVal,
                                    hasValue, cachedVal, derVer,
                                    lastParentVer, evalCountInWave)
                   didEval == res.ec[d] > evalCountInWave[d]
                   didChange == pendingNotify[d] \/ (res.dv[d] # derVer[d])
               IN /\ hasValue' = res.hv
                  /\ cachedVal' = res.cv
                  /\ derVer' = res.dv
                  /\ lastParentVer' = res.lpv
                  /\ evalCountInWave' = res.ec
                  /\ pendingNotify' = [pendingNotify EXCEPT ![d] = FALSE]
                  /\ IF didChange
                     THEN /\ notifyCountInWave' = [notifyCountInWave EXCEPT
                                ![d] = notifyCountInWave[d] + 1]
                          /\ dirtyDerived' = rest \cup
                               {c \in Children(d) : d \in parentSubs[c]}
                     ELSE /\ dirtyDerived' = rest
                          /\ UNCHANGED notifyCountInWave
                  /\ glitched' = (glitched \/
                       (d = "Z" /\ (didEval \/ didChange) /\
                        res.cv["Z"] # RefVal("Z", srcVal)))
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        extListeners, parentSubs,
        batchDepth, flushPhase, pendingSources, phase1ToNotify,
        nextWaveSources, writes,
        readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

FinishWave ==
    /\ flushPhase = "phase2"
    /\ dirtyDerived = {}
    /\ evalCountInWave' = [d \in Derived |-> 0]
    /\ notifyCountInWave' = [d \in Derived |-> 0]
    /\ IF nextWaveSources # {} /\ Fault # "NoPromoteNextWave"
       THEN /\ pendingSources' = nextWaveSources
            /\ nextWaveSources' = {}
            /\ flushPhase' = "phase1"
            /\ sawNextWave' = TRUE
       ELSE /\ pendingSources' = {}
            /\ UNCHANGED nextWaveSources
            /\ flushPhase' = "idle"
            /\ UNCHANGED sawNextWave
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        extListeners, parentSubs, hasValue, cachedVal, derVer,
        lastParentVer, pendingNotify,
        batchDepth, phase1ToNotify, dirtyDerived, writes,
        glitched, readStale, aborted,
        sawMidFlushPull, sawDetachedMultiHop>>

FlushAbortException ==
    /\ AllowAbort
    /\ flushPhase \in {"phase1", "phase2"}
    /\ flushPhase' = "idle"
    /\ aborted' = TRUE
    /\ evalCountInWave' = [d \in Derived |-> 0]
    /\ notifyCountInWave' = [d \in Derived |-> 0]
    /\ IF Fault = "DirtyQueueOnAbort"
       THEN UNCHANGED <<hasStaged, pendingSources, phase1ToNotify, nextWaveSources, dirtyDerived, pendingNotify>>
       ELSE /\ hasStaged' = [s \in Sources |-> FALSE]
            /\ pendingSources' = {}
            /\ phase1ToNotify' = {}
            /\ nextWaveSources' = {}
            /\ dirtyDerived' = {}
            /\ pendingNotify' = [d \in Derived |-> FALSE]
    /\ UNCHANGED <<
        srcVal, stagedVal, srcVer, disposed,
        extListeners, parentSubs, hasValue, cachedVal, derVer,
        lastParentVer, batchDepth, writes,
        glitched, readStale,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

AddExtListener(d) ==
    /\ flushPhase = "idle"
    /\ ~extListeners[d]
    /\ LET ext2 == [extListeners EXCEPT ![d] = TRUE]
           anyStaged == \E s \in Sources : hasStaged[s]
           newlyAttached == {x \in Closure(d) : ~Attached(x) /\ AttachedWith(x, ext2)}
           res == EvalNodes(1, newlyAttached, ~anyStaged, VisibleSrcVal,
                            hasValue, cachedVal, derVer,
                            lastParentVer, evalCountInWave)
       IN /\ extListeners' = ext2
          /\ parentSubs' = [x \in Derived |->
                IF x \in newlyAttached THEN Parents(x) ELSE parentSubs[x]]
          /\ hasValue' = res.hv
          /\ cachedVal' = res.cv
          /\ derVer' = res.dv
          /\ lastParentVer' = res.lpv
          /\ dirtyDerived' = IF anyStaged
                             THEN dirtyDerived \cup newlyAttached
                             ELSE dirtyDerived
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        pendingNotify,
        batchDepth, flushPhase, pendingSources, phase1ToNotify,
        nextWaveSources, evalCountInWave, notifyCountInWave, writes,
        glitched, readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

RemoveExtListener(d) ==
    /\ extListeners[d]
    /\ LET ext2 == [extListeners EXCEPT ![d] = FALSE]
           detachedNow == {x \in Derived : Attached(x) /\ ~AttachedWith(x, ext2)}
       IN /\ extListeners' = ext2
          /\ IF Fault = "NoDetach"
             THEN UNCHANGED <<parentSubs, pendingNotify>>
             ELSE /\ parentSubs' = [x \in Derived |->
                        IF x \in detachedNow THEN {} ELSE parentSubs[x]]
                  /\ pendingNotify' = [x \in Derived |->
                        IF x \in detachedNow THEN FALSE ELSE pendingNotify[x]]
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        hasValue, cachedVal, derVer, lastParentVer,
        batchDepth, flushPhase, pendingSources, phase1ToNotify,
        nextWaveSources, dirtyDerived,
        evalCountInWave, notifyCountInWave, writes,
        glitched, readStale, aborted,
        sawMidFlushPull, sawNextWave, sawDetachedMultiHop>>

DetachedRead(d) ==
    /\ flushPhase = "idle"
    /\ batchDepth = 0
    /\ ~Attached(d)
    /\ LET target == IF Fault = "DirectParentOnly" THEN {d} ELSE Closure(d)
           res == EvalNodes(1, target, TRUE, VisibleSrcVal,
                            hasValue, cachedVal, derVer,
                            lastParentVer, evalCountInWave)
           staleNow == res.cv[d] # RefVal(d, VisibleSrcVal)
       IN /\ hasValue' = res.hv
          /\ cachedVal' = res.cv
          /\ derVer' = res.dv
          /\ lastParentVer' = res.lpv
          /\ readStale' = (readStale \/ (~aborted /\ staleNow))
          /\ sawDetachedMultiHop' = (sawDetachedMultiHop \/
                (d = "Z" /\ hasValue["Z"] /\ res.cv["Z"] # cachedVal["Z"]))
    /\ UNCHANGED <<
        srcVal, stagedVal, hasStaged, srcVer, disposed,
        extListeners, parentSubs, pendingNotify,
        batchDepth, flushPhase, pendingSources, phase1ToNotify,
        nextWaveSources, dirtyDerived,
        evalCountInWave, notifyCountInWave, writes,
        glitched, aborted, sawMidFlushPull, sawNextWave>>

Next ==
    \/ EnterBatch
    \/ ExitBatch
    \/ StartPhase2
    \/ FinishWave
    \/ FlushAbortException
    \/ \E s \in Sources :
        \/ \E v \in 0..MaxVal : WriteSource(s, v)
        \/ DisposeSource(s)
        \/ Phase1Commit(s)
        \/ Phase1Notify(s)
    \/ \E d \in Derived :
        \/ MidFlushPullRead(d)
        \/ Phase2Eval(d)
        \/ AddExtListener(d)
        \/ RemoveExtListener(d)
        \/ DetachedRead(d)

Spec == Init /\ [][Next]_vars

FairSpec ==
    /\ Spec
    /\ WF_vars(ExitBatch)
    /\ WF_vars(StartPhase2)
    /\ WF_vars(FinishWave)
    /\ \A s \in Sources : WF_vars(Phase1Commit(s))
    /\ \A s \in Sources : WF_vars(Phase1Notify(s))
    /\ \A d \in Derived : WF_vars(Phase2Eval(d))

(***************************************************************************)
(* Properties                                                              *)
(***************************************************************************)

TypeOK ==
    /\ srcVal \in [Sources -> 0..MaxVal]
    /\ stagedVal \in [Sources -> 0..MaxVal]
    /\ hasStaged \in [Sources -> BOOLEAN]
    /\ srcVer \in [Sources -> 0..MaxWrites]
    /\ disposed \in [Sources -> BOOLEAN]
    /\ extListeners \in [Derived -> BOOLEAN]
    /\ parentSubs \in [Derived -> SUBSET Nodes]
    /\ hasValue \in [Derived -> BOOLEAN]
    /\ cachedVal \in [Derived -> ({-1} \cup (0..MaxDerivedVal))]
    /\ derVer \in [Derived -> 0..(MaxWrites * 4)]
    /\ lastParentVer \in [Derived -> [Nodes -> -1..(MaxWrites * 4)]]
    /\ pendingNotify \in [Derived -> BOOLEAN]
    /\ batchDepth \in 0..MaxBatchDepth
    /\ flushPhase \in {"idle", "phase1", "phase2"}
    /\ pendingSources \subseteq Sources
    /\ phase1ToNotify \subseteq Sources
    /\ nextWaveSources \subseteq Sources
    /\ dirtyDerived \subseteq Derived
    /\ evalCountInWave \in [Derived -> 0..(MaxWrites * 2)]
    /\ notifyCountInWave \in [Derived -> 0..(MaxWrites * 2)]
    /\ writes \in 0..MaxWrites
    /\ glitched \in BOOLEAN
    /\ readStale \in BOOLEAN
    /\ aborted \in BOOLEAN
    /\ sawMidFlushPull \in BOOLEAN
    /\ sawNextWave \in BOOLEAN
    /\ sawDetachedMultiHop \in BOOLEAN

NoGlitch == ~glitched

AtMostOncePerWave ==
    \A d \in Derived : evalCountInWave[d] <= 1 /\ notifyCountInWave[d] <= 1

NoDetachedSubscriptions ==
    \A d \in Derived : ~Attached(d) => parentSubs[d] = {}

AttachedExactSubscriptions ==
    \A d \in Derived : Attached(d) => parentSubs[d] = Parents(d)

AttachedConsistentAtQuiescence ==
    (flushPhase = "idle" /\ batchDepth = 0 /\ ~aborted) =>
        \A d \in Derived : Attached(d) =>
            (hasValue[d] /\ cachedVal[d] = RefVal(d, srcVal))

DetachedReadFresh == ~readStale

SchedulerCleanWhenIdle ==
    (flushPhase = "idle" /\ batchDepth = 0) =>
        (pendingSources = {} /\ phase1ToNotify = {} /\
         nextWaveSources = {} /\ dirtyDerived = {} /\
         \A d \in Derived : ~pendingNotify[d])

\* Temporal liveness under fairness (with AllowAbort = FALSE).
FlushCompletes ==
    []((flushPhase # "idle" \/ nextWaveSources # {}) =>
       <>(flushPhase = "idle" /\ batchDepth = 0 /\
          pendingSources = {} /\ phase1ToNotify = {} /\
          nextWaveSources = {} /\ dirtyDerived = {}))

\* Witnesses proving subtle paths are genuinely explored.
WitnessMidFlushPull == ~sawMidFlushPull
WitnessNextWave == ~sawNextWave
WitnessDetachedMultiHop == ~sawDetachedMultiHop
=============================================================================
