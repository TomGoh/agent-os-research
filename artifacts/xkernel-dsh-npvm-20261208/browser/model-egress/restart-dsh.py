#!/usr/bin/env python3
"""Verify the private API path and restart only its existing Guest DSH service."""

import re
import secrets
import shlex
import subprocess
import time


ADB = ["adb", "-s", "10.42.27.18:5555"]
RUNTIME = "/data/local/tmp/xkernel-dsh-20261208/browser-live"
PROXY = "HTTPS_PROXY=http://10.0.2.2:17890 HTTP_PROXY=http://10.0.2.2:17890 NO_PROXY=127.0.0.1,localhost,10.0.2.2,10.0.2.15"
NODE = "/usr/local/bin/node"
ENTRY = "http://127.0.0.1:13080/"


def serial():
    return subprocess.check_output(ADB + ["exec-out", "su", "0", "cat", f"{RUNTIME}/console.log"], timeout=8)


def send(line):
    inject = f"printf '%s\\n' {shlex.quote(line)} > {shlex.quote(RUNTIME + '/console-in')}\n"
    subprocess.run(ADB + ["shell", "-T", "su", "0", "sh"], input=inject.encode(), timeout=8, check=True)


def await_match(offset, expression, timeout):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        data = serial()[offset:].decode(errors="replace").replace("\r", "")
        match = re.search(expression, data, re.MULTILINE)
        if match:
            return match
        time.sleep(1)
    raise TimeoutError("Guest did not report the expected state")


def main():
    marker = secrets.token_hex(5)
    verify = '''fetch("https://api.deepseek.com/models",{signal:AbortSignal.timeout(18000)}).then(r=>{console.log("API_CHECK="+r.status);return r.body?.cancel()}).catch(e=>console.log("API_CHECK="+(e.cause?.code??e.name)))'''
    offset = len(serial())
    send(f"timeout 24 env {PROXY} NODE_USE_ENV_PROXY=1 {NODE} -e {shlex.quote(verify)}; printf '\\nCHECK_DONE_{marker}\\n'")
    check = await_match(offset, r"^API_CHECK=(\w+)$", 28).group(1)
    if check != "401":
        raise RuntimeError(f"The unauthenticated API probe returned {check}")
    print("Guest reached the official DeepSeek API over TLS with no credentials (HTTP 401)", flush=True)

    find_pid = '''const f=require("node:fs"), ids=[];for(const id of f.readdirSync("/proc").filter(x=>/^\\d+$/.test(x))){try{const a=f.readFileSync(`/proc/${id}/cmdline`,"utf8").split("\\0");if(a.includes("--profile")&&a.includes("web")&&a.includes("--public-url")&&a.includes("http://127.0.0.1:13080/"))ids.push(id);}catch{}}console.log(ids.join(",")||"-");'''
    offset = len(serial())
    send(f"p=$({NODE} -e {shlex.quote(find_pid)}); printf '\\nOLD_DSH_{marker}=%s\\n' \"$p\"")
    old_pid = await_match(offset, rf"^OLD_DSH_{marker}=([0-9,]+|-)$", 10).group(1)
    if "," in old_pid:
        raise RuntimeError("Could not uniquely identify the existing DSH process")

    if old_pid != "-":
        offset = len(serial())
        send(f"kill -TERM {old_pid}; for n in $(seq 1 25); do test -d /proc/{old_pid} || break; sleep 1; done; if test -d /proc/{old_pid}; then printf '\\nDSH_STOPPED_{marker}=0\\n'; else printf '\\nDSH_STOPPED_{marker}=1\\n'; fi")
        stopped = await_match(offset, rf"^DSH_STOPPED_{marker}=([01])$", 32).group(1)
        if stopped != "1":
            raise RuntimeError("Existing DSH process did not stop after SIGTERM")
        print(f"Stopped DSH process {old_pid}, leaving the Guest running", flush=True)

    offset = len(serial())
    send(f"cd /root/dsh-workspace && {PROXY} DSH_TELEMETRY_MODE=DISABLED /usr/local/bin/dsh --profile web --host 10.0.2.15 --port 3080 --public-url {ENTRY} --no-open </dev/null &")
    await_match(offset, r"^dsh web: http://127\.0\.0\.1:13080/\?token=", 55)
    print("DSH Web restarted using the private DeepSeek API proxy", flush=True)


if __name__ == "__main__":
    main()
