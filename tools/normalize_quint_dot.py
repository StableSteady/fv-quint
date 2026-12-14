#!/usr/bin/env python3
"""Rewrite a TLC state graph of a Quint spec (compiled with quint_to_tla.sh)
so that tools expecting a plain TLA+ graph can read it.

    python3 tools/normalize_quint_dot.py OneStream.dot OneStream.plain.dot

- strips the MAIN_Module_ prefix from variable names and action labels
  (detected automatically, or --prefix)
- writes Quint sum-type values ([Live |-> [tag |-> "UNIT"]] in TLC's output)
  as plain strings ("Live"); variants that carry a value become a
  one-field record [Tag |-> value]

The first kit's extract_step_cases.py can then run on the result unchanged.
graph_traces.py, itf_to_traces.py and trace_coverage.py in this kit do the
same normalisation themselves, so they can read either file.
Note: sets come out as sequences; none of the kit's tools care.
"""
import argparse
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from replaylib import EDGE, NODE, common_prefix, dot_unescape  # noqa: E402
from replaylib import collapse_unit_variants  # noqa: E402
from tlcvalue import parse_state  # noqa: E402

IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def tla(v):
    if isinstance(v, bool):
        return "TRUE" if v else "FALSE"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, str):
        return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(v, list):
        return "<<" + ", ".join(tla(x) for x in v) + ">>"
    if isinstance(v, dict):
        if v and all(IDENT.match(k) for k in v):
            return "[" + ", ".join(f"{k} |-> {tla(x)}" for k, x in v.items()) + "]"
        return "(" + " @@ ".join(f"{tla(k)} :> {tla(x)}" for k, x in v.items()) + ")"
    raise TypeError(type(v))


def dot_escape(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--prefix", default="auto")
    args = ap.parse_args()

    lines = open(args.src).read().splitlines()
    prefix = args.prefix
    if prefix == "auto":
        names = set()
        for line in lines:
            m = NODE.match(line)
            if m:
                names |= set(parse_state(dot_unescape(m.group(2))))
                if len(names) > 0:
                    break
        prefix = common_prefix(names, "_")

    def strip(name):
        return name[len(prefix):] if prefix and name.startswith(prefix) else name

    out, n_nodes = [], 0
    for line in lines:
        m = EDGE.match(line)
        if m:
            label = dot_escape(strip(dot_unescape(m.group(3))))
            line = line[: m.start(3)] + label + line[m.end(3):]
            out.append(line)
            continue
        m = NODE.match(line)
        if m:
            st = parse_state(dot_unescape(m.group(2)))
            st = collapse_unit_variants({strip(k): v for k, v in st.items()})
            label = "\n".join(f"/\\ {k} = {tla(v)}" for k, v in st.items())
            # keep the node id and attributes, drop the (now stale) tooltip
            attrs = re.sub(r',tooltip="(?:[^"\\]|\\.)*"', "", m.group(3))
            line = f'{m.group(1)} [label="{dot_escape(label)}"{attrs}'
            n_nodes += 1
        out.append(line)
    open(args.dst, "w").write("\n".join(out) + "\n")
    print(f"{n_nodes} states rewritten; prefix stripped: {prefix or '(none)'}", file=sys.stderr)


if __name__ == "__main__":
    main()
