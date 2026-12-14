#!/usr/bin/env bash
# Compile one Quint instance module into TLA+ that plain TLC can run, so the
# first kit's tools (state-graph dumps, step() case extraction) work on a
# Quint spec.
#
#   tools/quint_to_tla.sh SPEC.qnt MAIN OUTDIR [--invariant=A,B] [--temporal=P,Q]
#
# Writes OUTDIR/MAIN.tla, OUTDIR/MAIN.cfg, and the Apalache.tla and
# Variants.tla modules the compiled spec extends. Those come from the
# Apalache jar Quint downloads on first use ($QUINT_HOME or ~/.quint), or
# from $APALACHE_JAR. Quint is run as `quint`, or as $QUINT (e.g. "npx quint").
#
# Then, for example:
#   java -cp tla2tools.jar tlc2.TLC -noGenerateSpecTE -dump dot,actionlabels \
#       OUTDIR/MAIN.dot -config OUTDIR/MAIN.cfg OUTDIR/MAIN.tla
# Names in the result carry a MAIN_Module_ prefix and sum types are encoded as
# Apalache variants; graph_traces.py, itf_to_traces.py and trace_coverage.py
# undo both. For the first kit's extract_step_cases.py, run
# normalize_quint_dot.py on the dump first.
set -euo pipefail

if [[ $# -lt 3 ]]; then
  echo "usage: $0 SPEC.qnt MAIN OUTDIR [--invariant=A,B] [--temporal=P,Q]" >&2
  exit 2
fi
spec="$1"; main="$2"; out="$3"; shift 3
invariant=""; temporal=""
for arg in "$@"; do
  case "$arg" in
    --invariant=*) invariant="${arg#--invariant=}" ;;
    --temporal=*)  temporal="${arg#--temporal=}" ;;
    *) echo "unknown option $arg" >&2; exit 2 ;;
  esac
done
quint=(${QUINT:-quint})
mkdir -p "$out"

opts=(--target=tlaplus --main="$main")
[[ -n "$invariant" ]] && opts+=(--invariant="$invariant")
[[ -n "$temporal" ]] && opts+=(--temporal="$temporal")
# Quint prints Apalache's log before the module; keep from the header on.
# Run it inside OUTDIR so Apalache's _apalache-out/ lands there.
spec_abs="$(cd "$(dirname "$spec")" && pwd)/$(basename "$spec")"
out="$(cd "$out" && pwd)"
(cd "$out" && "${quint[@]}" compile "$spec_abs" "${opts[@]}" 2>"$out/compile.log") \
  | sed -n '/^-* MODULE /,$p' > "$out/$main.tla"
if [[ ! -s "$out/$main.tla" ]]; then
  echo "compile failed, see $out/compile.log" >&2
  exit 1
fi

jar="${APALACHE_JAR:-}"
if [[ -z "$jar" ]]; then
  jar="$(ls -d "${QUINT_HOME:-$HOME/.quint}"/apalache-dist-*/apalache/lib/apalache.jar 2>/dev/null | sort -V | tail -1 || true)"
fi
if [[ -z "$jar" || ! -f "$jar" ]]; then
  echo "Apalache jar not found: run 'quint verify' once, or set APALACHE_JAR" >&2
  exit 1
fi
for m in Apalache Variants; do
  unzip -p "$jar" "tla2sany/StandardModules/$m.tla" > "$out/$m.tla"
done

{
  echo "INIT q_init"
  echo "NEXT q_step"
  echo "CHECK_DEADLOCK FALSE"
  [[ -n "$invariant" ]] && echo "INVARIANT q_inv"
  [[ -n "$temporal" ]] && echo "PROPERTY q_temporalProps"
  true
} > "$out/$main.cfg"
echo "wrote $out/$main.tla and $out/$main.cfg"
