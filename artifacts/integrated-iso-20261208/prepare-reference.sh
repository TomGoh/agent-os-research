#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
reference=/data3/ago/kylin100
frozen=/data3/ago/compare-v2/android
run=${1:?Provide the build directory}
test -r "$reference/.repo/manifest.xml"
test -r "$frozen/out-xhyper/combined-pd2508.ninja"
test -d "$frozen/src/crosvm-xhyper"
test -d /data3/ago/overlays/phytium
cd -- "$run"
exec 9>"$run/reference.lock"
flock -n 9
trap 'rc=$?; printf "%s\n" "$rc" > "$run/reference.rc.new"; mv -f "$run/reference.rc.new" "$run/reference.rc"; date -Is; exit "$rc"' EXIT
date -Is
test ! -e source
test ! -e out
mkdir source replaced-reference-projects
cp --reflink=always -a "$frozen/out-xhyper" out > clone-out.log 2>&1 &
clone_out=$!
shopt -s dotglob nullglob
for entry in "$reference"/*; do
    case "${entry##*/}" in
        out|out-*) continue ;;
    esac
    cp --reflink=always -a -- "$entry" source/
done
wait "$clone_out"
test ! "$run/out" -ef "$frozen/out-xhyper"
test ! "$run/source" -ef "$reference"
mv source/external/crosvm replaced-reference-projects/
mv source/device/phytium replaced-reference-projects/
cp --reflink=always -a "$frozen/src/crosvm-xhyper" source/external/crosvm
cp --reflink=always -a /data3/ago/overlays/phytium source/device/phytium
cp -p -- "$frozen/src/init.pd2508.xhyper.rc" source/device/phytium/pd2508/pd2508_common/init.pd2508.rc
for image in super.img system.img system_ext.img vendor.img; do
    cmp "$frozen/out-xhyper/target/product/pd2508/$image" "out/target/product/pd2508/$image"
done
printf '%s\n' "$reference" "$frozen/out-xhyper" "$frozen/src/crosvm-xhyper" /data3/ago/overlays/phytium > reference-inputs.txt
df -h -- "$run"
date -Is
