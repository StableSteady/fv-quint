# 00. Context

## Where this kit starts

The first kit (`oms-verification-kit`) set up, for the team's C++ OMS:

- a TLA+ model of the order lifecycle: main thread, exchange as an adversarial
  environment, FIFO channels between them, one switch per environment
  assumption, deliberately broken handler variants;
- TLC runs over an environment x variant matrix (`run_matrix.py`, `ci_verify.sh`);
- **harness 1**: every (state, fact) case extracted from TLC's state graph
  (`extract_step_cases.py`), replayed through the real `step()` after building
  the state directly from the model's view, plus a fail-safe check on every
  (state, fact) pair the model says can't happen.

The architecture facts the model depends on (main owns order state and applies
facts; a second thread does RX, decryption and field extraction and hands main
ready-made facts through a queue; main writes requests straight into a
write-only TX buffer) are in the first kit's docs and the real spec. This kit
assumes that setup exists and works. It may have evolved since the kit; find
the real spec, configs, step-table test and abstraction function before
starting (phase A0/B0).

## What this kit adds

**Part A: Quint.** The TLA+ files are hard to read for people who don't write
TLA+. Quint is a different syntax for the same logic, with types and a
simulator. Part A ports the spec, proves the port is equivalent with the same
tools that already run in CI, and keeps every check TLC does today. See
`10-quint-overview.md` for what Quint is and what it costs.

**Part B: harness 2, the replay harness.** Harness 1 tests one fact at a time
from a state built out of the model's view. It cannot see state that the model
doesn't have and that carries from one step to the next (saved values, flags,
caches, sequence numbers, timers), and it never runs the send paths. Harness 2
starts from a fresh system and drives whole model traces through the real code,
comparing after every step. `20-replay-harness.md` explains what it catches and
what it can't.

The two parts are independent. B does not need Quint: its main trace source is
TLC's state graph. Quint adds a random and a targeted trace source to B.

## Numbers measured on the invented example

All on the example in `example/` (one order, 2 modifies, quantities {1, 3}):

| | one stream | trades on a separate stream |
|---|---|---|
| distinct states (TLA+ and Quint, via TLC) | 890 | 1,057 |
| transitions | 1,623 | 2,262 |
| step() cases | 95 | 150 (55 only here) |
| graph traces covering every transition | 446 traces, 5,245 steps | 704 traces, 8,560 steps |
| graph traces covering every step() case | 95 traces, 831 steps | |

- TLC on the TLA+ spec: about 1 s per run. `quint verify --backend=tlc` on the
  same model: about 9-10 s per run, almost all fixed overhead (Quint to TLA+
  translation, JVM start). The 14-run matrix: about 15 s in TLA+, about 2.5 min
  through Quint.
- Apalache (Quint's default checker): 107 s to check 10 steps, against TLC's
  1 s for the full depth of 18; it found the seeded bug in about 25 s.
- The Quint port and the TLA+ spec produce the same 150-row step() table
  (after renaming constructors), and the same verdict on all 14 matrix runs.
- Random simulation coverage of the 1,623 one-stream transitions: 17 % after
  1,000 runs (57 of 95 step() cases), 38 % after 10,000 runs (84 of 95). The
  missing cases are 9+ steps deep. Graph traces cover 100 % with fewer steps.

The toy C++ results for both harnesses are in `23-worked-example.md`.

One correction to an earlier claim made during the design discussion: a
1,000-trace Quint sample once appeared to cover 598 transitions. That sample
was the first 1,000 files of a 10,000-run batch, and Quint writes a run's
traces longest first, so it was the 1,000 longest traces, not a random 1,000.
A true 1,000-run batch covers 277. Convert whole runs, never the first N files.
