# 21. Where replay traces come from

All sources write the same JSON (`24-trace-format.md`), so the harness doesn't
care which one made a file.

## The sources

**1. Graph cover, every transition** (`graph_traces.py`, default).
A greedy set of paths from the initial state such that every transition in
TLC's state graph is in some path. Exhaustive at the model's bounds, and
deterministic: paths are ordered by state content, not TLC's node ids, so
regenerating from an unchanged spec gives a byte-identical file whatever TLC
build or run produced the graph. The default for CI.

**2. Graph cover, every step() case** (`--cover apply --apply ACTION=CHANNEL`).
Fewer, shorter traces: one transition per distinct (view, fact) case, reached
by the shortest route. Cheaper, but it skips transitions that reach a case by
a different history, and history is what harness 2 is for. Use it when the
full cover is too big.

**3. Graph, shortest trace to a situation** (`--reach EXPR`).
BFS to the nearest state(s) where a Python expression over the state holds:

```
python3 tools/graph_traces.py one_stream.dot ... --flatten o1 \
    --reach "pending == 'mod' and modsSent == 2 and mQty != 2"
```

Use it for regression traces of specific bugs, for explaining a failure, and
to check a scenario someone worries about.

**4. Quint random runs** (`quint run --mbt`, then `itf_to_traces.py`).
Random walks of up to `--max-steps` steps. No state graph needed, so it still
works when the state space is too big for TLC to enumerate. Reproducible with
`--seed`. Coverage grows slowly (below).

**5. Quint targeted run** (`quint run --mbt --observation=EXPR`).
Random runs until one reaches a state where the expression holds; that run is
written. No graph needed; not the shortest path.

Not useful as a trace source: `quint verify --backend=tlc --observation=EXPR`
finds the shortest path (TLC searches breadth-first), but prints it as a TLA+
counterexample and writes no ITF. Use source 3 instead.

## Measured on the example (one stream: 890 states, 1,623 transitions, 95 step() cases)

| source | traces | steps | transitions covered | step() cases |
|---|---|---|---|---|
| graph, every transition | 446 | 5,245 | 1,623 (100 %) | 95 |
| graph, every step() case | 95 | 831 | | 95 |
| graph, shortest to a situation | 1 | 7 | | |
| Quint random, 1,000 runs | 1,000 | 5,311 | 277 (17 %) | 57 |
| Quint random, 10,000 runs | 10,000 | 53,099 | 613 (38 %) | 84 |
| Quint targeted | 1 | 8 | | |

With trades on a separate stream: 1,057 states, 2,262 transitions; the full
cover is 704 traces, 8,560 steps.

The 11 step() cases that 10,000 random runs never reached are all 9 to 13
steps deep: the reply to a second modify sent after the first was acked, and
fills, cancels and rejects after a modify up to 3. Effect on bug detection,
same toy code (`23-worked-example.md`):

| bug 2 (stale hidden flag) | traces that catch it |
|---|---|
| graph, every transition | 111 of 446 |
| graph, every step() case | 23 of 95 |
| graph, shortest to a second modify after an ack | 1 of 1 |
| Quint random, 1,000 runs | 1 of 1,000 |
| Quint random, 10,000 runs | 16 of 10,000 |
| Quint targeted at the same situation | 1 of 1 |

Random traces catch shallow bugs often and deep ones rarely; a seed change can
make a deep bug disappear from a random batch.

## Choosing

- CI: source 1 per environment. If the graph is too big (the JSON grows
  with steps; 5,245 steps is about 0.9 MB), use source 2, split by
  environment, or don't commit traces (leave `TRACE_DIR` empty in
  `replay.env` and replay what the graph produces).
- A situation worth pinning (a past incident, a reviewer's worry): source 3,
  committed as its own file.
- A model too big for TLC: sources 4 and 5, with batches large enough to
  measure (`trace_coverage.py` on a TLC graph of a smaller configuration
  tells you what a batch size reaches).

## Quint trace handling

- Convert whole runs. Quint writes a run's traces longest first, so the first
  N files of a bigger run are its N longest traces, not a sample.
- Labels: `mbt::actionTaken` can name a helper action instead of the step's
  own (the example's `exchReceive` steps were labelled `keepMain`). Pass
  `--graph` (a TLC graph of the same instance) to `itf_to_traces.py` to take
  labels from the matching graph transition, or dispatch on channel changes
  instead of names (the toy harness does).
- `--max-samples` defaults to 1 when `--seed` is given: pass both
  `--max-samples=N --n-traces=N` for a batch.
- Folders given to `--out-itf` must exist.

## Measuring coverage

```
python3 tools/graph_traces.py g.dot ... --with-state > graph.json
python3 tools/itf_to_traces.py itf/ ... --with-state > random.json
python3 tools/trace_coverage.py g.dot graph.json random.json --view ... \
    --apply MainApply=toM --apply MainApplyTrade=toMT --show-missing
```

The graph must come from the same spec and configuration as the traces (for
Quint traces, the Quint graph from `quint_matrix.py --dump-variant` or
`quint_to_tla.sh`), and `--apply` uses that spec's action names (`mainApply`
in the Quint example). `--show-missing` lists the step() cases a file never
reaches and the length of the shortest path to each.
