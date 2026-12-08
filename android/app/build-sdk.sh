#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

app=$(cd -- "$(dirname -- "$0")" && pwd)
output=${1:?Usage: build-sdk.sh OUTPUT_DIRECTORY}
sdk=${ANDROID_SDK_ROOT:-${ANDROID_HOME:?Set ANDROID_SDK_ROOT or ANDROID_HOME}}
tools=$sdk/build-tools/34.0.0
platform=$sdk/platforms/android-34/android.jar
aidl_root=$app/../aidl

output=$(realpath -m -- "$output")
repo=$(realpath -- "$app/../..")
case "$output/" in
    "$repo/"*) echo 'Choose an output directory outside the repository.' >&2; exit 2 ;;
esac
mkdir -p -- "$output"

build=$(mktemp -d "$output/.agent-os-build-XXXXXX")
trap 'rm -rf -- "$build"' EXIT
mkdir -- "$build/classes" "$build/dex" "$build/generated"

"$tools/aidl" --lang=java --min_sdk_version=28 -o "$build/generated" -I "$aidl_root" \
    "$aidl_root/com/kylinos/agentos/runtime/IAgentOsRuntime.aidl"
"$tools/aapt2" compile --dir "$app/res" -o "$build/resources.zip"
"$tools/aapt2" link -I "$platform" --manifest "$app/AndroidManifest.xml" \
    --java "$build/generated" --min-sdk-version 28 --target-sdk-version 34 \
    --version-code 1 --version-name 0.1 -o "$build/app.apk" "$build/resources.zip"

mapfile -d '' -t sources < <(find "$app/src" "$build/generated" -name '*.java' -print0)
javac -source 8 -target 8 -Xlint:-options -classpath "$platform" \
    -d "$build/classes" "${sources[@]}"
jar cf "$build/classes.jar" -C "$build/classes" .
"$tools/d8" --lib "$platform" --min-api 28 --output "$build/dex" "$build/classes.jar"
zip -j -q "$build/app.apk" "$build/dex/classes.dex"
"$tools/zipalign" -f 4 "$build/app.apk" "$output/AgentOs-unsigned.apk"
"$tools/zipalign" -c 4 "$output/AgentOs-unsigned.apk"
printf '%s\n' "$output/AgentOs-unsigned.apk"
