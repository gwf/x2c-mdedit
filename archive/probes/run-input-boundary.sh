#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
boundary_build="$PWD/builds/input-boundary"
mkdir -p "$boundary_build"
export X2C_CACHE_DIR="$boundary_build/cache"
"$HOME/.local/x2c/bin/x2c" build \
 --package-dir "$HOME/.local/x2c/packages" \
 -I "$HOME/.local/x2c/packages/x2cui/native/include" \
 --c-include-dir "$HOME/.local/x2c/packages/x2cui/native/include" \
 -I "$PWD" --c-include-dir "$PWD" \
 --build-dir "$boundary_build/obj" --output "$boundary_build/probe" \
 archive/probes/input-boundary.x > "$boundary_build/build.log" 2>&1
"$boundary_build/probe" "$@"
