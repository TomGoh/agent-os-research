#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
run=${1:?Provide integration build directory}
src="$run/source"
repo="$run/inputs/agent-os"
vendor="$src/vendor/agent-os-integration"
test "$(cat "$run/reference.rc")" = 0
test "$(cat "$run/logs/preflight2.rc")" = 0
test "$(cat "$run/logs/payload2.rc")" = 0
test ! -e "$vendor"
sha256sum -c "$run/receipts/original-network-patches.sha256"
(cd "$run/payload/dsh" && sha256sum -c SHA256SUMS)
test ! -e "$run/receipts/integrated-source.sha256"
for name in virtualization-agent-os-bridge virtualization-agent-os-bridge-mac \
    virtualization-agent-os-bridge-address; do
    patch="$repo/android/product/patches/$name.patch"
    git -C "$src/packages/modules/Virtualization" apply --check "$patch"
    git -C "$src/packages/modules/Virtualization" apply "$patch"
done
mkdir "$vendor"
cp --reflink=always -a "$repo/android" "$vendor/android"
cp --reflink=always -a "$run/inputs/vm-service" "$vendor/vm-service"
cp --reflink=always -a "$run/inputs/vm-control" "$vendor/vm-control"
cp --reflink=always -a "$run/payload/dsh" "$vendor/payload"
chmod 0644 "$vendor/payload/"{kernel.bin,dummy.img,rootfs.img}
(cd "$vendor/vm-service" && git apply --check "$repo/android/product/patches/xkernel-vm-service-agent-os.patch")
(cd "$vendor/vm-service" && git apply "$repo/android/product/patches/xkernel-vm-service-agent-os.patch")
product="$src/device/phytium/pd2508/pd2508_laptop/pd2508.mk"
if grep -q 'agent-os-integration/android/product/agent-os.mk' "$product"; then
    echo "The product already includes Agent OS" >&2
    exit 1
fi
cat >> "$product" <<'MAKE'

AGENT_OS_VM_SERVICE_DIR := vendor/agent-os-integration/vm-service
AGENT_OS_PAYLOAD_DIR := vendor/agent-os-integration/payload
include vendor/agent-os-integration/android/product/agent-os.mk
MAKE
(
    cd "$src"
    sha256sum "$product" vendor/agent-os-integration/android/product/xkernel_vm.json
    find vendor/agent-os-integration/android vendor/agent-os-integration/vm-service vendor/agent-os-integration/vm-control -type f -print0 |
        sort -z | xargs -0 sha256sum
) > "$run/receipts/integrated-source.sha256"
test -s "$run/receipts/integrated-source.sha256"
