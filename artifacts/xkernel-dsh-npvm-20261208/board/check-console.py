#!/usr/bin/env python3
"""Run an isolated board trial and keep its serial transcript."""

import argparse
import os
from pathlib import Path
import re
import secrets
import selectors
import shlex
import subprocess
import time


STAGE = "/data/local/tmp/xkernel-dsh-20261208"
ADB = ["adb", "-s", "10.42.27.18:5555"]
PROMPT = re.compile(rb"(?m)^[^\r\n]{0,120}# ?$")
POWER_DOWN = re.compile(rb"(?i)reboot: Power down|system shutdown event|system poweroff")
HTTP_PROBE = """
const http = require('node:http');
const [url, expected] = process.argv.slice(1);
const request = http.get(url, response => {
  let body = '';
  response.setEncoding('utf8');
  response.on('data', chunk => { body += chunk; });
  response.on('end', () => {
    const ok = response.statusCode === 200 && (expected ? body === expected : body.length > 0);
    console.log(`HTTP ${response.statusCode} body_bytes=${Buffer.byteLength(body)} valid=${ok}`);
    process.exitCode = ok ? 0 : 1;
  });
});
request.setTimeout(3500, () => request.destroy(new Error('HTTP timeout')));
request.on('error', error => { console.log(error.message); process.exitCode = 1; });
"""
DSH_WEB_PROBE = r"""
const fs = require('node:fs');
const http = require('node:http');
const root = new URL('http://127.0.0.1:3080/');
function get(url, headers = {}) {
  return new Promise((resolve, reject) => {
    const request = http.get(url, { headers }, response => {
      let body = '';
      response.setEncoding('utf8');
      response.on('data', chunk => { body += chunk; });
      response.on('end', () => resolve({ status: response.statusCode, headers: response.headers, body }));
    });
    request.on('error', reject);
    request.setTimeout(3500, () => request.destroy(new Error('timeout')));
  });
}
(async () => {
  const log = fs.readFileSync('/tmp/dsh-board-smoke.log', 'utf8');
  const entry = /dsh web: (http:\/\/127\.0\.0\.1:3080\/\?token=[^\s]+)/.exec(log);
  if (!entry) throw new Error('waiting for DSH startup URL');
  const anonymous = await get(root);
  const exchange = await get(new URL(entry[1]));
  const setCookie = exchange.headers['set-cookie'];
  const cookie = setCookie && setCookie[0].split(';', 1)[0];
  if (!cookie) throw new Error('DSH session cookie was not issued');
  const ui = await get(root, { Cookie: cookie });
  const ok = anonymous.status === 401 && exchange.status === 303 && ui.status === 200 && /<html/i.test(ui.body);
  console.log(`DSH anonymous=${anonymous.status} token_exchange=${exchange.status} authenticated_ui=${ui.status} html_bytes=${Buffer.byteLength(ui.body)}`);
  process.exitCode = ok ? 0 : 1;
})().catch(error => {
  console.log(error.message);
  process.exitCode = 1;
});
"""


def node_probe(source, *args):
    script = " ".join(source.splitlines())
    return shlex.join(["timeout", "15", "/usr/local/bin/node", "-e", script, *args]).encode()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("log", type=Path)
    parser.add_argument("--no-net", action="store_true")
    parser.add_argument("--web", action="store_true", help="start DSH Web within the Guest and probe its loopback HTTP service")
    args = parser.parse_args()
    network = "no-net" if args.no_net else "net"
    cmd = ADB + ["shell", "-T", f"su 0 sh {STAGE}/run-xkernel.sh {network}"]
    token = secrets.token_hex(6).encode()
    marker = re.compile(rb"(?m)^BOARD_SMOKE_" + token + rb"=([0-9]+)\r?$")
    window = bytearray()

    with args.log.open("xb") as log, selectors.DefaultSelector() as selector:
        process = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        selector.register(process.stdout, selectors.EVENT_READ)

        def read_until(pattern, timeout):
            end = time.monotonic() + timeout
            while time.monotonic() < end:
                match = pattern.search(window)
                if match:
                    return match
                if not selector.select(timeout=max(0, min(1, end - time.monotonic()))):
                    continue
                data = os.read(process.stdout.fileno(), 65536)
                if not data:
                    raise RuntimeError(f"serial reached EOF, launcher status {process.poll()}")
                log.write(data)
                log.flush()
                window.extend(data)
                if len(window) > 1024 * 1024:
                    del window[:-1024 * 1024]
            raise TimeoutError(f"timed out waiting for {pattern.pattern!r}")

        def send(line):
            process.stdin.write(line + b"\n")
            process.stdin.flush()

        try:
            read_until(PROMPT, 110)
            print("Guest shell prompt seen", flush=True)
            inspect = rf'''su 0 sh -c '
                for p in $(pidof crosvm); do
                    if tr "\000" " " < /proc/$p/cmdline | grep -Fq {STAGE}/crosvm.sock; then
                        printf "pid=%s\n" "$p"
                        sha256sum /proc/$p/exe
                        tr "\000" "\n" < /proc/$p/cmdline
                        ls -l /proc/$p/fd | grep -E "xhyper|kvm"
                    fi
                done'
            '''
            observed = subprocess.run(ADB + ["shell", inspect], capture_output=True, check=True, timeout=10)
            args.log.with_suffix(".host.txt").write_bytes(observed.stdout)
            if b"anon_inode:xhyper-vm" not in observed.stdout and b"/dev/xhyper" not in observed.stdout:
                raise RuntimeError("did not confirm the experimental VM uses XHyper")
            window.clear()
            tests = [
                b"uname -m; test \"$(uname -m)\" = aarch64 || result=1",
                b"cat /etc/os-release; getconf GNU_LIBC_VERSION || result=1",
                b"if command -v ip >/dev/null; then ip -4 addr; ip -4 route; fi",
                b"timeout 25 /usr/local/bin/node --version || result=1",
                b"timeout 25 /usr/local/bin/dsh --version || result=1",
            ]
            if not args.no_net:
                tests.insert(3, node_probe(HTTP_PROBE, "http://10.0.2.2:18080/xkernel-arm64-smoke", "xkernel-arm64-tcp-ok") + b" || result=1")
            line = b"result=0; " + b"; ".join(tests) + b"; printf '\\nBOARD_SMOKE_" + token + b"=%s\\n' \"$result\""
            send(line)
            outcome = int(read_until(marker, 100).group(1))
            print(f"Guest checks returned {outcome}", flush=True)
            if args.web and outcome == 0:
                window.clear()
                web_marker = re.compile(rb"(?m)^DSH_WEB_" + token + rb"=([0-9]+)\r?$")
                web = (
                    b"DSH_HOME=/tmp/dsh-board-smoke DSH_TELEMETRY_DISABLED=1 "
                    b"/usr/local/bin/dsh --profile web --host 127.0.0.1 --port 3080 --no-open "
                    b"> /tmp/dsh-board-smoke.log 2>&1 & dsh_pid=$!; web_status=1; "
                    b"for n in $(seq 1 15); do if " + node_probe(DSH_WEB_PROBE) + b"; "
                    b"then web_status=0; break; fi; "
                    b"kill -0 $dsh_pid 2>/dev/null || break; sleep 1; done; "
                    b"kill -TERM $dsh_pid 2>/dev/null; wait $dsh_pid 2>/dev/null; "
                    b"grep -v '^dsh web: http' /tmp/dsh-board-smoke.log | tail -n 35; "
                    b"printf '\\nDSH_WEB_" + token + b"=%s\\n' \"$web_status\""
                )
                send(web)
                outcome = int(read_until(web_marker, 105).group(1))
                print(f"DSH Web loopback check returned {outcome}", flush=True)
            window.clear()
            send(b"sync; /bin/busybox poweroff -f")
            read_until(POWER_DOWN, 40)
            status = process.wait(timeout=60)
            log.write(process.stdout.read())
            print(f"Guest shutdown observed; launcher status {status}", flush=True)
            return outcome or status
        finally:
            if process.poll() is None:
                subprocess.run(ADB + ["shell", "su", "0", "/apex/com.android.virt/bin/crosvm", "stop", f"{STAGE}/crosvm.sock"], timeout=15, check=False)
                try:
                    process.wait(timeout=25)
                except subprocess.TimeoutExpired:
                    process.terminate()


if __name__ == "__main__":
    raise SystemExit(main())
