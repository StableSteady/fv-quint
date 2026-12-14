#!/usr/bin/env bash
# Regenerate example/graphs/ and example/data/ from the example specs.
#
#   example/build_data.sh           TLC graphs of the TLA+ example, the step()
#                                   table, and the graph-derived replay traces
#   example/build_data.sh --quint   also Quint's random and targeted traces
#
# Needs Java and TLC (see tools/tlc.sh). --quint needs Quint (tested with
# 0.35.0, typescript simulator). The committed data is what this produced;
# rerun it after changing the example specs or tools, then rerun toy/run.sh.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p example/graphs example/data/traces

VIEW=(--view mState,mQty,mCum,pending,pendQty --flatten o1 --channels toX,toM,toMT)
ENVS=(one_stream trades_on_separate_stream)

echo "== 1. TLC state graphs (TLA+ example)"
sed 's/TradesOnSeparateStream = FALSE/TradesOnSeparateStream = TRUE/' \
  example/tla/OmsOrder.cfg > "$tmp/separate.cfg"
for env in "${ENVS[@]}"; do
  cfg=example/tla/OmsOrder.cfg
  [[ $env == one_stream ]] || cfg="$tmp/separate.cfg"
  if ! tools/tlc.sh example/tla/OmsOrder.tla "$cfg" \
      -dump dot,actionlabels "$root/example/graphs/$env.dot" > "$tmp/$env.log" 2>&1; then
    tail -30 "$tmp/$env.log"
    exit 1
  fi
  echo "$env: $(grep -o '[0-9,]* distinct states found' "$tmp/$env.log" | head -1)"
done

echo "== 2. step() table (harness 1)"
python3 tools/extract_step_cases.py --view mState,mQty,mCum,pending,pendQty \
  --apply MainApply=toM --apply MainApplyTrade=toMT --only-if pendQty:pending=mod \
  --flatten o1 one_stream=example/graphs/one_stream.dot \
  trades_on_separate_stream=example/graphs/trades_on_separate_stream.dot \
  > example/data/step_cases.json

echo "== 3. replay traces from the graphs (harness 2)"
for env in "${ENVS[@]}"; do
  python3 tools/graph_traces.py "example/graphs/$env.dot" --env "$env" "${VIEW[@]}" \
    --only-if pendQty:pending=mod > "example/data/traces/$env.json"
done
python3 tools/graph_traces.py example/graphs/one_stream.dot --env one_stream "${VIEW[@]}" \
  --only-if pendQty:pending=mod --cover apply \
  --apply MainApply=toM --apply MainApplyTrade=toMT > example/data/step_cover_one_stream.json
# shortest trace to a named situation: a second modify sent after the first was acked
python3 tools/graph_traces.py example/graphs/one_stream.dot --env one_stream "${VIEW[@]}" \
  --only-if pendQty:pending=mod --reach "pending == 'mod' and modsSent == 2 and mQty != 2" \
  > example/data/reach_one_stream.json

if [[ "${1:-}" != "--quint" ]]; then
  exit 0
fi
quint=(${QUINT:-quint})
spec=example/quint/OmsOrder.qnt

echo "== 4. Quint state graph (for action labels)"
tools/quint_to_tla.sh "$spec" OneStream "$tmp/q" --invariant=Safety > /dev/null
tools/tlc.sh "$tmp/q/OneStream.tla" "$tmp/q/OneStream.cfg" \
  -dump dot,actionlabels "$tmp/q/one_stream.dot" > "$tmp/q/tlc.log" 2>&1 \
  || { tail -30 "$tmp/q/tlc.log"; exit 1; }

echo "== 5. Quint random runs: 1,000, seed 11"
mkdir -p "$tmp/random" "$tmp/targeted"   # quint does not create --out-itf folders
"${quint[@]}" run "$spec" --main=OneStream --backend=typescript --mbt --seed=11 \
  --max-samples=1000 --n-traces=1000 --out-itf="$tmp/random/t_{seq}.itf.json" --verbosity=1
python3 tools/itf_to_traces.py "$tmp/random" --graph "$tmp/q/one_stream.dot" --env one_stream \
  "${VIEW[@]}" --only-if pendQty:pending=ModReq > example/data/random_1k_one_stream.json

echo "== 6. Quint targeted run: first run that reaches a second modify after an acked one"
"${quint[@]}" run "$spec" --main=OneStream --backend=typescript --mbt --seed=5 \
  --max-samples=10000 --out-itf="$tmp/targeted/t_{seq}.itf.json" --verbosity=1 \
  --observation='pending.get("o1") == ModReq and modsSent.get("o1") == 2 and mQty.get("o1") != InitQty'
python3 tools/itf_to_traces.py "$tmp/targeted" --graph "$tmp/q/one_stream.dot" --env one_stream \
  "${VIEW[@]}" --only-if pendQty:pending=ModReq > example/data/targeted_one_stream.json
