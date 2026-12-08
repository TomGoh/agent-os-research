#!/usr/bin/env python3
"""Materialize selected files of the verified partial Git checkout via the proxy."""

from concurrent.futures import ThreadPoolExecutor
from hashlib import sha1
import os
from pathlib import Path
import subprocess
import sys
from urllib.parse import quote


REF = "da0d9842537f4ce472691d53ad9467eaa5a0b0a8"
REPOSITORY = "TomGoh/deepseek-harness"
FILES = [
    "AGENTS.md", "LICENSE", "README.md", "README.zh.md", "package.json",
    "pnpm-workspace.yaml", "apps/cli/README.md", "apps/cli/README.zh.md",
    "apps/cli/package.json", "apps/cli/src/bin.ts",
]


def main():
    directory = Path(sys.argv[1]).resolve()
    git = ["git", "-C", str(directory)]
    assert subprocess.check_output(git + ["rev-parse", "HEAD"], text=True).strip() == REF
    records = subprocess.check_output(git + ["ls-tree", "-z", "HEAD", "--", *FILES]).split(b"\0")
    blobs = {}
    for record in filter(None, records):
        attrs, name = record.split(b"\t", 1)
        _, object_type, object_id = attrs.decode().split()
        assert object_type == "blob"
        blobs[name.decode()] = object_id
    assert blobs.keys() == set(FILES), "requested files do not match the commit tree"

    def download(name):
        url = f"https://raw.githubusercontent.com/{REPOSITORY}/{REF}/{quote(name)}"
        data = subprocess.check_output([
            "curl", "--noproxy", "", "--proxy", "http://127.0.0.1:7890", "--compressed",
            "--connect-timeout", "8", "--max-time", "65", "--retry", "1", "-fsSL", url,
        ], timeout=140)
        blob = sha1(f"blob {len(data)}\0".encode() + data).hexdigest()
        assert blob == blobs[name], f"blob mismatch: {name}"
        stored = subprocess.check_output(git + ["hash-object", "-w", "--stdin"], input=data)
        assert stored.decode().strip() == blob
        return name, blob, len(data)

    with ThreadPoolExecutor(max_workers=6) as workers:
        for name, blob, length in workers.map(download, FILES):
            print(f"{blob} {length:>7} {name}", flush=True)

    subprocess.run(git + ["config", "core.sparseCheckout", "true"], check=True)
    subprocess.run(git + ["config", "core.sparseCheckoutCone", "false"], check=True)
    info = directory / ".git/info"
    info.mkdir(exist_ok=True)
    (info / "sparse-checkout").write_text("".join(f"/{name}\n" for name in FILES))
    subprocess.run(git + ["reset", "--hard", REF], env={**os.environ, "GIT_NO_LAZY_FETCH": "1"}, check=True, timeout=20)
    assert not subprocess.check_output(git + ["status", "--porcelain"])
    print("Verified partial checkout and clean working tree", flush=True)


if __name__ == "__main__":
    main()
