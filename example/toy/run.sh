#!/usr/bin/env bash
# Build the toy harness and run both harnesses against the correct toy OMS and
# each seeded bug. Needs a C++20 compiler; the runs take well under a second.
#
#   example/toy/run.sh        one summary line per run
#   example/toy/run.sh -v     also print the first failure of each run
set -euo pipefail
cd "$(dirname "$0")"
g++ -std=c++20 -O2 -Wall -Wextra -I third_party -o toy_harness toy_harness.cpp
D=../data
names=("correct toy OMS" "bug 1: cancel-reject sets Live" "bug 2: modify-ack keeps the saved flag"
       "bug 3: ack always sets Live")
runs=(
  "table $D/step_cases.json --env=one_stream|H1 step() table, one stream"
  "table $D/step_cases.json --env=trades_on_separate_stream|H1 step() table, separate trade stream"
  "replay $D/traces/one_stream.json|H2 graph, every transition, one stream"
  "replay $D/traces/trades_on_separate_stream.json|H2 graph, every transition, separate trade stream"
  "replay $D/step_cover_one_stream.json|H2 graph, every step() case, one stream"
  "replay $D/reach_one_stream.json|H2 graph, shortest trace to a situation"
  "replay $D/random_1k_one_stream.json|H2 Quint, 1,000 random runs, one stream"
  "replay $D/targeted_one_stream.json|H2 Quint, 1 run that reaches a situation"
)
for bug in 0 1 2 3; do
  echo
  echo "################ ${names[$bug]}"
  for r in "${runs[@]}"; do
    cmd="${r%%|*}"
    label="${r#*|}"
    # shellcheck disable=SC2086
    out="$(./toy_harness $cmd --bug=$bug || true)"
    printf "  %-50s %s\n" "$label" "$(tail -1 <<<"$out")"
    if [[ "${1:-}" == "-v" ]]; then sed '$d; s/^/      /' <<<"$out"; fi
  done
done
