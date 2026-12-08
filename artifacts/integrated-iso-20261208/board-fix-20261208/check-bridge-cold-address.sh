#!/system/bin/sh
# Run inside a new network namespace on the Android Host.
set -eu

mode=${1:?Specify same or changed}
case "$mode" in same|changed) ;; *) exit 2 ;; esac
current_ns=$(readlink /proc/self/ns/net)
test "$current_ns" != "$(readlink /proc/1/ns/net)"
if ip link show dev avf_br0 >/dev/null 2>&1; then
    echo 'Expected an isolated network namespace' >&2
    exit 1
fi

ip link add name ao_test_br type bridge
original=$(ip -o link show dev ao_test_br | sed -n 's/.*link\/ether \([0-9a-f:]*\).*/\1/p')
test -n "$original"
address=$original
if test "$mode" = changed; then
    last_octet=${original##*:}
    address=${original%:*}:$(printf '%02x' "$((0x$last_octet ^ 1))")
fi
ip link set dev ao_test_br address "$address"
ip address add 192.0.2.1/24 dev ao_test_br
ip link set dev ao_test_br up

unshare -n sleep 18 &
peer=$!
trap 'kill "$peer" 2>/dev/null || :; wait "$peer" 2>/dev/null || :' EXIT
for attempt in 1 2 3 4 5; do
    peer_ns=$(readlink "/proc/$peer/ns/net" 2>/dev/null || :)
    if test -n "$peer_ns" && test "$peer_ns" != "$current_ns"; then break; fi
    sleep 1
done
test -n "$peer_ns"
test "$peer_ns" != "$current_ns"

ip link add ao_test_tap type veth peer name ao_test_guest
ip link set dev ao_test_guest netns "$peer"
ip link set dev ao_test_tap master ao_test_br
ip link set dev ao_test_tap up
nsenter -t "$peer" -n ip address add 192.0.2.2/24 dev ao_test_guest
nsenter -t "$peer" -n ip link set dev ao_test_guest up
before=$(ip -o link show dev ao_test_br | sed -n 's/.*link\/ether \([0-9a-f:]*\).*/\1/p')
test "$before" = "$address"

printf 'mode=%s initial_mac=%s pinned_mac=%s\n' "$mode" "$original" "$address"
if output=$(nsenter -t "$peer" -n -- ping -n -c 1 -W 2 192.0.2.1 2>&1); then
    printf '%s\n' "$output"
    printf '%s\n' "$output" | grep -Fq '1 packets transmitted, 1 received'
    test "$mode" = changed
else
    printf '%s\n' "$output"
    printf '%s\n' "$output" | grep -Fq '1 packets transmitted, 0 received'
    test "$mode" = same
fi

ip link set dev ao_test_tap nomaster
after=$(ip -o link show dev ao_test_br | sed -n 's/.*link\/ether \([0-9a-f:]*\).*/\1/p')
test "$after" = "$address"
printf 'address_after_detach=%s\n' "$after"
