"""Check the O_PATH to procfs path round trip using a private mount namespace."""

import ctypes as c
import errno
import os
import tempfile
from pathlib import Path


libc = c.CDLL(None, use_errno=True)
libc.syscall.restype = c.c_long


def link_for(fd):
    return os.readlink(f'/proc/self/fd/{fd}')


def print_fd(label, fd, expected, root=None):
    resolved = link_for(fd)
    display = resolved.replace(str(root), '<scratch>') if root else resolved
    print(f'{label}_link={display}', flush=True)
    print(f'{label}_match={int(resolved == str(expected))}', flush=True)


def mount(source, target, kind, flags=0, options=None):
    result = libc.mount(os.fsencode(source), os.fsencode(target), kind, c.c_ulong(flags), options)
    return 'ok' if result == 0 else errno.errorcode.get(c.get_errno(), str(c.get_errno()))


def check_nested(root):
    newroot = root / 'newroot'
    newroot.mkdir()
    status = mount('tmpfs', newroot, b'tmpfs', options=b'mode=0700')
    print(f'fdpath_mount_outer={status}', flush=True)
    if status != 'ok':
        return
    try:
        dev = newroot / 'dev'
        dev.mkdir()
        status = mount('tmpfs', dev, b'tmpfs', options=b'mode=0700')
        print(f'fdpath_mount_inner={status}', flush=True)
        if status != 'ok':
            return
        try:
            fixture = dev / 'null'
            fixture.touch()
            parent = os.open(dev, os.O_PATH | os.O_DIRECTORY)
            fd = os.open('null', os.O_PATH, dir_fd=parent)
            device = os.open('/dev/null', os.O_PATH)
            try:
                print_fd('fdpath_nested_openat', fd, fixture, root)
                status = mount(f'/proc/self/fd/{device}', f'/proc/self/fd/{fd}', None, 4096)
                print(f'fdpath_file_bind={status}', flush=True)
                if status != 'ok':
                    return
                try:
                    print_fd('fdpath_opened_before_bind', fd, fixture, root)
                    reopened = os.open(fixture, os.O_PATH)
                    try:
                        print_fd('fdpath_opened_after_bind', reopened, fixture, root)
                    finally:
                        os.close(reopened)
                finally:
                    libc.umount2(os.fsencode(fixture), 2)
            finally:
                os.close(device)
                os.close(fd)
                os.close(parent)
        finally:
            libc.umount2(os.fsencode(dev), 2)
    finally:
        libc.umount2(os.fsencode(newroot), 2)


def main():
    for source, label in [('/usr/bin/bash', 'fdpath_ext4'), ('/dev/null', 'fdpath_devfs')]:
        fd = os.open(source, os.O_PATH)
        try:
            print_fd(label, fd, source)
        finally:
            os.close(fd)
    old = os.stat('/proc/self/ns/mnt').st_ino
    if libc.unshare(0x20000) != 0 or os.stat('/proc/self/ns/mnt').st_ino == old:
        print('fdpath_private_namespace=0', flush=True)
        return
    print('fdpath_private_namespace=1', flush=True)
    with tempfile.TemporaryDirectory(dir='/root', prefix='dsh-fd-path-') as scratch:
        check_nested(Path(scratch))


if __name__ == '__main__':
    main()
