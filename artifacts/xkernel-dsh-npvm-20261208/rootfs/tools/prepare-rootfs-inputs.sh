#!/usr/bin/env bash
set -euo pipefail

record=$(cd -- "$(dirname -- "$0")/.." && pwd)
workdir=${1:?Usage: prepare-rootfs-inputs.sh NEW_WORK_DIRECTORY PINNED_HARNESS_CHECKOUT}
harness=${2-}
archive=xkernel-rootfs-glibc-aarch64.img.xz
node=node-v24.22.3-linux-arm64.tar.xz
node_url=https://nodejs.org/dist/v24.22.3

mkdir -- "$workdir"
workdir=$(realpath -- "$workdir")
if [[ -n ${AGENT_OS_BASE_ARCHIVE:-} ]]; then
    ln -s -- "$(realpath -- "$AGENT_OS_BASE_ARCHIVE")" "$workdir/$archive"
else
    [[ -n "$harness" ]]
    [[ $(git -C "$harness" rev-parse HEAD) == 8edecd333e64076cf132ed7d4af20d0642a237fd ]]
    ROOTFS_RELEASE_DOWNLOAD_DIR="$workdir" \
        bash "$harness/rootfs/scripts/release/download-gitee-release.sh" --asset "$archive" rootfs-v20261120
fi

cp -- "$record/upstream-release/SHA256SUMS" "$workdir/SHA256SUMS"
bash "$record/tools/prepare-harness-rootfs.sh" "$workdir"

cp -- "$record/node/SHASUMS256.txt" "$workdir/node-SHASUMS256.txt"
if [[ -n ${AGENT_OS_NODE_ARCHIVE:-} ]]; then
    ln -s -- "$(realpath -- "$AGENT_OS_NODE_ARCHIVE")" "$workdir/$node"
else
    curl --fail --location --retry 3 --output "$workdir/$node" "$node_url/$node"
fi
cd -- "$workdir"
awk -v wanted="$node" '$2==wanted {print; count++} END {exit count!=1}' node-SHASUMS256.txt |
    sha256sum --check --strict -

mkdir -- dsh-package tools
cp -- "$record/dsh-package/package.json" "$record/runtime-dependencies/package-lock.json" dsh-package/
npm --prefix "$workdir/dsh-package" ci --omit=dev --include=optional --ignore-scripts \
    --os=linux --cpu=arm64 --libc=glibc --no-audit --no-fund
tar -C dsh-package -czf dsh-linux-arm64.tar.gz package.json package-lock.json node_modules
sha256sum dsh-linux-arm64.tar.gz > dsh-payload.sha256
cp -- "$record/tools/dsh" "$record/tools/xkernel-dsh-smoke" tools/
cp -- "$record/runtime-manifest.toml" .
