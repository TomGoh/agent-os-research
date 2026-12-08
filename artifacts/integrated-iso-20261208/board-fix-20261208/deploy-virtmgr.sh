#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -Eeuo pipefail

phase=${1:?Use apply or rollback}
binary=${2:?Provide the verified ARM64 virtmgr binary}
serial=10.42.27.18:5555
original_sha=9bb5f9c987bb7cf81a822ee96426a583c23ea6b5e09d9bb707ed57703e9cc205
digest=$(sha256sum -- "$binary" | cut -d ' ' -f1)
stage=/data/local/tmp/virtmgr-agentos-${digest:0:16}
[[ "$phase" == apply || "$phase" == rollback ]]
[[ "$digest" =~ ^[0-9a-f]{64}$ && "$digest" != "$original_sha" ]]

if [[ "$phase" == apply ]]; then
    readelf -h "$binary" | grep -q 'AArch64'
    timeout 20 adb -s "$serial" push "$binary" "$stage"
fi

timeout 180 adb -s "$serial" shell su 0 sh -s "$phase" "$digest" "$original_sha" "$stage" <<'ANDROID'
set -eu
phase=$1
digest=$2
original_sha=$3
stage=$4
target=/apex/com.android.virt/bin/virtmgr
data=/data/misc/agent_os_vm/rootfs.img
svc=$(pidof xkernel_vm_service)
zygote=$(pidof zygote64)

hash_in_namespace() {
    nsenter -t "$1" -m -- sha256sum "$target" | cut -d ' ' -f1
}

test "$(getenforce)" = Permissive
test "$(getprop ro.product.device)" = pd2508
test "$(readlink "/proc/$svc/ns/mnt")" != "$(readlink "/proc/$zygote/ns/mnt")"
test "$(hash_in_namespace "$zygote")" = "$original_sha"
rootfs_inode=$(stat -c '%d:%i' "$data")
boot_id=$(cat /proc/sys/kernel/random/boot_id)
date -Is
xkernel_vmctl status

if [ "$phase" = apply ]; then
    test "$(hash_in_namespace "$svc")" = "$original_sha"
    test "$(sha256sum "$stage" | cut -d ' ' -f1)" = "$digest"
    chown root:virtualmachine "$stage"
    chmod 0755 "$stage"
    chcon u:object_r:virtualizationmanager_exec:s0 "$stage"
    nsenter -t "$svc" -m -- mount --bind "$stage" "$target"
    if [ "$(hash_in_namespace "$svc")" != "$digest" ] ||
       [ "$(hash_in_namespace "$zygote")" != "$original_sha" ]; then
        nsenter -t "$svc" -m -- umount "$target"
        exit 1
    fi
else
    test "$(hash_in_namespace "$svc")" = "$digest"
    nsenter -t "$svc" -m -- umount "$target"
    test "$(hash_in_namespace "$svc")" = "$original_sha"
fi
printf 'Agent OS virtmgr SHA-256 %s\n' "$(hash_in_namespace "$svc")"
printf 'Zygote virtmgr SHA-256 %s\n' "$(hash_in_namespace "$zygote")"
v10=$(pidof com.android.virtualization.vmlauncher || true)
if [ -n "$v10" ]; then
    test "$(hash_in_namespace "$v10")" = "$original_sha"
    printf 'V10 launcher virtmgr SHA-256 %s\n' "$original_sha"
fi

manager=$(pidof virtmgr_xkernel_vm_service || true)
xkernel_vmctl stop --wait 60
test -z "$(pidof crosvm_agent_os || true)"
if [ -n "$manager" ] && [ -e "/proc/$manager/exe" ]; then
    test "$(awk '/^PPid:/{print $2}' "/proc/$manager/status")" = "$svc"
    test "$(readlink "/proc/$manager/exe")" = "$target"
    kill -TERM "$manager"
    timeout 5 sh -c 'while [ -e "$1" ]; do sleep .1; done' sh "/proc/$manager/exe"
fi
test "$(stat -c '%d:%i' "$data")" = "$rootfs_inode"
test "$(cat /proc/sys/kernel/random/boot_id)" = "$boot_id"
if [ "$phase" = apply ]; then
    xkernel_vmctl start --wait 120
    test "$(stat -c '%d:%i' "$data")" = "$rootfs_inode"
    test "$(cat /proc/sys/kernel/random/boot_id)" = "$boot_id"
    virtmgr=$(pidof virtmgr_xkernel_vm_service)
    actual=$(sha256sum "/proc/$virtmgr/exe" | cut -d ' ' -f1)
    test "$actual" = "$digest"
    printf 'Running Agent OS virtmgr SHA-256 %s\n' "$actual"
fi
ANDROID
