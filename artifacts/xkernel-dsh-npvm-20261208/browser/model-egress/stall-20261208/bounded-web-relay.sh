#!/system/bin/sh
set -eu
umask 077

runtime=/data/local/tmp/xkernel-dsh-20261208/browser-live
old=$(cat "$runtime/relay.pid")
test "$(id -u)" -eq 0
test "$(cat "$runtime/crosvm.pid")" -eq 13417
kill -0 13417
args=$(tr '\000' ' ' < "/proc/$old/cmdline")
case "$args" in
    'toybox nc -L -s 127.0.0.1 -p 13080 /system/bin/toybox nc -w 5 10.0.2.15 3086 '*) ;;
    *) echo 'Existing loopback listener does not match the experiment'; exit 1 ;;
esac

kill -TERM "$old"
closed=0
for pid in $(ps -A -o PID,ARGS | awk '$2=="toybox" && $3=="nc" && $4=="-w" && $5==5 && $6=="10.0.2.15" && ($7==3080 || $7==3086) && NF==7 {print $1}'); do
    args=$(tr '\000' ' ' < "/proc/$pid/cmdline" 2>/dev/null) || continue
    case "$args" in
        'toybox nc -w 5 10.0.2.15 3080 '|'toybox nc -w 5 10.0.2.15 3086 '|\
        '/system/bin/toybox nc -w 5 10.0.2.15 3080 '|'/system/bin/toybox nc -w 5 10.0.2.15 3086 ')
            if kill -TERM "$pid" 2>/dev/null; then closed=$((closed + 1)); fi ;;
    esac
done
printf 'Closed %s old DSH Web relay connections\n' "$closed"

for attempt in 1 2 3 4 5; do
    if ! ss -lnt | grep -q '127\.0\.0\.1:13080'; then break; fi
    sleep 1
done
! ss -lnt | grep -q '127\.0\.0\.1:13080'
nohup toybox nc -L -s 127.0.0.1 -p 13080 \
    /system/bin/toybox nc -w 4 -q 2 -W 45 10.0.2.15 3087 \
    </dev/null >"$runtime/relay-3087.log" 2>&1 &
relay=$!
sleep 1
kill -0 "$relay"
ss -lntp | grep -F '127.0.0.1:13080' | grep -F "pid=$relay,"
printf '%s\n' "$relay" > "$runtime/relay.pid"
