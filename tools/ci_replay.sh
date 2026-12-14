#!/usr/bin/env bash
# CI entry point for the replay harness.
#
#   tools/ci_replay.sh [path/to/replay.env]        (default: spec/replay.env)
#
# Expects the state graphs of the real handlers, one .dot per environment, in
# $GRAPH_DIR. Make them in an earlier CI step:
#   TLA+ spec (first kit): python3 tools/run_matrix.py ... --dump-variant correct --dump-dir $GRAPH_DIR
#   Quint spec (this kit): python3 tools/quint_matrix.py spec/matrix.json --dump-variant correct --dump-dir $GRAPH_DIR
#
# replay.env (shell syntax; see example/replay.env):
#   GRAPH_DIR      folder with <env>.dot state graphs
#   TRACE_DIR      folder of committed traces, <env>.json per environment; leave
#                  empty to replay freshly generated traces without committing them
#   VIEW, ONLY_IF, FLATTEN, CHANNELS   as for graph_traces.py (ONLY_IF space-separated)
#   COVER          transitions (default) or apply
#   APPLY          space-separated ACTION=CHANNEL list (needed for COVER=apply)
#   CPP_REPLAY_CMD optional: command run once per trace file; {} is replaced by its path
#
# Fails when the traces regenerated from the graphs differ from the committed
# ones (the spec changed: regenerate, review the diff, commit) or when the C++
# replay fails. Traces are a pure function of the state graph (ordered by state
# content), so regenerating from an unchanged spec gives identical files.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
conf="${1:-$root/spec/replay.env}"
# shellcheck disable=SC1090
source "$conf"
cd "$root"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

args=(--view "$VIEW" --channels "$CHANNELS" --cover "${COVER:-transitions}")
for o in ${ONLY_IF:-}; do args+=(--only-if "$o"); done
for a in ${APPLY:-}; do args+=(--apply "$a"); done
if [[ -n "${FLATTEN:-}" ]]; then args+=(--flatten "$FLATTEN"); fi

status=0
shopt -s nullglob
dots=("$GRAPH_DIR"/*.dot)
if [[ ${#dots[@]} -eq 0 ]]; then
  echo "no state graphs in $GRAPH_DIR" >&2
  exit 1
fi
for dot in "${dots[@]}"; do
  case "$dot" in *_liveness.dot) continue ;; esac
  env="$(basename "$dot" .dot)"
  echo "== $env"
  python3 tools/graph_traces.py "$dot" --env "$env" "${args[@]}" > "$tmp/$env.json"
  traces="$tmp/$env.json"
  if [[ -n "${TRACE_DIR:-}" ]]; then
    if ! cmp -s "$tmp/$env.json" "$TRACE_DIR/$env.json"; then
      echo "replay traces for $env differ from $TRACE_DIR/$env.json: the spec or its"
      echo "config changed. Regenerate with the same options, review the diff, commit."
      status=1
      continue
    fi
    traces="$TRACE_DIR/$env.json"
  fi
  if [[ -n "${CPP_REPLAY_CMD:-}" ]]; then
    eval "${CPP_REPLAY_CMD//\{\}/$traces}" || status=1
  fi
done
exit $status
