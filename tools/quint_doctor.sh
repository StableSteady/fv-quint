#!/usr/bin/env bash
# Check the Quint toolchain this kit was tested with, and say what is missing.
#
#   tools/quint_doctor.sh            versions + quick smoke test on the example
#   QUINT="npx quint" tools/quint_doctor.sh
#
# Tested with: Quint 0.35.0, Apalache 0.62.4 (downloaded by Quint into
# ~/.quint on first `quint verify`), Java 21, Node 22.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
quint=(${QUINT:-quint})
ok=1

say() { printf "%-22s %s\n" "$1" "$2"; }

if v="$("${quint[@]}" --version 2>/dev/null)"; then
  say "quint" "$v (tested: 0.35.0)"
else
  say "quint" "MISSING: npm i -g @informalsystems/quint@0.35.0"
  ok=0
fi
if v="$(node --version 2>/dev/null)"; then say "node" "$v"; else say "node" "MISSING"; ok=0; fi
if v="$(java -version 2>&1 | grep -m1 -E 'version')"; then
  say "java" "$v"
  major="$(sed -E 's/.*version "([0-9]+).*/\1/' <<<"$v")"
  if [[ "$major" =~ ^[0-9]+$ && "$major" -lt 21 ]]; then
    say "" "Apalache 0.62.x jars need Java 21 (class file version 65)"
    ok=0
  fi
else
  say "java" "MISSING (needed by every model checker)"
  ok=0
fi
dist="$(ls -d "${QUINT_HOME:-$HOME/.quint}"/apalache-dist-* 2>/dev/null | sort -V | tail -1)"
if [[ -n "$dist" ]]; then
  say "apalache dist" "$dist"
else
  say "apalache dist" "not downloaded yet: the first 'quint verify' fetches it"
fi
if [[ -n "${TLA_TOOLS_JAR:-}" ]]; then say "TLC" "$TLA_TOOLS_JAR"
elif [[ -f "$root/tools/vendor/tla2tools.jar" ]]; then say "TLC" "$root/tools/vendor/tla2tools.jar"
elif [[ -n "$dist" ]]; then say "TLC" "inside $dist/apalache/lib/apalache.jar"
else say "TLC" "none yet"; fi

if [[ "${1:-}" != "--no-smoke" && $ok -eq 1 ]]; then
  spec="$root/example/quint/OmsOrder.qnt"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  cp "$spec" "$tmp/"
  cd "$tmp"
  if "${quint[@]}" typecheck OmsOrder.qnt >/dev/null 2>&1; then say "typecheck" "ok"; else say "typecheck" "FAILED"; ok=0; fi
  if "${quint[@]}" run OmsOrder.qnt --main=CancelRejectBug --invariant=Safety --backend=typescript \
       --max-samples=10000 --seed=1 >/dev/null 2>&1; then
    say "run (typescript)" "UNEXPECTED: no violation found in CancelRejectBug"
    ok=0
  else
    say "run (typescript)" "ok (finds the seeded bug)"
  fi
  if "${quint[@]}" verify OmsOrder.qnt --backend=tlc --main=OneStream --invariant=Safety >/dev/null 2>&1; then
    say "verify (tlc)" "ok"
  else
    say "verify (tlc)" "FAILED: run it by hand to see why"
    ok=0
  fi
fi
[[ $ok -eq 1 ]] && echo "all good" || { echo "problems found"; exit 1; }
