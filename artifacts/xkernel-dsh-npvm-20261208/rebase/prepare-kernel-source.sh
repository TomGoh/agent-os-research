#!/usr/bin/env bash
set -euo pipefail

record=$(cd -- "$(dirname -- "$0")" && pwd)
checkout=${1:?Usage: prepare-kernel-source.sh NEW_CHECKOUT_DIRECTORY}
upstream=${XKERNEL_UPSTREAM:-https://gitee.com/openkylin/x-kernel.git}
base=3652798b5c1d214c95163ac37d7e05ebf193e6b3
expected=7745e7a57ec23c1d0c957ace7dc4a6f7462b8ae9
ref=refs/heads/fix/gunyah-coherent-dma

mkdir -- "$checkout"
git -C "$checkout" init -q
git -C "$checkout" remote add origin "$upstream"
git -C "$checkout" fetch --no-tags --depth=1 origin "$base"
git -C "$checkout" checkout -q --detach "$base"
git -C "$checkout" bundle verify "$record/xkernel-dma-fixes.bundle"
git -C "$checkout" fetch --no-tags "$record/xkernel-dma-fixes.bundle" "$ref"
git -C "$checkout" checkout -q --detach FETCH_HEAD
[[ $(git -C "$checkout" rev-parse HEAD) == "$expected" ]]
git -C "$checkout" log -1 --format='%H %s'
