#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
base=/data3/ago
frozen="$base/compare-v2/android/out-xhyper"
run=${1:?Provide the build directory}
label=${2:?Provide the build stage name}
jobs=${3:?Provide the job count}
shift 3
test "$#" -gt 0
[[ $label =~ ^[a-z0-9-]+$ && $jobs =~ ^[1-9][0-9]*$ ]]
test "$(cat "$run/reference.rc")" = 0
test ! "$run/out" -ef "$frozen"
test ! "$run/source" -ef "$base/kylin100"
test ! -e "$run/logs/$label.rc"
graph=${AGENT_OS_BUILD_GRAPH:-regenerate}
[[ "$graph" == regenerate || "$graph" == reuse ]]
exec 9>"$run/build.lock"
flock -n 9
trap 'rc=$?; printf "%s\n" "$rc" > "$run/logs/$label.rc.new"; mv -f "$run/logs/$label.rc.new" "$run/logs/$label.rc"; date -Is; exit "$rc"' EXIT
date -Is
if [[ -f "$run/out/soong/metrics_aggregation" ]]; then
    chmod u+w "$run/out/soong/metrics_aggregation"
fi
logical="$base/kylin100"
docker run --rm --name "ago-agent-os-$label" \
    --volume "$base:$base:ro" \
    --volume "$run/source:$logical:ro" \
    --volume "$run/out:$logical/out-iso-pkvm" \
    --volume "$base/logs/build-overrides/graph-tools:$logical/prebuilts/build-tools/path/linux-x86:ro" \
    --workdir "$logical" --env TERM=dumb \
    --env "PATH=$base/cache/boot-tools/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    --env OUT_DIR=out-iso-pkvm --env "ANDROID_JOBS=$jobs" --env "GOMAXPROCS=$jobs" \
    --env "ANDROID_GRAPH=$graph" --env 'NINJA_STATUS=[%p %f/%t %e elapsed] ' \
    --entrypoint /bin/bash sha256:e09d4b36d346ea8aae551536def229fc4d7fa8de88e63a5b414592555e061005 -c '
        set -e
        if [[ "$ANDROID_GRAPH" == reuse ]]; then
            export JAVA_HOME="$PWD/prebuilts/jdk/jdk21/linux-x86"
            export PATH="$JAVA_HOME/bin:$PATH"
            export TARGET_PRODUCT=pd2508 TARGET_RELEASE=bp4a TARGET_BUILD_VARIANT=userdebug
            test -x "$JAVA_HOME/bin/java"
            exec prebuilts/build-tools/linux-x86/bin/ninja -f "$OUT_DIR/combined-pd2508.ninja" -j "$ANDROID_JOBS" "$@"
        fi
        source build/envsetup.sh
        lunch pd2508-bp4a-userdebug
        m -j"$ANDROID_JOBS" "$@"
    ' agent-os "$@"
date -Is
