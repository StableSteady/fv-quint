# 23. Worked example: both harnesses against a toy OMS

Everything here is invented (`example/toy/toy_oms.hpp`): a toy C++ order
state implementing the example model, with three seeded bugs. Run it with
`example/toy/run.sh` (`-v` prints the first failure of each run).

## The toy

One design choice gives it state the model can't see: modifies are applied
**optimistically**. When a modify is sent, `qty` takes the requested quantity
at once, and the confirmed quantity goes into `saved_qty` with a `saved` flag,
so a reject can restore it. The model's view (state, confirmed qty, cum,
pending request, pending qty) has neither field; the abstraction function
derives the view from them.

Harness 1 (`table`) builds each order from a view with `concretize()`, which
has to invent the hidden fields: it gives them the values a clean order would
have.

The seeded bugs:

1. **cancel-reject sets Live**: a handler bug, visible in one step.
2. **modify-ack keeps the saved flag**: the ack path forgets `saved = false`.
   The next modify then doesn't save the newly confirmed quantity, and the
   view (and a later reject) uses the stale one.
3. **ack always sets Live**: the ack handler doesn't check it was waiting for
   an ack. Harmless on facts that can arrive in order; wrong on a late ack.

## Results

```
                                                     correct   bug 1      bug 2       bug 3
H1 step() table, one stream (95 cases)                  ok    9 + 12u     ok          21u
H1 step() table, separate trade stream (150)            ok    9 + 20u     ok          1 + 28u
H2 graph, every transition, one stream (446)            ok    43         111          0
H2 graph, every transition, separate stream (704)       ok    68         190          1
H2 graph, every step() case, one stream (95)            ok     9          23          0
H2 graph, shortest trace to a situation (1)             ok     0           1          0
H2 Quint, 1,000 random runs, one stream                 ok   171           1          0
H2 Quint, 10,000 random runs, one stream                ok  1,783         16          0
H2 Quint, 1 run that reaches a situation                ok     0           1          0
```

H1 entries: mismatches on reachable cases + `u`nsafe results on (state, fact)
pairs the model says can't happen (535 such pairs with one stream, 660 with
two). H2 entries: traces that fail. The 10,000-run row isn't in `run.sh`
(the trace file is 10 MB); to make it, repeat `build_data.sh` step 5 with
`--seed=12 --max-samples=10000 --n-traces=10000`.

## Bug 1: both harnesses catch it

The table reports, for example, `Cancelled + CanRej -> Live` (want
`Cancelled`). Replay fails the first trace where a cancel arrives too late:

```
1 SendNew(o1)  2 ExchReceive (Ack)  3 ExchFill(o1,2) (full fill)  4 MainApply (Ack)
5 SendCancel   6 ExchReceive (CanRej: already filled)  7 MainApply (Fill)  8 MainApply (CanRej)
  -> want Filled, got Live
```

Single-step handler bugs are harness 1's job; harness 2 finds them too.

## Bug 2: only harness 2 catches it

All 150 table cases pass: `concretize()` builds every order with a clean
`saved` flag, so the stale flag never exists in harness 1. Replay, shortest
failing trace (`--reach`, 7 steps):

```
1 SendNew(o1)       2 ExchReceive (Ack)       3 MainApply (Ack)
4 SendModify(o1,1)  5 ExchReceive (ModAck 1)  6 MainApply (ModAck)   <- bug: saved stays set
7 SendModify(o1,3)  -> want qty=1 pending=Mod(3), got qty=2 pending=Mod(3)
```

The second modify doesn't save the confirmed quantity 1, because the flag
says it's already saved; the order now reports the original quantity 2 as
confirmed. Risk, a later reject, and anything else reading the confirmed
quantity is wrong from here on.

The trace sources differ sharply on this bug: every graph source catches it;
1 of 1,000 random runs and 16 of 10,000 do (it needs a second modify after the
first was acked, which random runs rarely produce).

## Bug 3: depends on the environment

With one ordered stream, an ack can't arrive after the order left
PendingNew, so no replay trace contains the bad input: harness 2 passes, and
only harness 1's impossible-fact check reports it (21 unsafe pairs, e.g. an
ack arriving for a cancelled order turns it Live).

With trades on a separate stream, the same input becomes possible:

```
1 SendNew(o1)  2 ExchReceive (Ack queued on toM)  3 ExchFill(o1,2) (on toMT)
4 MainApplyTrade (Fill: Filled)  5 MainApply (Ack) -> want Filled, got Live
```

The table now has a reachable mismatch, and 1 of 704 replay traces fails.

Two lessons. What counts as "impossible" is an environment assumption; if the
assumption is wrong in production, only the fail-safe check protects you, so
keep harness 1's impossible-fact check even when harness 2 is green. And when
an environment is plausible, model it and replay it.

## What this says for the real code

- Harness 1 and harness 2 are complementary, not alternatives: bug 2 is
  invisible to the table, bug 3 (one stream) is invisible to replay.
- For harness 2, graph-derived traces are worth the extra tooling: they find
  deep history-dependent bugs that random simulation mostly misses.
- Optimised code with optimistic updates and saved state is exactly where
  bug 2's class lives. Phase B0's hidden-state list tells you where to look,
  and phase B4 seeds bugs like it to prove the harness catches them.
