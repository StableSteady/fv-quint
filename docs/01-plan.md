# 01. Plan

Two independent tracks. Ask the engineer which to start with; B usually pays
off sooner, because it tests the C++ code rather than the spec's syntax.
Stop at the end of every phase: update `STATUS.md`, summarise what you found,
list questions, wait for review.

## Part A: Quint

### A0. Inventory and decision (no changes)

- Find the real spec(s), configs, matrix file, CI scripts and the harness 1
  test. Note TLC run time and distinct-state count per config.
- Read `10-quint-overview.md`. Write `work/quint-decision.md` with the three
  options and their cost for this repo:
  1. stay on TLA+ (nothing to do);
  2. Quint becomes the source; TLC still does the checking, on TLA+ compiled
     from Quint (this kit's pipeline);
  3. keep both, checked equivalent in CI (only as a migration window).
- **Gate:** the engineer picks an option. Option 1 ends Part A.

### A1. Toolchain

- Pin versions (tested: Quint 0.35.0, the Apalache 0.62.4 it downloads, Java
  21, Node 18+). Check them with `tools/quint_doctor.sh`.
- CI and offline machines: provision `~/.quint/apalache-dist-<version>` (Quint
  downloads it on first `quint verify`), and use `--backend=typescript` for
  `quint run` unless the Rust evaluator can be provisioned too (it is
  downloaded from GitHub on first use). Details: `12-quint-toolchain-and-ci.md`.
- **Accept:** `quint verify` and `quint run --backend=typescript` work on the
  example on a developer machine and in the CI image.

### A2. Port

- Port following `11-quint-porting-guide.md`. One parameterised module; one
  instance module per configuration (or let `quint_matrix.py` generate them).
- Keep variable names the same as in the TLA+ spec, and keep the view fields
  identical, so harness 1's abstraction function and both harnesses' inputs
  only need value renames.
- **Accept:** `quint typecheck` passes; `quint run` finds each deliberately
  broken variant's violation.

### A3. Equivalence

All four must hold, per configuration:

1. same number of distinct states and transitions (TLC on the TLA+ spec vs
   `quint verify --backend=tlc`, or TLC on `quint_to_tla.sh` output);
2. identical step() table: `extract_step_cases.py` on both graphs (Quint graph
   through `normalize_quint_dot.py`), then `compare_step_tables.py` with the
   constructor renames; exit status 0;
3. same verdict on every matrix entry, including expected failures
   (`quint_matrix.py` vs the TLA+ matrix runner);
4. the temporal properties pass/fail the same way.

- **Gate:** the engineer reviews and decides whether Quint becomes the source
  of truth.

### A4. CI

- CI runs `quint_matrix.py` and dumps graphs of the correct variant
  (`--dump-variant`), feeding harness 1 (`extract_step_cases.py`) and harness
  2 (`graph_traces.py`).
- For an agreed period, CI also runs the TLA+ checks and the A3 comparisons.
  Retiring the TLA+ files is the engineer's decision.
- **Accept:** CI green; total time within the agreed budget.

## Part B: harness 2 (replay)

### B0. Mapping (no changes)

- Harness 1 must already pass; its abstraction function is reused.
- Fill `work/replay-mapping.md` (template in `work/README.md`): for every model
  action, the real entry point (`path:line`) the harness will call, and how its
  parameters come from the trace step.
- List the **hidden state**: everything the real code keeps between steps that
  the model's view does not show (per order: saved quantities, flags, request
  ids, cached values; per session: sequence numbers, id generators, timers,
  queues). These are what harness 2 exists to test.
- List what makes runs nondeterministic: clocks, threads, randomness, global
  state that survives between traces.
- **Gate:** the engineer confirms the mapping, the injection level (ready-made
  facts or wire bytes, see `22-replay-driver-design.md`) and the hidden-state
  list.

### B1. Seams

- Decide how a test binary gets main's order-state code with a fake TX sink,
  injected facts and a controlled clock. Prefer what exists (template
  parameters, test-only translation units, link-time substitution).
- If production code must change, the change must not alter codegen or timing
  on the hot path: show before/after disassembly of the affected functions or
  run the team's latency benchmark under the real firing pattern. No virtual
  dispatch or runtime flags added to the production build.
- **Gate:** approval for any production code change.

### B2. Traces

- Generate graph traces for each environment (`graph_traces.py`, both
  `--cover transitions` and `--cover apply`); report counts and sizes. For
  large graphs pick a cover level (`21-replay-trace-sources.md`).
- **Accept:** `trace_coverage.py` shows 100 % of transitions (or of step()
  cases, if that is the agreed level).

### B3. Driver and harness

- Implement from `harness/replay_harness.template.cpp`: a fresh world per
  trace, one handler per action, the view compared after every step, outbound
  requests compared on every send. Build with the production optimisation
  level, and separately with `-fsanitize=address,undefined`.
- Run on the current code. Classify every failure: code bug, model bug
  (spec wrong about the code or the environment), abstraction bug, driver bug.
  Code bugs go to `work/findings.md` (the first kit's, if it exists); don't fix
  production code without approval.
- **Gate:** review of failures and classifications.

### B4. Mutation check

- On a scratch branch that is never merged, seed bugs one at a time and record
  which harness catches each: at least one hidden-state bug (a flag or saved
  value not reset), one send-path bug, one handler bug. Template:
  `23-worked-example.md`.
- **Accept:** every hidden-state mutant is caught by harness 2. If one isn't,
  find out why (cover level, view too coarse, model too small) and report.

### B5. CI

- `tools/ci_replay.sh`: dump graphs, regenerate traces, compare with the
  committed ones (or replay directly if traces aren't committed), run the
  harness.
- **Accept:** CI green, and a deliberately broken commit fails it.

### B6. Optional

- Quint random and targeted traces (`quint run --mbt`, `--observation`) for
  scenarios deeper than the graph covers cheaply.
- Wire-level injection: exchange messages encoded and pushed through the RX
  thread's parse, decrypt and extract path.
- Two-order configurations, if order interaction matters (shared risk, session
  sequence numbers).
- Checking recorded production journals against the spec (are real runs
  behaviours the model allows?). This tests the environment assumptions
  themselves; discuss with the engineer first.
