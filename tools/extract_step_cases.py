#!/usr/bin/env python3
"""Turn TLC state graphs into the table of cases the real step() must implement.

1. Dump the state graph of each environment's config:
     java -cp tla2tools.jar tlc2.TLC -noGenerateSpecTE \
         -dump dot,actionlabels env1.dot -config env1.cfg Spec.tla
2. Extract:
     python3 tools/extract_step_cases.py \
         --view mState,mQty,mCum,pending,pendQty \
         --apply MainApply=toM --apply MainApplyTrade=toMT \
         --only-if pendQty:pending=mod \
         env1=env1.dot env2=env2.dot > step_cases.json

--view     the spec variables that make up main's abstract order state
           (what the C++ abstraction function must produce)
--apply    ACTION=CHANNEL: edges labelled ACTION are calls of step(); the
           fact is the head of CHANNEL in the source state, so the spec needs
           no extra "last event" variable
--only-if  FIELD:OTHER=VALUE drops FIELD from a view unless OTHER == VALUE
           (for fields that are meaningful only in some states); for per-order
           functions the check is done per order
--flatten  KEY unwraps functions whose only key is KEY, e.g. o1 in a
           single-order model

Each output row is {"before", "fact", "after", "envs"}. A (before, fact) pair
with more than one "after" means Handle() is not a function of the view: either
the view is missing a variable or the spec is non-deterministic. The script
reports those and exits non-zero.
"""
import argparse
import json
import os
import re
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tlcvalue import parse_state  # noqa: E402

NODE = re.compile(r'^(-?\d+) \[label="((?:[^"\\]|\\.)*)"')
EDGE = re.compile(r'^(-?\d+) -> (-?\d+) \[label="([^"]*)"')


def unescape(s):
    return s.replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")


def make_view(state, fields, only_if, flatten):
    view = {f: state[f] for f in fields}
    for field, (other, value) in only_if.items():
        if field not in view:
            continue
        v, cond = view[field], view.get(other, state.get(other))
        if isinstance(v, dict) and isinstance(cond, dict):
            # per-order function: keep only the entries where the condition holds
            kept = {k: x for k, x in v.items() if str(cond.get(k)) == value}
            if kept:
                view[field] = kept
            else:
                del view[field]
        elif str(cond) != value:
            del view[field]
    if flatten is not None:
        for f, v in list(view.items()):
            if isinstance(v, dict) and set(v) == {flatten}:
                view[f] = v[flatten]
    return view


def cases_from(path, fields, apply, only_if, flatten):
    nodes, edges = {}, []
    with open(path) as fh:
        for line in fh:
            m = EDGE.match(line)
            if m:
                edges.append(m.groups())
                continue
            m = NODE.match(line)
            if m:
                nodes[m.group(1)] = unescape(m.group(2))
    parsed = {}

    def state(nid):
        if nid not in parsed:
            parsed[nid] = parse_state(nodes[nid])
        return parsed[nid]

    found = defaultdict(set)
    for src, dst, label in edges:
        action = label.split("(")[0]
        if action not in apply:
            continue
        s, d = state(src), state(dst)
        channel = s[apply[action]]
        if not channel:
            raise SystemExit(f"{path}: {action} edge from a state with empty {apply[action]}")
        fact = channel[0]
        before = make_view(s, fields, only_if, flatten)
        after = make_view(d, fields, only_if, flatten)
        found[json.dumps([before, fact], sort_keys=True)].add(json.dumps(after, sort_keys=True))
    return found


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--view", required=True)
    ap.add_argument("--apply", action="append", required=True, metavar="ACTION=CHANNEL")
    ap.add_argument("--only-if", action="append", default=[], metavar="FIELD:OTHER=VALUE")
    ap.add_argument("--flatten", default=None, metavar="KEY",
                    help="unwrap functions whose only key is KEY (single-order models)")
    ap.add_argument("graphs", nargs="+", metavar="ENV=FILE.dot")
    args = ap.parse_args()

    fields = [f.strip() for f in args.view.split(",") if f.strip()]
    apply = dict(a.split("=", 1) for a in args.apply)
    only_if = {}
    for spec in args.only_if:
        field, cond = spec.split(":", 1)
        other, value = cond.split("=", 1)
        only_if[field] = (other, value)

    merged = defaultdict(lambda: {"afters": set(), "envs": []})
    for g in args.graphs:
        env, path = g.split("=", 1)
        for key, afters in cases_from(path, fields, apply, only_if, args.flatten).items():
            merged[key]["afters"] |= afters
            merged[key]["envs"].append(env)

    rows, nondet = [], []
    for key in sorted(merged):
        before, fact = json.loads(key)
        afters = [json.loads(a) for a in sorted(merged[key]["afters"])]
        row = {"before": before, "fact": fact,
               "after": afters[0] if len(afters) == 1 else afters,
               "envs": merged[key]["envs"]}
        if len(afters) != 1:
            nondet.append(row)
        rows.append(row)

    json.dump(rows, sys.stdout, indent=1, sort_keys=True)
    sys.stdout.write("\n")
    by_env = defaultdict(int)
    for r in rows:
        by_env[" + ".join(r["envs"])] += 1
    print(f"{len(rows)} step() cases", file=sys.stderr)
    for k, n in sorted(by_env.items()):
        print(f"  reachable in {k}: {n}", file=sys.stderr)
    if nondet:
        print(f"{len(nondet)} (state, fact) pairs have more than one outcome; "
              "the view is incomplete or the spec is non-deterministic", file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
