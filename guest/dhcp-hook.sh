#!/bin/sh
set -efu
umask 077

state=${AGENTOS_RUN_DIR:-/run/agent-os}
ip_tool=${AGENTOS_IP_TOOL:-/usr/sbin/ip}
busybox=${AGENTOS_BUSYBOX:-/bin/busybox}
resolver=${AGENTOS_RESOLV_CONF:-/etc/resolv.conf}
lease=$state/dhcp-ready
action=${1:-}

case "$action" in
    deconfig|nak|leasefail)
        if [ -s "$lease" ]; then
            read -r old_address old_gateway < "$lease"
            "$ip_tool" -4 route del default via "$old_gateway" dev eth0 2>/dev/null || :
            "$ip_tool" -4 address del "$old_address" dev eth0 2>/dev/null || :
            rm -f "$lease"
        fi
        exit 0
        ;;
    bound|renew) ;;
    *) exit 0 ;;
esac

test "${interface:-}" = eth0
set -- ${router:-}
gateway=${1:-}
prefix=$("$busybox" awk -v address="${ip:-}" -v mask="${subnet:-}" -v gateway="$gateway" 'BEGIN {
    if (split(address, a, ".") != 4 || split(mask, m, ".") != 4 ||
        split(gateway, g, ".") != 4 || address == gateway) exit 1
    prefix = 0
    tail = 0
    for (i=1; i<=4; i++) {
        if (a[i] !~ /^[0-9]+$/ || a[i] > 255 || g[i] !~ /^[0-9]+$/ || g[i] > 255 ||
            m[i] !~ /^[0-9]+$/ || m[i] > 255) exit 1
        for (bit=128; bit>0; bit=int(bit/2)) {
            if (int(m[i]/bit) % 2) {
                if (tail || int(a[i]/bit) % 2 != int(g[i]/bit) % 2) exit 1
                prefix++
            } else tail = 1
        }
    }
    if (prefix < 1 || prefix > 30) exit 1
    print prefix
}')
set -- ${dns:-}
test "$#" -gt 0

resolv=$resolver.agentos.$$
marker=$lease.$$
trap 'rm -f "$resolv" "$marker"' EXIT
for address do
    case "$address" in ''|*[!0-9.]*) exit 1 ;; esac
    if ! "$busybox" awk -v addr="$address" 'BEGIN {
        if (split(addr, octets, ".") != 4) exit 1
        for (i=1; i<=4; i++) if (octets[i] !~ /^[0-9]+$/ || octets[i] > 255) exit 1
    }'; then exit 1; fi
    printf 'nameserver %s\n' "$address" >> "$resolv"
done

cidr=$ip/$prefix
old_address=
if [ -s "$lease" ]; then read -r old_address old_gateway < "$lease"; fi
# The frozen kernel has a fallback address baked in. Use the actual DHCP
# address as the sole global IPv4 address before starting guest applications.
current=$("$ip_tool" -o -4 address show dev eth0 scope global | "$busybox" awk '{print $4}')
for old in $current; do
    if [ "$old" != "$cidr" ]; then "$ip_tool" -4 address del "$old" dev eth0; fi
done
"$ip_tool" -4 address replace "$cidr" dev eth0
"$ip_tool" -4 route replace default via "$gateway" dev eth0
chmod 644 "$resolv"
mv -f "$resolv" "$resolver"
printf '%s %s\n' "$cidr" "$gateway" > "$marker"
mv -f "$marker" "$lease"
if [ "$old_address" != "$cidr" ]; then
    printf 'AGENT_OS_GUEST_IPV4=%s\n' "$ip"
fi
