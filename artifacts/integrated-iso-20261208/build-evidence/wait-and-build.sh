#!/usr/bin/env bash
set -euo pipefail
r=$PWD
trap 'rc=$?; printf "%s\n" "$rc" > "$r/logs/integration.rc.new"; mv -f "$r/logs/integration.rc.new" "$r/logs/integration.rc"; exit "$rc"' EXIT
for attempt in $(seq 1 300); do
    if [[ -s "$r/logs/preflight2.rc" && -s "$r/logs/payload2.rc" ]]; then break; fi
    sleep 3
done
"$r/stage-product.sh" "$r"
"$r/build-android.sh" "$r" integrated-build 100 superimage
