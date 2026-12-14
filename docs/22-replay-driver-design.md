# 22. Designing the driver for the real OMS

The driver is the code that makes one model step happen in the real system.
Start from `harness/replay_harness.template.cpp`; `example/toy/toy_harness.cpp`
is a complete one for the toy. Everything below is a checklist of decisions to
make from the real code, with the engineer. Record them in
`work/replay-mapping.md`.

## 1. Map each model action to an entry point

From the architecture the engineer described (main owns order state and
applies facts; another thread does RX, decryption and field extraction and
hands main facts through a queue; main writes requests straight into a
write-only TX buffer), the actions fall into four kinds. Confirm each against
the code and record `path:line`.

| model action kind | trace shows | driver does |
|---|---|---|
| main sends (new, modify, cancel) | `appended.toX` | call the real send path with the step's parameters; check the TX sink got exactly that request; check the send path didn't refuse |
| exchange takes a request | `consumed.toX`, `appended.toM` | check the consumed request is the oldest one main sent; build the reply fact; queue it |
| exchange acts on its own (fill, unsolicited cancel) | `appended.toM` or `toMT` | build the fact; queue it |
| main applies a fact | `consumed.toM` or `toMT` | run one iteration of main's real apply path, which pops the fact |

Parameters come from the messages in `consumed`/`appended` and from the view,
not from the `args` string (its spelling differs between TLA+ and Quint graphs).

## 2. The world, fresh per trace

Everything one trace can touch: the order store, a fake TX sink, the queue(s)
main pops facts from (one per model channel), a clock the harness controls,
order-id and request-id generators, and any session state (sequence numbers).
Build all of it fresh for every trace. Static or global state that can't be
rebuilt in-process is a finding in itself; until it is fixed, run each trace
in a forked child (slower, still fine for thousands of traces).

## 3. Seams that leave the hot path alone

The test binary needs main's order-state code with a different TX sink, fact
source and clock. In order of preference:

1. a seam that already exists: a template parameter, a policy type, an
   interface used only at startup;
2. a test-only translation unit or link-time substitution that provides the
   TX buffer and doorbell symbols;
3. a production change that adds a compile-time seam (a template parameter
   defaulted to the production type).

Never add virtual calls, function pointers, runtime flags or branches to the
production hot path for testability. Any production change needs the
evidence the first kit asks for (before/after disassembly of the affected
functions, or the latency benchmark under the real firing pattern) and the
engineer's approval.

## 4. The TX side

- The production TX buffer is write-only memory and the doorbell starts the
  transmission. In the harness, back the buffer with ordinary memory and
  record each doorbell, so each send step can decode exactly what main wrote.
- Decode with the real message layout and compare with the model request
  (type, quantity, order). On non-send steps, nothing new may appear.
- If the record main forwards to the RX/TCP thread after the hot path is
  reachable in the test binary, capture it too. It is where checks like the
  first kit's "retransmitted bytes are bit-identical" can attach.

## 5. The fact side: two injection levels

- **Fact level** (start here): build the record the RX thread hands main,
  from the model fact, and push it onto main's queue. Tests main's logic.
- **Wire level** (later, optional): encode the exchange message, encrypt it as
  the exchange would, and run the RX thread's receive, decrypt and extract
  code on it, then push its output. Also tests field extraction. Needs the
  session crypto state set up in the harness.

## 6. Comparing

- The view after every step, through harness 1's abstraction function. It must
  produce the same keys and spellings as the trace view, and apply the same
  `--only-if` and `--flatten` rules the traces were generated with.
- Outbound requests on every step (section 4).
- Optionally, invariants on hidden state that the code documents (a saved
  quantity is set exactly while a modify is pending, and so on). These turn
  "wrong but invisible within the bounds" into a failure.

## 7. Identifiers

The model names orders `o1`, `o2`. The real ids (order handle, ClOrdID, slot
index) are created by the first send. Keep a map in the world and translate
in the handlers. With two orders in the model, check the map is never reused
wrongly.

## 8. Determinism

Single thread. No wall clock (inject the clock). No randomness without a
fixed seed. Results must not depend on trace order: run any single trace alone
and get the same result.

## 9. Dispatch by name or by channel change

- **By name** (the template): a table from action name to handler. Unknown
  names fail loudly, which catches spec changes the mapping hasn't caught up
  with. Needs reliable names: TLC graph labels are; Quint's
  `mbt::actionTaken` isn't always (`itf_to_traces.py --graph` fixes it).
- **By channel change** (the toy): appended to `toX` means a send, consumed
  from `toM` means an apply, and so on. Works for traces from any source and
  any spelling, but can't tell apart two actions with the same channel effect.

## 10. Failure output

Trace id, step number, action, expected vs actual view (field by field), and
the trace prefix up to the failing step. Stop at the first failure by
default: graph traces are ordered shallow-first, so it is a short one. Make a
regression trace for a specific failure with `graph_traces.py --reach`.

## 11. Builds

- The production optimisation level and flags, so optimiser-dependent bugs
  (UB, aliasing) can show.
- Separately with `-fsanitize=address,undefined`.
- If the team builds with contracts enabled (C++26 contracts, as discussed in
  the first kit), a build with contract checking on.
