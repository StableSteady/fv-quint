#!/usr/bin/env python3
"""Convert Quint ITF traces (from `quint run --mbt --out-itf`) into replay traces.

    quint run Spec.qnt --main=OneStream --mbt --max-samples=1000 --n-traces=1000 \
        --out-itf='itf/t_{seq}.itf.json'
    python3 tools/itf_to_traces.py itf/ --graph one_stream.dot --env one_stream \
        --view mState,mQty,mCum,pending,pendQty --only-if pendQty:pending=ModReq \
        --flatten o1 --channels toX,toM,toMT > random.json

--graph   a TLC state graph of the same spec and config (tools/quint_to_tla.sh
          + TLC -dump). Each step is matched to a graph transition and takes
          its action label from there. Without it the label comes from
          mbt::actionTaken, which can name a helper action (e.g. an action
          that only copies unchanged variables) instead of the step's own.
Other options as in graph_traces.py. Output format "oms-replay-traces/1".

Quint writes a run's traces longest first, so the first N files of a big run
are not a random sample of N runs: convert whole runs.
"""
import argparse
import glob
import json
import os
import re
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from replaylib import (canon, common_prefix, itf_value, parse_only_if,  # noqa: E402
                       read_graph, step_record)


def itf_files(paths):
    files = []
    for p in paths:
        if os.path.isdir(p):
            files += glob.glob(os.path.join(p, "*.itf.json"))
        else:
            files.append(p)

    def seq(f):
        nums = re.findall(r"(\d+)", os.path.basename(f))
        return (int(nums[-1]) if nums else 0, f)
    return sorted(files, key=seq)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="ITF files or folders of them")
    ap.add_argument("--graph", default=None)
    ap.add_argument("--env", default="default")
    ap.add_argument("--view", required=True)
    ap.add_argument("--only-if", action="append", default=[], metavar="FIELD:OTHER=VALUE")
    ap.add_argument("--flatten", default=None, metavar="KEY")
    ap.add_argument("--channels", required=True)
    ap.add_argument("--with-state", action="store_true")
    args = ap.parse_args()

    fields = [f for f in args.view.split(",") if f]
    channels = [c for c in args.channels.split(",") if c]
    only_if = parse_only_if(args.only_if)

    by_state, labels = {}, defaultdict(list)
    if args.graph:
        nodes, edges, _ = read_graph(args.graph)
        by_state = {canon(st): nid for nid, st in nodes.items()}
        for s, d, a in set(edges):
            labels[(s, d)].append(a)

    traces, n_steps, unmatched = [], 0, 0
    for i, path in enumerate(itf_files(args.inputs)):
        t = json.load(open(path))
        prefix = common_prefix(t.get("vars", []), "::")
        states, taken = [], []
        for s in t["states"]:
            taken.append(s.get("mbt::actionTaken"))
            states.append({k[len(prefix):]: itf_value(v) for k, v in s.items()
                           if k != "#meta" and not k.startswith("mbt::")})
        steps = []
        for k in range(1, len(states)):
            label = taken[k] or "?"
            if args.graph:
                found = labels.get((by_state.get(canon(states[k - 1])), by_state.get(canon(states[k]))))
                if found:
                    label = next((a for a in found if a.split("(")[0] == taken[k]), sorted(found)[0])
                else:
                    unmatched += 1
            steps.append(step_record(label, states[k - 1], states[k], channels, fields,
                                     only_if, args.flatten, args.with_state))
        n_steps += len(steps)
        traces.append({"id": i, "file": os.path.basename(path), "steps": steps})

    json.dump({"format": "oms-replay-traces/1", "source": "quint-itf", "env": args.env,
               "view": fields, "channels": channels, "traces": traces},
              sys.stdout, separators=(",", ":"), sort_keys=True)
    sys.stdout.write("\n")
    print(f"{len(traces)} traces, {n_steps} steps", file=sys.stderr)
    if args.graph and unmatched:
        print(f"warning: {unmatched} steps did not match a transition of the graph "
              "(different spec or config?)", file=sys.stderr)


if __name__ == "__main__":
    main()
