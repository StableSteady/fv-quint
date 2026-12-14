#!/usr/bin/env bash
# Run TLC on one spec + config without leaving files next to the spec.
#
#   tools/tlc.sh Spec.tla Spec.cfg [extra TLC args, e.g. -dump dot,actionlabels /abs/out.dot]
#
# TLC comes from $TLA_TOOLS_JAR, else tools/vendor/tla2tools.jar (see
# get_tla_tools.sh), else the Apalache jar Quint downloads on first use
# ($QUINT_HOME or ~/.quint, apalache-dist-*/apalache/lib/apalache.jar; it bundles TLC and
# needs Java 21). Paths passed in extra args must be absolute: TLC runs in the
# spec's folder.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
if [[ $# -lt 2 ]]; then
  echo "usage: $0 Spec.tla Spec.cfg [extra TLC args]" >&2
  exit 2
fi
jar="${TLA_TOOLS_JAR:-}"
if [[ -z "$jar" && -f "$here/vendor/tla2tools.jar" ]]; then jar="$here/vendor/tla2tools.jar"; fi
if [[ -z "$jar" ]]; then
  jar="$(ls -d "${QUINT_HOME:-$HOME/.quint}"/apalache-dist-*/apalache/lib/apalache.jar 2>/dev/null | sort -V | tail -1 || true)"
fi
if [[ -z "$jar" || ! -f "$jar" ]]; then
  echo "no TLC: set TLA_TOOLS_JAR, run tools/get_tla_tools.sh, or run 'quint verify' once" >&2
  exit 1
fi
spec="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cfg="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
shift 2

meta="$(mktemp -d)"
trap 'rm -rf "$meta"' EXIT
cd "$(dirname "$spec")"
java -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers auto -noGenerateSpecTE \
  -metadir "$meta" -config "$cfg" "$@" "$spec"
