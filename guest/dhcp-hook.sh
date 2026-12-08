#!/bin/sh
set -efu
umask 077

state=/run/agent-os
case "${1:-}" in
    deconfig|nak|leasefail)
        rm -f "$state/dhcp-ready"
        exit 0
        ;;
    bound|renew) ;;
    *) exit 0 ;;
esac

rm -f "$state/dhcp-ready"
test "${interface:-}" = eth0
test "${ip:-}" = 10.0.2.15
test "${subnet:-}" = 255.255.255.0
set -- ${router:-}
test "${1:-}" = 10.0.2.2
set -- ${dns:-}
test "$#" -gt 0

resolv=/etc/resolv.conf.agentos.$$
trap 'rm -f "$resolv"' EXIT
for address do
    case "$address" in ''|*[!0-9.]*) exit 1 ;; esac
    if ! /bin/busybox awk -v addr="$address" 'BEGIN {
        if (split(addr, octets, ".") != 4) exit 1
        for (i=1; i<=4; i++) if (octets[i] !~ /^[0-9]+$/ || octets[i] > 255) exit 1
    }'; then exit 1; fi
    printf 'nameserver %s\n' "$address" >> "$resolv"
done

/usr/sbin/ip -4 address replace 10.0.2.15/24 dev eth0
/usr/sbin/ip -4 route replace default via 10.0.2.2 dev eth0
chmod 644 "$resolv"
mv -f "$resolv" /etc/resolv.conf
printf '%s\n' '10.0.2.15/24 via 10.0.2.2' > "$state/dhcp-ready"
