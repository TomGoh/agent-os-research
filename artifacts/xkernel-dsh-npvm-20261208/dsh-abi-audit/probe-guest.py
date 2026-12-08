"""Bounded, uncredentialed compatibility checks on the ARM64 x-kernel Guest."""

import ctypes as c
import errno
import importlib.util
import os
import platform
import select
import shutil
import socket
import subprocess
import tempfile
import tty
from pathlib import Path


libc = c.CDLL(None, use_errno=True)
libc.syscall.restype = c.c_long
NULL = c.c_void_p()


def syscall(name, number, *arguments, close_fd=False):
    c.set_errno(0)
    value = libc.syscall(c.c_long(number), *arguments)
    print(f'{name}=' + (errno.errorcode.get(c.get_errno(), str(c.get_errno())) if value == -1 else str(value)), flush=True)
    if close_fd and value >= 0:
        os.close(value)
    return value


def process(label, arguments, *, cwd=None, session=False):
    try:
        run = subprocess.run(arguments, cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, text=True, timeout=5, start_new_session=session)
        print(f'{label}=exit:{run.returncode}', flush=True)
        return run
    except (OSError, subprocess.TimeoutExpired) as error:
        print(f'{label}={type(error).__name__}', flush=True)
        return None


def namespace(name, flag):
    # Isolate changes to one short-lived probe process. Do not mount anything.
    pid = os.fork()
    if pid == 0:
        syscall(f'unshare_{name}', 97, c.c_int(flag))
        os._exit(0)
    os.waitpid(pid, 0)


def inotify_check(directory):
    fd = syscall('inotify_init1', 26, os.O_NONBLOCK | os.O_CLOEXEC)
    if fd < 0:
        return
    try:
        if syscall('inotify_add_watch', 27, fd, os.fsencode(directory), 0x100 | 0x8) < 0:
            return
        path = Path(directory) / 'watched.txt'
        path.write_text('dsh-inotify\n')
        ready, _, _ = select.select([fd], [], [], 2)
        observed = bool(ready and b'watched.txt\0' in os.read(fd, 4096))
        print(f'inotify_write_event={int(observed)}', flush=True)
    finally:
        os.close(fd)


def pty_check():
    master, slave = os.openpty()
    try:
        tty.setraw(slave)
        os.write(master, b'dsh-pty')
        ready, _, _ = select.select([slave], [], [], 2)
        print(f'pty_roundtrip={int(bool(ready and os.read(slave, 32) == b"dsh-pty"))}', flush=True)
    finally:
        os.close(master)
        os.close(slave)


def main():
    print(f'guest={platform.system()}:{platform.release()}:{platform.machine()}', flush=True)
    for name in ('bwrap', 'systemd-run', 'systemctl', 'dbus-daemon', 'bash', 'git', 'rg', 'strace',
                 'curl', 'xdg-open', 'notify-send', 'chromium', 'sshd'):
        print(f'program_{name}={shutil.which(name) or "absent"}', flush=True)
    for path in ('/dev/ptmx', '/dev/pts', '/dev/shm', '/proc/self/fd', '/proc/self/status', '/proc/self/mountinfo',
                 '/proc/self/uid_map', '/proc/self/gid_map', '/proc/self/ns/user', '/proc/self/ns/mnt',
                 '/proc/net/tcp', '/proc/sys/kernel/unprivileged_userns_clone', '/sys/fs/cgroup/cgroup.controllers',
                 '/run/dbus/system_bus_socket', '/run/systemd/system'):
        print(f'path_{path}={int(os.path.lexists(path))}', flush=True)
    print(f'python_ctypes={int(importlib.util.find_spec("ctypes") is not None)}', flush=True)
    print(f'pid1={Path("/proc/1/comm").read_text().strip()}', flush=True)

    if platform.machine() != 'aarch64':
        raise SystemExit('This probe uses Linux AArch64 syscall numbers')

    syscall('landlock_create_ruleset_version', 444, NULL, 0, 1)
    syscall('landlock_add_rule_invalid_fd', 445, -1, 1, NULL, 0)
    syscall('landlock_restrict_self_invalid_fd', 446, -1, 0)
    action = c.c_uint32(0x7FFF0000)  # SECCOMP_RET_ALLOW, query only.
    syscall('seccomp_get_action_avail', 277, 2, 0, c.byref(action))
    syscall('prctl_get_no_new_privs', 167, 39, 0, 0, 0, 0)
    syscall('clone3_null_args', 435, NULL, 88)
    syscall('pidfd_open_self', 434, os.getpid(), 0, close_fd=True)
    syscall('memfd_create', 279, b'dsh-abi-audit', 1, close_fd=True)
    syscall('membarrier_query', 283, 0, 0, 0)
    syscall('rseq_null_args', 293, NULL, 0, 0, 0)
    syscall('io_uring_setup', 425, 2, c.byref(c.create_string_buffer(120)), close_fd=True)
    syscall('keyctl_get_session_keyring', 219, 0, -3, 0)

    helper = Path('/opt/deepseek-harness/node_modules/@deepseek-ai/node-addon-system-linux-arm64/bin/landlock-run')
    print(f'landlock_runner_installed={int(helper.is_file())}', flush=True)
    if helper.is_file():
        probe = process('landlock_runner_probe', [str(helper), '--probe'])
        if probe and probe.stderr.strip():
            print('landlock_runner_message=' + probe.stderr.strip().splitlines()[-1][:180], flush=True)

    for name, flag in [('mount', 0x20000), ('user', 0x10000000), ('pid', 0x20000000), ('net', 0x40000000)]:
        namespace(name, flag)

    with tempfile.TemporaryDirectory(prefix='dsh-abi-audit-') as directory:
        inotify_check(directory)
        trace = Path(directory) / 'true.trace'
        if shutil.which('strace'):
            run = process('strace_own_child', ['strace', '-qq', '-e', 'trace=execve', '-o', str(trace), '/bin/true'])
            if run and run.returncode:
                print('strace_message=' + run.stderr.strip().splitlines()[0][:180], flush=True)
            elif trace.is_file():
                print(f'strace_exec_event={int("execve(" in trace.read_text())}', flush=True)
        process('bash_detached_child', ['/bin/bash', '-c', 'printf dsh-child-ok'], cwd=directory, session=True)

    for label, test in [('pty', pty_check), ('unix_socketpair', lambda: socket.socketpair())]:
        try:
            result = test()
            if result:
                left, right = result
                with left, right:
                    right.settimeout(2)
                    left.sendall(b'dsh-unix')
                    print(f'{label}_roundtrip={int(right.recv(32) == b"dsh-unix")}', flush=True)
        except OSError as error:
            print(f'{label}={errno.errorcode.get(error.errno, type(error).__name__)}', flush=True)


if __name__ == '__main__':
    main()
