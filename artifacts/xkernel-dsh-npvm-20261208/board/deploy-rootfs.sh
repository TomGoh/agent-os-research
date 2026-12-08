#!/usr/bin/env bash
set -euo pipefail

record=$(cd -- "$(dirname -- "$0")/.." && pwd)
device=(adb -s 10.42.27.18:5555)
stage=/data/local/tmp/xkernel-dsh-20261208
rootfs=$record/rootfs/output/xkernel-rootfs-dsh-glibc-aarch64.img
expected_sha=7d1ab09755660851694b7a8c2a9f59510d71d5fbaed481e1b3642bb5f491d15e
expected_size=3064504320

test "$(stat -c '%s' "$rootfs")" = "$expected_size"
printf '%s  %s\n' "$expected_sha" "$rootfs" | sha256sum -c -
timeout 10 "${device[@]}" shell "test -d $stage && test ! -e $stage/rootfs.img && test ! -e $stage/rootfs.img.partial"
date -Is
timeout 240 "${device[@]}" push -z any "$rootfs" "$stage/rootfs.img.partial"
test "$(timeout 10 "${device[@]}" shell stat -c '%s' "$stage/rootfs.img.partial" | tr -d '\r')" = "$expected_size"
actual_sha=$(timeout 100 "${device[@]}" shell sha256sum "$stage/rootfs.img.partial" | awk '{print $1}')
test "$actual_sha" = "$expected_sha"
timeout 10 "${device[@]}" shell "test ! -e $stage/rootfs.img && mv $stage/rootfs.img.partial $stage/rootfs.img"
printf '%s  %s\n' "$actual_sha" "$stage/rootfs.img"
date -Is
