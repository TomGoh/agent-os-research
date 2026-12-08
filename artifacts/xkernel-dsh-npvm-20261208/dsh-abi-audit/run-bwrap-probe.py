#!/usr/bin/env python3
"""Stage the verified package temporarily and run the audited Guest probe."""

import base64
import importlib.util
import re
import secrets
import subprocess
import time
from pathlib import Path


SERVE_PACKAGE = r'''#!/system/bin/sh
set -eu
IFS= read -r request || exit 1
cr=$(printf '\r')
while IFS= read -r header; do
    case "$header" in ''|"$cr") break ;; esac
done
case "$request" in
    "GET /$1 HTTP/1."*) ;;
    *) printf 'HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'; exit 1 ;;
esac
size=$(stat -c '%s' "$2")
test "$size" -eq 53024
printf 'HTTP/1.1 200 OK\r\nContent-Length: %s\r\nConnection: close\r\n\r\n' "$size"
cat "$2"
'''


def main():
    audit = Path(__file__).resolve().parent
    spec = importlib.util.spec_from_file_location('guest_serial', audit.parent / 'browser/model-egress/restart-dsh.py')
    guest = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(guest)
    nonce = secrets.token_hex(16)
    android = f'/data/local/tmp/dsh-abi-{nonce[:8]}'
    path = f'/tmp/dsh-bwrap-{nonce[:8]}'
    data = base64.b64encode((audit / 'probe-bwrap.py').read_bytes()).decode()
    guest.send(f': > {path}.b64')
    for start in range(0, len(data), 240):
        guest.send(f'printf %s {data[start:start + 240]} >> {path}.b64')
    guest.send(f'/bin/busybox base64 -d {path}.b64 > {path}.py; rm -f {path}.b64')

    handler = android + '.serve.sh'
    package = android + '.deb'
    client = None
    try:
        subprocess.run(guest.ADB + ['push', str(audit / 'bubblewrap_0.13.1-1_arm64.deb'), package],
                       check=True, stdout=subprocess.DEVNULL, timeout=10)
        script = f"umask 077\ncat > {handler} <<'SH'\n{SERVE_PACKAGE}SH\n"
        subprocess.run(guest.ADB + ['shell', '-T', 'su', '0', 'sh'], input=script.encode(), check=True, timeout=7)
        client = subprocess.Popen(guest.ADB + ['shell', '-T', 'su', '0', 'toybox', 'timeout', '29',
                                  'toybox', 'nc', '-l', '-s', '10.0.2.2', '-p', '17894', '/system/bin/sh',
                                  handler, nonce, package], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        time.sleep(0.35)
        if client.poll() is not None:
            raise RuntimeError('Could not start private one-shot package listener')
        offset = len(guest.serial())
        guest.send(f"/bin/busybox timeout 28 /usr/bin/python3 {path}.py {nonce}; rc=$?; rm -f {path}.py; printf '\\nBWRAP_AUDIT_END=%s\\n' \"$rc\"")
        match = guest.await_match(offset, r'^BWRAP_AUDIT_END=(\d+)$', 34)
        raw = re.sub(r'\x1b\[[\d;]*[A-Za-z]', '', guest.serial()[offset:].decode(errors='replace').replace('\r', ''))
        for line in raw.splitlines():
            if re.fullmatch(r'(?:bwrap_[a-z_]+|BWRAP_AUDIT_END)=[^\n]{1,245}|(?:OSError|FileNotFoundError): [^\n]{1,240}', line):
                print(line, flush=True)
        if match.group(1) != '0':
            raise SystemExit('Guest Bubblewrap probe did not complete')
    finally:
        if client:
            try:
                client.wait(timeout=4)
            except subprocess.TimeoutExpired:
                client.terminate()
        subprocess.run(guest.ADB + ['shell', '-T', 'su', '0', 'rm', '-f', handler, package], check=True, timeout=5)


if __name__ == '__main__':
    main()
