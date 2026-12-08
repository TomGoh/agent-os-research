#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -Eeuo pipefail

remote_stage=${1:?Provide the completed compiler packaging directory}
destination=$(realpath -- "${2:?Provide the local ISO directory}")
local_stage=$(realpath -- "${3:?Provide a dedicated local receiving directory}")
[[ "$remote_stage" =~ ^/data3/ago/[a-z0-9/-]+$ ]]
reference="$destination/Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-Compact-20261208-ARM64.iso"
ssh_args=(ssh -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
rsync_ssh="${ssh_args[*]}"
test "$("${ssh_args[@]}" compiler "cat '$remote_stage/package.rc'")" = 0

mkdir -- "$local_stage/basis" "$local_stage/inputs"
rsync -a -e "$rsync_ssh" "compiler:$remote_stage/r2-inputs.txt" "$local_stage/inputs/"
xorriso -abort_on FAILURE -osirrox on -indev "$reference" \
    -extract /images-xhyper/super.tar.gz "$local_stage/basis/super.tar.gz" -end
printf '%s  %s\n' 758905aa164d3067f8858865c7b6749fae3b66f86b1185e4068a4ca3e202e88f \
    "$local_stage/basis/super.tar.gz" | sha256sum --check --strict -
rsync -a --partial --timeout=90 --no-whole-file --block-size=131072 --stats --info=progress2 \
    --compare-dest="$local_stage/basis" -e "$rsync_ssh" \
    "compiler:$remote_stage/super.tar.gz" "$local_stage/inputs/"
archive_sha=$(awk -F= '$1=="xhyper_super_archive_sha256" {print $2}' "$local_stage/inputs/r2-inputs.txt")
[[ "$archive_sha" =~ ^[a-f0-9]{64}$ ]]
printf '%s  %s\n' "$archive_sha" "$local_stage/inputs/super.tar.gz" | sha256sum --check --strict -
rm -- "$local_stage/basis/super.tar.gz"
rmdir -- "$local_stage/basis"
