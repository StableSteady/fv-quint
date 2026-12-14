#!/usr/bin/env python3
"""Measure how much of a model's state graph a set of replay traces covers.

    python3 tools/trace_coverage.py one_stream.dot random.json graph.json \
        --apply MainApply=toM --apply MainApplyTrade=toMT \
        --view mState,mQty,mCum,pending,pendQty --only-if pendQty:pending=mod --flatten o1

Trace files must be made with --with-state (graph_traces.py or itf_to_traces.py).
Reports, per file: transitions covered, and (with --apply) distinct step()
cases covered. --show-missing lists the step() cases a file never reaches,
with the length of the shortest path to each.
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from replaylib import Graph, action_name, canon, make_view, parse_only_if, read_graph  # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("graph")
    ap.add_argument("traces", nargs="+")
    ap.add_argument("--apply", action="append", default=[], metavar="ACTION=CHANNEL")
    ap.add_argument("--view", default=None)
    ap.add_argument("--only-if", action="append", default=[], metavar="FIELD:OTHER=VALUE")
    ap.add_argument("--flatten", default=None, metavar="KEY")
    ap.add_argument("--show-missing", action="store_true")
    args = ap.parse_args()

    nodes, edges, inits = read_graph(args.graph)
    g = Graph(nodes, edges, inits)
    by_state = {canon(st): nid for nid, st in nodes.items()}
    pairs = {(s, d) for s, d, _ in g.edges}
    apply = dict(a.split("=", 1) for a in args.apply)
    fields = [f for f in (args.view or "").split(",") if f]
    only_if = parse_only_if(args.only_if)

    def case_of(src_state, action):
        ch = apply[action]
        return canon([make_view(src_state, fields, only_if, args.flatten), src_state[ch][0]])

    all_cases = {}
    if apply:
        if not fields:
            raise SystemExit("--apply needs --view")
        for s, d, a in g.edges:
            if action_name(a) in apply:
                c = case_of(nodes[s], action_name(a))
                all_cases[c] = min(all_cases.get(c, 10**9), g.dist.get(s, 10**9) + 1)

    for path in args.traces:
        data = json.load(open(path))
        covered, cases, steps, unmatched = set(), set(), 0, 0
        for t in data["traces"]:
            prev = inits[0] if len(inits) == 1 else None
            for st in t["steps"]:
                if "state" not in st:
                    raise SystemExit(f"{path}: made without --with-state")
                steps += 1
                cur = by_state.get(canon(st["state"]))
                if prev is None or cur is None or (prev, cur) not in pairs:
                    unmatched += 1
                else:
                    covered.add((prev, cur))
                    if apply and st["action"] in apply:
                        cases.add(case_of(nodes[prev], st["action"]))
                prev = cur
        line = (f"{os.path.basename(path)}: {len(data['traces'])} traces, {steps} steps -> "
                f"{len(covered)}/{len(pairs)} transitions ({100 * len(covered) / len(pairs):.0f}%)")
        if apply:
            line += f", {len(cases)}/{len(all_cases)} step() cases"
        if unmatched:
            line += f"  [{unmatched} steps not in the graph]"
        print(line)
        if args.show_missing and apply:
            for c in sorted(set(all_cases) - cases, key=lambda c: (all_cases[c], c)):
                print(f"    missing (shortest path {all_cases[c]} steps): {c}")


if __name__ == "__main__":
    main()
