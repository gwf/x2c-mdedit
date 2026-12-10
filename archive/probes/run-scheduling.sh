#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
probe_build="$PWD/builds/scheduling-probe"
mkdir -p "$probe_build"
export X2C_CACHE_DIR="$probe_build/cache"
"$HOME/.local/x2c/bin/x2c" build \
  --package-dir "$HOME/.local/x2c/packages" \
  -I "$HOME/.local/x2c/packages/x2cui/native/include" \
  --c-include-dir "$HOME/.local/x2c/packages/x2cui/native/include" \
  --build-dir "$probe_build/obj" --output "$probe_build/probe" \
  archive/probes/scheduling-cost.x > "$probe_build/build.log" 2>&1
"$probe_build/probe" > "$probe_build/results.csv"
cat "$probe_build/results.csv"
