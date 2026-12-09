#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
build=$(realpath -e -- "${1:?Usage: prepare-system-ext.sh ISO_BUILD_DIRECTORY}")
base="$build/parts/system_ext_a.img"
output="$build/edited"
kernel=${AGENT_OS_SHARE_KERNEL:-"$HOME/Kylin/xkernel-workspace/.agentos-shared-dir-20261209/agentos-branch-kernel.bin"}
service=${AGENT_OS_SHARE_SERVICE:-"$HOME/.cache/agent-os-android-share.e4Pjdtvz/direct-rust/xkernel_vm_service.stripped"}
host_tools=${AGENT_OS_ANDROID_HOST_TOOLS:-"$HOME/Kylin/kylin100/builds/dev-ordinary-key-protection-20261208-092114/incremental/output/host/linux-x86/bin"}
avbtool="$host_tools/avbtool"
export PATH="$host_tools:$PATH" LC_ALL=C

partition_bytes=2782294016
filesystem_bytes=2738311168
rootfs_bytes=3064504320
base_sha=9a016098f7d61af1c75f00555c7015a68917d7fc6f930353fbaf20569bde50fc
seed_sha=88b7cad65bc0d79d0951660385f299ca8f9c2f4a8b0c17858d3f9a125ac16392
kernel_sha=9fea137c337acfaf581b9cedc6f7c4a4a5ec4fb6344bc1e843766c63ead9e6a4
service_sha=727e0c8d26bf0841b1ba41cd27f54046ae65ebff160c2fd9ead5b53d74ce9766
start_sha=b024f455201ac114f20df9e4687fd570f9ffa15d6acdac59beb2e9953bdc821d
salt=700bb7cbe897218cc7be67da43d51e41b9af4d86d4ecf98247a00b69e72b5d45
fingerprint=GreatWall/pd2508/pd2508:16/BP4A.251205.006/eng.root_1796731443:userdebug/dev-keys
rootfs_path=/etc/agent_os/rootfs.img
start_path=/opt/agent-os/guest/start.sh
config_path=/etc/agent_os/xkernel_vm.json
init_path=/etc/init/xkernel_vm_service.rc
service_path=/bin/xkernel_vm_service
kernel_path=/etc/agent_os/kernel.bin

if [[ ! -f "$build/system-ext-extracted.ok" && ! -f "$build/parts/system-ext-extracted.ok" ]]; then
    printf '%s\n' "Waiting for the base system_ext extraction receipt in $build" >&2
    exit 1
fi
test -x "$avbtool"
test -x "$host_tools/fec"
mkdir -p -- "$output"
exec 9>"$output/.prepare-system-ext.lock"
flock -n 9
test ! -e "$output/system_ext_a.img" && test ! -L "$output/system_ext_a.img"
test ! -e "$output/system-ext-inputs.txt" && test ! -L "$output/system-ext-inputs.txt"
work=$(mktemp -d "$output/.system-ext-XXXXXXXX")
trap 'result=$?; if ((result == 0)); then rm -rf -- "$work"; else printf "Kept incomplete work at %s\n" "$work" >&2; fi' EXIT
exec > >(tee -a "$output/prepare-system-ext.log") 2>&1
cd -- "$work"
printf 'Started %s\n' "$(date -Is)"

if [[ $(stat -c %s -- "$base") != "$partition_bytes" ]]; then
    echo 'Unexpected original system_ext image size' >&2
    exit 1
fi
printf '%s  %s\n' "$base_sha" "$base" "$kernel_sha" "$kernel" "$service_sha" "$service" \
    "$start_sha" "$repo/guest/start.sh" | sha256sum --check --strict -

mkdir -- original
ln -s -- "$base" original/system_ext.img
"$avbtool" info_image --image original/system_ext.img > avb-original.txt
"$avbtool" verify_image --image original/system_ext.img
cp --reflink=auto --sparse=always -- "$base" system_ext.img
"$avbtool" erase_footer --image system_ext.img
test "$(stat -c %s system_ext.img)" = "$filesystem_bytes"
e2fsck -fn system_ext.img

cat > ext4-file.py <<'PY'
import json
import re
import subprocess
import sys
from pathlib import Path


def debugfs(image, command, write=False):
    args = ["debugfs", *(["-w"] if write else []), "-R", command, str(image)]
    result = subprocess.run(args, text=True, check=True, capture_output=True)
    errors = [line for line in result.stderr.splitlines() if not line.startswith("debugfs ")]
    if errors:
        raise RuntimeError(f"{command}: {'; '.join(errors)}")
    return result.stdout


def identity(image, destination):
    status = debugfs(image, f"stat {destination}")
    mode = re.search(r"Type: regular\s+Mode:\s+([0-7]+)\s+Flags:\s+(0x[0-9a-f]+)", status)
    owner = re.search(r"User:\s+(\d+)\s+Group:\s+(\d+)\s+Project:\s+(\d+)", status)
    if mode is None or owner is None:
        raise RuntimeError(f"Could not identify regular file {destination}")
    attrs = debugfs(image, f"ea_list {destination}")
    names = re.findall(r"^\s+([A-Za-z0-9_.-]+)\s+\(\d+\)", attrs, re.MULTILINE)
    if any("=" in row and not re.match(r"^\s+[A-Za-z0-9_.-]+\s+\(\d+\)", row)
           for row in attrs.splitlines()):
        raise RuntimeError(f"Unrecognized extended attribute on {destination}")
    return {
        "mode": mode[1],
        "flags": mode[2],
        "uid": owner[1],
        "gid": owner[2],
        "project": owner[3],
        "attrs": sorted(names),
    }


def read_attribute(image, destination, attribute, local):
    debugfs(image, f"ea_get -f {local} {destination} {attribute}")
    return Path(local).read_bytes()


def replace(image, destination, local, receipt):
    before = identity(image, destination)
    for n, attribute in enumerate(before["attrs"]):
        read_attribute(image, destination, attribute, f"{receipt}.attr-{n}")
    debugfs(image, f"rm {destination}", write=True)
    debugfs(image, f"write {local} {destination}", write=True)
    mode = 0o100000 | int(before["mode"], 8)
    for field, value in [("mode", f"0{mode:o}"), ("uid", before["uid"]), ("gid", before["gid"])]:
        debugfs(image, f"set_inode_field {destination} {field} {value}", write=True)
    for n, attribute in enumerate(before["attrs"]):
        debugfs(image, f"ea_set -f {receipt}.attr-{n} {destination} {attribute}", write=True)
    Path(f"{receipt}.json").write_text(json.dumps(before, sort_keys=True) + "\n")
    verify(image, destination, receipt)


def verify(image, destination, receipt):
    before = json.loads(Path(f"{receipt}.json").read_text())
    after = identity(image, destination)
    if before != after:
        raise RuntimeError(f"File metadata changed for {destination}: {before} != {after}")
    for n, attribute in enumerate(before["attrs"]):
        actual = read_attribute(image, destination, attribute, f"{receipt}.actual-{n}")
        if actual != Path(f"{receipt}.attr-{n}").read_bytes():
            raise RuntimeError(f"Extended attribute changed for {destination}: {attribute}")
    print(f"Metadata verified {destination} {json.dumps(after, sort_keys=True)}")


mode, image, destination, receipt, *local = sys.argv[1:]
if mode == "replace":
    replace(image, destination, local[0], receipt)
elif mode == "verify":
    verify(image, destination, receipt)
else:
    raise SystemExit(f"Unknown operation {mode}")
PY

sparse_dump() {
    local image=$1 path=$2 target=$3
    debugfs -R "cat $path" "$image" | dd of="$target" bs=4096 iflag=fullblock conv=sparse status=none
    test "$(stat -c %s "$target")" = "$rootfs_bytes"
}

sparse_dump system_ext.img "$rootfs_path" rootfs.img
printf '%s  %s\n' "$seed_sha" rootfs.img | sha256sum --check --strict -
e2fsck -fn rootfs.img
cp -- "$repo/guest/start.sh" guest-start.sh
python3 ext4-file.py replace rootfs.img "$start_path" metadata-guest-start guest-start.sh
e2fsck -fn rootfs.img
read -r allocated_rootfs_blocks < <(stat -c %b rootfs.img)
if (( allocated_rootfs_blocks * 512 >= rootfs_bytes )); then
    echo 'Guest rootfs lost sparse allocation' >&2
    exit 1
fi

debugfs -R "cat $init_path" system_ext.img > init-base.rc
debugfs -R "cat $config_path" system_ext.img > config-base.json
python3 - <<'PY'
import json
from pathlib import Path

config = json.loads(Path("config-base.json").read_text())
assert config["name"] == "agent_os"
assert config["backend"] == "avf" and config["protection"] == "none"
assert "share_android_storage" not in config
config["share_android_storage"] = True
Path("xkernel_vm.json").write_text(json.dumps(config, indent=2) + "\n")

init = Path("init-base.rc").read_text()
old = "    group system virtualmachine readproc\n"
assert init.count(old) == 1
new = ("    # everybody: allows crosvm to traverse /storage to reach Android's shared storage.\n"
       "    group system virtualmachine readproc everybody\n")
Path("xkernel_vm_service.rc").write_text(init.replace(old, new))
PY
cp -- "$service" xkernel_vm_service
cp -- "$kernel" kernel.bin

python3 ext4-file.py replace system_ext.img "$rootfs_path" metadata-rootfs rootfs.img
python3 ext4-file.py replace system_ext.img "$service_path" metadata-service xkernel_vm_service
python3 ext4-file.py replace system_ext.img "$kernel_path" metadata-kernel kernel.bin
python3 ext4-file.py replace system_ext.img "$init_path" metadata-init xkernel_vm_service.rc
python3 ext4-file.py replace system_ext.img "$config_path" metadata-config xkernel_vm.json
e2fsck -fn system_ext.img
test "$(stat -c %s system_ext.img)" = "$filesystem_bytes"

"$avbtool" add_hashtree_footer --image system_ext.img --partition_size "$partition_bytes" \
    --partition_name system_ext --algorithm NONE --hash_algorithm sha1 --block_size 4096 \
    --fec_num_roots 2 --salt "$salt" --rollback_index 0 --rollback_index_location 0 \
    --prop com.android.build.system_ext.os_version:16 \
    --prop "com.android.build.system_ext.fingerprint:$fingerprint" \
    --prop com.android.build.system_ext.security_patch:2025-12-05
test "$(stat -c %s system_ext.img)" = "$partition_bytes"
"$avbtool" info_image --image system_ext.img > avb-new.txt
"$avbtool" verify_image --image system_ext.img
cmp -s <(sed '/Root Digest:/d' avb-original.txt) <(sed '/Root Digest:/d' avb-new.txt)
if cmp -s avb-original.txt avb-new.txt; then
    echo 'The updated partition did not change the hashtree root digest' >&2
    exit 1
fi
e2fsck -fn system_ext.img

hash_file() {
    sha256sum -- "$1" | awk '{print $1}'
}

verify_file() {
    local image=$1 path=$2 receipt=$3 source=$4 actual
    python3 ext4-file.py verify "$image" "$path" "$receipt" >&2
    actual=$(debugfs -R "cat $path" "$image" | sha256sum | awk '{print $1}')
    test "$actual" = "$(hash_file "$source")"
    printf '%s\n' "$actual"
}

python3 ext4-file.py verify system_ext.img "$rootfs_path" metadata-rootfs
rootfs_allocated=$(debugfs -R "stat $rootfs_path" system_ext.img | sed -n 's/.*Blockcount: \([0-9]*\).*/\1/p')
test -n "$rootfs_allocated"
test "$((rootfs_allocated * 512))" -lt "$rootfs_bytes"
sparse_dump system_ext.img "$rootfs_path" rootfs-readback.img
rootfs_readback_sha=$(hash_file rootfs-readback.img)
test "$rootfs_readback_sha" = "$(hash_file rootfs.img)"
e2fsck -fn rootfs-readback.img
start_readback_sha=$(verify_file rootfs-readback.img "$start_path" metadata-guest-start guest-start.sh)
config_readback_sha=$(verify_file system_ext.img "$config_path" metadata-config xkernel_vm.json)
service_readback_sha=$(verify_file system_ext.img "$service_path" metadata-service xkernel_vm_service)
kernel_readback_sha=$(verify_file system_ext.img "$kernel_path" metadata-kernel kernel.bin)
init_readback_sha=$(verify_file system_ext.img "$init_path" metadata-init xkernel_vm_service.rc)
system_ext_sha=$(hash_file system_ext.img)

cat > system-ext-inputs.txt <<EOF
system_ext_sha256=$system_ext_sha
guest_rootfs_sha256=$rootfs_readback_sha
guest_start_sha256=$start_readback_sha
xkernel_vm_config_sha256=$config_readback_sha
xkernel_vm_service_sha256=$service_readback_sha
xkernel_kernel_sha256=$kernel_readback_sha
xkernel_vm_init_sha256=$init_readback_sha
EOF
cat system-ext-inputs.txt

cp -- avb-original.txt avb-new.txt "$output/"
cp -- xkernel_vm.json xkernel_vm_service.rc "$output/"
mv -T --no-clobber -- system_ext.img "$output/system_ext_a.img"
test ! -e system_ext.img
mv -T --no-clobber -- system-ext-inputs.txt "$output/system-ext-inputs.txt"
test ! -e system-ext-inputs.txt
printf 'Finished %s\n' "$(date -Is)"
