# 24. Replay trace format (`oms-replay-traces/1`)

Written by `graph_traces.py` and `itf_to_traces.py`; read by the harnesses.
One JSON object per file:

```json
{
  "format": "oms-replay-traces/1",
  "source": "tlc-graph",
  "cover": "transitions",
  "env": "one_stream",
  "view": ["mState", "mQty", "mCum", "pending", "pendQty"],
  "channels": ["toX", "toM", "toMT"],
  "traces": [
    {"id": 0, "steps": [
      {"action": "SendNew", "args": "o1",
       "appended": {"toX": [{"type": "New", "o": "o1", "q": 2}]},
       "view": {"mState": "PendingNew", "mQty": 2, "mCum": 0, "pending": "new"}},
      {"action": "ExchReceive", "args": "",
       "consumed": {"toX": [{"type": "New", "o": "o1", "q": 2}]},
       "appended": {"toM": [{"type": "Ack", "o": "o1", "q": 2, "leaves": 2}]},
       "view": {"mState": "PendingNew", "mQty": 2, "mCum": 0, "pending": "new"}}
    ]}
  ]
}
```

| field | meaning |
|---|---|
| `source` | `tlc-graph` or `quint-itf` |
| `cover` | graph traces only: `transitions`, `apply` or `reach` |
| `env` | label given with `--env`; one file per environment |
| `view` | the view fields, as given with `--view` |
| `channels` | the FIFO channel variables, as given with `--channels` |
| `traces[].id` | sequence number in the file |
| `steps[].action` | action name: the TLC label up to `(`, or the Quint action |
| `steps[].args` | the label's argument text; informational, spelling differs by source |
| `steps[].consumed` | per channel, the messages this step removed from the head |
| `steps[].appended` | per channel, the messages this step added at the tail |
| `steps[].view` | main's view after the step: what the abstraction function must return |
| `steps[].state` | the full model state after the step; only with `--with-state` |

- Every trace starts in the model's initial state; the harness creates it
  fresh. Step 1 is the first transition.
- Channels are FIFO; a step that changes a channel in any other way is an
  error at generation time.
- `consumed`/`appended` are omitted when empty.
- Messages and view values are the model's values: TLA+ strings (`"mod"`,
  field `type`) or Quint constructors (`"ModReq"`, field `kind`). Unit
  variants become their name; a variant with a value becomes
  `{"Name": value}`.
- `view` follows `--only-if` (a field absent from the view means "not
  meaningful in this state") and `--flatten` (a function keyed only by that key
  is replaced by its value).
- Graph traces are ordered by depth of the transition they were built for, so
  early traces are short.
- Files are written with sorted keys and no whitespace, so identical inputs
  give byte-identical files.
