#!/usr/bin/env bash
set -euo pipefail

cd "${1:?directory containing the checked harness release}"
archive=xkernel-rootfs-glibc-aarch64.img.xz
out=harness-glibc-aarch64.img
test ! -e "$out"
awk -v wanted="$archive" '$2==wanted {print; count++} END {exit count!=1}' SHA256SUMS |
    sha256sum --check --strict -
partial=$(mktemp "$out.partial.XXXXXXXX")
xz -dc -- "$archive" | dd of="$partial" bs=1M conv=sparse status=progress
e2fsck -fn "$partial"
debugfs -R 'cat /etc/inittab' "$partial"
debugfs -R 'cat /usr/lib/os-release' "$partial"
mv -nT "$partial" "$out"
test ! -e "$partial"
sha256sum "$out" | tee "$out.sha256"
