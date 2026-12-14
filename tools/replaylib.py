"""Shared helpers for the replay-trace tools.

Reads TLC state graphs (DOT, from `-dump dot,actionlabels`) and Quint ITF
traces, builds the abstract "view" of main's state, computes what each step
did to the message channels, and finds a small set of paths that covers a
set of transitions.
"""
import json
import os
import re
from collections import defaultdict, deque

from tlcvalue import parse_state

NODE = re.compile(r'^(-?\d+) \[label="((?:[^"\\]|\\.)*)"(.*)$')
EDGE = re.compile(r'^(-?\d+) -> (-?\d+) \[label="((?:[^"\\]|\\.)*)"')
_ESC = {"n": "\n", '"': '"', "\\": "\\"}


def dot_unescape(s):
    return re.sub(r"\\(.)", lambda m: _ESC.get(m.group(1), "\\" + m.group(1)), s)


def canon(v):
    return json.dumps(v, sort_keys=True, separators=(",", ":"))


# ---- values ----
def collapse_unit_variants(v):
    """Quint sum-type values compile to Apalache variants, which TLC prints as
    [Live |-> [tag |-> "UNIT"]]. Collapse those to "Live"."""
    if isinstance(v, dict):
        if len(v) == 1:
            (k, x), = v.items()
            if x == {"tag": "UNIT"}:
                return k
        return {k: collapse_unit_variants(x) for k, x in v.items()}
    if isinstance(v, list):
        return [collapse_unit_variants(x) for x in v]
    return v


def itf_value(v):
    """Decode an ITF (Informal Trace Format) value into the same shapes the
    TLC graph produces: maps and records -> dicts, lists/tuples/sets -> lists,
    unit variants -> their tag, other variants -> {tag: value}."""
    if isinstance(v, dict):
        if "#bigint" in v:
            return int(v["#bigint"])
        if "#map" in v:
            out = {}
            for k, x in v["#map"]:
                k = itf_value(k)
                out[k if isinstance(k, str) else canon(k)] = itf_value(x)
            return out
        if "#tup" in v:
            return [itf_value(x) for x in v["#tup"]]
        if "#set" in v:
            return sorted((itf_value(x) for x in v["#set"]), key=canon)
        if set(v) == {"tag", "value"}:
            if v["value"] == {"#tup": []}:
                return v["tag"]
            return {v["tag"]: itf_value(v["value"])}
        return {k: itf_value(x) for k, x in v.items()}
    if isinstance(v, list):
        return [itf_value(x) for x in v]
    return v


def common_prefix(names, sep):
    """The module prefix Quint puts on every name (OneStream_OmsOrder_ in
    compiled TLA+, OneStream::OmsOrder:: in ITF), or "" if there is none."""
    names = [n for n in names if not n.startswith("mbt::") and n != "#meta"]
    if not names:
        return ""
    p = os.path.commonprefix(names)
    cut = p.rfind(sep)
    p = p[: cut + len(sep)] if cut >= 0 else ""
    return p if p and all(n.startswith(p) for n in names) else ""


# ---- TLC state graphs ----
def read_graph(path, prefix="auto"):
    """Return (nodes {id: state}, edges [(src, dst, label)], inits [ids]).

    Strips Quint's module prefix from variable names and action labels
    (auto-detected unless given) and collapses unit variants, so graphs of a
    TLA+ spec and of a Quint spec compiled to TLA+ look the same."""
    raw_nodes, edges, inits = {}, [], []
    with open(path) as fh:
        for line in fh:
            m = EDGE.match(line)
            if m:
                edges.append((m.group(1), m.group(2), dot_unescape(m.group(3))))
                continue
            m = NODE.match(line)
            if m:
                raw_nodes[m.group(1)] = parse_state(dot_unescape(m.group(2)))
                if "style = filled" in m.group(3):
                    inits.append(m.group(1))
    if prefix == "auto":
        names = {k for st in raw_nodes.values() for k in st}
        prefix = common_prefix(names, "_")
    nodes = {}
    for nid, st in raw_nodes.items():
        nodes[nid] = collapse_unit_variants(
            {(k[len(prefix):] if prefix and k.startswith(prefix) else k): v for k, v in st.items()})
    if prefix:
        edges = [(s, d, a[len(prefix):] if a.startswith(prefix) else a) for s, d, a in edges]
    if not inits:  # older TLC builds: fall back to states nothing leads to
        indeg = defaultdict(int)
        for _, d, _ in edges:
            indeg[d] += 1
        inits = [n for n in nodes if indeg[n] == 0]
    return nodes, edges, inits


def action_name(label):
    return label.split("(", 1)[0]


def action_args(label):
    i = label.find("(")
    return label[i + 1:-1] if i >= 0 and label.endswith(")") else ""


# ---- views ----
def parse_only_if(specs):
    out = {}
    for spec in specs or []:
        field, cond = spec.split(":", 1)
        other, value = cond.split("=", 1)
        out[field] = (other, value)
    return out


def make_view(state, fields, only_if=None, flatten=None):
    """Main's abstract state, as the C++ abstraction function must produce it."""
    view = {f: state[f] for f in fields}
    for field, (other, value) in (only_if or {}).items():
        if field not in view:
            continue
        v, cond = view[field], view.get(other, state.get(other))
        if isinstance(v, dict) and isinstance(cond, dict):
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


# ---- channels ----
def channel_delta(before, after):
    """What one step did to a FIFO channel: (consumed from the head,
    appended at the tail). None if the change isn't a FIFO operation."""
    before, after = before or [], after or []
    for k in range(len(before) + 1):
        rest = before[k:]
        if after[: len(rest)] == rest:
            return before[:k], after[len(rest):]
    return None


def step_record(action_label, s0, s1, channels, fields, only_if, flatten, with_state):
    step = {"action": action_name(action_label), "args": action_args(action_label)}
    consumed, appended = {}, {}
    for ch in channels:
        d = channel_delta(s0.get(ch), s1.get(ch))
        if d is None:
            raise ValueError(f"channel {ch} changed in a non-FIFO way on {action_label}")
        if d[0]:
            consumed[ch] = d[0]
        if d[1]:
            appended[ch] = d[1]
    if consumed:
        step["consumed"] = consumed
    if appended:
        step["appended"] = appended
    step["view"] = make_view(s1, fields, only_if, flatten)
    if with_state:
        step["state"] = s1
    return step


# ---- path covers ----
class Graph:
    """A TLC state graph with a canonical order.

    TLC's node ids are fingerprints, and TLC picks a random fingerprint
    polynomial on every run (and with several workers, edges come out in a
    different order), so two dumps of the same spec are different files.
    Everything here is ordered by state content instead of node id, which
    makes the traces a function of the state graph alone: regenerating them
    gives identical files, whichever TLC build or run produced the dump."""

    def __init__(self, nodes, edges, inits):
        self.nodes = nodes
        key = {n: canon(st) for n, st in nodes.items()}
        self.key = key
        self.ekey = lambda e: (key[e[0]], key[e[1]], e[2])
        self.edges = sorted(set(edges), key=self.ekey)
        self.out = defaultdict(list)
        for e in self.edges:
            self.out[e[0]].append(e)
        inits = sorted(set(inits), key=key.get)
        # breadth-first from the initial states: shortest route to every state
        self.parent = {i: None for i in inits}
        self.dist = {i: 0 for i in inits}
        q = deque(inits)
        while q:
            u = q.popleft()
            for e in self.out[u]:
                if e[1] not in self.parent:
                    self.parent[e[1]] = e
                    self.dist[e[1]] = self.dist[u] + 1
                    q.append(e[1])

    def path_to(self, n):
        p = []
        while self.parent.get(n) is not None:
            e = self.parent[n]
            p.append(e)
            n = e[0]
        return p[::-1]

    def cover(self, targets):
        """Greedy cover: take the shallowest uncovered target, go there by the
        shortest route, then keep following uncovered targets while possible.
        Returns (paths, targets no path can reach)."""
        targets = set(targets)
        unreachable = {e for e in targets if e[0] not in self.parent}
        todo = targets - unreachable
        paths = []
        for e in sorted(todo, key=lambda x: (self.dist[x[0]], self.ekey(x))):
            if e not in todo:
                continue
            p = self.path_to(e[0]) + [e]
            used = set(p)
            node = e[1]
            while True:
                nxt = next((x for x in self.out[node] if x in todo and x not in used), None)
                if nxt is None:
                    break
                p.append(nxt)
                used.add(nxt)
                node = nxt[1]
            todo -= used
            paths.append(p)
        return paths, unreachable
