#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

destination=${1:-$HOME/Kylin/misc/ISO}
name=Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-20261208-ARM64.iso
published=/data3/ago/dist
mkdir -p -- "$destination"
cd -- "$destination"
exec 9>".$name.delivery.lock"
flock -n 9
[[ ! -e "$name" && ! -L "$name" && ! -e "$name.sha256" && ! -L "$name.sha256" ]]
sha=$(ssh -o BatchMode=yes -o ConnectTimeout=8 compiler "cat '$published/$name.sha256'" |
    awk -v name="$name" '$2==name {print $1; count++} END {exit count!=1}')
[[ "$sha" =~ ^[0-9a-f]{64}$ ]]
[[ ! -L "$name.partial" && ! -L "$name.sha256.partial" ]]
rsync -a --sparse --partial --timeout=90 --info=progress2 \
    -e 'ssh -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=15 -o ServerAliveCountMax=4' \
    "compiler:$published/$name" "$name.partial"
printf '%s  %s\n' "$sha" "$name.partial" | sha256sum --check --strict -
printf '%s  %s\n' "$sha" "$name" > "$name.sha256.partial"
mv -nT -- "$name.partial" "$name"
test ! -e "$name.partial"
mv -nT -- "$name.sha256.partial" "$name.sha256"
test ! -e "$name.sha256.partial"
stat -c '%n %s bytes' -- "$name"
cat -- "$name.sha256"
