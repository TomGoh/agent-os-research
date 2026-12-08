#!/system/bin/sh
set -eu
umask 077

stage=/data/local/tmp/xkernel-dsh-20261208
runtime=$stage/browser-live
bridge=$stage/api-egress/host-relay.sock
case "${1:-}" in
    unix) set -- -U "$bridge" ;;
    tcp) set -- -w 5 127.0.0.1 17891 ;;
    *) exit 2 ;;
esac

test "$(id -u)" -eq 0
vm_pid=$(cat "$runtime/crosvm.pid")
kill -0 "$vm_pid"
test -S "$runtime/crosvm.sock"
ip -o addr show dev xkdsh0 | grep -q '10.0.2.2/24'
toybox nc -L -s 10.0.2.2 -p 17890 /system/bin/toybox nc "$@" </dev/null &
relay_pid=$!
trap 'kill -TERM "$relay_pid" 2>/dev/null || true; wait "$relay_pid" 2>/dev/null || true' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
sleep 1
kill -0 "$relay_pid"
printf 'private_tap_listener=10.0.2.2:17890\n'
printf '%s\n' "$relay_pid" > "$runtime/api-relay.pid"
while test -S "$runtime/crosvm.sock" && kill -0 "$vm_pid" 2>/dev/null && kill -0 "$relay_pid" 2>/dev/null; do
    sleep 3
done
