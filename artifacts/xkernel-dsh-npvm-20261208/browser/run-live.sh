#!/system/bin/sh
set -eu
umask 077

stage=/data/local/tmp/xkernel-dsh-20261208
runtime=$stage/browser-live
crosvm=/apex/com.android.virt/bin/crosvm
tap=xkdsh0
test "$(id -u)" -eq 0
test "$(getprop ro.boot.hypervisor.version)" = xhyper-1
test "$(sha256sum "$crosvm" | cut -d ' ' -f 1)" = beb813aa0fb37531c4bffdbf1d309d007b9b1300c011353b8e8f94c7106892ec
test "$(sha256sum /sys/kernel/notes | cut -d ' ' -f 1)" = 14938134872a7d02f4848f7b6ec713d574ec77ff3b7f7ca8d6320f49a1c39958
test "$(sha256sum "$stage/Image" | cut -d ' ' -f 1)" = 32ed16baf9b3cf907163e63243af511737549093bdaf56a3f803802bb1f75bbd
if pidof crosvm >/dev/null || pidof crosvm_kylinos >/dev/null; then
    echo 'Another crosvm process is running' >&2
    exit 1
fi
test ! -e "/sys/class/net/$tap"
if ip route show table all | grep -Eq '10\.0\.2\.'; then
    echo 'The Guest subnet is already present on the host' >&2
    exit 1
fi
mkdir "$runtime"
printf '%s\n' "$$" > "$runtime/launcher.pid"

tap_created=0
route_created=0
vm_pid=
relay_pid=
probe_pid=
cleanup() {
    if [ -n "$probe_pid" ]; then
        kill -TERM "$probe_pid" 2>/dev/null || true
        wait "$probe_pid" 2>/dev/null || true
    fi
    if [ -n "$relay_pid" ]; then
        kill -TERM "$relay_pid" 2>/dev/null || true
        wait "$relay_pid" 2>/dev/null || true
    fi
    if [ -n "$vm_pid" ] && kill -0 "$vm_pid" 2>/dev/null; then
        "$crosvm" --no-syslog stop "$runtime/crosvm.sock" || true
        wait "$vm_pid" 2>/dev/null || true
    fi
    if [ "$route_created" -eq 1 ]; then
        ip rule del pref 10425 to 10.0.2.15/32 uidrange 0-0 lookup main
    fi
    if [ "$tap_created" -eq 1 ]; then
        ip tuntap del dev "$tap" mode tap
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ip tuntap add dev "$tap" mode tap
tap_created=1
ip addr add 10.0.2.2/24 dev "$tap"
ip link set "$tap" up
if ip rule show | grep -q '^10425:'; then
    echo 'Experiment route priority is occupied' >&2
    exit 1
fi
ip rule add pref 10425 to 10.0.2.15/32 uidrange 0-0 lookup main
route_created=1
ip route get 10.0.2.15 mark 0x10064 uid 0 | grep -F "dev $tap"
toybox nc -L -s 10.0.2.2 -p 18080 /system/bin/sh "$stage/http-response.sh" \
    </dev/null > "$runtime/tap-probe.log" 2>&1 &
probe_pid=$!
mkfifo -m 600 "$runtime/console-in"
exec 9<> "$runtime/console-in"

"$crosvm" --no-syslog run \
    --disable-sandbox --hypervisor xhyper --cpus 2 --mem 2048 --hugepages \
    --no-pmu --no-balloon --no-usb \
    --params 'panic=-1 console=ttyS0 loglevel=8' \
    --serial type=stdout,hardware=serial,num=1,console=true,earlycon=true,stdin=true \
    --socket "$runtime/crosvm.sock" \
    --block "path=$stage/dummy.img,ro=true" \
    --block "path=$stage/rootfs.img,ro=false" \
    --net "tap-name=$tap,mac=02:00:00:00:02:15" \
    "$stage/Image" <&9 9<&- > "$runtime/console.log" 2>&1 &
vm_pid=$!
printf '%s\n' "$vm_pid" > "$runtime/crosvm.pid"

if ! toybox timeout 55 sh -c 'while ! grep -Fq "x-kernel:~#" "$1"; do kill -0 "$2" || exit 1; sleep 1; done' sh "$runtime/console.log" "$vm_pid"; then
    echo 'Guest console prompt did not arrive' >&2
    exit 1
fi
printf '%s\n' 'timeout 8 /usr/local/bin/node -e '\''const http=require("node:http"); http.get("http://10.0.2.2:18080/xkernel-arm64-smoke",res=>{let t="";res.setEncoding("utf8");res.on("data",c=>t+=c);res.on("end",()=>{if(res.statusCode===200&&t==="xkernel-arm64-tcp-ok")console.log("DSH_TAP_READY");else process.exitCode=1;});}).on("error",e=>{console.log(e.message);process.exitCode=1;});'\''' >&9
if ! toybox timeout 15 sh -c 'while ! tr -d "\r" < "$1" | grep -qx DSH_TAP_READY; do kill -0 "$2" || exit 1; sleep 1; done' sh "$runtime/console.log" "$vm_pid"; then
    echo 'Guest-to-host TAP probe did not complete' >&2
    exit 1
fi
kill -TERM "$probe_pid" 2>/dev/null || true
wait "$probe_pid" 2>/dev/null || true
probe_pid=
printf '%s\n' 'mkdir -p /root/dsh-workspace && cd /root/dsh-workspace && DSH_TELEMETRY_DISABLED=1 /usr/local/bin/dsh --profile web --host 10.0.2.15 --port 3080 --public-url http://127.0.0.1:13080/ --no-open </dev/null &' >&9

toybox nc -L -s 127.0.0.1 -p 13080 /system/bin/toybox nc -w 5 10.0.2.15 3080 \
    9<&- </dev/null > "$runtime/relay.log" 2>&1 &
relay_pid=$!
printf '%s\n' "$relay_pid" > "$runtime/relay.pid"
sleep 1
kill -0 "$relay_pid"

if ! toybox timeout 70 sh -c 'while ! grep -q "^dsh web: http://127\.0\.0\.1:13080/" "$1"; do kill -0 "$2" || exit 1; sleep 1; done' sh "$runtime/console.log" "$vm_pid"; then
    echo 'DSH did not publish a browser URL' >&2
    exit 1
fi
printf '%s\n' 'DSH ready on Android loopback http://127.0.0.1:13080/'
wait "$vm_pid"
