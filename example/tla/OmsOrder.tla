------------------------------ MODULE OmsOrder ------------------------------
(***************************************************************************)
(* ILLUSTRATIVE EXAMPLE ONLY. This model was invented to demonstrate the  *)
(* method. It is NOT derived from any real OMS code: its states, messages *)
(* and handler rules are generic. Do not treat anything here as a fact    *)
(* about the real system; build the real model from the code (spec/).    *)
(*                                                                         *)
(* One order's lifecycle between the OMS main thread and NSE.             *)
(*                                                                         *)
(*   main --toX--> exchange --toM--> [TCP + RX thread + SPSC ring] --> main *)
(*                                                                         *)
(* The RX thread and the ring are folded into toM: a FIFO that may delay  *)
(* a fact by any amount. That is the "facts, not decisions" boundary: the *)
(* model needs no thread of its own for RX.                               *)
(*                                                                         *)
(* Handle(f) is the contract for step(state, fact) on the main thread.    *)
(* toMT is a second exchange->main stream, used only when                 *)
(* TradesOnSeparateStream = TRUE (e.g. trades taken from another source). *)
(***************************************************************************)
EXTENDS Naturals, Sequences

CONSTANTS
    Orders,                       \* e.g. {o1}
    InitQty,                      \* quantity of the new order
    ModQtys,                      \* quantities a modify may request
    MaxMods,                      \* modifies per order (bounds the model)
    \* --- environment assumptions: what the exchange and plumbing may do ---
    TradesOnSeparateStream,       \* TRUE: fills can overtake confirmations
    AllowUnsolicitedCancel,       \* TRUE: exchange may cancel an open order itself
    \* --- deliberately wrong variants, to see what each assumption buys ---
    BugCancelRejectSetsLive,      \* cancel-reject puts the order back to Live
    BugModRejectRestoresCum,      \* modify-reject restores a pre-modify snapshot
    BugIgnoreFillsWhenTerminal,   \* fills for a finished order are dropped
    BugFilledFromOwnQty,          \* "filled" decided from main's own qty
    BugRiskIgnoresPendingModify   \* risk reserves the old qty while a modify is in flight

Terminal   == {"Filled", "Cancelled", "Rejected"}
MainStates == {"None", "PendingNew", "Live"} \cup Terminal
ExchStates == {"None", "Open"} \cup Terminal
Max2(a, b) == IF a > b THEN a ELSE b
MaxQty     == Max2(InitQty, CHOOSE m \in ModQtys : \A n \in ModQtys : m >= n)

VARIABLES
    mState, mQty, mCum, pending, pendQty, snapCum, modsSent,  \* main's view
    xState, xQty, xCum,                                       \* exchange truth
    toX, toM, toMT                                            \* channels

mainVars == <<mState, mQty, mCum, pending, pendQty, snapCum, modsSent>>
exchVars == <<xState, xQty, xCum>>
vars     == <<mainVars, exchVars, toX, toM, toMT>>

Req(t, o, q)     == [type |-> t, o |-> o, q |-> q]
Fact(t, o, q, l) == [type |-> t, o |-> o, q |-> q, leaves |-> l]

Init ==
    /\ mState   = [o \in Orders |-> "None"]
    /\ mQty     = [o \in Orders |-> 0]
    /\ mCum     = [o \in Orders |-> 0]
    /\ pending  = [o \in Orders |-> "none"]
    /\ pendQty  = [o \in Orders |-> 0]
    /\ snapCum  = [o \in Orders |-> 0]
    /\ modsSent = [o \in Orders |-> 0]
    /\ xState   = [o \in Orders |-> "None"]
    /\ xQty     = [o \in Orders |-> 0]
    /\ xCum     = [o \in Orders |-> 0]
    /\ toX = <<>>
    /\ toM = <<>>
    /\ toMT = <<>>

TypeOK ==
    /\ mState  \in [Orders -> MainStates]
    /\ xState  \in [Orders -> ExchStates]
    /\ pending \in [Orders -> {"none", "new", "mod", "can"}]
    /\ mCum    \in [Orders -> 0..MaxQty]
    /\ xCum    \in [Orders -> 0..MaxQty]

(***************************************************************************)
(* Main thread: requests it decides to send. Their enabling conditions    *)
(* are caller preconditions, i.e. contracts on the send path.             *)
(***************************************************************************)
SendNew(o) ==
    /\ mState[o] = "None"
    /\ mState'  = [mState  EXCEPT ![o] = "PendingNew"]
    /\ mQty'    = [mQty    EXCEPT ![o] = InitQty]
    /\ pending' = [pending EXCEPT ![o] = "new"]
    /\ toX'     = Append(toX, Req("New", o, InitQty))
    /\ UNCHANGED <<mCum, pendQty, snapCum, modsSent, exchVars, toM, toMT>>

SendModify(o, q) ==
    /\ mState[o] = "Live"
    /\ pending[o] = "none"                 \* one request in flight per order
    /\ modsSent[o] < MaxMods
    /\ q /= mQty[o]
    /\ q > mCum[o]
    /\ pending'  = [pending  EXCEPT ![o] = "mod"]
    /\ pendQty'  = [pendQty  EXCEPT ![o] = q]
    /\ snapCum'  = [snapCum  EXCEPT ![o] = mCum[o]]
    /\ modsSent' = [modsSent EXCEPT ![o] = @ + 1]
    /\ toX'      = Append(toX, Req("Mod", o, q))
    /\ UNCHANGED <<mState, mQty, mCum, exchVars, toM, toMT>>

SendCancel(o) ==
    /\ mState[o] = "Live"
    /\ pending[o] = "none"
    /\ pending' = [pending EXCEPT ![o] = "can"]
    /\ toX'     = Append(toX, Req("Can", o, 0))
    /\ UNCHANGED <<mState, mQty, mCum, pendQty, snapCum, modsSent,
                   exchVars, toM, toMT>>

(***************************************************************************)
(* Exchange: everything it may do, within the environment assumptions.    *)
(***************************************************************************)
ExchReceive ==
    /\ toX /= <<>>
    /\ LET r == Head(toX) IN
         CASE r.type = "New" ->
                \/ /\ xState' = [xState EXCEPT ![r.o] = "Open"]
                   /\ xQty'   = [xQty   EXCEPT ![r.o] = r.q]
                   /\ toM'    = Append(toM, Fact("Ack", r.o, r.q, r.q))
                \/ /\ xState' = [xState EXCEPT ![r.o] = "Rejected"]
                   /\ xQty'   = xQty
                   /\ toM'    = Append(toM, Fact("Rej", r.o, 0, 0))
           [] r.type = "Mod" ->
                /\ xState' = xState
                /\ IF xState[r.o] = "Open" /\ r.q > xCum[r.o]
                   THEN \/ /\ xQty' = [xQty EXCEPT ![r.o] = r.q]
                           /\ toM'  = Append(toM, Fact("ModAck", r.o, r.q,
                                                       r.q - xCum[r.o]))
                        \/ /\ xQty' = xQty   \* rejected for its own reasons
                           /\ toM'  = Append(toM, Fact("ModRej", r.o, 0, 0))
                   ELSE /\ xQty' = xQty      \* too late, or below filled qty
                        /\ toM'  = Append(toM, Fact("ModRej", r.o, 0, 0))
           [] r.type = "Can" ->
                /\ xQty' = xQty
                /\ IF xState[r.o] = "Open"
                   THEN /\ xState' = [xState EXCEPT ![r.o] = "Cancelled"]
                        /\ toM'    = Append(toM, Fact("CanAck", r.o, 0, 0))
                   ELSE /\ xState' = xState  \* too late to cancel
                        /\ toM'    = Append(toM, Fact("CanRej", r.o, 0, 0))
    /\ toX' = Tail(toX)
    /\ UNCHANGED <<mainVars, xCum, toMT>>

ExchFill(o, q) ==
    /\ xState[o] = "Open"
    /\ q <= xQty[o] - xCum[o]
    /\ LET left == xQty[o] - xCum[o] - q
           f    == Fact("Fill", o, q, left)
       IN /\ xCum'   = [xCum   EXCEPT ![o] = @ + q]
          /\ xState' = [xState EXCEPT ![o] = IF left = 0 THEN "Filled" ELSE "Open"]
          /\ IF TradesOnSeparateStream
             THEN toMT' = Append(toMT, f) /\ toM' = toM
             ELSE toM'  = Append(toM, f)  /\ toMT' = toMT
    /\ UNCHANGED <<mainVars, xQty, toX>>

ExchUnsolicitedCancel(o) ==
    /\ AllowUnsolicitedCancel
    /\ xState[o] = "Open"
    /\ xState' = [xState EXCEPT ![o] = "Cancelled"]
    /\ toM'    = Append(toM, Fact("UnsolCan", o, 0, 0))
    /\ UNCHANGED <<mainVars, xQty, xCum, toX, toMT>>

(***************************************************************************)
(* Main thread applying one fact: the contract for step().                *)
(***************************************************************************)
Clear(o, kind) == [pending EXCEPT ![o] = IF @ = kind THEN "none" ELSE @]

FillCompletes(o, f) ==
    IF BugFilledFromOwnQty THEN mCum[o] + f.q >= mQty[o] ELSE f.leaves = 0

Handle(f) ==
    LET o == f.o IN
    IF BugIgnoreFillsWhenTerminal /\ f.type = "Fill" /\ mState[o] \in Terminal
    THEN UNCHANGED <<mState, mQty, mCum, pending>>
    ELSE CASE f.type = "Ack" ->
                /\ mState'  = [mState EXCEPT ![o] =
                                 IF @ = "PendingNew" THEN "Live" ELSE @]
                /\ pending' = Clear(o, "new")
                /\ UNCHANGED <<mQty, mCum>>
           [] f.type = "Rej" ->
                /\ mState'  = [mState EXCEPT ![o] = "Rejected"]
                /\ pending' = Clear(o, "new")
                /\ UNCHANGED <<mQty, mCum>>
           [] f.type = "Fill" ->
                /\ mCum'   = [mCum EXCEPT ![o] = @ + f.q]
                /\ mState' = [mState EXCEPT ![o] =
                                IF FillCompletes(o, f) THEN "Filled" ELSE @]
                /\ UNCHANGED <<mQty, pending>>
           [] f.type = "ModAck" ->
                /\ mQty'    = [mQty EXCEPT ![o] = f.q]
                /\ pending' = Clear(o, "mod")
                /\ UNCHANGED <<mState, mCum>>
           [] f.type = "ModRej" ->
                /\ mCum'    = IF BugModRejectRestoresCum
                              THEN [mCum EXCEPT ![o] = snapCum[o]]
                              ELSE mCum
                /\ pending' = Clear(o, "mod")
                /\ UNCHANGED <<mState, mQty>>
           [] f.type = "CanAck" ->
                /\ mState'  = [mState EXCEPT ![o] = "Cancelled"]
                /\ pending' = Clear(o, "can")
                /\ UNCHANGED <<mQty, mCum>>
           [] f.type = "CanRej" ->
                /\ mState'  = IF BugCancelRejectSetsLive
                              THEN [mState EXCEPT ![o] = "Live"]
                              ELSE mState
                /\ pending' = Clear(o, "can")
                /\ UNCHANGED <<mQty, mCum>>
           [] f.type = "UnsolCan" ->
                /\ mState' = [mState EXCEPT ![o] = "Cancelled"]
                /\ UNCHANGED <<mQty, mCum, pending>>

MainApply ==
    /\ toM /= <<>>
    /\ Handle(Head(toM))
    /\ toM' = Tail(toM)
    /\ UNCHANGED <<pendQty, snapCum, modsSent, exchVars, toX, toMT>>

MainApplyTrade ==
    /\ toMT /= <<>>
    /\ Handle(Head(toMT))
    /\ toMT' = Tail(toMT)
    /\ UNCHANGED <<pendQty, snapCum, modsSent, exchVars, toX, toM>>

Next ==
    \/ \E o \in Orders : \/ SendNew(o)
                         \/ SendCancel(o)
                         \/ ExchUnsolicitedCancel(o)
    \/ \E o \in Orders, q \in ModQtys : SendModify(o, q)
    \/ \E o \in Orders, q \in 1..MaxQty : ExchFill(o, q)
    \/ ExchReceive
    \/ MainApply
    \/ MainApplyTrade

Spec == /\ Init
        /\ [][Next]_vars
        /\ WF_vars(ExchReceive)
        /\ WF_vars(MainApply)
        /\ WF_vars(MainApplyTrade)

(***************************************************************************)
(* Properties                                                              *)
(***************************************************************************)
\* Main never counts a fill the exchange didn't do.
NoPhantomFills == \A o \in Orders : mCum[o] <= xCum[o]

\* When main says an order is finished, it is finished at the exchange.
TerminalIsTrue ==
    \A o \in Orders : mState[o] \in Terminal => mState[o] = xState[o]

\* Pre-trade risk: main never understates what can still fill.
MainExposure(o) ==
    IF mState[o] \in Terminal \cup {"None"} THEN 0
    ELSE LET q == IF pending[o] = "mod" /\ ~BugRiskIgnoresPendingModify
                  THEN Max2(mQty[o], pendQty[o])
                  ELSE mQty[o]
         IN IF q > mCum[o] THEN q - mCum[o] ELSE 0

ExposureNeverUnderstated ==
    \A o \in Orders : xState[o] = "Open" => MainExposure(o) >= xQty[o] - xCum[o]

\* Once every message has been delivered, main and the exchange agree.
Quiet == toX = <<>> /\ toM = <<>> /\ toMT = <<>>

AgreeWhenQuiet ==
    Quiet => \A o \in Orders :
                /\ mCum[o] = xCum[o]
                /\ pending[o] = "none"
                /\ \/ mState[o] = "None" /\ xState[o] = "None"
                   \/ mState[o] = "Live" /\ xState[o] = "Open" /\ mQty[o] = xQty[o]
                   \/ mState[o] \in Terminal /\ mState[o] = xState[o]

\* Step properties: checked on every transition.
TerminalIsFinal ==
    [][\A o \in Orders : mState[o] \in Terminal => mState'[o] = mState[o]]_vars

CumNeverDecreases ==
    [][\A o \in Orders : mCum'[o] >= mCum[o]]_vars

\* Liveness: every request is eventually answered and applied.
RequestsResolve ==
    \A o \in Orders : (pending[o] /= "none") ~> (pending[o] = "none")

\* An assertion that looks universal but holds only with one ordered stream:
\* once a fill can overtake a ModAck, main's cum can briefly exceed its qty.
\* Not in the default cfg; run_matrix.py checks it in both environments.
CumWithinQty == \A o \in Orders : mCum[o] <= mQty[o]
=============================================================================
