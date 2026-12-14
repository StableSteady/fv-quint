#!/usr/bin/env python3
"""Check that two step() case tables describe the same behaviour, e.g. the
TLA+ spec and its Quint port, before switching CI from one to the other.

    python3 tools/compare_step_tables.py tla_cases.json quint_cases.json \
        --rename NotSent=None NoReq=none NewReq=new ModReq=mod CanReq=can \
        --field kind=type

--rename OLD=NEW    rename string values in the second table (enum spellings)
--field OLD=NEW     rename fields in the second table's facts and views
--drop-fact-field   ignore a fact field in both (e.g. the order id)
--env A=B           compare only rows of env A in the first table with rows of
                    env B in the second (repeatable); default: all rows

Exits 1 if any (before, fact) pair is missing from either side or has a
different outcome.
"""
import argparse
import json
import sys


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("a")
    ap.add_argument("b")
    ap.add_argument("--rename", nargs="*", default=[], metavar="OLD=NEW")
    ap.add_argument("--field", nargs="*", default=[], metavar="OLD=NEW")
    ap.add_argument("--drop-fact-field", nargs="*", default=[])
    ap.add_argument("--env", action="append", default=[], metavar="A=B")
    args = ap.parse_args()

    values = dict(r.split("=", 1) for r in args.rename)
    fields = dict(f.split("=", 1) for f in args.field)
    envs = dict(e.split("=", 1) for e in args.env)

    def fix(v, rename):
        if isinstance(v, dict):
            return {(fields.get(k, k) if rename else k): fix(x, rename) for k, x in v.items()}
        if isinstance(v, list):
            return [fix(x, rename) for x in v]
        if isinstance(v, str) and rename:
            return values.get(v, v)
        return v

    def load(path, rename, env_filter):
        table = {}
        for row in json.load(open(path)):
            if env_filter is not None and not set(row.get("envs", [])) & env_filter:
                continue
            fact = {k: v for k, v in fix(row["fact"], rename).items() if k not in args.drop_fact_field}
            key = json.dumps([fix(row["before"], rename), fact], sort_keys=True)
            table[key] = json.dumps(fix(row["after"], rename), sort_keys=True)
        return table

    a = load(args.a, False, set(envs) if envs else None)
    b = load(args.b, True, set(envs.values()) if envs else None)
    only_a, only_b = sorted(set(a) - set(b)), sorted(set(b) - set(a))
    differ = sorted(k for k in set(a) & set(b) if a[k] != b[k])
    print(f"{len(a)} cases in {args.a}, {len(b)} in {args.b}: "
          f"{len(only_a)} only in the first, {len(only_b)} only in the second, "
          f"{len(differ)} with different outcomes")
    for title, keys in (("only in first", only_a), ("only in second", only_b)):
        for k in keys[:5]:
            print(f"  {title}: {k}")
    for k in differ[:5]:
        print(f"  differs: {k}\n    first:  {a[k]}\n    second: {b[k]}")
    sys.exit(1 if only_a or only_b or differ else 0)


if __name__ == "__main__":
    main()
