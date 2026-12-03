#!/bin/bash
# Builds every example into bin/. Pass -debug for debug builds.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p bin
flags="${1:--o:speed}"
for app in hello tutorial gallery chat dashboard editor nvda viewport; do
    odin build "examples/$app" -out:"bin/$app" $flags 2>&1 | grep -v "duplicate libraries" || true
done
ls bin
