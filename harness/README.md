# harness/

`replay_harness.template.cpp` is the skeleton of harness 2 for the real OMS.
It doesn't compile until its TODOs are filled in from the codebase (phase B3).
`example/toy/toy_harness.cpp` is a complete, working version for the invented
toy OMS; read it first.

## What to fill in

1. Includes for main's order-state code, its send paths, the fact record and
   the apply function, as decided in `work/replay-mapping.md`.
2. `World`: everything one trace can touch, built fresh per trace
   (`22-replay-driver-design.md` section 2).
3. `abstract()`: reuse harness 1's abstraction function; it must return the
   trace's view keys and value spellings.
4. `check_sent()`: decode what the send path wrote to the fake TX sink and
   compare with the model's request.
5. One handler per model action in `handlers`. Unknown action names fail the
   trace on purpose.

## Build

A test target only, never linked into production:

```
g++ -std=c++20 -O2 <production flags> -I<path to nlohmann/json> \
    replay_harness.cpp <OMS test objects> -o replay_harness
g++ -std=c++20 -O1 -g -fsanitize=address,undefined ... -o replay_harness_san
./replay_harness spec/traces/one_stream.json            # stops at the first failure
./replay_harness spec/traces/one_stream.json --keep-going
```

The JSON reader is nlohmann/json 3.11.3 (single header, MIT); a copy is in
`example/toy/third_party/`. Use the codebase's own JSON reader if it has one.
If the team uses a test framework (GoogleTest, Catch2), wrap the trace loop in
one test per trace file and keep the per-trace failure report.

## Running in CI

`tools/ci_replay.sh spec/replay.env` regenerates the traces from the state
graphs, checks they match the committed ones, and runs the command in
`CPP_REPLAY_CMD` on each trace file. See `example/replay.env`.
