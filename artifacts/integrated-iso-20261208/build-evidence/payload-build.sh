#!/usr/bin/env bash
set -euo pipefail
r=/data3/ago/agent-os-integrated-20261208
base=/data3/ago/xkernel-dsh-npvm-20261208
trap 'rc=$?; printf "%s\n" "$rc" > "$r/logs/payload2.rc.new"; mv -f "$r/logs/payload2.rc.new" "$r/logs/payload2.rc"; exit "$rc"' EXIT
docker run --rm --name ago-agent-os-payload \
    --volume "$r:$r" --volume "$base:$base:ro" --workdir "$r" \
    --env "AGENT_OS_VSOCK_RELAY=$r/inputs/vsock-relay" --entrypoint /bin/bash \
    sha256:e09d4b36d346ea8aae551536def229fc4d7fa8de88e63a5b414592555e061005 \
    "$r/inputs/agent-os/tools/prepare-android-payload.sh" "$r/payload/dsh" \
    "$base/kernel-src/target/xkmake/kplat-aarch64/release/kernel.bin" \
    "$base/rootfs/xkernel-rootfs-dsh-glibc-aarch64.img"
