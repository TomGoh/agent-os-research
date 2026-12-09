#!/system/bin/sh
set -eu
stage=/data/local/tmp/agentos-p9-probe-20261209
share=/storage/emulated/0/Documents/AgentOS-Share-Probe-20261209
crosvm=/apex/com.android.virt/bin/crosvm
tag=sl-shared
vm_pid=
cleanup() {
    if [ -n "$vm_pid" ] && kill -0 "$vm_pid" 2>/dev/null; then
        "$crosvm" --no-syslog stop "$stage/probe.sock" 2>/dev/null ||
            kill -TERM "$vm_pid" 2>/dev/null || true
        wait "$vm_pid" 2>/dev/null || true
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
test "$(getprop ro.boot.hypervisor.version)" = xhyper-1
test "$(id -u)" -eq 0
test -d "$stage"
test ! -e "$stage/probe.sock"
test ! -e "$stage/probe.log"
test ! -e "$share"
test "$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)" -ge 1900000
mkdir "$share"
printf '%s\n' android-host-to-xkernel > "$share/from-android.txt"
printf '%s\n' before-guest-write > "$share/from-xkernel.txt"
"$crosvm" --no-syslog run \
    --disable-sandbox --hypervisor xhyper --cpus 2 --mem 768 --hugepages \
    --no-pmu --no-balloon --no-usb \
    --params 'panic=-1 console=ttyS0 loglevel=warn' \
    --serial type=stdout,hardware=serial,num=1,console=true,earlycon=true \
    --socket "$stage/probe.sock" \
    --block "path=$stage/probe-dummy.img,ro=true" \
    --block "path=$stage/probe-rootfs.img,ro=false" \
    "--shared-dir=$share:$tag:type=p9" "$stage/kernel.bin" \
    </dev/null > "$stage/probe.log" 2>&1 &
vm_pid=$!
tick=0
while ! grep -Fq AGENTOS_P9_PROBE_COMPLETE "$stage/probe.log"; do
    if ! kill -0 "$vm_pid" 2>/dev/null || [ "$tick" -ge 40 ]; then
        tail -45 "$stage/probe.log"
        exit 1
    fi
    tick=$((tick + 1))
    sleep 1
done
tr -d '\r' < "$stage/probe.log" | grep '^AGENTOS_P9_'
if [ "$(cat "$share/from-xkernel.txt")" = xkernel-to-android ]; then
    printf '%s\n' ANDROID_P9_OVERWRITE_CONFIRMED
fi
if [ -f "$share/new-workspace.txt" ] &&
    [ "$(cat "$share/new-workspace.txt")" = xkernel-new-workspace-file ]; then
    printf '%s\n' ANDROID_P9_CREATE_RENAME_CONFIRMED
fi
