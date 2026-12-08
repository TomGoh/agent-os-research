#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Publish and verify a single-entry edition of the integrated ISO."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile


REMOVED = {
    "/images/boot-fat.tar.gz", "/images/boot.tar.gz", "/images/super.tar.gz",
}
GRUB = "/boot/grub/grub.cfg"
IDENTITY = "/build-info/BUILD-IDENTITY.txt"
MEDIA_MANIFEST = "/build-info/flash-images.tsv"
REPLACED = {GRUB, IDENTITY, MEDIA_MANIFEST}
LBA = re.compile(r"^File data lba:\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*'(.+)'$")


def xorriso(*args):
    result = subprocess.run(["xorriso", *map(str, args)], capture_output=True, encoding="utf-8",
                            env=dict(os.environ, LC_ALL="C"))
    if result.returncode:
        raise RuntimeError(result.stderr.strip())
    return result.stdout + result.stderr


def members(path):
    layout = {}
    listing = xorriso("-indev", path, "-find", "/", "-type", "f", "-exec", "report_lba", "--", "-end")
    for row in listing.splitlines():
        match = LBA.fullmatch(row)
        if match:
            part, start, blocks, size, name = match.groups()
            layout.setdefault(name, []).append(tuple(map(int, (part, start, blocks, size))))
    if not REMOVED.intersection(layout) and "/images-xhyper/super.tar.gz" not in layout:
        raise RuntimeError("Unable to parse ISO extent listing")
    return layout


def digest_member(iso, layout, name):
    extents = sorted(layout[name])
    remaining = extents[0][3]
    digest = hashlib.sha256()
    with iso.open("rb") as fp:
        for index, (part, start, blocks, size) in enumerate(extents):
            if part != index or size != extents[0][3]:
                raise RuntimeError(f"Invalid ISO extent ordering for {name}")
            fp.seek(start * 2048)
            length = min(blocks * 2048, remaining)
            remaining -= length
            while length:
                block = fp.read(min(length, 4 << 20))
                if not block:
                    raise RuntimeError(f"Short ISO extent for {name}")
                digest.update(block)
                length -= len(block)
    if remaining:
        raise RuntimeError(f"Incomplete ISO member {name}")
    return digest.hexdigest()


def digest_file(path):
    with path.open("rb") as fp:
        return hashlib.file_digest(fp, "sha256").hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("records", type=Path)
    parser.add_argument("--max-size", type=int, required=True)
    opt = parser.parse_args()
    source = opt.source.resolve(strict=True)
    destination = opt.destination.absolute()
    checksum = destination.with_name(destination.name + ".sha256")
    partial = destination.with_name(destination.name + ".partial")
    temp_checksum = checksum.with_name(checksum.name + ".partial")
    if any(path.exists() or path.is_symlink() for path in (destination, checksum, partial, temp_checksum)):
        raise FileExistsError(destination)
    checksum_source = source.with_name(source.name + ".sha256").read_text().split()
    if checksum_source != ["7a997d10f48444c5b6dd78b1959044a4821cc6514af38ed5e5b872be3104e514", source.name]:
        raise RuntimeError("Unexpected source ISO identity")

    old = members(source)
    if not REMOVED.issubset(old):
        raise RuntimeError("The dual-entry source media is incomplete")
    evidence = opt.records / "build-evidence"
    expected = {"/" + member: digest for member, digest in
                (line.split("\t") for line in (evidence / "package/iso-members.tsv").read_text().splitlines())}
    with tempfile.TemporaryDirectory(prefix=".agent-os-compact-", dir=destination.parent) as tmp:
        work = Path(tmp)
        metadata = {name: work / Path(name).name for name in REPLACED}
        for name, path in metadata.items():
            xorriso("-osirrox", "on", "-indev", source, "-extract", name, path, "-end")
            if digest_file(path) != expected[name]:
                raise RuntimeError(f"Unexpected input metadata {name}")
        grub = metadata[GRUB].read_text()
        menu = [match.start() for match in re.finditer(r"^menuentry ", grub, flags=re.MULTILINE)]
        if len(menu) != 2 or "kylin100.install_profile=pkvm" not in grub[menu[0]:menu[1]]:
            raise RuntimeError("Unexpected source GRUB menu")
        grub = (grub[:menu[0]] + grub[menu[1]:]).replace("set default=1\n", "set default=0\n", 1)
        if grub.count("kylin100.install_profile=xhyper") != 1 or "kylin100.install_profile=pkvm" in grub:
            raise RuntimeError("Unexpected compact GRUB menu")
        metadata[GRUB].write_text(grub)
        identity = [row for row in metadata[IDENTITY].read_text().splitlines()
                    if not row.startswith(("alternate_install_profile=", "pkvm_scope="))]
        identity.extend(["install_profiles=xhyper", f"source_dual_entry_iso_sha256={checksum_source[0]}"])
        metadata[IDENTITY].write_text("\n".join(identity) + "\n")
        flash_rows = [row for row in metadata[MEDIA_MANIFEST].read_text().splitlines() if row.startswith("xhyper\t")]
        if len(flash_rows) != 3:
            raise RuntimeError("Unexpected XHyper flash manifest")
        metadata[MEDIA_MANIFEST].write_text("\n".join(flash_rows) + "\n")

        arguments = ["-abort_on", "FAILURE", "-indev", source, "-outdev", partial,
                     "-boot_image", "any", "replay", "-overwrite", "on",
                     "-rm", *sorted(REMOVED), "--"]
        for name, path in metadata.items():
            arguments.extend(["-map", path, name])
        (evidence / "compact-xorriso.log").write_text(xorriso(*arguments, "-commit", "-end"))
        size = partial.stat().st_size
        if size + (1 << 20) > opt.max_size:
            raise RuntimeError(f"Compact ISO too large for Ventoy: {size} bytes")
        print(f"Compact ISO: {size} bytes", flush=True)
        new = members(partial)
        if set(new) != set(old) - REMOVED:
            raise RuntimeError("Unexpected change to the ISO file list")
        symlinks = xorriso("-indev", partial, "-find", "/images-xhyper", "-type", "l", "-exec", "lsdl", "--", "-end")
        for name in ("kylinos-desktop.tar.gz", "vm_config.json"):
            if not any(f"/images-xhyper/{name}" in row and f"../images/{name}" in row for row in symlinks.splitlines()):
                raise RuntimeError(f"Missing V10 media link {name}")
        boot = xorriso("-indev", partial, "-report_el_torito", "plain", "-end")
        if not re.search(r"^El Torito boot img :\s+1\s+UEFI\s+y\s+none", boot, re.MULTILINE):
            raise RuntimeError("UEFI El Torito entry is missing")
        (evidence / "compact-el-torito.txt").write_text(boot)

        checks = {name: digest for name, digest in expected.items() if name in new and name not in REPLACED}
        checks.update({name: digest_file(path) for name, path in metadata.items()})
        for name in ("/casper/vmlinuz", "/casper/initrd.lz"):
            checks[name] = digest_member(source, old, name)
        def verify(item):
            name, digest = item
            if digest_member(partial, new, name) != digest:
                raise RuntimeError(f"Compact ISO failed additional readback for {name}")
            return f"{name}\t{digest}\n"
        with ThreadPoolExecutor(max_workers=4) as pool:
            whole = pool.submit(digest_file, partial)
            (evidence / "compact-iso-members.tsv").write_text("".join(pool.map(verify, sorted(checks.items()))))
            final_digest = whole.result()

    temp_checksum.write_text(f"{final_digest}  {destination.name}\n")
    os.link(partial, destination)
    os.link(temp_checksum, checksum)
    partial.unlink()
    temp_checksum.unlink()
    print(f"{final_digest}  {destination.name}", flush=True)


if __name__ == "__main__":
    main()
