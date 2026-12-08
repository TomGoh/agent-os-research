#!/usr/bin/env python3
"""Restart only the experiment's DSH Web process and its Android loopback relay."""

import argparse
import base64
import importlib.util
import re
import shlex
import subprocess
from pathlib import Path


def run(old_port, new_port, loopback):
    source = Path(__file__).resolve().parent.parent / 'model-egress' / 'restart-dsh.py'
    spec = importlib.util.spec_from_file_location('restart_dsh', source)
    guest = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(guest)

    identify = r'''const f=require("node:fs"),p=[];for(const n of f.readdirSync("/proc").filter(v=>/^\d+$/.test(v)))try{const a=f.readFileSync("/proc/"+n+"/cmdline","utf8").split("\0");if(a.includes("--profile")&&a.includes("web")&&a.includes("--public-url")&&a.includes("http://127.0.0.1:13080/"))p.push(n+":"+a[a.indexOf("--port")+1]);}catch{}console.log("\nWEB_PID="+(p.join(",")||"-"));'''

    def old_pid():
        offset = len(guest.serial())
        guest.send(f'{guest.NODE} -e {shlex.quote(identify)}')
        argument = guest.await_match(offset, r'^WEB_PID=([0-9,:]+|-)$', 7).group(1)
        match = re.fullmatch(rf'([0-9]+):{old_port}', argument)
        if not match:
            raise RuntimeError('Existing DSH Web process did not match the requested port')
        return match.group(1)

    def stop(pid, signal):
        marker = f'WEB_STOP_{signal}'
        offset = len(guest.serial())
        guest.send(f"kill -{signal} {pid}; for n in 1 2 3 4 5; do test -d /proc/{pid} || break; sleep 1; done; if test -d /proc/{pid}; then r=0; else r=1; fi; printf '\\n{marker}=%s\\n' \"$r\"")
        return guest.await_match(offset, rf'^{marker}=([01])$', 9).group(1) == '1'

    pid = old_pid()
    if not stop(pid, 'TERM') and (old_pid() != pid or not stop(pid, 'KILL')):
        raise RuntimeError('DSH Web did not stop with the expected process identity')
    print(f'Stopped Guest Web PID {pid} at port {old_port}', flush=True)

    bind_address = '127.0.0.1' if loopback else '10.0.2.15'
    listen_port = 3090 if loopback else new_port
    diagnostics = '' if loopback else 'NODE_OPTIONS=--require=/tmp/dsh-guest-model-transport.cjs '
    offset = len(guest.serial())
    guest.send(
        f'cd /root/dsh-workspace && {guest.PROXY} DSH_TELEMETRY_MODE=DISABLED '
        f'{diagnostics}/usr/local/bin/dsh '
        '--profile web --patch /tmp/dsh-guest-web-compat.yml '
        f'--host {bind_address} --port {listen_port} --public-url {guest.ENTRY} --no-open </dev/null &'
    )
    guest.await_match(offset, r'dsh web: http://127\.0\.0\.1:13080/\?token=[A-Za-z0-9_-]+$', 32)
    print(f'Started DSH on Guest {bind_address}:{listen_port} with the temporary Web transport configuration', flush=True)

    if loopback:
        relay_script = '/tmp/dsh-web-loopback-relay.cjs'
        local_relay = Path(__file__).with_name('guest-loopback-relay.cjs')
        payload = base64.b64encode(local_relay.read_bytes()).decode()
        guest.send(f': > {relay_script}.b64')
        for index in range(0, len(payload), 220):
            guest.send(f'printf %s {payload[index:index + 220]} >> {relay_script}.b64')
        guest.send(f'/bin/busybox base64 -d {relay_script}.b64 > {relay_script}; rm -f {relay_script}.b64')
        offset = len(guest.serial())
        guest.send(f'{guest.NODE} {relay_script} </dev/null &')
        guest.await_match(offset, r'GUEST_WEB_RELAY_READY', 7)
        print('Guest private interface now relays port 3091 to loopback port 3090', flush=True)

    relay = r'''
set -eu
umask 077
runtime=/data/local/tmp/xkernel-dsh-20261208/browser-live
old=$(cat "$runtime/relay.pid")
test "$(id -u)" -eq 0
test "$(cat "$runtime/crosvm.pid")" -eq 13417
args=$(tr '\000' ' ' < "/proc/$old/cmdline")
case "$args" in
    'toybox nc -L -s 127.0.0.1 -p 13080 /system/bin/toybox nc -w 4 -q 2 -W 45 10.0.2.15 OLD_PORT '*) ;;
    *) echo 'Web relay process did not match the requested port'; exit 1 ;;
esac
kill -TERM "$old"
for n in 1 2 3 4 5; do
    if ! ss -lnt | grep -q '127\.0\.0\.1:13080'; then break; fi
    sleep 1
done
! ss -lnt | grep -q '127\.0\.0\.1:13080'
nohup toybox nc -L -s 127.0.0.1 -p 13080 /system/bin/toybox nc -w 4 -q 2 -W 45 10.0.2.15 NEW_PORT </dev/null >"$runtime/relay-NEW_PORT.log" 2>&1 &
relay=$!
sleep 1
kill -0 "$relay"
ss -lntp | grep -F '127.0.0.1:13080' | grep -F "pid=$relay,"
printf '%s\n' "$relay" > "$runtime/relay.pid"
'''.replace('OLD_PORT', str(old_port)).replace('NEW_PORT', str(new_port))
    subprocess.run(guest.ADB + ['shell', '-T', 'su', '0', 'sh'], input=relay.encode(), check=True, timeout=12)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('old_port', type=int, choices=range(3088, 3092), metavar='old_port')
    parser.add_argument('new_port', type=int, choices=range(3088, 3092), metavar='new_port')
    parser.add_argument('--loopback-relay', action='store_true')
    configuration = parser.parse_args()
    if configuration.old_port == configuration.new_port:
        parser.error('the new internal listener must use a different port')
    if configuration.loopback_relay and configuration.new_port != 3091:
        parser.error('the loopback relay uses Guest TAP port 3091')
    run(configuration.old_port, configuration.new_port, configuration.loopback_relay)
