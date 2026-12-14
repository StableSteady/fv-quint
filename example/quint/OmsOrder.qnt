// -*- mode: Bluespec; -*-
/**
 * ILLUSTRATIVE EXAMPLE ONLY. The invented order lifecycle of
 * example/tla/OmsOrder.tla, ported to Quint. It is not derived from any real
 * OMS code; build the real model from the code.
 *
 *   main --toX--> exchange --toM--> [TCP + RX thread + queue] --> main
 *
 * handle(f) is the contract for step(state, fact) on the main thread.
 * toMT is a second exchange->main stream, used only when
 * TradesOnSeparateStream is true.
 *
 * Checked equivalent to the TLA+ version: same state counts (890 / 1,057),
 * same 150-row step() table (tools/compare_step_tables.py), same verdicts on
 * every variant in matrix.json (tools/quint_matrix.py).
 *
 * Try it (npm i -g @informalsystems/quint@0.35.0; Java 21 for the checkers):
 *   quint typecheck OmsOrder.qnt
 *   quint run OmsOrder.qnt --main=CancelRejectBug --invariant=Safety --backend=typescript
 *   quint verify OmsOrder.qnt --backend=tlc --main=OneStream --invariant=Safety
 *   quint verify OmsOrder.qnt --backend=tlc --main=OneStream --invariant=Safety \
 *       --temporal=TerminalIsFinal,CumNeverDecreases,RequestsResolve
 *   quint verify OmsOrder.qnt --main=OneStream --invariant=Safety --max-steps=10   (Apalache)
 */
module OmsOrder {
  // ---- parameters ----
  const Orders: Set[str]
  const InitQty: int
  const ModQtys: Set[int]
  const MaxMods: int
  // environment assumptions: what the exchange and plumbing may do
  const TradesOnSeparateStream: bool
  const AllowUnsolicitedCancel: bool
  // deliberately wrong handler variants
  const BugCancelRejectSetsLive: bool
  const BugModRejectRestoresCum: bool
  const BugIgnoreFillsWhenTerminal: bool
  const BugFilledFromOwnQty: bool
  const BugRiskIgnoresPendingModify: bool

  type Status = NotSent | PendingNew | Live | Open | Filled | Cancelled | Rejected
  type Pending = NoReq | NewReq | ModReq | CanReq
  type ReqKind = New | Mod | Can
  type FactKind = Ack | Rej | ModAck | ModRej | CanAck | CanRej | Fill | UnsolCan
  type Req = { kind: ReqKind, o: str, q: int }
  type Fact = { kind: FactKind, o: str, q: int, leaves: int }

  pure val Terminal = Set(Filled, Cancelled, Rejected)
  pure def max2(a: int, b: int): int = if (a > b) a else b
  pure def fact(k: FactKind, o: str, q: int, l: int): Fact = { kind: k, o: o, q: q, leaves: l }
  pure val MaxQty = ModQtys.fold(InitQty, (acc, q) => max2(acc, q))

  // ---- state ----
  // main thread's view: what step() owns
  var mState: str -> Status
  var mQty: str -> int
  var mCum: str -> int
  var pending: str -> Pending
  var pendQty: str -> int
  var snapCum: str -> int
  var modsSent: str -> int
  // what the exchange actually holds
  var xState: str -> Status
  var xQty: str -> int
  var xCum: str -> int
  // channels
  var toX: List[Req]
  var toM: List[Fact]
  var toMT: List[Fact]

  action keepMain = all {
    mState' = mState, mQty' = mQty, mCum' = mCum, pending' = pending,
    pendQty' = pendQty, snapCum' = snapCum, modsSent' = modsSent,
  }
  action keepExch = all { xState' = xState, xQty' = xQty, xCum' = xCum }

  action init = all {
    mState' = Orders.mapBy(_ => NotSent),
    mQty' = Orders.mapBy(_ => 0),
    mCum' = Orders.mapBy(_ => 0),
    pending' = Orders.mapBy(_ => NoReq),
    pendQty' = Orders.mapBy(_ => 0),
    snapCum' = Orders.mapBy(_ => 0),
    modsSent' = Orders.mapBy(_ => 0),
    xState' = Orders.mapBy(_ => NotSent),
    xQty' = Orders.mapBy(_ => 0),
    xCum' = Orders.mapBy(_ => 0),
    toX' = List(),
    toM' = List(),
    toMT' = List(),
  }

  // ---- main thread: requests it decides to send ----
  action sendNew(o: str): bool = all {
    mState.get(o) == NotSent,
    mState' = mState.set(o, PendingNew),
    mQty' = mQty.set(o, InitQty),
    pending' = pending.set(o, NewReq),
    toX' = toX.append({ kind: New, o: o, q: InitQty }),
    mCum' = mCum, pendQty' = pendQty, snapCum' = snapCum, modsSent' = modsSent,
    keepExch, toM' = toM, toMT' = toMT,
  }

  action sendModify(o: str, q: int): bool = all {
    mState.get(o) == Live,
    pending.get(o) == NoReq,             // one request in flight per order
    modsSent.get(o) < MaxMods,
    q != mQty.get(o),
    q > mCum.get(o),
    pending' = pending.set(o, ModReq),
    pendQty' = pendQty.set(o, q),
    snapCum' = snapCum.set(o, mCum.get(o)),
    modsSent' = modsSent.setBy(o, n => n + 1),
    toX' = toX.append({ kind: Mod, o: o, q: q }),
    mState' = mState, mQty' = mQty, mCum' = mCum,
    keepExch, toM' = toM, toMT' = toMT,
  }

  action sendCancel(o: str): bool = all {
    mState.get(o) == Live,
    pending.get(o) == NoReq,
    pending' = pending.set(o, CanReq),
    toX' = toX.append({ kind: Can, o: o, q: 0 }),
    mState' = mState, mQty' = mQty, mCum' = mCum,
    pendQty' = pendQty, snapCum' = snapCum, modsSent' = modsSent,
    keepExch, toM' = toM, toMT' = toMT,
  }

  // ---- exchange: everything it may do ----
  action exchHandle(r: Req): bool = match r.kind {
    | New => any {
        all {
          xState' = xState.set(r.o, Open),
          xQty' = xQty.set(r.o, r.q),
          toM' = toM.append(fact(Ack, r.o, r.q, r.q)),
        },
        all {
          xState' = xState.set(r.o, Rejected),
          xQty' = xQty,
          toM' = toM.append(fact(Rej, r.o, 0, 0)),
        },
      }
    | Mod => all {
        xState' = xState,
        if (xState.get(r.o) == Open and r.q > xCum.get(r.o))
          any {
            all {
              xQty' = xQty.set(r.o, r.q),
              toM' = toM.append(fact(ModAck, r.o, r.q, r.q - xCum.get(r.o))),
            },
            all { xQty' = xQty, toM' = toM.append(fact(ModRej, r.o, 0, 0)) },  // its own reasons
          }
        else
          all { xQty' = xQty, toM' = toM.append(fact(ModRej, r.o, 0, 0)) },    // too late or below filled
      }
    | Can => all {
        xQty' = xQty,
        if (xState.get(r.o) == Open)
          all { xState' = xState.set(r.o, Cancelled), toM' = toM.append(fact(CanAck, r.o, 0, 0)) }
        else
          all { xState' = xState, toM' = toM.append(fact(CanRej, r.o, 0, 0)) },  // too late
      }
  }

  action exchReceive = all {
    toX.length() > 0,
    exchHandle(toX.head()),
    toX' = toX.tail(),
    keepMain, xCum' = xCum, toMT' = toMT,
  }

  action exchFill(o: str, q: int): bool = {
    val left = xQty.get(o) - xCum.get(o) - q
    val f = fact(Fill, o, q, left)
    all {
      xState.get(o) == Open,
      q <= xQty.get(o) - xCum.get(o),
      xCum' = xCum.setBy(o, c => c + q),
      xState' = xState.set(o, if (left == 0) Filled else Open),
      if (TradesOnSeparateStream) all { toMT' = toMT.append(f), toM' = toM }
      else all { toM' = toM.append(f), toMT' = toMT },
      keepMain, xQty' = xQty, toX' = toX,
    }
  }

  action exchUnsolicitedCancel(o: str): bool = all {
    AllowUnsolicitedCancel,
    xState.get(o) == Open,
    xState' = xState.set(o, Cancelled),
    toM' = toM.append(fact(UnsolCan, o, 0, 0)),
    keepMain, xQty' = xQty, xCum' = xCum, toX' = toX, toMT' = toMT,
  }

  // ---- main thread applying one fact: the contract for step() ----
  def clearIf(o: str, kind: Pending): str -> Pending =
    pending.set(o, if (pending.get(o) == kind) NoReq else pending.get(o))

  def fillCompletes(o: str, f: Fact): bool =
    if (BugFilledFromOwnQty) mCum.get(o) + f.q >= mQty.get(o) else f.leaves == 0

  action handle(f: Fact): bool = {
    val o = f.o
    if (BugIgnoreFillsWhenTerminal and f.kind == Fill and Terminal.contains(mState.get(o)))
      all { mState' = mState, mQty' = mQty, mCum' = mCum, pending' = pending }
    else match f.kind {
      | Ack => all {
          mState' = mState.set(o, if (mState.get(o) == PendingNew) Live else mState.get(o)),
          pending' = clearIf(o, NewReq),
          mQty' = mQty, mCum' = mCum,
        }
      | Rej => all {
          mState' = mState.set(o, Rejected),
          pending' = clearIf(o, NewReq),
          mQty' = mQty, mCum' = mCum,
        }
      | Fill => all {
          mCum' = mCum.setBy(o, c => c + f.q),
          mState' = mState.set(o, if (fillCompletes(o, f)) Filled else mState.get(o)),
          mQty' = mQty, pending' = pending,
        }
      | ModAck => all {
          mQty' = mQty.set(o, f.q),
          pending' = clearIf(o, ModReq),
          mState' = mState, mCum' = mCum,
        }
      | ModRej => all {
          mCum' = if (BugModRejectRestoresCum) mCum.set(o, snapCum.get(o)) else mCum,
          pending' = clearIf(o, ModReq),
          mState' = mState, mQty' = mQty,
        }
      | CanAck => all {
          mState' = mState.set(o, Cancelled),
          pending' = clearIf(o, CanReq),
          mQty' = mQty, mCum' = mCum,
        }
      | CanRej => all {
          mState' = if (BugCancelRejectSetsLive) mState.set(o, Live) else mState,
          pending' = clearIf(o, CanReq),
          mQty' = mQty, mCum' = mCum,
        }
      | UnsolCan => all {
          mState' = mState.set(o, Cancelled),
          mQty' = mQty, mCum' = mCum, pending' = pending,
        }
    }
  }

  action mainApply = all {
    toM.length() > 0,
    handle(toM.head()),
    toM' = toM.tail(),
    pendQty' = pendQty, snapCum' = snapCum, modsSent' = modsSent,
    keepExch, toX' = toX, toMT' = toMT,
  }

  action mainApplyTrade = all {
    toMT.length() > 0,
    handle(toMT.head()),
    toMT' = toMT.tail(),
    pendQty' = pendQty, snapCum' = snapCum, modsSent' = modsSent,
    keepExch, toX' = toX, toM' = toM,
  }

  action step = {
    nondet o = Orders.oneOf()
    nondet q = ModQtys.oneOf()
    nondet fq = 1.to(MaxQty).oneOf()
    any {
      sendNew(o),
      sendCancel(o),
      sendModify(o, q),
      exchFill(o, fq),
      exchUnsolicitedCancel(o),
      exchReceive,
      mainApply,
      mainApplyTrade,
    }
  }

  // ---- properties ----
  // main never counts a fill the exchange didn't do
  val NoPhantomFills = Orders.forall(o => mCum.get(o) <= xCum.get(o))

  // when main says an order is finished, it is finished at the exchange
  val TerminalIsTrue = Orders.forall(o =>
    Terminal.contains(mState.get(o)) implies mState.get(o) == xState.get(o))

  // pre-trade risk never understates what can still fill
  def mainExposure(o: str): int =
    if (Terminal.contains(mState.get(o)) or mState.get(o) == NotSent) 0
    else {
      val q = if (pending.get(o) == ModReq and not(BugRiskIgnoresPendingModify))
                max2(mQty.get(o), pendQty.get(o))
              else mQty.get(o)
      max2(q - mCum.get(o), 0)
    }

  val ExposureNeverUnderstated = Orders.forall(o =>
    xState.get(o) == Open implies mainExposure(o) >= xQty.get(o) - xCum.get(o))

  // once every message has been delivered, main and the exchange agree
  val quiet = toX.length() == 0 and toM.length() == 0 and toMT.length() == 0

  val AgreeWhenQuiet = quiet implies Orders.forall(o => and {
    mCum.get(o) == xCum.get(o),
    pending.get(o) == NoReq,
    or {
      mState.get(o) == NotSent and xState.get(o) == NotSent,
      mState.get(o) == Live and xState.get(o) == Open and mQty.get(o) == xQty.get(o),
      Terminal.contains(mState.get(o)) and mState.get(o) == xState.get(o),
    },
  })

  // holds only with one ordered stream (see the kit's example results)
  val CumWithinQty = Orders.forall(o => mCum.get(o) <= mQty.get(o))

  val Safety = and { NoPhantomFills, TerminalIsTrue, ExposureNeverUnderstated, AgreeWhenQuiet }

  // ---- step and liveness properties (check with --backend=tlc) ----
  val vars = (mState, mQty, mCum, pending, pendQty, snapCum, modsSent,
              xState, xQty, xCum, toX, toM, toMT)

  // A finished order never changes state. Written as [A]_vars with orKeep:
  // a bare always(... next(x) ...) typechecks but yields TLA+ that TLC rejects.
  temporal TerminalIsFinal = always(Orders.forall(o =>
    Terminal.contains(mState.get(o)) implies next(mState).get(o) == mState.get(o)).orKeep(vars))

  temporal CumNeverDecreases = always(Orders.forall(o =>
    next(mCum).get(o) >= mCum.get(o)).orKeep(vars))

  // Every request is eventually answered, if delivery and processing are fair.
  temporal RequestsResolve =
    (weakFair(exchReceive, vars) and weakFair(mainApply, vars) and weakFair(mainApplyTrade, vars))
      implies Orders.forall(o => (pending.get(o) != NoReq).leadsTo(pending.get(o) == NoReq))
}

// The base configuration: correct handlers, one ordered stream.
module OneStream {
  import OmsOrder(
    Orders = Set("o1"), InitQty = 2, ModQtys = Set(1, 3), MaxMods = 2,
    TradesOnSeparateStream = false, AllowUnsolicitedCancel = true,
    BugCancelRejectSetsLive = false, BugModRejectRestoresCum = false,
    BugIgnoreFillsWhenTerminal = false, BugFilledFromOwnQty = false,
    BugRiskIgnoresPendingModify = false
  ).*
}

// Same handlers, but trades can arrive on a separate stream.
module SeparateTrades {
  import OmsOrder(
    Orders = Set("o1"), InitQty = 2, ModQtys = Set(1, 3), MaxMods = 2,
    TradesOnSeparateStream = true, AllowUnsolicitedCancel = true,
    BugCancelRejectSetsLive = false, BugModRejectRestoresCum = false,
    BugIgnoreFillsWhenTerminal = false, BugFilledFromOwnQty = false,
    BugRiskIgnoresPendingModify = false
  ).*
}

// One deliberately wrong handler, to see a counterexample.
module CancelRejectBug {
  import OmsOrder(
    Orders = Set("o1"), InitQty = 2, ModQtys = Set(1, 3), MaxMods = 2,
    TradesOnSeparateStream = false, AllowUnsolicitedCancel = true,
    BugCancelRejectSetsLive = true, BugModRejectRestoresCum = false,
    BugIgnoreFillsWhenTerminal = false, BugFilledFromOwnQty = false,
    BugRiskIgnoresPendingModify = false
  ).*
}
