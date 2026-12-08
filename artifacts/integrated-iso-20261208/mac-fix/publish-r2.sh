#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -Eeuo pipefail

record=$(dirname -- "$(realpath -- "$0")")
remote_stage=${1:?Provide the completed compiler packaging directory}
destination=$(realpath -- "${2:?Provide the local ISO directory}")
[[ "$remote_stage" =~ ^/data3/ago/[a-z0-9/-]+$ ]]
ssh_args=(ssh -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -o LogLevel=ERROR)
exec 9>"$record/publish.lock"
flock -n 9
test ! -e "$record/publish.rc"
stage=$(mktemp -d -- "$destination/.agent-os-r2-receive.XXXXXXXX")
trap 'rc=$?; printf "%s\n" "$rc" > "$record/publish.rc.new"; mv -fT "$record/publish.rc.new" "$record/publish.rc"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

date -Is
printf 'Receiving directory %s\n' "$stage"
for attempt in $(seq 1 150); do
    rc=$("${ssh_args[@]}" compiler "test ! -s '$remote_stage/package.rc' || cat '$remote_stage/package.rc'")
    if [[ -n "$rc" ]]; then break; fi
    sleep 4
done
test "$rc" = 0
mkdir -- "$record/compiler"
rsync -a -e "${ssh_args[*]}" "compiler:$remote_stage/"{r2-inputs.txt,pack.log,package.rc,audit-r2.sh,logs,receipts} \
    "$record/compiler/"

bash "$record/receive-super-archive.sh" "$remote_stage" "$destination" "$stage"
for edition in dual compact; do
    printf 'Publishing %s edition\n' "$edition"
    python3 "$record/remaster-r2.py" "$edition" "$stage/inputs" "$destination"
done
cat "$record/iso-compact/SHA256SUMS" "$record/iso-dual/SHA256SUMS" > "$record/SHA256SUMS.new"
mv -nT -- "$record/SHA256SUMS.new" "$record/SHA256SUMS"
test ! -e "$record/SHA256SUMS.new"
rm -- "$stage/inputs/super.tar.gz" "$stage/inputs/r2-inputs.txt"
rmdir -- "$stage/inputs" "$stage"
date -Is
