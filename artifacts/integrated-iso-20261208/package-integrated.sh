#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
export LC_ALL=C

run=$(realpath -- "${1:?Usage: package-integrated.sh RUN [SEED.tar.gz]}")
seed=${2-}
test "$#" -le 2
base_dir=/data3/ago
dist=$base_dir/dist
reference=$dist/Kylin100-Dev-pd2508-Ordinary-pKVM-XHyper-Compare-20261208-ARM64.iso
reference_sha=621b6b1beb558b0ac8ace9fcb83449bd440406f83bf4963a5c65fd5578f8d8e8
output_name=Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-20261208-ARM64.iso
output=$dist/$output_name
partial=$output.partial
new_super=$run/out/target/product/pd2508/super.img
super_member=images-xhyper/super.tar.gz
installer_path=usr/share/meta-os-installer/data/scripts/flash-disk.sh
receipt=$run/package
jobs=$(nproc)

test -s "$new_super"
test -f "$reference"
if [[ -n "$seed" ]]; then
    [[ "$seed" == *.tar.gz ]]
    seed=$(realpath -- "$seed")
    test -s "$seed"
fi
mkdir -p -- "$receipt"
exec 9>"$output.lock"
flock -n 9
for path in "$output" "$output.sha256" "$partial" "$output.sha256.partial"; do
    [[ ! -e "$path" && ! -L "$path" ]]
done

work=$(mktemp -d -- "$receipt/stage.XXXXXXXX")
cleanup() {
    local result=$?
    rm -rf -- "$work"
    rm -f -- "$partial" "$output.sha256.partial"
    printf '%s\n' "$result" > "$receipt/package.rc.tmp"
    mv -fT -- "$receipt/package.rc.tmp" "$receipt/package.rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

digest() { sha256sum -- "$1" | cut -d' ' -f1; }
iso_digest() { bsdtar -xOf "$1" "$2" | sha256sum | cut -d' ' -f1; }
verify_iso_member() {
    local member=$1 expected=$2 actual
    actual=$(iso_digest "$partial" "$member")
    if [[ "$actual" != "$expected" ]]; then
        printf 'ISO member %s: SHA-256 %s, expected %s\n' "$member" "$actual" "$expected" >&2
        return 1
    fi
    printf '%s\t%s\n' "$member" "$actual" >> "$receipt/iso-members.tsv"
}

printf '%s  %s\n' "$reference_sha" "$reference" | sha256sum -c -
bsdtar -xOf "$reference" images-xhyper/partitions-default.xml > "$work/partitions-default.xml"
super_capacity=$(python3 - "$work/partitions-default.xml" <<'PY'
import re
import sys
from xml.etree import ElementTree

parts = [p.attrib for p in ElementTree.parse(sys.argv[1]).getroot().findall("partition")
         if p.get("flash") == "true"]
if {p["name"] for p in parts} != {"boot", "boot_a", "super", "vmdata"}:
    raise SystemExit("Unexpected installer flash set")
super_part, = [p for p in parts if p["name"] == "super"]
if super_part["tar"] != "super.tar.gz" or super_part["img"] != "super.img":
    raise SystemExit("Unexpected super archive contract")
size = re.fullmatch(r"(\d+)([MG])", super_part["size"])
if not size:
    raise SystemExit("Unexpected super partition capacity")
print(int(size[1]) * {"M": 1 << 20, "G": 1 << 30}[size[2]])
PY
)

magic=$(od -An -tx1 -N4 "$new_super" | tr -d ' \n')
if [[ "$magic" == 3aff26ed ]]; then
    "$base_dir/inputs/android-image-tools/bin/simg2img" "$new_super" "$work/super.img"
    new_super=$work/super.img
fi
super_size=$(stat -c %s "$new_super")
[[ "$super_size" -gt 0 && "$super_size" -le "$super_capacity" ]]
super_sha=$(digest "$new_super")
bsdtar -xOf "$reference" build-info/flash-images.tsv > "$work/frozen-flash-images.tsv"
old_super_sha=$(awk -F '\t' '$1=="xhyper" && $2=="super.tar.gz" {print $5}' "$work/frozen-flash-images.tsv")
[[ "$old_super_sha" =~ ^[0-9a-f]{64}$ && "$super_sha" != "$old_super_sha" ]]
printf 'Raw super: %s of %s bytes, SHA-256 %s\n' "$super_size" "$super_capacity" "$super_sha"
tar --format=pax --pax-option=delete=atime,delete=ctime --owner=0 --group=0 --numeric-owner \
    -C "$(dirname -- "$new_super")" -cf - super.img | pigz -n -p "$jobs" -3 > "$work/super.tar.gz"
archive_sha=$(digest "$work/super.tar.gz")
python3 "$base_dir/logs/verify-iso-tar-member.py" "$work/super.tar.gz" super.img "$super_size" "$super_sha"
awk -F '\t' -v OFS='\t' -v size="$super_size" -v raw_sha="$super_sha" -v tar_sha="$archive_sha" \
    '$1=="xhyper" && $2=="super.tar.gz" {$4=size; $5=raw_sha; $6=tar_sha; count++} {print}
     END {if (count!=1 || NR!=6) exit 1}' "$work/frozen-flash-images.tsv" > "$receipt/flash-images.tsv"

bsdtar -xOf "$reference" boot/grub/grub.cfg > "$work/frozen-grub.cfg"
grep -Fxq 'set default=0' "$work/frozen-grub.cfg"
sed -e 's/^set default=0$/set default=1/' \
    -e 's/Install Kylin 100 (pKVM baseline)/Install Kylin 100 (frozen pKVM reference, no Agent OS)/' \
    -e 's/Install Kylin 100 (XHyper)/Install Kylin 100 (XHyper with Agent OS)/' \
    "$work/frozen-grub.cfg" > "$receipt/grub.cfg"
grub2-script-check "$receipt/grub.cfg"
test "$(grep -c '^menuentry ' "$receipt/grub.cfg")" -eq 2
grep -Fxq 'set default=1' "$receipt/grub.cfg"
mapfile -t profiles < <(grep -o 'kylin100\.install_profile=[[:alnum:]]*' "$receipt/grub.cfg")
[[ "${profiles[*]}" == "kylin100.install_profile=pkvm kylin100.install_profile=xhyper" ]]

bsdtar -xOf "$reference" build-info/BUILD-IDENTITY.txt > "$work/frozen-BUILD-IDENTITY.txt"
bsdtar -xOf "$reference" build-info/android-provenance.json > "$work/frozen-android-provenance.json"
cat > "$receipt/BUILD-IDENTITY.txt" <<EOF
product=pd2508
release=bp4a
variant=userdebug
default_install_profile=xhyper
alternate_install_profile=pkvm
pkvm_scope=frozen_reference_without_agent_os
reference_iso_sha256=$reference_sha
xhyper_super_raw_bytes=$super_size
xhyper_super_capacity_bytes=$super_capacity
xhyper_super_raw_sha256=$super_sha
xhyper_super_archive_sha256=$archive_sha
EOF

iso_changes=(
    -map "$receipt/grub.cfg" /boot/grub/grub.cfg
    -map "$work/super.tar.gz" "/$super_member"
    -map "$receipt/flash-images.tsv" /build-info/flash-images.tsv
    -map "$receipt/BUILD-IDENTITY.txt" /build-info/BUILD-IDENTITY.txt
    -map "$work/frozen-BUILD-IDENTITY.txt" /build-info/frozen-BUILD-IDENTITY.txt
    -rm /build-info/android-provenance.json --
    -map "$work/frozen-android-provenance.json" /build-info/frozen-android-provenance.json
)

if [[ -n "$seed" ]]; then
    seed_sha=$(digest "$seed")
    printf 'seed_archive_sha256=%s\n' "$seed_sha" >> "$receipt/BUILD-IDENTITY.txt"
    printf '%s  agent-os-seed.tar.gz\n' "$seed_sha" > "$work/agent-os-seed.tar.gz.sha256"
    cat > "$work/extra-data.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<extra-data>
    <file name="agent-os-seed.tar.gz" dest_dir="/agent-os/seed" mod="0640" own="0:1000"/>
    <file name="agent-os-seed.tar.gz.sha256" dest_dir="/agent-os/seed" mod="0640" own="0:1000"/>
</extra-data>
EOF
    bsdtar -xOf "$reference" casper/filesystem.squashfs > "$work/reference.squashfs"
    unsquashfs -no-progress -processors "$jobs" -d "$work/casper-root" "$work/reference.squashfs"
    script=$work/casper-root/$installer_path
    python3 - "$script" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
script = path.read_text()
match = '    IMAGE_DIR="$profile_image_dir"\n'
if script.count(match) != 1:
    raise SystemExit("Cannot locate the frozen installer profile dispatch")
script = script.replace(match, match + '''    if [[ "$profile" == xhyper && "$DATA_DIR" == /cdrom/data ]]; then
        DATA_DIR=/cdrom/data-xhyper
    fi
''')
path.write_text(script)
PY
    bash -n "$script"
    mksquashfs "$work/casper-root" "$work/filesystem.squashfs" -noappend -comp xz -b 131072 \
        -processors "$jobs" -no-progress
    du -sx --block-size=1 "$work/casper-root" | cut -f1 > "$work/filesystem.size"
    unsquashfs -cat "$work/filesystem.squashfs" "$installer_path" | cmp - "$script"
    iso_changes+=(
        -map "$work/filesystem.squashfs" /casper/filesystem.squashfs
        -map "$work/filesystem.size" /casper/filesystem.size
        -map "$work/extra-data.xml" /data-xhyper/extra-data.xml
        -map "$seed" /data-xhyper/agent-os-seed.tar.gz
        -map "$work/agent-os-seed.tar.gz.sha256" /data-xhyper/agent-os-seed.tar.gz.sha256
    )
fi

xorriso -abort_on FAILURE -indev "$reference" -outdev "$partial" -boot_image any replay \
    -overwrite on "${iso_changes[@]}" -commit -end > "$receipt/xorriso.log" 2>&1
xorriso -indev "$partial" -report_el_torito plain > "$receipt/el-torito.txt" 2>&1
grep -Eq '^El Torito boot img :[[:blank:]]+1[[:blank:]]+UEFI[[:blank:]]+y[[:blank:]]+none' "$receipt/el-torito.txt"
grep -Eq '^El Torito img path :[[:blank:]]+1[[:blank:]]+/boot/grub/efi.img$' "$receipt/el-torito.txt"

: > "$receipt/iso-members.tsv"
verify_iso_member boot/grub/grub.cfg "$(digest "$receipt/grub.cfg")"
verify_iso_member build-info/BUILD-IDENTITY.txt "$(digest "$receipt/BUILD-IDENTITY.txt")"
verify_iso_member build-info/flash-images.tsv "$(digest "$receipt/flash-images.tsv")"
verify_iso_member build-info/frozen-BUILD-IDENTITY.txt "$(digest "$work/frozen-BUILD-IDENTITY.txt")"
verify_iso_member build-info/frozen-android-provenance.json "$(digest "$work/frozen-android-provenance.json")"
for member in boot/grub/efi.img images/partitions-default.xml images-xhyper/partitions-default.xml images/vm_config.json; do
    verify_iso_member "$member" "$(iso_digest "$reference" "$member")"
done
verify_iso_member images/kylinos-desktop.tar.gz bfd6f41f8c56b7b101d37be3dcedcb84adbee8748a2cc481c160f4398331bb0c
bsdtar -tvf "$partial" images-xhyper/kylinos-desktop.tar.gz images-xhyper/vm_config.json \
    > "$receipt/v10-links.txt"
grep -Fq 'images-xhyper/kylinos-desktop.tar.gz -> ../images/kylinos-desktop.tar.gz' "$receipt/v10-links.txt"
grep -Fq 'images-xhyper/vm_config.json -> ../images/vm_config.json' "$receipt/v10-links.txt"
while IFS=$'\t' read -r profile archive raw_member raw_size raw_sha expected_sha; do
    case "$profile" in
        pkvm) image_dir=images ;;
        xhyper) image_dir=images-xhyper ;;
        *) exit 1 ;;
    esac
    verify_iso_member "$image_dir/$archive" "$expected_sha"
done < "$receipt/flash-images.tsv"
if [[ -n "$seed" ]]; then
    verify_iso_member casper/filesystem.squashfs "$(digest "$work/filesystem.squashfs")"
    verify_iso_member casper/filesystem.size "$(digest "$work/filesystem.size")"
    verify_iso_member data-xhyper/extra-data.xml "$(digest "$work/extra-data.xml")"
    verify_iso_member data-xhyper/agent-os-seed.tar.gz "$seed_sha"
    verify_iso_member data-xhyper/agent-os-seed.tar.gz.sha256 "$(digest "$work/agent-os-seed.tar.gz.sha256")"
else
    verify_iso_member casper/filesystem.squashfs "$(iso_digest "$reference" casper/filesystem.squashfs)"
fi

printf '%s  %s\n' "$(digest "$partial")" "$output_name" > "$output.sha256.partial"
mv -nT -- "$partial" "$output"
test ! -e "$partial"
mv -nT -- "$output.sha256.partial" "$output.sha256"
test ! -e "$output.sha256.partial"
cat "$output.sha256"
