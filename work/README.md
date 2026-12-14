# work/

Notes produced while applying this kit to the real codebase. Templates below.
If the first kit's `work/` folder exists (assumptions, findings), keep using
it for assumptions and code findings, and put only Quint and replay notes here.

## quint-decision.md (phase A0)

```
# Quint decision

Spec files: <paths>        Configs: <n>        TLC time per config: <...>
Team members who need to read/review the spec: <...>

Options (from docs/10-quint-overview.md):
1. Stay on TLA+.
2. Quint as source, TLC on compiled TLA+.
3. Both, with equivalence checks, for <period>.

Cost here: toolchain in CI image <...>, matrix time <...> -> <...>
Decision: <option>, by <engineer>, <date>.
```

## replay-mapping.md (phase B0)

```
# Replay mapping

Spec: <path>  Environments: <list>  View: <fields>  only-if/flatten: <...>
Injection level: fact | wire

| model action | kind | real entry point (path:line) | parameters from | checks |
|---|---|---|---|---|
| SendNew(o) | main sends | <fn> (<path:line>) | appended.toX[0].q | TX sink holds exactly New(q) |
| ExchReceive | exchange takes request | (driver only) | consumed.toX, appended.toM | oldest sent request matches |
| MainApply | main applies | <apply loop iteration> (<path:line>) | queue head | view after step |
| ... | | | | |

## Hidden state (what harness 2 exists to test)

| field / state | where (path:line) | set by | cleared/restored by | visible in view? |
|---|---|---|---|---|

## Nondeterminism to control

| source | where | how the harness controls it |
|---|---|---|

## Seams

| need | existing seam or proposed change | production codegen impact | approved |
|---|---|---|---|
```

## findings.md (if the first kit's doesn't exist)

One entry per failure: trace file and id, step, expected vs actual,
classification (code bug / model bug / abstraction bug / driver bug), status.
