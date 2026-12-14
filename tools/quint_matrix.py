#!/usr/bin/env python3
"""Check a Quint spec with TLC for every environment x variant in a matrix,
and compare each result with its expected outcome.

    python3 tools/quint_matrix.py example/quint/matrix.json --out /tmp/qm
    python3 tools/quint_matrix.py spec/matrix.json \
        --dump-variant correct --dump-dir spec/graphs     # state graphs too

matrix.json (paths relative to the matrix file):
{
  "spec": "OmsOrder.qnt",
  "module": "OmsOrder",
  "base": {"Orders": "Set(\\"o1\\")", "InitQty": "2", ...},   every const, as Quint
  "invariants": ["Safety"],                                     checked in every run
  "temporal": ["TerminalIsFinal", "RequestsResolve"],           checked in every run
  "envs": {"one stream": {"set": {"TradesOnSeparateStream": "false"}}, ...},
  "variants": {
    "correct": {"expect": {"one stream": "pass", ...}},
    "BugX": {"set": {"BugX": "true"}, "expect": {"one stream": "FAILS", ...}},
    "assert CumWithinQty": {"invariants": ["CumWithinQty"], "expect": {...}}
  }
}

Quint has no config file to override constants, so for each combination the
script writes an instance module next to the spec (_qm_<n>.qnt, deleted
afterwards) and runs `quint verify --backend=tlc` on it. Quint is run as
`quint`, or as $QUINT (e.g. QUINT="npx quint").

--dump-variant/--dump-dir also write <env>.dot, the TLC state graph of that
variant per environment, with Quint's name prefixes and sum-type encoding
removed (ready for graph_traces.py and extract_step_cases.py).

Notes: runs are sequential on purpose (each `quint verify` starts an Apalache
server on localhost:8822 to translate the spec). `quint verify --backend=tlc`
runs TLC with -deadlock, i.e. deadlock checking OFF; express "never stuck" as an
invariant if the real spec relies on it.
TLC is taken from $TLA_TOOLS_JAR / --tla-tools, else from the Apalache jar
Quint downloaded (it contains TLC).

Exits 1 if any result differs from its "expect".
"""
import argparse
import glob
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def slug(text):
    return re.sub(r"[^A-Za-z0-9_.-]+", "_", text)


def find_tlc_jar(given):
    for cand in (given, os.environ.get("TLA_TOOLS_JAR")):
        if cand and os.path.isfile(cand):
            return cand
    home = os.environ.get("QUINT_HOME") or os.path.expanduser("~/.quint")
    jars = sorted(glob.glob(os.path.join(home, "apalache-dist-*/apalache/lib/apalache.jar")))
    return jars[-1] if jars else None


def instance_source(name, module, spec_stem, consts):
    body = ",\n    ".join(f"{k} = {v}" for k, v in consts.items())
    return f'module {name} {{\n  import {module}(\n    {body}\n  ).* from "./{spec_stem}"\n}}\n'


def parse_result(output, inst, module, invariants):
    m = re.search(r"([\d,]+) distinct states found", output)
    states = m.group(1) if m else "?"
    if "[ok]" in output:
        return "pass", f"pass ({states} states)"
    if "[violation]" not in output:
        return "ERROR", "ERROR (see log)"
    steps = len(re.findall(r"^State \d+:", output, flags=re.M)) - 1
    if re.search(r"Error: Invariant \S+ is violated", output):
        what = "+".join(invariants)
    else:
        m = re.search(r"Error: Action property (\S+) is violated", output)
        if m:
            what = m.group(1).replace(f"{inst}_{module}_", "")
        elif "Temporal properties were violated" in output:
            what = "liveness"
        else:
            what = "violation"
    return "FAILS", f"FAILS {what} ({steps} steps)"


def dump_graph(quint, spec, inst_file, inst, invariants, out_dot, tlc_jar):
    with tempfile.TemporaryDirectory() as tmp:
        cmd = [os.path.join(HERE, "quint_to_tla.sh"), inst_file, inst, tmp]
        if invariants:
            cmd.append("--invariant=" + ",".join(invariants))
        env = dict(os.environ, QUINT=" ".join(quint))
        subprocess.run(cmd, check=True, capture_output=True, text=True,
                       cwd=os.path.dirname(spec), env=env)
        raw = os.path.join(tmp, inst + ".dot")
        proc = subprocess.run(
            ["java", "-XX:+UseParallelGC", "-cp", tlc_jar, "tlc2.TLC", "-workers", "1",
             "-noGenerateSpecTE", "-metadir", os.path.join(tmp, "states"),
             "-dump", "dot,actionlabels", raw, "-config", os.path.join(tmp, inst + ".cfg"),
             os.path.join(tmp, inst + ".tla")],
            capture_output=True, text=True, cwd=tmp)
        if "No error has been found" not in proc.stdout:
            raise SystemExit(f"TLC failed while dumping {out_dot}:\n{proc.stdout[-3000:]}")
        subprocess.run([sys.executable, os.path.join(HERE, "normalize_quint_dot.py"), raw, out_dot],
                       check=True, capture_output=True, text=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("matrix")
    ap.add_argument("--out", default=None, help="where to keep each run's log")
    ap.add_argument("--dump-variant", default=None)
    ap.add_argument("--dump-dir", default=None)
    ap.add_argument("--tla-tools", default=None)
    args = ap.parse_args()

    mpath = os.path.abspath(args.matrix)
    m = json.load(open(mpath))
    spec = os.path.join(os.path.dirname(mpath), m["spec"])
    spec_dir, spec_stem = os.path.dirname(spec), os.path.splitext(os.path.basename(spec))[0]
    module, base = m["module"], m["base"]
    quint = shlex.split(os.environ.get("QUINT", "quint"))
    out = args.out or tempfile.mkdtemp(prefix="quint_matrix_")
    os.makedirs(out, exist_ok=True)
    tlc_jar = find_tlc_jar(args.tla_tools) if args.dump_variant else None
    if args.dump_variant and not tlc_jar:
        raise SystemExit("no TLC jar: pass --tla-tools or run `quint verify` once")

    apalache_out = os.path.join(spec_dir, "_apalache-out")
    had_apalache_out = os.path.exists(apalache_out)
    envs = m.get("envs") or {"default": {}}
    rows, unexpected, n = [], False, 0
    for vname, variant in m["variants"].items():
        row = [vname]
        for ename, env in envs.items():
            n += 1
            consts = dict(base)
            for k, v in {**env.get("set", {}), **variant.get("set", {})}.items():
                if k not in base:
                    raise SystemExit(f"{vname}/{ename}: constant {k} is not in base")
                consts[k] = v
            invs = m.get("invariants", []) + env.get("invariants", []) + variant.get("invariants", [])
            temps = m.get("temporal", []) + env.get("temporal", []) + variant.get("temporal", [])
            inst = f"QM_{n}"
            inst_file = os.path.join(spec_dir, f"_qm_{n}.qnt")
            with open(inst_file, "w") as fh:
                fh.write(instance_source(inst, module, spec_stem, consts))
            try:
                cmd = quint + ["verify", inst_file, f"--main={inst}", "--backend=tlc"]
                cmd.append("--invariant=" + ",".join(invs) if invs else "--no-invariant")
                if temps:
                    cmd.append("--temporal=" + ",".join(temps))
                t0 = time.time()
                proc = subprocess.run(cmd, capture_output=True, text=True, cwd=spec_dir)
                output = proc.stdout + proc.stderr
                verdict, cell = parse_result(output, inst, module, invs)
                with open(os.path.join(out, slug(f"{ename}__{vname}") + ".log"), "w") as fh:
                    fh.write(" ".join(cmd) + "\n\n" + output)
                if args.dump_variant == vname and verdict == "pass":
                    os.makedirs(args.dump_dir, exist_ok=True)
                    dump_graph(quint, spec, inst_file, inst, invs,
                               os.path.join(os.path.abspath(args.dump_dir), slug(ename) + ".dot"),
                               tlc_jar)
            finally:
                os.remove(inst_file)
            expected = variant.get("expect", {}).get(ename)
            if verdict == "ERROR" or (expected is not None and verdict != expected):
                unexpected = True
                if expected is not None:
                    cell += f"  [expected {expected}]"
            row.append(cell)
            print(f"{vname:<30} {ename:<26} {cell}  [{time.time() - t0:.0f}s]", flush=True)
        rows.append(row)

    if not had_apalache_out:
        shutil.rmtree(apalache_out, ignore_errors=True)
    print(f"\nlogs: {out}\n")
    print("| variant | " + " | ".join(envs) + " |")
    print("|---|" + "---|" * len(envs))
    for r in rows:
        print("| " + " | ".join(r) + " |")
    sys.exit(1 if unexpected else 0)


if __name__ == "__main__":
    main()
