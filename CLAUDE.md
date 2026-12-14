# OMS verification, part 2: Quint and the replay harness

You are helping extend the formal verification of this team's low-latency C++
order management system (OMS) for NSE. An earlier kit (normally in
`verification/`) set up a TLA+ model of the order lifecycle checked with TLC,
an environment x variant matrix, and **harness 1**: every (state, fact) case
from TLC's state graph replayed through the real `step()`. This kit adds two
independent things. Paths below are relative to this kit's root (the folder
containing this file; normally `verification/quint-replay/`).

- **Part A, Quint**: a more readable language for the same model. Port the
  spec, prove the port equivalent with the tools CI already uses, and keep
  every check TLC does today.
- **Part B, harness 2**: whole traces from the model, driven through the real
  send paths and apply path from a fresh system, comparing main's state after
  every step. It catches bugs in state that persists between steps, which
  harness 1 can't see.

## Ground rules

- **`example/` is invented.** The model, the toy C++ OMS and their results
  demonstrate the method. Never treat their states, messages, rules or results
  as facts about this codebase.
- **Derive everything from this codebase.** Every action-to-code mapping,
  hidden-state entry and seam cites `path:line`. What you can't confirm from
  the code is a question for the engineer, not a guess. Use the first kit's
  assumption inventory (A1, A2, ...) for environment assumptions.
- **Leave the hot path alone.** The critical path is sub-100 ns and fires at
  random 10-1000 times a second. Harness code lives only in test targets.
  Seams for testability must be compile-time (template parameters, test-only
  translation units, link-time substitution): no virtual calls, function
  pointers, runtime flags or branches added to production code. Any
  production change needs before/after disassembly of the affected functions
  or the team's latency benchmark under the real firing pattern, and the
  engineer's approval first.
- **The TLA+ spec stays the source of truth** until the engineer decides
  otherwise at the end of phase A3. Don't delete or rewrite TLA+ files.
- **Never weaken the model, the view or a comparison to make a harness pass.**
  Classify every failure: code bug, model bug (spec wrong about the code or
  environment), abstraction bug, or driver bug. Report code bugs; don't fix
  production code without approval.
- **Keep harness 1.** Its impossible-fact check covers what replay can't
  (`docs/20-replay-harness.md`).
- **Stop at the end of every phase**: update `STATUS.md`, summarise findings
  and questions, wait for review.
- Work on a branch. Don't push. Don't commit `.dot` graphs, ITF folders,
  tool jars, `_apalache-out/`, build output, or seeded-bug mutants.

## Phases

Detail and acceptance criteria: `docs/01-plan.md`. Progress: `STATUS.md`.
Ask the engineer which part to start with.

- A0 inventory + decision (stay TLA+ / Quint as source / both for a while)
- A1 toolchain (pinned versions, offline provisioning, CI image)
- A2 port (`docs/11-quint-porting-guide.md`)
- A3 equivalence: state counts, identical step() tables, same matrix verdicts
- A4 CI on Quint
- B0 action-to-code mapping, hidden-state list (`work/replay-mapping.md`)
- B1 seams, with codegen evidence for any production change
- B2 traces from the state graph, coverage measured
- B3 driver + harness from `harness/replay_harness.template.cpp`
- B4 mutation check: seeded hidden-state bugs must be caught
- B5 CI (`tools/ci_replay.sh`)
- B6 optional: Quint random/targeted traces, wire-level injection, journals

## Documents

| doc | read when |
|---|---|
| `docs/00-context.md` | first: what exists, what this adds, measured numbers |
| `docs/01-plan.md` | before every phase |
| `docs/10-quint-overview.md` | A0: what Quint, TLA+, TLC, Apalache are; gains and costs |
| `docs/11-quint-porting-guide.md` | A2, A3 |
| `docs/12-quint-toolchain-and-ci.md` | A1, A4 |
| `docs/20-replay-harness.md` | B0: what harness 2 catches and can't |
| `docs/21-replay-trace-sources.md` | B2, B6 |
| `docs/22-replay-driver-design.md` | B0, B1, B3 |
| `docs/23-worked-example.md` | B4, and to explain results |
| `docs/24-trace-format.md` | B3 |

## Tools (all take `--help`)

- `tools/graph_traces.py`: TLC state graph -> replay traces (`--cover
  transitions|apply`, `--reach EXPR` for the shortest trace to a situation).
- `tools/itf_to_traces.py`: Quint ITF traces -> replay traces.
- `tools/trace_coverage.py`: transitions and step() cases a trace set covers.
- `tools/ci_replay.sh ENV_FILE`: CI for harness 2.
- `tools/quint_matrix.py`: Quint environment x variant matrix, graph dumps.
- `tools/quint_to_tla.sh`, `tools/normalize_quint_dot.py`: Quint -> TLA+ for
  plain TLC; graph clean-up.
- `tools/compare_step_tables.py`: A3 equivalence of step() tables.
- `tools/extract_step_cases.py`, `tools/tlc.sh`, `tools/get_tla_tools.sh`:
  from the first kit.
- `tools/quint_doctor.sh`: toolchain check.

Worked example: `example/toy/run.sh` (both harnesses x 4 toy variants, a few
seconds), `example/build_data.sh` (regenerate graphs and traces).

## Known traps (details in docs 11, 12, 21)

- `quint verify --backend=tlc` turns TLC's deadlock check off.
- `--temporal` with the default backend (Apalache) asks an interactive
  question: always `--backend=tlc` with temporal properties.
- `quint run` defaults to a Rust evaluator downloaded from GitHub; use
  `--backend=typescript` where downloads are blocked.
- `quint run --out-itf` needs an existing folder and writes the longest traces
  first: convert whole runs, never the first N files.
- `--seed` without `--max-samples` means one run.
- `mbt::actionTaken` can name a helper action; use `itf_to_traces.py --graph`.
- TLC picks a random fingerprint polynomial each run, so node ids in raw
  `.dot` files differ run to run; the kit's tools order everything by state
  content, so their outputs don't.
- Step properties need `always(P.orKeep(vars))`.
