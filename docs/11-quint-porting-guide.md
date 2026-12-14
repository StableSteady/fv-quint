# 11. Porting a TLA+ spec to Quint

The example pair `example/tla/OmsOrder.tla` and `example/quint/OmsOrder.qnt`
is a complete, checked-equivalent port; use it as the reference. This page
lists the mappings and the traps found while making it.

## Layout

- One parameterised module holding `const` declarations, types, variables,
  actions and properties.
- One **instance module** per configuration, binding every constant:

  ```quint
  module OneStream {
    import OmsOrder(Orders = Set("o1"), InitQty = 2, ..., TradesOnSeparateStream = false).*
  }
  ```

  Select it with `--main=OneStream`. There is no `.cfg` file and no
  command-line override for constants; `tools/quint_matrix.py` generates
  instance modules for a whole environment x variant matrix.

## Construct mapping

| TLA+ | Quint |
|---|---|
| `CONSTANTS Orders` | `const Orders: Set[str]` |
| `VARIABLES mState` | `var mState: str -> Status` |
| `"Live"` (string values) | sum type: `type Status = NotSent \| PendingNew \| Live \| ...` |
| `[type \|-> "New", o \|-> o, q \|-> q]` | `{ kind: New, o: o, q: q }` (`type` is a Quint keyword) |
| `Init == mState = [o \in Orders \|-> "None"] /\ ...` | `action init = all { mState' = Orders.mapBy(_ => NotSent), ... }` |
| `f[o]` | `f.get(o)` |
| `[f EXCEPT ![o] = v]` | `f.set(o, v)` |
| `[f EXCEPT ![o] = @ + 1]` | `f.setBy(o, n => n + 1)` |
| `<<>>`, `Append(s, x)`, `Head(s)`, `Tail(s)` | `List()`, `s.append(x)`, `s.head()`, `s.tail()` |
| `s /= <<>>` | `s.length() > 0` |
| `/\` list in an action | `all { ... }` |
| `\/` list | `any { ... }` |
| `CASE f.type = "Ack" -> ... [] ...` | `match f.kind { \| Ack => ... \| ... }` |
| `IF c THEN a ELSE b` | `if (c) a else b` |
| `LET x == e IN ...` | `val x = e` inside a block `{ ... }` |
| `UNCHANGED <<a, b>>` | `a' = a, b' = b` (no UNCHANGED; group them in helper actions like `keepMain`) |
| `\E o \in Orders : A(o)` in `Next` | `nondet o = Orders.oneOf()` then `A(o)` inside `any { }` |
| `\A o \in S : P` | `S.forall(o => P)` |
| `x \in S` | `S.contains(x)` |
| `CHOOSE m \in S : \A n \in S : m >= n` | `S.fold(init, (acc, x) => max2(acc, x))` |
| invariant `Inv == ...` | `val Inv = ...` |
| `[][P]_vars` | `always(P.orKeep(vars))` with `val vars = (a, b, ...)` |
| `P ~> Q` | `P.leadsTo(Q)` |
| `WF_vars(A)` inside `Spec` | `weakFair(A, vars)` as the premise of the temporal property |

## Values and names

- Constructors are global names. Pick names that read well and don't clash:
  the port renamed TLA+ `"None"`, `"none"`, `"new"`, `"mod"`, `"can"` to
  `NotSent`, `NoReq`, `NewReq`, `ModReq`, `CanReq`, and the record field
  `type` to `kind`. Record the renames: `compare_step_tables.py --rename`
  and the C++ harnesses need them.
- Keep variable names identical to the TLA+ spec. The view fields, the
  `--only-if` rules and harness 1's abstraction function then carry over
  unchanged.
- The type checker replaces the type part of `TypeOK`. Range constraints
  (`mCum \in [Orders -> 0..MaxQty]`) do not come for free: if the TLA+
  `TypeOK` was catching range bugs, add them back as an invariant.

## Actions

- Every action must assign every variable. Unchanged groups go into helper
  actions (`keepMain`, `keepExch` in the example).
- `nondet` picks at the top of `step` are shared by all alternatives of the
  `any`. TLC sees them as an existential over the whole disjunction, so the
  state graph is the same as the TLA+ `\E` form (890 states, 1,623 transitions
  in the example).
- Init is an action with assignments, not a predicate.

## Properties

- Step properties need `orKeep`: `always(P.orKeep(vars))`. A bare
  `always(... next(x) ...)` typechecks but compiles to TLA+ that TLC rejects.
- Fairness lives in the property, not in a `Spec` definition:

  ```quint
  temporal RequestsResolve =
    (weakFair(exchReceive, vars) and weakFair(mainApply, vars))
      implies Orders.forall(o => (pending.get(o) != NoReq).leadsTo(pending.get(o) == NoReq))
  ```

- Check temporal properties with `--backend=tlc` only. With the default
  backend (Apalache, experimental liveness) Quint asks an interactive yes/no
  question, which blocks or aborts in CI.
- `--invariant=Safety` checks one definition; `--invariants A B C` checks
  several and reports which failed. `--invariant` and `--temporal` work
  together in one TLC run; TLC then reports a violated invariant as `q_inv`.

## No CHOOSE

- Min/max over a set: `fold`.
- The only element of a singleton set: `S.getOnlyElement()`.
- `chooseSome()` parses, but the TypeScript simulator rejects it (QNT501).
  Avoid it so `quint run --backend=typescript` keeps working.

## Reading TLC output for a Quint spec

Counterexamples from `quint verify --backend=tlc` come back as TLA+:

```
/\ OneStream_OmsOrder_mState = [o1 |-> [Live |-> [tag |-> "UNIT"]]]
/\ OneStream_OmsOrder_toX = <<[kind |-> [Mod |-> [tag |-> "UNIT"]], o |-> "o1", q |-> 3]>>
```

Strip `<Main>_<Module>_` and read `[Live |-> [tag |-> "UNIT"]]` as `Live`.
The kit's tools do both automatically (`replaylib.read_graph`,
`normalize_quint_dot.py`). `quint run` (simulator) prints Quint syntax.

## Checking the port

Follow `01-plan.md` phase A3. For the example, all of these hold:

```
# 1. state counts: TLA+ 890 / 1,057, Quint the same
tools/tlc.sh example/tla/OmsOrder.tla example/tla/OmsOrder.cfg | grep distinct
quint verify example/quint/OmsOrder.qnt --backend=tlc --main=OneStream --invariant=Safety | grep distinct

# 2. identical step() tables
python3 tools/quint_matrix.py example/quint/matrix.json --dump-variant correct --dump-dir /tmp/qg
python3 tools/extract_step_cases.py --view mState,mQty,mCum,pending,pendQty \
    --apply mainApply=toM --apply mainApplyTrade=toMT --only-if pendQty:pending=ModReq --flatten o1 \
    one_stream=/tmp/qg/one_stream.dot trades_on_separate_stream=/tmp/qg/trades_on_separate_stream.dot \
    > /tmp/quint_cases.json
python3 tools/compare_step_tables.py example/data/step_cases.json /tmp/quint_cases.json \
    --rename NotSent=None NoReq=none NewReq=new ModReq=mod CanReq=can --field kind=type

# 3. same verdicts on every matrix entry (14 runs, about 2.5 min)
python3 tools/quint_matrix.py example/quint/matrix.json
```

The comparison renames values and fields in the second table, then requires
the same set of (before, fact) pairs with the same outcome on both sides.
