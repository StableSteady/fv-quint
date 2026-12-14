# OMS verification kit, part 2: Quint and the replay harness

A follow-up to the first kit (TLA+ model, TLC matrix, harness 1). Two
independent additions, each with guidance, tools and a worked example:

- **Part A: Quint.** Port the order-lifecycle spec to Quint for readability,
  prove the port equivalent (state counts, identical step() tables, same
  matrix verdicts), and keep TLC as the checker. Docs 10-12.
- **Part B: harness 2.** Replay whole model traces through the real C++ send
  and apply paths from a fresh system, comparing after every step. Catches
  bugs in state that persists between steps, which the step() table can't
  see. Traces come from TLC's state graph (every transition, every step()
  case, or the shortest path to a named situation) or from Quint's simulator.
  Docs 20-24.

Everything in `example/` is invented, including the toy C++ OMS. Apart from
the architecture the engineer described (main thread owns order state and
applies facts; another thread does RX, decryption and field extraction; main
writes to a write-only TX buffer), nothing here describes a real codebase.

## Quick start

```
example/toy/run.sh          # both harnesses x the toy OMS and 3 seeded bugs (g++, C++20)
example/build_data.sh       # regenerate the example's state graphs and traces (Java 11+)
tools/quint_doctor.sh       # check the Quint toolchain (Quint 0.35.0, Java 21)
```

What `run.sh` shows, in short (`docs/23-worked-example.md` has the details):

| | step() table (H1) | replay, graph traces (H2) | replay, 1,000 random Quint runs (H2) |
|---|---|---|---|
| bug 1: handler bug | caught | 43 of 446 traces | 171 of 1,000 |
| bug 2: stale hidden flag | **missed** | 111 of 446 | 1 of 1,000 |
| bug 3: unsafe on a fact the model says can't arrive | caught (fail-safe check) | **missed** (one stream) | missed |

The harnesses are complementary; graph-derived traces find the
history-dependent bug that random simulation mostly misses.

## Using it with Claude Code

1. Copy this folder into the OMS repository, normally as
   `verification/quint-replay/` next to the first kit.
2. Start Claude Code at the repository root and paste the prompt in
   `KICKOFF.md`. Claude Code works phase by phase (`docs/01-plan.md`), stops
   after each for review, and tracks progress in `STATUS.md`.

## Layout

| path | what |
|---|---|
| `CLAUDE.md` | instructions and ground rules for Claude Code |
| `docs/` | context, plan, Quint guidance, harness 2 guidance, worked example, trace format |
| `tools/` | Python and shell tools (each takes `--help`) |
| `harness/` | C++ template for harness 2 |
| `example/` | invented model (TLA+ and Quint), toy OMS, generated data |
| `work/` | templates for the notes Claude Code writes |

## Requirements

Python 3 (tested with 3.11 to 3.13), a C++20 compiler, Java 21 (11+ is enough for TLC alone), and for
Part A Node 18+ and Quint 0.35.0. TLC comes from `tools/get_tla_tools.sh` or
from the Apalache distribution Quint downloads. See
`docs/12-quint-toolchain-and-ci.md` for machines without GitHub access.

This folder contains the architecture details listed above; check your
company's rules before putting it in a shared repository.
