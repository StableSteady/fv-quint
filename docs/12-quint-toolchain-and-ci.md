# 12. Quint toolchain and CI

Everything here was tested with Quint 0.35.0, Node 22, Java 21 (OpenJDK
21.0.13) and the Apalache 0.62.4 distribution Quint downloads.
`tools/quint_doctor.sh` checks a machine against this list.

## Install and pin

- Quint is an npm package. Pin it per repo rather than globally:
  `npm i --save-exact @informalsystems/quint@0.35.0` in the verification
  folder, then run it as `npx quint` (all tools here accept `QUINT="npx quint"`).
  Quint needs Node 18 or newer.
- Java 21. The Apalache 0.62.x jar is Java 21 bytecode (class file version 65);
  an older JVM fails with `UnsupportedClassVersionError`.
- `$QUINT_HOME` (default `~/.quint`) holds what Quint downloads on first use:
  - `apalache-dist-0.62.4/apalache/lib/apalache.jar`: downloaded from GitHub
    by the first `quint verify` (either backend). It also contains TLC, which
    Quint's TLC backend runs, and which `tools/tlc.sh` falls back to.
  - `rust-evaluator-<version>/`: downloaded by the first `quint run` with the
    default `--backend=rust`.
- CI images and machines without GitHub access: create `$QUINT_HOME` once on a
  machine that can download, and bake that folder into the image (or an
  internal artifact). Set `QUINT_HOME` to it.

## Which backend for what

| task | command | notes |
|---|---|---|
| exhaustive check at small bounds | `quint verify --backend=tlc` | what CI uses; same results as TLC on the TLA+ spec |
| liveness / step properties | `quint verify --backend=tlc --temporal=...` | never with Apalache in CI (interactive prompt) |
| state graph for the harnesses | `tools/quint_to_tla.sh` then `tools/tlc.sh ... -dump dot,actionlabels` | `quint_matrix.py --dump-variant` does both |
| quick random check while editing | `quint run --backend=typescript --invariant=...` | milliseconds to seconds |
| traces for harness 2 | `quint run --mbt --out-itf=...` | `21-replay-trace-sources.md` |
| bounded symbolic check | `quint verify` (Apalache) | only for models TLC can't enumerate |

## Behaviour to know about

- **Rust simulator download.** `quint run` defaults to `--backend=rust`,
  which downloads an evaluator binary from GitHub. In the environment used to
  build this kit that download failed (GitHub API "Forbidden" / "Too Many
  Requests"). `--backend=typescript` needs no download and ran 1,000 runs of
  the example in about 2 s. The tools and scripts here use it.
- **Deadlock checking is off** in `quint verify --backend=tlc`: Quint starts
  TLC with `-deadlock`. If the real TLA+ configs check for deadlock, express
  "never stuck" as an invariant, or check the compiled TLA+ with plain TLC.
- **TLC settings.** Quint runs TLC with `-Xmx8G -Xss515m -workers auto`.
  Override with `--tlc-config file.json`, e.g.
  `{"maxHeap": "-Xmx4G", "workers": 2}` (the values are passed to Java as is).
- **Apalache server.** Every `quint verify` (both backends) starts an Apalache
  server on `localhost:8822` to translate the spec, and reuses one if it is
  already running. Run verifications sequentially, or give parallel jobs
  different `--server-endpoint` values.
- **ITF output.** `--out-itf` works for `quint run` and the Apalache backend,
  not for the TLC backend.
- **`quint run --out-itf` needs the folder to exist**, and writes a run's
  traces longest first.
- **`quint compile --target=tlaplus`** prints Apalache's log lines before the
  module header, and the module extends `Apalache` and `Variants`, which plain
  TLC can't find. `tools/quint_to_tla.sh` strips the log and extracts both
  modules from the Apalache jar. `--out` on compile writes Quint's JSON IR,
  not TLA+.
- **Files left behind.** `quint verify` creates `_apalache-out/` in the current
  folder; keep it in `.gitignore`.
- **Overhead.** Each `quint verify` costs about 8 s before TLC starts
  (translation, JVM start). Budget about 10 s per matrix entry on a small
  model, against about 1 s for TLC on a TLA+ file.

## The tools in this kit

| tool | does |
|---|---|
| `quint_doctor.sh` | versions, downloads present, smoke test on the example |
| `quint_matrix.py` | environment x variant matrix through `quint verify --backend=tlc`, verdicts vs expectations; `--dump-variant` writes normalised state graphs |
| `quint_to_tla.sh` | one instance module to plain TLA+ + cfg that `tlc.sh` can run |
| `normalize_quint_dot.py` | a TLC graph of compiled Quint to plain names and values |
| `compare_step_tables.py` | two step() tables describe the same behaviour (A3) |
| `extract_step_cases.py` | step() table from graphs (copied from the first kit) |
| `tlc.sh`, `get_tla_tools.sh` | run TLC without leaving files next to the spec |

## CI layout

A job that replaces the first kit's TLA+ checks once Quint is the source:

```
tools/quint_doctor.sh --no-smoke
python3 tools/quint_matrix.py spec/matrix.json --dump-variant correct --dump-dir build/graphs
python3 tools/extract_step_cases.py <view/apply/only-if options> \
    env1=build/graphs/env1.dot env2=build/graphs/env2.dot > build/step_cases.json
cmp build/step_cases.json spec/step_cases.json      # spec changed: regenerate, review, commit
<harness 1 test binary> spec/step_cases.json
tools/ci_replay.sh spec/replay.env                  # harness 2, GRAPH_DIR=build/graphs
```

During the migration window (A3/A4) also run the TLA+ matrix and
`compare_step_tables.py`. If the matrix is too slow for every commit, run the
correct variant per environment on every commit and the full variant matrix
nightly; the broken variants only prove that the properties still catch bugs,
which changes only when the properties change.
