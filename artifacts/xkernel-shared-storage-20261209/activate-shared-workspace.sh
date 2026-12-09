#!/system/bin/sh
set -eu
umask 077

stage=/data/local/tmp/aos-share-1209
input=/data/local/tmp/aos-in-1209
vm=/system_ext/bin/xkernel_vmctl
state_dir=/data/misc/agent_os_vm
disk="$state_dir/rootfs.img"
backup="$state_dir/rootfs.img.before-share-20261209"
service=/system_ext/bin/xkernel_vm_service
config=/system_ext/etc/agent_os/xkernel_vm.json
kernel=/system_ext/etc/agent_os/kernel.bin
mnt="$stage/guest-disk"
loop=
new_pid=
old_service_stopped=0
service_bound=0
config_bound=0
kernel_bound=0
disk_replaced=0

cleanup_loop() {
    if ! awk -v path="$mnt" '$2 == path { found=1 } END { exit !found }' /proc/mounts; then
        :
    else
        umount "$mnt"
    fi
    if [ -n "$loop" ] && losetup -j "$stage/candidate.img" | grep -Fq "$loop"; then
        losetup -d "$loop"
    fi
}
rollback() {
    code=$?
    if [ "$code" -eq 0 ]; then return; fi
    trap - EXIT
    set +e
    printf 'RESTORING_AGENT_OS exit=%s\n' "$code"
    cleanup_loop
    if [ -n "$new_pid" ] && kill -0 "$new_pid" 2>/dev/null; then
        toybox timeout 30 "$vm" stop
        kill -TERM "$new_pid" 2>/dev/null
        for count in $(seq 1 8); do
            kill -0 "$new_pid" 2>/dev/null || break
            sleep 1
        done
    fi
    if pidof crosvm_agent_os >/dev/null; then
        printf '%s\n' 'Agent OS Guest still active; preserve both disks for recovery' >&2
        exit "$code"
    fi
    if [ "$disk_replaced" -eq 1 ]; then
        if [ -e "$disk" ]; then mv "$disk" "$stage/failed-candidate.img"; fi
        mv "$backup" "$disk"
    fi
    if [ "$kernel_bound" -eq 1 ]; then umount "$kernel"; fi
    if [ "$config_bound" -eq 1 ]; then umount "$config"; fi
    if [ "$service_bound" -eq 1 ]; then umount "$service"; fi
    if [ "$old_service_stopped" -eq 1 ]; then
        setprop ctl.start xkernel_vm_service
        for count in $(seq 1 10); do
            if [ "$(getprop init.svc.xkernel_vm_service)" = running ]; then
                "$vm" start
                break
            fi
            sleep 1
        done
    fi
    exit "$code"
}

test "$(id -u)" -eq 0
test "$(getprop ro.boot.hypervisor.version)" = xhyper-1
test "$(getenforce)" = Permissive
test "$(getprop init.svc.xkernel_vm_service)" = running
test "$(readlink /proc/self/ns/mnt)" = "$(readlink /proc/1/ns/mnt)"
test -f "$disk"
test ! -e "$backup"
test ! -e "$stage/candidate.img"
test ! -e "$stage/trial-service.pid"
test ! -e "$stage/service"
test "$(sha256sum "$config" | cut -d ' ' -f 1)" = 49ef4654e6fb47d78218c3fc5e3b20b5222866a5124f01f4afd808021ed50d6b
test "$(sha256sum "$kernel" | cut -d ' ' -f 1)" = 32ed16baf9b3cf907163e63243af511737549093bdaf56a3f803802bb1f75bbd
test -s "$input/xkernel_vm_service"
test -s "$input/device-config-shared.json"
test -s "$input/start.sh"
test -s "$input/kernel.bin"
v10_pid=$(pidof crosvm_kylinos || true)
boot_id=$(cat /proc/sys/kernel/random/boot_id)
"$vm" status

cp "$input/xkernel_vm_service" "$stage/service"
cp "$input/device-config-shared.json" "$stage/config"
cp "$input/kernel.bin" "$stage/kernel"
chown 0:2000 "$stage/service"
chmod 755 "$stage/service"
chmod 644 "$stage/kernel" "$stage/config"
chcon u:object_r:xkernel_vm_service_exec:s0 "$stage/service"
chcon u:object_r:system_file:s0 "$stage/kernel" "$stage/config"
mkdir "$mnt"

trap rollback EXIT
am force-stop com.kylinos.agentos
toybox timeout 100 "$vm" stop --wait 90
setprop ctl.stop xkernel_vm_service
old_service_stopped=1
for count in $(seq 1 12); do
    if [ "$(getprop init.svc.xkernel_vm_service)" = stopped ] && ! pidof crosvm_agent_os >/dev/null; then
        break
    fi
    sleep 1
done
test "$(getprop init.svc.xkernel_vm_service)" = stopped
if pidof crosvm_agent_os >/dev/null; then
    echo 'Agent OS Guest did not exit' >&2
    exit 1
fi

cp -p "$disk" "$stage/candidate.img"
loop=$(losetup -f -s "$stage/candidate.img")
mount -t ext4 -o nosuid,nodev,noexec "$loop" "$mnt"
start="$mnt/opt/agent-os/guest/start.sh"
test -f "$start"
test ! -e "$start.shared-new"
cp "$input/start.sh" "$start.shared-new"
chown 0:0 "$start.shared-new"
chmod 755 "$start.shared-new"
mv "$start.shared-new" "$start"
test "$(sha256sum "$input/start.sh" | cut -d ' ' -f 1)" = "$(sha256sum "$start" | cut -d ' ' -f 1)"
sync
cleanup_loop
loop=
chown 1000:1000 "$stage/candidate.img"
chmod 660 "$stage/candidate.img"
chcon u:object_r:xkernel_vm_data_file:s0 "$stage/candidate.img"
mv "$disk" "$backup"
disk_replaced=1
mv "$stage/candidate.img" "$disk"

mount --bind "$stage/service" "$service"
service_bound=1
mount --bind "$stage/config" "$config"
config_bound=1
mount --bind "$stage/kernel" "$kernel"
kernel_bound=1
sha256sum "$service" "$config" "$kernel"

toybox nohup setsid sh -c '
    printf "%s\n" "$$" > "$1"
    exec su 1000,1000,3009,3013,9997 runcon u:r:xkernel_vm_service:s0 "$2" --config "$3"
' sh "$stage/trial-service.pid" "$service" "$config" </dev/null >"$stage/trial-service.log" 2>&1 &
for count in $(seq 1 12); do
    if [ -s "$stage/trial-service.pid" ]; then
        new_pid=$(cat "$stage/trial-service.pid")
        kill -0 "$new_pid"
        if "$vm" status >/dev/null 2>&1; then break; fi
    fi
    sleep 1
done
test -n "$new_pid"
test "$(cat "/proc/$new_pid/attr/current")" = u:r:xkernel_vm_service:s0
awk '/^(Uid|Gid|Groups):/ {print}' "/proc/$new_pid/status"
"$vm" start
for count in $(seq 1 140); do
    status=$("$vm" status)
    case "$status" in
        'state=READY '*) break ;;
        'state=FAILED '*) printf '%s\n' "$status" >&2; exit 1 ;;
    esac
    sleep 1
done
printf '%s\n' "$status"
case "$status" in
    'state=READY '*) ;;
    *) exit 1 ;;
esac
new_crosvm=$(pidof crosvm_agent_os)
tr '\000' '\n' < "/proc/$new_crosvm/cmdline" | grep -Fx -- '--shared-dir=/storage/emulated/0:sl-shared:type=p9'
markers=$("$vm" console | grep -oE 'AGENT_OS_GUEST_SHARED_WORKSPACE=/mnt/sl-shared|AGENT_OS_GUEST_READY')
printf '%s\n' "$markers" | grep -Fx 'AGENT_OS_GUEST_SHARED_WORKSPACE=/mnt/sl-shared'
printf '%s\n' "$markers" | grep -Fx 'AGENT_OS_GUEST_READY'
test -d /storage/emulated/0
test "$boot_id" = "$(cat /proc/sys/kernel/random/boot_id)"
test "$v10_pid" = "$(pidof crosvm_kylinos || true)"
printf 'V10 process preserved: %s\n' "$v10_pid"
printf '%s\n' AGENT_OS_SHARED_STORAGE_READY
