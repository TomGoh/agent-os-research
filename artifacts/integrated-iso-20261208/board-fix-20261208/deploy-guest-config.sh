#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -Eeuo pipefail

phase=${1:?Use apply or rollback}
config=${2:?Provide the corrected xkernel_vm.json}
serial=10.42.27.18:5555
original_sha=0b66ab819ac1eed579d35785f3ac5987c8a12c9c3b31a70853490e0efb53fa36
digest=$(sha256sum -- "$config" | cut -d ' ' -f1)
stage=/data/local/tmp/xkernel-vm-${digest:0:16}.json
[[ "$phase" == apply || "$phase" == rollback ]]
[[ "$digest" =~ ^[0-9a-f]{64}$ && "$digest" != "$original_sha" ]]

if [[ "$phase" == apply ]]; then
    python3 - "$config" <<'PY'
import json
import sys

with open(sys.argv[1]) as source:
    config = json.load(source)
assert config['name'] == 'agent_os'
assert config['backend'] == 'avf'
assert config['params'] == 'panic=-1 console=ttyS0 loglevel=warn'
PY
    timeout 15 adb -s "$serial" push "$config" "$stage"
fi

timeout 190 adb -s "$serial" shell su 0 sh -s "$phase" "$digest" "$original_sha" "$stage" <<'ANDROID'
set -eu
phase=$1
digest=$2
original_sha=$3
stage=$4
target=/system_ext/etc/agent_os/xkernel_vm.json
data=/data/misc/agent_os_vm/rootfs.img
svc=$(pidof xkernel_vm_service)
rootfs_inode=$(stat -c '%d:%i' "$data")
boot_id=$(cat /proc/sys/kernel/random/boot_id)
before=$(sha256sum "$target" | cut -d ' ' -f1)
date -Is
printf 'Config SHA-256 before %s\n' "$before"
printf 'Instance disk before %s\n' "$rootfs_inode"
test "$(getprop ro.product.device)" = pd2508
test "$(readlink /proc/1/ns/mnt)" = "$(readlink "/proc/$svc/ns/mnt")"
xkernel_vmctl stop --wait 60
test -z "$(pidof crosvm_agent_os || true)"

if [ "$phase" = apply ]; then
    test "$before" = "$original_sha"
    test "$(sha256sum "$stage" | cut -d ' ' -f1)" = "$digest"
    chown root:root "$stage"
    chmod 0644 "$stage"
    chcon u:object_r:system_file:s0 "$stage"
    nsenter -t "$svc" -m -- mount --bind "$stage" "$target"
    test "$(sha256sum "$target" | cut -d ' ' -f1)" = "$digest"
else
    test "$before" = "$digest"
    nsenter -t "$svc" -m -- umount "$target"
    test "$(sha256sum "$target" | cut -d ' ' -f1)" = "$original_sha"
fi
printf 'Config SHA-256 after %s\n' "$(sha256sum "$target" | cut -d ' ' -f1)"
setprop ctl.restart xkernel_vm_service
timeout 12 sh -c 'while [ "$(pidof xkernel_vm_service)" = "$1" ] || ! xkernel_vmctl status >/dev/null 2>&1; do sleep .2; done' sh "$svc"

if [ "$phase" = apply ]; then
    xkernel_vmctl start --wait 120
fi
test "$(stat -c '%d:%i' "$data")" = "$rootfs_inode"
test "$(cat /proc/sys/kernel/random/boot_id)" = "$boot_id"
printf 'Instance disk after %s\n' "$rootfs_inode"
printf 'Android boot id %s\n' "$boot_id"
date -Is
ANDROID
