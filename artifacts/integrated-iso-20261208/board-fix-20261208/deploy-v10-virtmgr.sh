#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -Eeuo pipefail

phase=${1:?Use apply or rollback}
binary=${2:?Provide the staged ARM64 virtmgr binary}
serial=10.42.27.18:5555
original_sha=9bb5f9c987bb7cf81a822ee96426a583c23ea6b5e09d9bb707ed57703e9cc205
digest=$(sha256sum -- "$binary" | cut -d ' ' -f1)
stage=/data/local/tmp/virtmgr-agentos-${digest:0:16}
[[ "$phase" == apply || "$phase" == rollback ]]
[[ "$digest" =~ ^[0-9a-f]{64}$ && "$digest" != "$original_sha" ]]

timeout 30 adb -s "$serial" shell su 0 sh -s "$phase" "$digest" "$original_sha" "$stage" <<'ANDROID'
set -eu
phase=$1
digest=$2
original_sha=$3
stage=$4
target=/apex/com.android.virt/bin/virtmgr
ui=$(pidof com.android.virtualization.vmlauncher:ui || true)
zygote=$(pidof zygote64)
svc=$(pidof xkernel_vm_service)

hash_in_namespace() {
    nsenter -t "$1" -m -- sha256sum "$target" | cut -d ' ' -f1
}

test "$(getprop ro.product.device)" = pd2508
test -z "$(pidof crosvm_kylinos || true)"
test -s /vmdata/kylinos/kylinos-desktop.qcow2
test "$(readlink "/proc/$zygote/ns/mnt")" != "$(readlink "/proc/$svc/ns/mnt")"
test "$(hash_in_namespace "$zygote")" = "$original_sha"
test "$(hash_in_namespace "$svc")" = "$digest"

if [ "$phase" = apply ]; then
    test "$(sha256sum "$stage" | cut -d ' ' -f1)" = "$digest"
    if [ -n "$ui" ]; then
        test "$(readlink "/proc/$ui/ns/mnt")" != "$(readlink "/proc/$zygote/ns/mnt")"
        test "$(readlink "/proc/$ui/ns/mnt")" != "$(readlink "/proc/$svc/ns/mnt")"
        test "$(hash_in_namespace "$ui")" = "$original_sha"
        test -z "$(pidof virtmgr_n.vmlauncher:ui || true)"
        nsenter -t "$ui" -m -- mount --bind "$stage" "$target"
    else
        # The Activity gets a private namespace from zygote on launch. Remove the
        # bind from zygote immediately once the Activity has inherited its copy.
        nsenter -t "$zygote" -m -- mount --bind "$stage" "$target"
        trap 'nsenter -t "$zygote" -m -- umount "$target"' EXIT
    fi
    date -Is
    am start -W --user 0 -a android.virtualization.VM_LAUNCHER -n com.android.virtualization.vmlauncher/.MainActivity
    ui=$(pidof com.android.virtualization.vmlauncher:ui)
    test "$(hash_in_namespace "$ui")" = "$digest"
    if [ "$(hash_in_namespace "$zygote")" = "$digest" ]; then
        nsenter -t "$zygote" -m -- umount "$target"
        trap - EXIT
    fi
    test "$(hash_in_namespace "$zygote")" = "$original_sha"
    test "$(hash_in_namespace "$ui")" = "$digest"
    printf 'V10 UI virtmgr SHA-256 %s\n' "$digest"
    printf 'Zygote virtmgr SHA-256 %s\n' "$original_sha"
else
    test -n "$ui"
    test "$(hash_in_namespace "$ui")" = "$digest"
    nsenter -t "$ui" -m -- umount "$target"
    test "$(hash_in_namespace "$ui")" = "$original_sha"
    printf 'V10 UI virtmgr SHA-256 %s\n' "$original_sha"
fi
ANDROID
