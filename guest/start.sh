#!/bin/sh
set -eu
umask 077

runtime=/opt/agent-os/guest
state=/run/agent-os
node=${AGENTOS_NODE:-/usr/local/bin/node}
export HOME=/root PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
mkdir -p "$state"
chmod 700 "$state"

dhcp_pid=
relay_pid=
dsh_pid=
finish() {
    if [ -n "$dsh_pid" ]; then
        kill "$dsh_pid" 2>/dev/null || :
        wait "$dsh_pid" 2>/dev/null || :
    fi
    if [ -n "$dhcp_pid" ]; then
        kill "$dhcp_pid" 2>/dev/null || :
        wait "$dhcp_pid" 2>/dev/null || :
    fi
    if [ -n "$relay_pid" ]; then
        kill "$relay_pid" 2>/dev/null || :
        wait "$relay_pid" 2>/dev/null || :
    fi
}
trap finish EXIT
trap 'exit 0' HUP INT TERM

has_9p_mount() {
    /bin/busybox awk -v path="$1" '$2 == path && $3 == "9p" { found = 1 } END { exit !found }' /proc/mounts
}

shared=/mnt/sl-shared
picker_entry="$HOME/Android"
if has_9p_mount /mnt/hostshare && ! has_9p_mount "$shared"; then
    if ! {
        /bin/busybox mkdir -p "$shared" &&
        /bin/busybox mount -o bind /mnt/hostshare "$shared"
    }; then
        echo 'AGENT_OS_GUEST_SHARED_MOUNT_FAILED' >&2
    fi
fi

picker_target=$(/bin/busybox readlink "$picker_entry" 2>/dev/null || :)
if has_9p_mount "$shared"; then
    if [ "$picker_target" = "$shared" ] || /bin/busybox ln -sT "$shared" "$picker_entry"; then
        echo "AGENT_OS_GUEST_SHARED_PICKER_ENTRY=$picker_entry"
    else
        echo 'AGENT_OS_GUEST_SHARED_PICKER_ENTRY_UNAVAILABLE' >&2
    fi
    if [ -z "${AGENTOS_WORKSPACE+x}" ]; then
        export AGENTOS_WORKSPACE="$shared"
        echo "AGENT_OS_GUEST_SHARED_WORKSPACE=$shared"
    fi
elif [ "$picker_target" = "$shared" ]; then
    /bin/busybox rm -- "$picker_entry" || echo 'AGENT_OS_GUEST_SHARED_PICKER_CLEANUP_FAILED' >&2
fi

if [ "${AGENTOS_PRECONFIGURED_NETWORK:-0}" != 1 ]; then
    rm -f "$state/dhcp-ready"
    /usr/sbin/ip link set dev eth0 up
    /bin/busybox udhcpc -f -i eth0 -t 5 -T 3 -A 5 -s "$runtime/dhcp-hook.sh" &
    dhcp_pid=$!
    for tick in $(/bin/busybox seq 1 35); do
        if [ -s "$state/dhcp-ready" ]; then break; fi
        if ! kill -0 "$dhcp_pid" 2>/dev/null; then break; fi
        sleep 1
    done
    if [ ! -s "$state/dhcp-ready" ]; then
        echo 'AGENT_OS_GUEST_DHCP_FAILED' >&2
        sleep 5
        exit 1
    fi
fi

if [ "${AGENTOS_LOCAL_ONLY:-0}" != 1 ]; then
    rm -f "$state/vsock-ready"
    "$runtime/vsock-relay" "$state/vsock-ready" &
    relay_pid=$!
    for tick in $(/bin/busybox seq 1 10); do
        if [ -f "$state/vsock-ready" ]; then break; fi
        if ! kill -0 "$relay_pid" 2>/dev/null; then break; fi
        sleep 1
    done
    if [ ! -f "$state/vsock-ready" ]; then
        echo 'AGENT_OS_GUEST_VSOCK_FAILED' >&2
        sleep 5
        exit 1
    fi
fi

# The installed Guest uses its own virtio NIC and DHCP default route.
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy NODE_USE_ENV_PROXY
"$node" "$runtime/agentos-dsh.mjs" start &
dsh_pid=$!
if ! wait "$dsh_pid"; then
    dsh_pid=
    sleep 5
    exit 1
fi
dsh_pid=
