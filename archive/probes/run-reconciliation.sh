#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
probe_build="$PWD/builds/reconciliation-probe"
mkdir -p "$probe_build"
export X2C_CACHE_DIR="$probe_build/cache"
"$HOME/.local/x2c/bin/x2c" build \
  --package-dir "$HOME/.local/x2c/packages" \
  -I "$HOME/.local/x2c/packages/x2cui/native/include" \
  --c-include-dir "$HOME/.local/x2c/packages/x2cui/native/include" \
  --build-dir "$probe_build/obj" --output "$probe_build/probe" \
  archive/probes/reconciliation.x > "$probe_build/build.log" 2>&1
result_name=results.csv
if [ "${1-}" = "--bench" ]; then result_name=benchmark.csv; fi
if [ "${1-}" = "--trace" ]; then result_name=trace.csv; fi
if [ "${1-}" = "--no-reconcile" ]; then result_name=no-reconcile.csv; fi
"$probe_build/probe" "$@" > "$probe_build/$result_name"
cat "$probe_build/$result_name"
