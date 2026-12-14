# example/ (invented)

Everything in this folder is invented to demonstrate the method. The model is
a generic order lifecycle; the toy C++ OMS implements that model. Neither is
derived from any real codebase. Use the structure and the tooling, never the
states, messages or rules, as facts about a real system.

| path | what |
|---|---|
| `tla/OmsOrder.tla`, `tla/OmsOrder.cfg` | the first kit's example model (one stream config) |
| `quint/OmsOrder.qnt` | the same model in Quint, with instance modules `OneStream`, `SeparateTrades`, `CancelRejectBug` |
| `quint/matrix.json` | environment x variant matrix for `tools/quint_matrix.py` |
| `data/step_cases.json` | harness 1 input: 150 step() cases from both environments |
| `data/traces/<env>.json` | harness 2 input: graph traces covering every transition, per environment |
| `data/step_cover_one_stream.json` | graph traces covering every step() case |
| `data/reach_one_stream.json` | shortest graph trace to "second modify sent after the first was acked" |
| `data/random_1k_one_stream.json` | 1,000 Quint random runs (seed 11) |
| `data/targeted_one_stream.json` | first Quint run that reaches the same situation (seed 5) |
| `graphs/` | TLC state graphs, made by `build_data.sh`, not committed |
| `toy/` | the toy OMS, both harnesses (`toy_harness.cpp`), `run.sh` |
| `build_data.sh` | regenerates `graphs/` and `data/` (`--quint` for the Quint traces) |
| `replay.env` | settings for `tools/ci_replay.sh` |

Try:

```
example/toy/run.sh                       # both harnesses x 4 toy variants (needs g++, C++20)
example/build_data.sh                    # regenerate graphs and data (needs Java)
tools/ci_replay.sh example/replay.env    # CI check: traces still match the spec, replay passes
python3 tools/quint_matrix.py example/quint/matrix.json   # Quint matrix, about 2.5 min
```

Results and their explanation: `docs/23-worked-example.md`.
