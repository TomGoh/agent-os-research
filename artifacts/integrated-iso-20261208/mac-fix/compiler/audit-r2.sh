#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -Eeuo pipefail
r=${1:?Provide integration build directory}
prod="$r/out/target/product/pd2508"
src="$r/source"
rec="$r/receipts/android"
tools=/data3/ago/inputs/android-image-tools
host="$r/out/host/linux-x86/bin"
export LD_LIBRARY_PATH="$tools/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
mkdir "$rec"
scratch=$(mktemp -d "$r/audit-super.XXXXXXXX")
trap 'rc=$?; if test "$rc" = 0; then rm -rf -- "$scratch"; fi; printf "%s\n" "$rc" > "$r/logs/audit.rc.new"; mv -f "$r/logs/audit.rc.new" "$r/logs/audit.rc"; exit "$rc"' EXIT
super="$prod/super.img"
input_state=$(stat -c '%d:%i:%s:%y' "$super")
if [[ "$(od -An -tx1 -N4 "$super" | tr -d '[:space:]')" == 3aff26ed ]]; then
    "$tools/bin/simg2img" "$super" "$scratch/super.raw"
    raw="$scratch/super.raw"
else
    raw="$super"
fi
test "$(stat -c %s "$raw")" -le 12884901888
if [[ -x "$tools/bin/lpdump" ]]; then
    "$tools/bin/lpdump" "$raw" > "$rec/lp-layout.txt"
fi
mkdir "$scratch/parts"
"$tools/bin/lpunpack" -p system_a -p system_ext_a -p product_a -p vendor_a "$raw" "$scratch/parts"

dump_member() {
    local image="$1" member="$2" dest="$3"
    rm -f -- "$dest"
    debugfs -R "dump $member $dest" "$scratch/parts/${image}_a.img" >> "$rec/debugfs.log" 2>&1
    test -s "$dest"
}
dump_member system /system/build.prop "$rec/system.prop" || dump_member system /build.prop "$rec/system.prop"
dump_member vendor /build.prop "$rec/vendor.prop"
dump_member product /etc/build.prop "$rec/product.prop" || dump_member product /build.prop "$rec/product.prop"
grep -h -x 'ro.starkylin.security.enabled=false' "$rec"/*.prop
grep -h -x 'ro.starkylin.security.vtee.enabled=false' "$rec"/*.prop
grep -Fx 'ro.build.type=userdebug' "$rec/system.prop"
dump_member vendor /etc/init/hw/init.pd2508.rc "$rec/init.pd2508.rc"
cmp /data3/ago/compare-v2/android/src/init.pd2508.xhyper.rc "$rec/init.pd2508.rc"
dump_member vendor /etc/ueventd.rc "$rec/ueventd.rc"
grep -Eq '^/dev/xhyper[[:space:]]+0660[[:space:]]+root[[:space:]]+system$' "$rec/ueventd.rc"

dump_member system_ext /app/AgentOs/AgentOs.apk "$scratch/AgentOs.apk"
dump_member system_ext /priv-app/AgentOsRuntime/AgentOsRuntime.apk "$scratch/AgentOsRuntime.apk"
dump_member system /system/framework/framework-res.apk "$scratch/framework-res.apk" ||
    dump_member system /framework/framework-res.apk "$scratch/framework-res.apk"
command -v unzip >/dev/null
for apk in AgentOs AgentOsRuntime framework-res; do
    unzip -tq "$scratch/$apk.apk" > "$rec/$apk.zip.txt"
done
if [[ -x "$host/apksigner" ]]; then
    export JAVA_HOME="$src/prebuilts/jdk/jdk21/linux-x86"
    export PATH="$JAVA_HOME/bin:$PATH"
    for apk in AgentOs AgentOsRuntime framework-res; do
        "$host/apksigner" verify --print-certs "$scratch/$apk.apk" |
            awk '/certificate SHA-256 digest:/ {print $NF}' > "$rec/$apk.cert.txt"
        test -s "$rec/$apk.cert.txt"
    done
    cmp "$rec/AgentOs.cert.txt" "$rec/framework-res.cert.txt"
    cmp "$rec/AgentOsRuntime.cert.txt" "$rec/framework-res.cert.txt"
fi
sha256sum "$scratch/"{AgentOs,AgentOsRuntime}.apk > "$rec/app-apk.sha256"
dump_member system_ext /etc/init/xkernel_vm_service.rc "$rec/xkernel_vm_service.rc"
dump_member system_ext /etc/agent_os/xkernel_vm.json "$rec/xkernel_vm.json" ||
    dump_member system_ext /etc/xkernel_vm.json "$rec/xkernel_vm.json"
python3 - "$rec/xkernel_vm.json" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1]))
assert data["protection"] == "none", data
assert data["backend"] == "avf", data
assert len(data["disks"]) == 2, data
assert data["disks"][1]["writable"] is True
PY

for asset in kernel.bin dummy.img rootfs.img; do
    dump_member system_ext "/etc/agent_os/$asset" "$scratch/$asset"
    cmp "$r/payload/dsh/$asset" "$scratch/$asset"
    debugfs -R "stat /etc/agent_os/$asset" "$scratch/parts/system_ext_a.img" \
        > "$rec/$asset.stat" 2>> "$rec/debugfs.log"
    grep -Eq 'Mode:[[:space:]]+0644([[:space:]]|$)' "$rec/$asset.stat"
done
(cd "$scratch" && sha256sum kernel.bin dummy.img rootfs.img) > "$rec/guest-payload.sha256"

name=
for ext in capex apex; do
    if dump_member system "/system/apex/com.android.virt.$ext" "$scratch/com.android.virt.$ext" ||
        dump_member system "/apex/com.android.virt.$ext" "$scratch/com.android.virt.$ext"; then
        name="$scratch/com.android.virt.$ext"
        break
    fi
done
test -n "$name"
sha256sum "$name" > "$rec/virt-apex.sha256"
if [[ "$name" == *.capex ]]; then
    "$host/deapexer" decompress --input "$name" --output "$scratch/virt.apex"
    name="$scratch/virt.apex"
fi
"$host/deapexer" --debugfs_path "$(command -v debugfs)" --fsckerofs_path "$host/fsck.erofs"     extract "$name" "$scratch/virt"
test -x "$scratch/virt/bin/crosvm"
test -x "$scratch/virt/bin/vmnic"
test -x "$scratch/virt/bin/virtmgr"
readelf -h "$scratch/virt/bin/virtmgr" | grep 'AArch64'
(cd "$scratch/virt/bin" && printf '%s  virtmgr\n' "$EXPECTED_VIRTMGR_SHA256" | sha256sum -c --strict)
(cd "$scratch/virt/bin" && sha256sum virtmgr) > "$rec/virtmgr.sha256"
(cd "$scratch/virt/bin" && sha256sum crosvm) > "$rec/crosvm.sha256"
readelf -h "$scratch/virt/bin/crosvm" | grep 'AArch64'
grep -aFq '/dev/xhyper' "$scratch/virt/bin/crosvm"
grep -aFq 'guest memory fault: vcpu=' "$scratch/virt/bin/crosvm"
grep -aFq 'avf_br0' "$scratch/virt/bin/virtualizationservice"
sha256sum "$scratch/virt/bin/"{crosvm,vmnic,virtualizationservice} > "$rec/virt-components.sha256"
test "$(stat -c '%d:%i:%s:%y' "$super")" = "$input_state"
sha256sum "$raw" > "$rec/android-super.sha256"
printf '%s\n' 'Android userspace, AVF and payload audit passed'
