#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

destination=${1:-$HOME/Kylin/misc/ISO}
name=Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-20261208-ARM64.iso
base=Kylin100-Dev-pd2508-Ordinary-pKVM-XHyper-Compare-20261208-ARM64.iso
remote=/data3/ago/dist
cd -- "$destination"
[[ ! -e "$name" && ! -L "$name" ]]
printf '%s  %s\n' 621b6b1beb558b0ac8ace9fcb83449bd440406f83bf4963a5c65fd5578f8d8e8 "$base" |
    sha256sum --check --strict -
sha=$(ssh -o BatchMode=yes -o ConnectTimeout=8 compiler "cat '$remote/$name.sha256'" |
    awk -v name="$name" '$2==name {print $1; count++} END {exit count!=1}')
[[ "$sha" =~ ^[0-9a-f]{64}$ ]]
stage=$(mktemp -d -- "$destination/.agent-os-delta.XXXXXXXX")
printf 'Staging directory %s\n' "$stage"
mkdir "$stage/basis" "$stage/received"
ln -- "$base" "$stage/basis/$name"
rsync -a --sparse --partial --timeout=90 --no-whole-file --block-size=131072 --stats --info=progress2 \
    --compare-dest="$stage/basis" \
    -e 'ssh -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=15 -o ServerAliveCountMax=4' \
    "compiler:$remote/$name" "$stage/received/"
rm -- "$stage/basis/$name"
printf '%s  %s\n' "$sha" "$stage/received/$name" | sha256sum --check --strict -

exec 9>".$name.delivery.lock"
flock -w 600 9
if [[ -e "$name" ]]; then
    printf '%s  %s\n' "$sha" "$name" | sha256sum --check --strict -
else
    [[ ! -L "$name" && ! -e "$name.sha256" && ! -L "$name.sha256" ]]
    printf '%s  %s\n' "$sha" "$name" > "$stage/received/$name.sha256"
    mv -nT -- "$stage/received/$name" "$name"
    test ! -e "$stage/received/$name"
    mv -nT -- "$stage/received/$name.sha256" "$name.sha256"
    test ! -e "$stage/received/$name.sha256"
fi
stat -c '%n %s bytes' -- "$name"
cat -- "$name.sha256"
