"""Run the DSH Bubblewrap profile against temporary files in its own mount namespace."""

import ctypes
import hashlib
import http.client
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path


CHECKSUM = '8fb89c2cc941e88349c23748b87acaff32a43fe1b308380a7bcc77309bd1ffe8'


def run(label, argv):
    try:
        process = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                 encoding='utf-8', timeout=6)
        print(f'{label}=exit:{process.returncode}', flush=True)
        if process.stdout.strip():
            print(f'{label}_out={process.stdout.strip().splitlines()[0][:160]}', flush=True)
        if process.stderr.strip():
            print(f'{label}_error={process.stderr.strip().splitlines()[0][:240]}', flush=True)
        return process.returncode
    except (OSError, subprocess.TimeoutExpired) as error:
        print(f'{label}={type(error).__name__}', flush=True)
        return -1


def main(nonce):
    if not re.fullmatch('[0-9a-f]{32}', nonce):
        raise SystemExit('invalid probe path')
    connection = http.client.HTTPConnection('10.0.2.2', 17894, timeout=6)
    try:
        connection.request('GET', f'/{nonce}')
        response = connection.getresponse()
        if response.status != 200:
            raise SystemExit('missing audit package')
        package = response.read(53025)
    finally:
        connection.close()
    verified = len(package) == 53024 and hashlib.sha256(package).hexdigest() == CHECKSUM
    print(f'bwrap_package_verified={int(verified)}', flush=True)
    if not verified:
        return

    # Run the entire profile in a disposable mount namespace. If the kernel does
    # not show a new namespace identity, leave the active Guest mounts alone.
    old_ns = os.stat('/proc/self/ns/mnt').st_ino
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.unshare(0x20000) != 0:
        print(f'bwrap_namespace_unshare_errno={ctypes.get_errno()}', flush=True)
        return
    new_ns = os.stat('/proc/self/ns/mnt').st_ino
    isolated = old_ns != new_ns
    print(f'bwrap_outer_mount_namespace_isolated={int(isolated)}', flush=True)
    if not isolated:
        return

    with tempfile.TemporaryDirectory(dir='/root', prefix='dsh-bwrap-audit-') as root:
        root = Path(root)
        archive = root / 'bubblewrap.deb'
        archive.write_bytes(package)
        if run('bwrap_extract', ['dpkg-deb', '-x', str(archive), str(root)]) != 0:
            return
        exe = str(root / 'usr/bin/bwrap')
        if run('bwrap_version', [exe, '--version']) != 0:
            return
        base = [exe, '--ro-bind', '/', '/', '--dev', '/dev', '--unshare-pid', '--proc', '/proc', '--die-with-parent']
        if run('bwrap_dsh_readonly', [*base, '--', '/usr/bin/true']) != 0:
            return

        workspace = root / 'workspace'
        workspace.mkdir()
        allowed = workspace / 'allowed'
        outside = root / 'blocked'
        code = 'printf allowed > "$1" || exit 3; if (printf blocked > "$2") 2>/dev/null; then exit 4; fi'
        run('bwrap_dsh_workspace_write', [*base, '--tmpfs', '/tmp', '--bind', str(workspace), str(workspace),
                                          '--', '/bin/sh', '-c', code, 'dsh-bwrap-audit', str(allowed), str(outside)])
        inside_ok = allowed.is_file() and allowed.read_text() == 'allowed'
        print(f'bwrap_workspace_writable={int(inside_ok)}', flush=True)
        print(f'bwrap_outside_stayed_readonly={int(not outside.exists())}', flush=True)


if __name__ == '__main__':
    main(sys.argv[1])
