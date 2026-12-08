#!/usr/bin/env bash
set -Eeuo pipefail

base=/data3/ago
integrated="$base/agent-os-integrated-20261208"
run=${1:?Specify the isolated review build directory}
logical="$base/kylin100"

test -f "$run/virtualization/android/virtualizationservice/vmnic/src/bridge.rs"
test -f "$run/policy/flagging.Android.bp"
test -f "$run/policy/vmnic.te"
test ! -e "$run/out"
trap 'rc=$?; printf "%s\n" "$rc" > "$run/build.rc.new"; mv -f "$run/build.rc.new" "$run/build.rc"' EXIT

# Keep the R2 closure and output intact. This build uses the exact Gerrit
# Virtualization tree and only the two changed files from system/sepolicy.
cp -a --reflink=always "$integrated/out" "$run/out"
find "$run/virtualization" -type f -exec touch {} +
sed '/^se_flags {/,/^}/d' \
    "$integrated/source/vendor/agent-os-integration/android/product/Android.bp" \
    > "$run/policy/product.Android.bp"
sed '/^is_flag_enabled(RELEASE_AVF_ENABLE_VM_BRIDGE_NETWORK/,/^[[:space:]]*'"'"')/d' \
    "$integrated/source/vendor/agent-os-integration/android/product/sepolicy/private/agent_os_vm.te" \
    > "$run/policy/product.agent_os_vm.te"
test -s "$run/policy/product.agent_os_vm.te"
! grep -Fq SIOCSIFHWADDR "$run/policy/product.agent_os_vm.te"

if [[ -f "$run/out/soong/metrics_aggregation" ]]; then
    chmod u+w "$run/out/soong/metrics_aggregation"
fi
docker run --rm --name ago-avf-bridge-review-304900 \
    --volume "$base:$base:ro" \
    --volume "$integrated/source:$logical:ro" \
    --volume "$run/out:$logical/out-iso-pkvm" \
    --volume "$run/virtualization:$logical/packages/modules/Virtualization:ro" \
    --volume "$run/policy/flagging.Android.bp:$logical/system/sepolicy/flagging/Android.bp:ro" \
    --volume "$run/policy/vmnic.te:$logical/system/sepolicy/private/vmnic.te:ro" \
    --volume "$run/policy/product.Android.bp:$logical/vendor/agent-os-integration/android/product/Android.bp:ro" \
    --volume "$run/policy/product.agent_os_vm.te:$logical/vendor/agent-os-integration/android/product/sepolicy/private/agent_os_vm.te:ro" \
    --volume "$base/logs/build-overrides/graph-tools:$logical/prebuilts/build-tools/path/linux-x86:ro" \
    --workdir "$logical" --env TERM=dumb \
    --env "PATH=$base/cache/boot-tools/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    --env OUT_DIR=out-iso-pkvm --env GOMAXPROCS=100 \
    --entrypoint /bin/bash sha256:e09d4b36d346ea8aae551536def229fc4d7fa8de88e63a5b414592555e061005 -c '
        set -e
        source build/envsetup.sh
        lunch pd2508-bp4a-userdebug
        m -j100 vmnic sepolicy_neverallows plat_sepolicy.cil
    '
