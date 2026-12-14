# 20. Harness 2: replaying model traces through the real code

## What it does

For every trace (a path through the model's state graph, from the initial
state):

```
fresh system (order store, fake TX sink, empty RX->main queues, test clock)
for each step of the trace:
    do what the step does, through the real code:
        main sends a request      -> call the real send path; check what reached the TX sink
        exchange takes a request  -> check it is the oldest one main sent; make the reply fact
        exchange acts on its own  -> make the fact (fill, unsolicited cancel, ...)
        main applies a fact       -> run one iteration of main's real apply path
    compare main's state (through the abstraction function) with the step's view
stop at the first difference and print the trace up to it
```

The traces come from TLC's state graph (every transition, or every step()
case, or the shortest path to a named situation) or from Quint's simulator.
`21-replay-trace-sources.md` compares the sources.

This is model-based testing in the style of Quint Connect (a Rust library that
replays Quint simulator traces against a Rust implementation through a
user-written driver), done for C++ and fed mainly from the exhaustive graph.

## Why harness 1 is not enough

Harness 1 builds each (state, fact) case straight from the model's view, calls
`step()` once, and compares. Two things are invisible to it by construction:

1. **State the model's view doesn't have.** To build a state from a view,
   harness 1 has to invent the fields the view doesn't contain (saved
   quantities, flags, request ids, cached values). It invents the values a
   clean state would have. A bug that leaves such a field stale (not cleared
   on an ack, not reset on reuse) only shows on a later step, and harness 1
   always starts from clean values. In the worked example, bug 2 (a modify-ack
   that leaves the "saved" flag set) passes all 150 table cases and fails 111
   of 446 replay traces.
2. **Code outside step().** Harness 1 never calls the send paths, so it can't
   see a send path that updates state wrongly (optimistic updates, counters),
   sends the wrong quantity, or accepts a request in a state where the model
   says it can't be sent.

Harness 2 covers both because it never builds a state by hand: every state is
reached the way production reaches it.

## What it catches

Bugs that need history, which is where order-state bugs tend to hide in
optimised code:

- **stale hidden state**: a field not cleared, restored or updated on one of
  the paths that should touch it (the reject path, the ack path, the "too
  late" path);
- **send-path logic**: preconditions (what may be sent in which state),
  optimistic updates, what goes on the wire;
- **sequences**: cumulative quantities and leaves over several fills and
  modifies; a second modify after the first was acked or rejected; a cancel
  racing a fill;
- **interleavings the environment allows**: with trades on a separate
  stream, a fill can be applied before the ack it logically follows; harness 2
  replays every such interleaving the model contains;
- **the abstraction function itself**: it now runs on real states reached by
  real code, not on states it helped build.

It also catches everything harness 1 catches about `step()` on reachable
states, because every reachable case is replayed (bug 1 in the worked example
fails 43 of 446 traces).

## What it cannot catch

- **Facts the model says can't arrive.** A replay only contains facts the
  model allows in that state. A handler that misbehaves on a duplicate ack,
  a fill for a finished order, or a reply nobody asked for is never tested.
  Harness 1's impossible-fact check is the only check here (bug 3 in the
  worked example: 21 unsafe impossible pairs in the table, 0 replay failures
  with one stream). Keep harness 1.
- **Anything outside the model's bounds.** One order, two modifies,
  quantities {1, 3} in the example. A bug that needs a third modify or a
  partial fill of a size the model never uses is not reached. Choose the
  bounds on purpose and write down why they are enough.
- **Hidden state that never shows in the view within the bounds.** Harness 2
  compares the view; a wrong hidden field is only caught once it changes the
  view (or an outbound message). Add an outbound-message check and, if needed,
  extra view fields for hidden state that matters.
- **Environments the model doesn't have.** If the real exchange does
  something the model forbids, no trace contains it. That is what the
  environment switches, harness 1's impossible facts and journal checking are
  for. Bug 3 is caught by harness 2 only in the separate-stream environment,
  where a full fill can be applied before the ack.
- **Concurrency.** The harness is single-threaded and deterministic. It tests
  the sequential logic along every interleaving the model contains; it does
  not test memory ordering, the queue implementation, or races between
  threads (sanitizers, stress tests and GenMC, as in the first kit, do).
- **Time.** Timeouts and timers are covered only if the model has time
  actions and the driver controls the clock.
- **A spec that is wrong in the same way as the code.** Replay ties the code
  to the spec. Whether the spec is right is what TLC's properties are for.
- **Latency.** It is a correctness test; the build is not a production
  build, even at the same optimisation level.

## Cost

- **Building it**: a driver (one handler per model action, `22-replay-driver-design.md`),
  the seams to run main's code in a test binary with a fake TX sink and
  injected facts, and the abstraction function harness 1 already has.
- **Running it**: the toy replays 5,245 steps in about 30 ms, most of it
  JSON parsing.
- **Keeping it**: traces regenerate from the graph when the spec changes
  (`ci_replay.sh` flags the change). The mapping from actions to code changes
  only when entry points change.

## Rules that keep it honest

- **Fresh system per trace.** Nothing may carry from one trace to the next;
  otherwise trace order changes results and failures don't reproduce alone.
- **Call the real entry points.** The thinner the driver, the less it can
  hide or invent. Never reimplement a send path or a handler in the driver.
- **Don't loosen comparisons to get green.** Classify each failure: code bug,
  model bug (spec wrong about code or environment), abstraction bug, driver
  bug. Fix the right one, with the engineer.
- **Prove it bites.** Seed hidden-state bugs on a scratch branch and check
  harness 2 catches them (phase B4). A harness that has never failed proves
  nothing.
- **Read failures from the shortest trace.** Graph traces are ordered
  shallow-first; stop at the first failure. For a specific situation, make the
  shortest trace to it with `graph_traces.py --reach`.
