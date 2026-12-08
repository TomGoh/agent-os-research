#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -Eeuo pipefail
export LC_ALL=C

build=$(realpath -- "${1:?Provide the Agent OS build directory}")
stage=$(realpath -- "${2:?Provide a dedicated output directory}")
build_label=${3:?Provide the completed superimage build label}
virtmgr_sha=${4:?Provide the board-validated virtmgr SHA-256}
config_sha=${5:?Provide the board-validated xkernel_vm.json SHA-256}
vmnic_sha=${6:?Provide the final vmnic build SHA-256}
[[ "$build_label" =~ ^[a-z0-9-]+$ && "$virtmgr_sha" =~ ^[a-f0-9]{64}$ &&
   "$config_sha" =~ ^[a-f0-9]{64}$ && "$vmnic_sha" =~ ^[a-f0-9]{64}$ ]]
[[ "$stage" != "$build" ]]
test "$(cat "$build/logs/$build_label.rc")" = 0
test -s "$build/logs/$build_label.log"
exec 9>"$stage/package.lock"
flock -n 9
test ! -e "$stage/package.rc"
trap 'rc=$?; printf "%s\n" "$rc" > "$stage/package.rc.new"; mv -fT "$stage/package.rc.new" "$stage/package.rc"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir "$stage/logs" "$stage/receipts"
for entry in out source payload; do
    ln -s -- "$build/$entry" "$stage/$entry"
done
cp -p -- "$build/logs/$build_label.log" "$stage/logs/superimage.log"

python3 - "$build/audit-android.sh" "$stage" <<'PY'
from pathlib import Path
import sys

source, stage = map(Path, sys.argv[1:])
audit = source.read_text()
old = 'test -x "$scratch/virt/bin/vmnic"\n'
assert audit.count(old) == 1
checks = '''test -x "$scratch/virt/bin/virtmgr"
readelf -h "$scratch/virt/bin/virtmgr" | grep 'AArch64'
(cd "$scratch/virt/bin" && printf '%s  virtmgr\\n' "$EXPECTED_VIRTMGR_SHA256" | sha256sum -c --strict)
(cd "$scratch/virt/bin" && sha256sum virtmgr) > "$rec/virtmgr.sha256"
(cd "$scratch/virt/bin" && sha256sum crosvm) > "$rec/crosvm.sha256"
'''
(stage / "audit-r2.sh").write_text(audit.replace(old, old + checks))
PY

EXPECTED_VIRTMGR_SHA256="$virtmgr_sha" bash "$stage/audit-r2.sh" "$stage" > "$stage/logs/audit.log" 2>&1
frozen_receipt="$build/receipts/android"
new_receipt="$stage/receipts/android"
cmp "$new_receipt/guest-payload.sha256" "$frozen_receipt/guest-payload.sha256"
printf '%s  %s\n' "$config_sha" "$new_receipt/xkernel_vm.json" | sha256sum --check --strict -
crosvm_sha=$(awk '$2 ~ /\/crosvm$/ {print $1}' "$frozen_receipt/virt-components.sha256")
test "$(awk '$2=="crosvm" {print $1}' "$new_receipt/crosvm.sha256")" = "$crosvm_sha"
test "$(awk '$2 ~ /\/vmnic$/ {print $1}' "$new_receipt/virt-components.sha256")" = "$vmnic_sha"

super="$build/out/target/product/pd2508/super.img"
raw="$super"
if [[ "$(od -An -tx1 -N4 "$super" | tr -d ' \n')" == 3aff26ed ]]; then
    tools=/data3/ago/inputs/android-image-tools
    raw="$stage/super.img"
    LD_LIBRARY_PATH="$tools/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
        "$tools/bin/simg2img" "$super" "$raw"
fi
raw_bytes=$(stat -c %s -- "$raw")
test "$raw_bytes" = 12884901888
raw_sha=$(awk 'NR==1 {print $1}' "$new_receipt/android-super.sha256")
[[ "$raw_sha" =~ ^[a-f0-9]{64}$ && "$raw_sha" != 64e98c43c50b600070ae8d932a6146c6a1aa9be6167a7cf9fce325606ff6376d ]]
archive="$stage/super.tar.gz"
test ! -e "$archive"
tar --format=pax --pax-option=delete=atime,delete=ctime --owner=0 --group=0 --numeric-owner \
    -C "$(dirname -- "$raw")" -cf - super.img | pigz -n -p "$(nproc)" -3 > "$archive.partial"
python3 /data3/ago/logs/verify-iso-tar-member.py "$archive.partial" super.img "$raw_bytes" "$raw_sha"
mv -nT -- "$archive.partial" "$archive"
test ! -e "$archive.partial"
archive_sha=$(sha256sum -- "$archive" | cut -d ' ' -f 1)
cat > "$stage/r2-inputs.txt" <<EOF
xhyper_super_raw_bytes=$raw_bytes
xhyper_super_raw_sha256=$raw_sha
xhyper_super_archive_sha256=$archive_sha
avf_virtmgr_sha256=$virtmgr_sha
avf_crosvm_sha256=$crosvm_sha
avf_vmnic_sha256=$vmnic_sha
xkernel_vm_config_sha256=$config_sha
EOF
cat "$stage/r2-inputs.txt"
