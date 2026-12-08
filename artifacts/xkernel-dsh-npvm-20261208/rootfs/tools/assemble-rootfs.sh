#!/usr/bin/env bash
# Assemble the ARM64 harness rootfs with the pinned Node and DSH runtime.
set -euo pipefail

workdir=$(realpath "${1:?directory containing the checked input artifacts}")
cd "$workdir"
base=harness-glibc-aarch64.img
node=node-v24.22.3-linux-arm64.tar.xz
payload=dsh-linux-arm64.tar.gz
name=xkernel-rootfs-dsh-glibc-aarch64.img

for pair in "$base.sha256:$base" "node-SHASUMS256.txt:$node" "dsh-payload.sha256:$payload"; do
    list=${pair%%:*}
    member=${pair#*:}
    awk -v wanted="$member" '$2==wanted {print; count++} END {exit count!=1}' "$list" |
        sha256sum --check --strict -
done

test ! -e "$name"
partial=$(mktemp "$workdir/$name.partial.XXXXXXXX")
mountdir=$(mktemp -d "$workdir/mount.XXXXXXXX")
loop=
cleanup() {
    if mountpoint -q "$mountdir"; then umount "$mountdir"; fi
    if [[ -n "$loop" ]]; then losetup -d "$loop"; fi
    rmdir "$mountdir"
}
trap cleanup EXIT

cp --reflink=auto -- "$base" "$partial"
e2fsck -fn "$partial"
loop=$(losetup --find --show "$partial")
mount -t ext4 -o nosuid,nodev "$loop" "$mountdir"
mountpoint -q "$mountdir"

test -x "$mountdir/bin/busybox"
test -x "$mountdir/etc/init.d/rcS"
grep -F '::respawn:-/bin/sh' "$mountdir/etc/inittab"
test -r "$mountdir/etc/ssl/certs/ca-certificates.crt"
test -x "$mountdir/usr/sbin/ip"
test -r "$mountdir/etc/xkernel-rootfs-manifest.toml"

# Drop the archived compiler test artifacts from this DSH runtime derivative.
for suite in usr/glibc-test opt/ltp; do
    test -d "$mountdir/$suite"
    test ! -L "$mountdir/$suite"
    find "$mountdir/$suite" -xdev -depth -delete
done
manifest="$mountdir/etc/xkernel-rootfs-manifest.toml"
awk -v name="$name" '
    /^image = / {print "image = \"" name "\""; next}
    /^\[\[/ {excluded = 0}
    /^path = "\/(usr\/glibc-test|opt\/ltp)"$/ {excluded = 1}
    /^status = / && excluded {print "status = \"excluded\""; next}
    {print}
' "$manifest" > "$manifest.partial"
mv -T "$manifest.partial" "$manifest"

mkdir -p "$mountdir/usr/local" "$mountdir/opt/deepseek-harness"
tar -xJf "$node" --strip-components=1 --no-same-owner -C "$mountdir/usr/local"
tar -xzf "$payload" --no-same-owner -C "$mountdir/opt/deepseek-harness"
install -m 0755 tools/dsh "$mountdir/usr/local/bin/dsh"
install -m 0755 tools/xkernel-dsh-smoke "$mountdir/usr/local/bin/xkernel-dsh-smoke"
install -m 0644 runtime-manifest.toml "$mountdir/etc/xkernel-dsh-manifest.toml"

cli="$mountdir/opt/deepseek-harness/node_modules/@deepseek-ai/dsh/lib/bin.js"
test -s "$cli"
file "$mountdir/bin/busybox" "$mountdir/bin/bash" "$mountdir/usr/local/bin/node" "$cli"
readelf -l "$mountdir/usr/local/bin/node" | grep -F '/lib/ld-linux-aarch64.so.1'
qemu-aarch64 -L "$mountdir" "$mountdir/usr/local/bin/node" --version
runtime_home=$(mktemp -d "$workdir/runtime-smoke.XXXXXXXX")
env -i HOME="$runtime_home" DSH_HOME="$runtime_home" PATH=/usr/local/bin:/usr/bin:/bin \
    timeout 30 qemu-aarch64 -L "$mountdir" "$mountdir/usr/local/bin/node" "$cli" --version

umount "$mountdir"
losetup -d "$loop"
loop=

e2fsck -pf "$partial" || test "$?" = 1
resize2fs -M "$partial"
# Supply working space for sessions, sample files and logs.
size=$(stat -c %s "$partial")
block_size=$(dumpe2fs -h "$partial" 2>/dev/null | awk '/^Block size:/ {print $3}')
test "$block_size" -eq 4096
working_blocks=$(( (size + block_size - 1) / block_size + 131072 ))
resize2fs "$partial" "$working_blocks"
e2fsck -fn "$partial"
mv -nT "$partial" "$name"
test ! -e "$partial"
stat -c '%n %s bytes' "$name"
sha256sum "$name" | tee "$name.sha256"
