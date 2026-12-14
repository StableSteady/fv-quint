# 10. Quint, TLA+, TLC, Apalache: what each is and how they fit

## The pieces

- **TLA+** is a language for specifying systems as state machines (initial
  states plus a next-state relation) and their properties. Its notation is
  mathematical (`/\`, `\E`, `[f EXCEPT ![o] = v]`).
- **TLC** is the explicit-state model checker for TLA+. It enumerates every
  reachable state for given constants, checks invariants on each, checks
  temporal (liveness) properties on the graph, and can dump that graph
  (`-dump dot,actionlabels`). Both harnesses in these kits are built from that
  graph.
- **Apalache** is a symbolic model checker for TLA+: it encodes bounded
  executions as SMT constraints (Z3). It checks executions up to a fixed
  number of steps (default 10) rather than enumerating states, so it handles
  large or unbounded data that TLC can't enumerate, and it can check inductive
  invariants. Liveness checking is experimental. Development is largely
  maintenance now (check the project's status before depending on new
  features).
- **Quint** is a different language for the same logic (TLA, the temporal
  logic underneath TLA+), with programmer syntax, a type checker, sum types
  with `match`, a REPL, a random simulator (`quint run`), unit tests on
  definitions (`quint test`), and trace output in ITF (a JSON trace format)
  for model-based testing. `quint verify` runs Apalache (default) or TLC
  (`--backend=tlc`); Quint translates the spec to TLA+ for them, and
  `quint compile --target=tlaplus` prints that TLA+.

```
            quint compile --target=tlaplus
  Spec.qnt ───────────────────────────────▶ Spec.tla ──▶ TLC ──▶ verdicts, state graph (.dot)
     │                                          │                     │
     │ quint verify (default)                   └──▶ Apalache         ├─▶ harness 1: step() table
     │──────────────────────▶ Apalache                                └─▶ harness 2: graph traces
     │ quint run --mbt
     └──────────────────────▶ simulator ──▶ ITF traces ─────────────────▶ harness 2: random / targeted traces
```

## What the example showed

Measured on the invented example (`00-context.md` has the table):

- Quint + TLC is the same model checking as TLA+ + TLC: same state counts,
  same step() table, same verdicts.
- Per-run overhead is much higher through Quint (about 9-10 s against 1 s),
  because each `quint verify` translates the spec and starts the JVM. It's a
  constant: on a model that takes TLC minutes, it stops mattering.
- Apalache was the wrong tool for this kind of model: small finite domains,
  depth 18, and a need for the full state graph. TLC was 100x faster and gives
  the graph the harnesses need. Apalache helps when data is large or unbounded
  (e.g. quantities as unbounded integers with symbolic constraints), or for
  inductive invariants.
- Random simulation (`quint run`) finds shallow bugs in milliseconds but
  plateaus on coverage: 38 % of transitions after 10,000 runs. It is not a
  substitute for TLC's exhaustive check.

## What you gain by adding Quint

- **Readability.** The main reason. Engineers who don't write TLA+ can read
  and review `match f.kind { | Ack => ... }` and `pending.set(o, ModReq)`.
  Reviews of spec changes become possible for the whole team.
- **Types.** Misspelled states and wrong record fields are compile errors
  instead of silently-unequal strings (in TLA+, `"Canceled"` vs
  `"Cancelled"` is just another value).
- **Fast feedback while editing.** `quint typecheck`, the REPL, and
  `quint run` (random runs with invariants, milliseconds) before the full TLC
  check.
- **Model-based testing output.** `quint run --mbt` writes traces with the
  action taken and its nondeterministic picks, and `--observation` finds a run
  reaching a named situation. Both feed harness 2 (`21-replay-trace-sources.md`).

## What you lose or pay

- **Another toolchain.** Node, Quint, Java 21, and an Apalache distribution
  Quint downloads on first use (TLC comes inside it). CI images and offline
  machines must be provisioned.
- **Slower CI per run** (the fixed overhead above); a 14-run matrix went from
  about 15 s to about 2.5 min.
- **Indirection when something fails.** Counterexamples from the TLC backend
  come back in the compiled TLA+ form, with prefixed names
  (`OneStream_OmsOrder_mState`) and sum types encoded as records
  (`[Live |-> [tag |-> "UNIT"]]`). The kit's tools strip both, but a human
  reading raw TLC output sees them.
- **No .cfg files.** Constants are bound in instance modules, one per
  configuration (or generated, as `quint_matrix.py` does).
- **Some TLA+ idioms have no direct form**: `CHOOSE`, `UNCHANGED`, fairness
  inside `Spec` (see `11-quint-porting-guide.md`).
- **Two specs if you keep both.** Keeping a TLA+ and a Quint spec in sync by
  hand is worse than either alone. Keep both only for a migration window, with
  the A3 equivalence checks in CI.

## What you'd lose by removing each piece

- **Without TLC**: no exhaustive check at small bounds, no state graph, so no
  harness 1 and no graph traces for harness 2. Not an option for this setup.
- **Without Apalache**: you lose `quint verify`'s default backend. Always pass
  `--backend=tlc`; nothing else in these kits needs Apalache (the Apalache jar
  is still downloaded, because Quint's TLC backend uses it).
- **Without the TLA+ source (after A3)**: nothing is lost in checking power;
  the compiled TLA+ is regenerated from Quint whenever TLC needs it.
- **Without Quint**: you keep everything the first kit does; you lose
  readability, types, the simulator and ITF traces.

## Recommendation for this repo

If the team will read and change the spec, make Quint the source (option 2)
and keep TLC as the checker on compiled TLA+. Don't use Apalache unless a
model outgrows TLC. Keep both specs only through the A3/A4 window. If one
person maintains the spec and is fluent in TLA+, the gain is small and option
1 is fine; harness 2 does not depend on this choice.
