#!/system/bin/sh
set -eu

stage=/data/local/tmp/xkernel-dsh-20261208
crosvm=/apex/com.android.virt/bin/crosvm
tap=xkdsh0
test "$(id -u)" -eq 0
test "$(getprop ro.boot.hypervisor.version)" = xhyper-1
test "$(sha256sum "$crosvm" | cut -d ' ' -f 1)" = beb813aa0fb37531c4bffdbf1d309d007b9b1300c011353b8e8f94c7106892ec
test "$(sha256sum /sys/kernel/notes | cut -d ' ' -f 1)" = 14938134872a7d02f4848f7b6ec713d574ec77ff3b7f7ca8d6320f49a1c39958
test -c /dev/xhyper
test -f "$stage/Image"
test -f "$stage/dummy.img"
test -f "$stage/rootfs.img"
test ! -e "$stage/crosvm.sock"
if pidof crosvm_kylinos >/dev/null; then
    echo 'The desktop Guest is running' >&2
    exit 1
fi

tap_created=0
http_pid=
cleanup() {
    if [ -n "$http_pid" ]; then
        kill -TERM "$http_pid" 2>/dev/null || true
        wait "$http_pid" 2>/dev/null || true
    fi
    if [ "$tap_created" -eq 1 ]; then
        ip tuntap del dev "$tap" mode tap
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

case "${1:-net}" in
    net)
        test ! -e "/sys/class/net/$tap"
        if ip route show table all | grep -Eq '10\.0\.2\.'; then
            echo 'The test subnet is already in the host routing table' >&2
            exit 1
        fi
        ip tuntap add dev "$tap" mode tap
        tap_created=1
        ip addr add 10.0.2.2/24 dev "$tap"
        ip link set "$tap" up
        ip -o addr show dev "$tap" >&2
        toybox nc -L -s 10.0.2.2 -p 18080 /system/bin/sh "$stage/http-response.sh" </dev/null >&2 &
        http_pid=$!
        set -- --net "tap-name=$tap,mac=02:00:00:00:02:15"
        ;;
    no-net) set -- ;;
    *) exit 2 ;;
esac

"$crosvm" --no-syslog run \
    --disable-sandbox --hypervisor xhyper --cpus 2 --mem 2048 --hugepages \
    --no-pmu --no-balloon --no-usb \
    --params 'panic=-1 console=ttyS0 loglevel=8' \
    --serial type=stdout,hardware=serial,num=1,console=true,earlycon=true,stdin=true \
    --socket "$stage/crosvm.sock" \
    --block "path=$stage/dummy.img,ro=true" \
    --block "path=$stage/rootfs.img,ro=false" \
    "$@" "$stage/Image"
