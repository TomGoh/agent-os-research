#!/usr/bin/env bash
set -euo pipefail
r=$PWD
trap 'rc=$?; printf "%s\n" "$rc" > "$r/logs/integration.rc.new"; mv -f "$r/logs/integration.rc.new" "$r/logs/integration.rc"; exit "$rc"' EXIT
"$r/build-android.sh" "$r" native-build2 100 superimage
