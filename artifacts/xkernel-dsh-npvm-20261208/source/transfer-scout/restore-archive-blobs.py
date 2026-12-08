#!/usr/bin/env python3
"""Recreate exact Git blobs from the pinned GitHub codeload archive."""

import argparse
import hashlib
from pathlib import Path
import subprocess
import tarfile
import zlib


REVISION = "da0d9842537f4ce472691d53ad9467eaa5a0b0a8"
CRLF_FILES = {
    "apps/desktop/cli/dsh.cmd",
    "apps/desktop/scripts/node-bin/node.cmd",
    "apps/desktop/scripts/windows-sign.cmd",
}


def read_tree(repo):
    raw = subprocess.check_output(["git", "-C", repo, "ls-tree", "-r", "-z", REVISION])
    records = {}
    for entry in filter(None, raw.split(b"\0")):
        attributes, name = entry.split(b"\t", 1)
        mode, kind, digest = attributes.decode().split()
        if kind != "blob":
            raise ValueError(f"unsupported Git tree entry {entry!r}")
        records[name.decode()] = (mode, digest)
    return records


def blob_contents(data):
    return f"blob {len(data)}\0".encode() + data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repository")
    parser.add_argument("archive")
    parser.add_argument("blob_list", type=Path)
    args = parser.parse_args()
    repo = args.repository
    paths = read_tree(repo)
    git_dir = Path(subprocess.check_output(
        ["git", "-C", repo, "rev-parse", "--absolute-git-dir"], text=True,
    ).strip())
    restored_paths = set()
    restored_blobs = set()
    converted = set()
    with tarfile.open(args.archive, "r:gz") as archive:
        for member in archive:
            root, separator, name = member.name.partition("/")
            if root != f"deepseek-harness-{REVISION}":
                raise ValueError(f"unexpected archive root {root}")
            if not separator or member.isdir():
                continue
            if name in restored_paths or name not in paths:
                raise ValueError(f"unexpected or duplicate archive path {name}")
            mode, digest = paths[name]
            if member.issym() and mode == "120000":
                data = member.linkname.encode()
            elif member.isfile() and mode in ("100644", "100755"):
                if bool(member.mode & 0o111) != (mode == "100755"):
                    raise ValueError(f"executable bit mismatch {name}")
                with archive.extractfile(member) as stream:
                    data = stream.read()
            else:
                raise ValueError(f"archive member type mismatch {name}")
            contents = blob_contents(data)
            if hashlib.sha1(contents).hexdigest() != digest and name in CRLF_FILES:
                contents = blob_contents(data.replace(b"\r\n", b"\n"))
                converted.add(name)
            if hashlib.sha1(contents).hexdigest() != digest:
                raise ValueError(f"archive blob mismatch {name}")
            if digest not in restored_blobs:
                blob = git_dir / "objects" / digest[:2] / digest[2:]
                blob.parent.mkdir(exist_ok=True)
                with blob.open("xb") as output:
                    output.write(zlib.compress(contents, level=3))
            restored_paths.add(name)
            restored_blobs.add(digest)
    missing = paths.keys() - restored_paths
    if missing:
        raise ValueError(f"{len(missing)} missing paths: {sorted(missing)[:5]}")
    if converted != CRLF_FILES:
        raise ValueError(f"unexpected conversion set {converted}")
    args.blob_list.write_text("".join(f"{blob}\n" for blob in sorted(restored_blobs)))
    print(f"Verified {len(restored_paths)} Git tree paths and {len(restored_blobs)} unique Git blobs")
    for name in sorted(converted):
        print(f"Verified CRLF conversion: {name}")


if __name__ == "__main__":
    main()
