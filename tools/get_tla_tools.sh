#!/usr/bin/env bash
# Download tla2tools.jar (contains TLC) into tools/vendor/. Optional: tools/tlc.sh
# falls back to the TLC inside the Apalache jar Quint downloads.
#
# The GitHub "v1.8.0" release appears to be rebuilt from master regularly (the
# build used to produce example/ results is dated 2026-12-11), so its contents
# can change. Once a build works for you, keep that exact jar (internal
# artifact store) and point TLA_TOOLS_URL at it, so CI and every developer run
# the same TLC.
#
#   tools/get_tla_tools.sh
#   TLA_TOOLS_URL=https://artifacts.example/tla2tools.jar tools/get_tla_tools.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
url="${TLA_TOOLS_URL:-https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar}"

if ! java -version >/dev/null 2>&1; then
  echo "Java 11 or newer is required to run TLC." >&2
  exit 1
fi

mkdir -p "$here/vendor"
curl -fsSL -o "$here/vendor/tla2tools.jar.tmp" "$url"
mv "$here/vendor/tla2tools.jar.tmp" "$here/vendor/tla2tools.jar"

echo "Saved $here/vendor/tla2tools.jar"
sha256sum "$here/vendor/tla2tools.jar" 2>/dev/null || shasum -a 256 "$here/vendor/tla2tools.jar"
echo "Build used for the first kit's example results: sha256 f2f243b0a8207e164e7291ef14d0c1fae7be9c7ff00f3b613a72fc407ac4e22a"
