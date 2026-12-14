#!/usr/bin/env python3
"""Build replay traces from a TLC state graph.

Dump the graph first (one dump per environment config):
    java -cp tla2tools.jar tlc2.TLC -noGenerateSpecTE \
        -dump dot,actionlabels one_stream.dot -config one_stream.cfg Spec.tla
For a Quint spec, use tools/quint_to_tla.sh first; this tool strips Quint's
module prefix and collapses its sum-type encoding automatically.

Then:
    python3 tools/graph_traces.py one_stream.dot --env one_stream \
        --view mState,mQty,mCum,pending,pendQty --only-if pendQty:pending=mod \
        --flatten o1 --channels toX,toM,toMT > traces.json

--cover transitions  (default) every transition in the graph is in some trace
--cover apply        every distinct step() case is in some trace; needs
                     --apply ACTION=CHANNEL for each action that is a step() call
--reach EXPR         instead of a cover: the shortest trace to the nearest state
                     where EXPR holds (--reach-limit N: to the N nearest). EXPR is
                     Python over the state's variables, after --flatten, e.g.
                     --flatten o1 --reach "pending == 'mod' and modsSent == 2"
--view, --only-if, --flatten   as in extract_step_cases.py (the expected view
                     after each step)
--channels           FIFO channel variables; each step records what it took
                     from the head ("consumed") and added at the tail ("appended")
--with-state         also store the full model state after each step
                     (needed by trace_coverage.py; makes the file bigger)

Output: {"format": "oms-replay-traces/1", "source": "tlc-graph", "env", "view",
"channels", "traces": [{"id", "steps": [{"action", "args", "consumed",
"appended", "view"[, "state"]}]}]}. The first step of every trace starts from
the initial state, which the replayer creates fresh.
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from replaylib import (Graph, action_name, canon, make_view, parse_only_if,  # noqa: E402
                       read_graph, step_record)


def flat_state(state, flatten):
    if flatten is None:
        return dict(state)
    return {k: (v[flatten] if isinstance(v, dict) and set(v) == {flatten} else v)
            for k, v in state.items()}


def reach_targets(g, nodes, expr, flatten, limit):
    """The `limit` reachable states nearest the initial state where expr holds."""
    code = compile(expr, "--reach", "eval")
    hits = []
    for n in g.parent:
        try:
            ok = eval(code, {"__builtins__": {}}, flat_state(nodes[n], flatten))
        except Exception as ex:  # noqa: BLE001
            raise SystemExit(f"--reach: {ex} (variables: {sorted(nodes[n])})")
        if ok:
            hits.append(n)
    if not hits:
        raise SystemExit("--reach: no reachable state satisfies the expression")
    hits.sort(key=lambda n: (g.dist[n], g.key[n]))
    return hits[:limit]


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("graph")
    ap.add_argument("--env", default="default", help="label stored in the output")
    ap.add_argument("--view", required=True)
    ap.add_argument("--only-if", action="append", default=[], metavar="FIELD:OTHER=VALUE")
    ap.add_argument("--flatten", default=None, metavar="KEY")
    ap.add_argument("--channels", required=True, help="comma-separated FIFO channel variables")
    ap.add_argument("--cover", choices=["transitions", "apply"], default="transitions")
    ap.add_argument("--apply", action="append", default=[], metavar="ACTION=CHANNEL")
    ap.add_argument("--prefix", default="auto",
                    help="module prefix to strip from names (default: detect Quint's)")
    ap.add_argument("--reach", default=None, metavar="EXPR")
    ap.add_argument("--reach-limit", type=int, default=1, metavar="N")
    ap.add_argument("--with-state", action="store_true")
    args = ap.parse_args()

    fields = [f for f in args.view.split(",") if f]
    channels = [c for c in args.channels.split(",") if c]
    only_if = parse_only_if(args.only_if)
    nodes, edges, inits = read_graph(args.graph, args.prefix)
    g = Graph(nodes, edges, inits)

    if args.reach:
        targets = reach_targets(g, nodes, args.reach, args.flatten, args.reach_limit)
        paths, unreachable = [g.path_to(n) for n in targets], set()
    elif args.cover == "transitions":
        targets = g.edges
    else:
        apply = dict(a.split("=", 1) for a in args.apply)
        if not apply:
            raise SystemExit("--cover apply needs at least one --apply ACTION=CHANNEL")
        first = {}
        for e in sorted(g.edges, key=lambda x: (g.dist.get(x[0], 10**9), g.ekey(x))):
            ch = apply.get(action_name(e[2]))
            if ch is None:
                continue
            src = nodes[e[0]]
            case = canon([make_view(src, fields, only_if, args.flatten), src[ch][0]])
            first.setdefault(case, e)
        targets = list(first.values())
    if not args.reach:
        paths, unreachable = g.cover(targets)
    traces = []
    for i, p in enumerate(paths):
        steps = [step_record(e[2], nodes[e[0]], nodes[e[1]], channels, fields, only_if,
                             args.flatten, args.with_state) for e in p]
        traces.append({"id": i, "steps": steps})

    json.dump({"format": "oms-replay-traces/1", "source": "tlc-graph",
               "cover": "reach" if args.reach else args.cover,
               "env": args.env, "view": fields, "channels": channels, "traces": traces},
              sys.stdout, separators=(",", ":"), sort_keys=True)
    sys.stdout.write("\n")
    n_steps = sum(len(p) for p in paths)
    print(f"{len(nodes)} states, {len(g.edges)} transitions, {len(targets)} targets; "
          f"{len(paths)} traces, {n_steps} steps, longest {max(map(len, paths), default=0)}",
          file=sys.stderr)
    if unreachable:
        print(f"warning: {len(unreachable)} targets are not reachable from an initial state",
              file=sys.stderr)


if __name__ == "__main__":
    main()
