#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
record="$repo/artifacts/xkernel-dsh-npvm-20261208"
output=$(realpath -m -- "${1:?Usage: prepare-android-payload.sh NEW_OUTPUT_DIR [KERNEL] [ROOTFS]}")
kernel=$(realpath -- "${2:-$record/rebase/kernel.bin}")
rootfs=$(realpath -- "${3:-$record/rootfs/output/xkernel-rootfs-dsh-glibc-aarch64.img}")
kernel_sha=${AGENT_OS_KERNEL_SHA256:-32ed16baf9b3cf907163e63243af511737549093bdaf56a3f803802bb1f75bbd}
rootfs_sha=${AGENT_OS_ROOTFS_SHA256:-7d1ab09755660851694b7a8c2a9f59510d71d5fbaed481e1b3642bb5f491d15e}
guest_cc=${AGENT_OS_GUEST_CC:-aarch64-linux-gnu-gcc}
relay_source=${AGENT_OS_VSOCK_RELAY:-}
if [[ -n "$relay_source" ]]; then
    relay_source=$(realpath -- "$relay_source")
    [[ -f "$relay_source" ]]
fi

[[ ! -e "$output" && ! -L "$output" ]]
[[ "$kernel_sha" =~ ^[[:xdigit:]]{64}$ && "$rootfs_sha" =~ ^[[:xdigit:]]{64}$ ]]
printf '%s  %s\n' "$kernel_sha" "$kernel" "$rootfs_sha" "$rootfs" | sha256sum --check --strict -
e2fsck -fn "$rootfs"

stage=$(mktemp -d -- "$output.partial.XXXXXXXX")
trap 'if [[ -d "$stage" ]]; then rm -rf -- "$stage"; fi' EXIT
cd -- "$stage"
cp --reflink=auto -- "$rootfs" rootfs.img
cp -- "$kernel" kernel.bin
truncate -s 8M dummy.img

# The XHyper baseline needs room for one candidate installation in the same
# root image. Reduce ext4's reserved percentage without growing the ISO seed.
read -r blocks reserved < <(dumpe2fs -h rootfs.img 2>/dev/null |
    awk '/^Block count:/ {blocks=$NF} /^Reserved block count:/ {reserved=$NF}
        END {if (!blocks || reserved == "") exit 1; print blocks, reserved}')
if ((reserved > blocks / 100)); then
    tune2fs -m 1 rootfs.img
fi

if [[ -n "$relay_source" ]]; then
    cp -- "$relay_source" vsock-relay
else
    "$guest_cc" -std=c17 -O2 -Wall -Wextra -Werror -static -pthread -s \
        "$repo/guest/vsock-relay.c" -o vsock-relay
fi
readelf -h vsock-relay | grep -Eq 'Machine:[[:space:]]+AArch64'
if readelf -l vsock-relay | grep -Fq 'INTERP'; then
    echo 'Guest vsock relay unexpectedly requires a dynamic interpreter' >&2
    exit 1
fi

debugfs -R 'cat /etc/inittab' rootfs.img > original-inittab
grep -Fxq '::sysinit:/etc/init.d/rcS' original-inittab
grep -Fxq '::respawn:-/bin/sh' original-inittab
sed 's@^::respawn:-/bin/sh$@::respawn:/opt/agent-os/guest/start.sh@' original-inittab > inittab

files=(agentos-dsh.mjs releases.mjs web-compat.yml start.sh dhcp-hook.sh)
for name in "${files[@]}"; do
    cp -- "$repo/guest/$name" "$name"
done
files+=(vsock-relay)
{
    printf '%s\n' 'mkdir /opt/agent-os' 'mkdir /opt/agent-os/guest' 'rm /etc/inittab'
    printf '%s\n' 'write inittab /etc/inittab'
    for name in "${files[@]}"; do
        printf 'write %s /opt/agent-os/guest/%s\n' "$name" "$name"
        case "$name" in
            *.sh|vsock-relay) mode=0100755 ;;
            *) mode=0100644 ;;
        esac
        printf 'set_inode_field /opt/agent-os/guest/%s mode %s\n' "$name" "$mode"
    done
} > debugfs-commands
debugfs -w -f debugfs-commands rootfs.img >/dev/null

debugfs -R 'cat /etc/inittab' rootfs.img 2>/dev/null | cmp -s inittab -
for name in "${files[@]}"; do
    debugfs -R "cat /opt/agent-os/guest/$name" rootfs.img 2>/dev/null | cmp -s "$name" -
done
e2fsck -fn rootfs.img
dumpe2fs -h rootfs.img 2>/dev/null | awk '/^Free blocks:|^Reserved block count:|^Block size:/'
rm -- original-inittab inittab debugfs-commands "${files[@]}"
sha256sum kernel.bin dummy.img rootfs.img > SHA256SUMS
cd -- "$(dirname -- "$output")"
mv -nT -- "$stage" "$output"
test ! -e "$stage"
printf '%s\n' "$output/SHA256SUMS"
