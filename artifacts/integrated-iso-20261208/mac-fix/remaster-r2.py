#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Replace only the XHyper Android super payload in a verified Agent OS ISO."""

import argparse
import hashlib
import importlib.util
import os
from pathlib import Path
import re
import sys
import tempfile


sys.dont_write_bytecode = True
RECORD = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("compact_iso", RECORD / "compact-iso.py")
iso = importlib.util.module_from_spec(spec)
spec.loader.exec_module(iso)

SUPER = "/images-xhyper/super.tar.gz"
IDENTITY = "/build-info/BUILD-IDENTITY.txt"
FLASH = "/build-info/flash-images.tsv"
SOURCES = {
    "compact": (
        "-Compact", "c3c1a1d8e99730e6e32b287234d4ff17391c5d4c96733e654a27d9efed805923",
        "compact-iso-members.tsv",
    ),
    "dual": (
        "", "7a997d10f48444c5b6dd78b1959044a4821cc6514af38ed5e5b872be3104e514",
        "package/iso-members.tsv",
    ),
}
INPUTS = {
    "xhyper_super_raw_bytes", "xhyper_super_raw_sha256", "xhyper_super_archive_sha256",
    "avf_virtmgr_sha256", "avf_crosvm_sha256", "avf_vmnic_sha256", "xkernel_vm_config_sha256",
}


def key_values(path):
    rows = [line.split("=", 1) for line in path.read_text().splitlines()]
    values = dict(rows)
    if len(rows) != len(values):
        raise ValueError(f"Duplicate keys in {path}")
    return values


def verify_image(path, layout, expected):
    """Hash the ISO and its verified members in one sequential read."""
    whole = hashlib.sha256()
    digests = {name: hashlib.sha256() for name in expected}
    extents = []
    for name in expected:
        locations = sorted(layout[name])
        remaining = locations[0][3]
        previous_end = 0
        for index, (part, lba, blocks, size) in enumerate(locations):
            start = lba * 2048
            if part != index or size != locations[0][3] or start < previous_end:
                raise ValueError(f"Invalid ISO extent ordering for {name}")
            length = min(remaining, blocks * 2048)
            end = start + length
            extents.append((start, end, name))
            previous_end = end
            remaining -= length
        if remaining:
            raise ValueError(f"Incomplete ISO extents for {name}")
    extents.sort()

    offset = 0
    next_extent = 0
    active = []
    with path.open('rb') as stream:
        for data in iter(lambda: stream.read(4 << 20), b''):
            whole.update(data)
            limit = offset + len(data)
            while next_extent < len(extents) and extents[next_extent][0] < limit:
                active.append(extents[next_extent])
                next_extent += 1
            view = memoryview(data)
            for start, end, name in active:
                digests[name].update(view[max(start, offset) - offset: min(end, limit) - offset])
            active = [extent for extent in active if extent[1] > limit]
            offset = limit
    if active or next_extent != len(extents):
        raise ValueError("Incomplete ISO readback")
    for name, digest in expected.items():
        if digests[name].hexdigest() != digest:
            raise ValueError(f"Readback differs for {name}")
    return whole.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("edition", choices=tuple(SOURCES))
    parser.add_argument("inputs", type=Path, help="directory with super.tar.gz and r2-inputs.txt")
    parser.add_argument("destination", type=Path, help="ISO directory already containing the source ISO")
    parser.add_argument("--evidence-dir", type=Path, help="new receipt directory for an independent run")
    args = parser.parse_args()
    dest = args.destination.resolve(strict=True)
    suffix, source_hash, manifest = SOURCES[args.edition]
    stem = f"Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS{suffix}"
    source = dest / f"{stem}-20261208-ARM64.iso"
    target = dest / f"{stem}-R2-20261208-ARM64.iso"
    checksum = target.with_name(target.name + ".sha256")
    evidence = (args.evidence_dir or (RECORD / "mac-fix" / f"iso-{args.edition}")).absolute()
    if target.exists() or target.is_symlink() or checksum.exists() or checksum.is_symlink():
        raise FileExistsError(target)
    evidence.mkdir()

    values = key_values(args.inputs / "r2-inputs.txt")
    archive = (args.inputs / "super.tar.gz").resolve(strict=True)
    if set(values) != INPUTS or values["xhyper_super_raw_bytes"] != "12884901888":
        raise ValueError("Unexpected audited super geometry or receipt keys")
    if any(not re.fullmatch(r"[0-9a-f]{64}", values[key]) for key in INPUTS if key.endswith("sha256")):
        raise ValueError("Invalid SHA-256 receipt")
    expected_archive = values["xhyper_super_archive_sha256"]
    if iso.digest_file(archive) != expected_archive:
        raise ValueError("Transferred super archive differs from the audited payload")
    if iso.digest_file(source) != source_hash:
        raise ValueError(f"Unexpected parent ISO digest for {source.name}")
    expected = {
        "/" + name.lstrip("/"): digest for name, digest in (
            row.split("\t") for row in (RECORD / "build-evidence" / manifest).read_text().splitlines()
        )
    }
    if expected[SUPER] == expected_archive:
        raise ValueError("R2 must contain a distinct super archive")
    old = iso.members(source)

    with tempfile.TemporaryDirectory(prefix=".agent-os-r2-", dir=dest) as directory:
        work = Path(directory)
        partial = work / target.name
        identity = evidence / "BUILD-IDENTITY.txt"
        flash = evidence / "flash-images.tsv"
        for name, path in ((IDENTITY, identity), (FLASH, flash)):
            iso.xorriso("-osirrox", "on", "-indev", source, "-extract", name, path, "-end")
            if iso.digest_file(path) != expected[name]:
                raise ValueError(f"Invalid parent metadata {name}")
        identity_rows = key_values(identity)
        identity_rows.update(values)
        identity_rows["agent_os_revision"] = "r2"
        identity_rows["agent_os_parent_iso_sha256"] = source_hash
        identity.write_text("".join(f"{key}={value}\n" for key, value in identity_rows.items()))
        flash_rows = [row.split("\t") for row in flash.read_text().splitlines()]
        original, = [row for row in flash_rows if row[:3] == ["xhyper", "super.tar.gz", "super.img"]]
        original[3:] = [values["xhyper_super_raw_bytes"], values["xhyper_super_raw_sha256"], expected_archive]
        flash.write_text("".join("\t".join(row) + "\n" for row in flash_rows))

        report = iso.xorriso(
            "-abort_on", "FAILURE", "-indev", source, "-outdev", partial,
            "-boot_image", "any", "replay", "-overwrite", "on", "-map", archive, SUPER,
            "-map", identity, IDENTITY, "-map", flash, FLASH, "-commit", "-end",
        )
        (evidence / "xorriso.log").write_text(report)
        new = iso.members(partial)
        if set(new) != set(old):
            raise ValueError("ISO member set changed")
        symlinks = iso.xorriso("-indev", partial, "-find", "/images-xhyper", "-type", "l",
                              "-exec", "lsdl", "--", "-end")
        for name in ("kylinos-desktop.tar.gz", "vm_config.json"):
            if not any(f"/images-xhyper/{name}" in row and f"../images/{name}" in row
                       for row in symlinks.splitlines()):
                raise ValueError(f"Missing V10 media link {name}")
        (evidence / "v10-links.txt").write_text(symlinks)
        boot = iso.xorriso("-indev", partial, "-report_el_torito", "plain", "-end")
        if not re.search(r"^El Torito boot img :\s+1\s+UEFI\s+y\s+none", boot, re.MULTILINE):
            raise ValueError("UEFI El Torito entry is missing")
        (evidence / "el-torito.txt").write_text(boot)

        expected.update({SUPER: expected_archive, IDENTITY: iso.digest_file(identity), FLASH: iso.digest_file(flash)})
        for name in ("/casper/vmlinuz", "/casper/initrd.lz"):
            if name not in expected:
                expected[name] = iso.digest_member(source, old, name)

        final_hash = verify_image(partial, new, expected)
        (evidence / "iso-members.tsv").write_text(
            "".join(f"{name}\t{digest}\n" for name, digest in sorted(expected.items()))
        )
        temporary_checksum = work / checksum.name
        temporary_checksum.write_text(f"{final_hash}  {target.name}\n")
        os.link(partial, target)
        try:
            os.link(temporary_checksum, checksum)
        except OSError:
            target.unlink()
            raise
        (evidence / "SHA256SUMS").write_text(temporary_checksum.read_text())

    print(f"{target} {target.stat().st_size} bytes\n{final_hash}", flush=True)


if __name__ == "__main__":
    main()
