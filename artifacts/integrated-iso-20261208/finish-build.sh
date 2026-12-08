#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
run=${1:?Provide integration build directory}
cd "$run"
trap 'rc=$?; printf "%s\n" "$rc" > logs/finish.rc.new; mv -f logs/finish.rc.new logs/finish.rc; date -Is; exit "$rc"' EXIT
for attempt in $(seq 1 1440); do
    if test -s logs/integration.rc; then break; fi
    sleep 10
done
test "$(cat logs/integration.rc)" = 0
bash ./audit-android.sh "$run"
bash ./package-integrated.sh "$run"
