#!/usr/bin/env python3
"""Upload a small text probe through the existing private Guest serial channel."""

import argparse
import base64
import importlib.util
import re
import secrets
from pathlib import Path


def main():
    audit = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('probe', choices=('probe-guest.py', 'probe-node.cjs', 'probe-mount-path.py'))
    options = parser.parse_args()
    spec = importlib.util.spec_from_file_location('guest_serial', audit.parent / 'browser/model-egress/restart-dsh.py')
    guest = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(guest)

    name = secrets.token_hex(4)
    path = f'/tmp/dsh-abi-{name}'
    program = '/usr/bin/python3' if options.probe.endswith('.py') else '/usr/local/bin/node'
    data = base64.b64encode((audit / options.probe).read_bytes()).decode()
    guest.send(f': > {path}.b64')
    for start in range(0, len(data), 240):
        guest.send(f'printf %s {data[start:start + 240]} >> {path}.b64')
    guest.send(f'/bin/busybox base64 -d {path}.b64 > {path}; rm -f {path}.b64')
    offset = len(guest.serial())
    guest.send(f"printf '\\nDSH_PROBE_START_{name}\\n'; /bin/busybox timeout 25 {program} {path}; rc=$?; rm -f {path}; printf '\\nDSH_PROBE_END_{name}=%s\\n' \"$rc\"")
    status = guest.await_match(offset, rf'^DSH_PROBE_END_{name}=(\d+)$', 31).group(1)
    output = guest.serial()[offset:].decode(errors='replace').replace('\r', '')
    for line in output.splitlines():
        if re.fullmatch(r'(?:(?:[A-Za-z0-9_/.\-]+)=[^\r\n]{0,240}|DSH_PROBE_START_[a-f0-9]+)', line):
            print(line)
    if status != '0':
        raise SystemExit(f'Guest probe exited with status {status}')


if __name__ == '__main__':
    main()
