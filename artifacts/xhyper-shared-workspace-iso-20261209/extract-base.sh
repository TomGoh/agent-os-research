#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

base=$(realpath -- "${1:?Provide the previous single-entry Agent OS ISO}")
work=$(realpath -m -- "${2:?Provide a new build directory}")
host_bin=$(realpath -- "${3:?Provide the ordinary Android host tools directory}")

mkdir -- "$work"
mkdir -- "$work/original" "$work/parts"
printf '%s  %s\n' aaaf434edb38ef641476bd1a3b2cc6f4da576be9cd5f6d9f29f34222ebbc5b4e "$base" | sha256sum -c -
xorriso -abort_on FAILURE -osirrox on -indev "$base" \
    -extract /images-xhyper/super.tar.gz "$work/original/super.tar.gz" \
    -extract /build-info/BUILD-IDENTITY.txt "$work/original/BUILD-IDENTITY.txt" \
    -extract /build-info/flash-images.tsv "$work/original/flash-images.tsv" \
    -extract /images-xhyper/partitions-default.xml "$work/original/partitions-default.xml" \
    -extract /boot/grub/grub.cfg "$work/original/grub.cfg" -end > "$work/extract.log" 2>&1
printf '%s  %s\n' ce863eed52a2d92fbb9a7184501d0ff2462c9c874af63528e809efb80029aa92 "$work/original/super.tar.gz" | sha256sum -c -
pigz -p 6 -dc "$work/original/super.tar.gz" |
    tar --extract --verbose --directory "$work/original" --no-same-owner --no-same-permissions --keep-old-files --file - |
    tee "$work/super-archive-members.txt"
test "$(cat "$work/super-archive-members.txt")" = super.img
test "$(stat -c %s "$work/original/super.img")" = 12884901888
printf '%s  %s\n' 0412316dfb4a15e1ef7f6a1c080fab52fedbd2c14e35b3b32d1cf41d1866b91c "$work/original/super.img" | sha256sum -c -
"$host_bin/lpunpack" -p system_ext_a "$work/original/super.img" "$work/parts" > "$work/lpunpack.log" 2>&1
printf '%s  %s\n' 9a016098f7d61af1c75f00555c7015a68917d7fc6f930353fbaf20569bde50fc "$work/parts/system_ext_a.img" | sha256sum -c -
test "$(stat -c %s "$work/parts/system_ext_a.img")" = 2782294016
touch "$work/system-ext-extracted.ok"
