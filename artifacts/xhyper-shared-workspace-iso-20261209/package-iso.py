#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Pack the audited system_ext update into the single-entry Agent OS ISO."""

import argparse
import hashlib
import importlib.util
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import tomllib


sys.dont_write_bytecode = True
RECORD = Path(__file__).resolve().parent
PREVIOUS = RECORD.parent / "integrated-iso-20261208"
BASE_SHA256 = "aaaf434edb38ef641476bd1a3b2cc6f4da576be9cd5f6d9f29f34222ebbc5b4e"
SUPER_SHA256 = "0412316dfb4a15e1ef7f6a1c080fab52fedbd2c14e35b3b32d1cf41d1866b91c"
SUPER_SIZE = 12884901888
SYSTEM_EXT_OFFSET = 4731174912
SYSTEM_EXT_SIZE = 2782294016
SUPER = "/images-xhyper/super.tar.gz"
IDENTITY = "/build-info/BUILD-IDENTITY.txt"
FLASH = "/build-info/flash-images.tsv"

spec = importlib.util.spec_from_file_location("previous_remaster", PREVIOUS / "mac-fix/remaster-r2.py")
previous = importlib.util.module_from_spec(spec)
spec.loader.exec_module(previous)
iso = previous.iso


def verify_file(path, *, size, digest):
    if path.stat().st_size != size or iso.digest_file(path) != digest:
        raise ValueError(f"Unexpected size or content for {path}")


def build_super(work, host_bin, original, partition, values):
    verify_file(original, size=SUPER_SIZE, digest=SUPER_SHA256)
    verify_file(partition, size=SYSTEM_EXT_SIZE, digest=values["system_ext_sha256"])
    raw = work / "super.img"
    subprocess.run(["cp", "--sparse=always", "--reflink=auto", original, raw], check=True)
    with raw.open("r+b") as out, partition.open("rb") as src:
        out.seek(SYSTEM_EXT_OFFSET)
        shutil.copyfileobj(src, out, 4 << 20)
    end = SYSTEM_EXT_OFFSET + SYSTEM_EXT_SIZE
    subprocess.run(["cmp", "--silent", f"--bytes={SYSTEM_EXT_OFFSET}", original, raw], check=True)
    subprocess.run(["cmp", "--silent", f"--ignore-initial={end}:{end}", original, raw], check=True)
    if raw.stat().st_size != SUPER_SIZE:
        raise ValueError("Super size changed")
    readback = work / "readback"
    readback.mkdir()
    subprocess.run([host_bin / "lpunpack", "-p", "system_ext_a", raw, readback], check=True)
    verify_file(readback / "system_ext_a.img", size=SYSTEM_EXT_SIZE, digest=values["system_ext_sha256"])
    print("Super geometry and all bytes outside system_ext_a verified.", flush=True)

    archive = work / "super.tar.gz"
    with archive.open("xb") as output:
        with subprocess.Popen(
            ["tar", "--format=gnu", "--owner=0", "--group=0", "--numeric-owner",
             "-C", work, "-cf", "-", "--", raw.name],
            stdout=subprocess.PIPE,
        ) as tar:
            subprocess.run(["pigz", "-p", "8", "-1"], stdin=tar.stdout, stdout=output, check=True)
            tar.stdout.close()
            if tar.wait():
                raise RuntimeError("Super tar creation failed")
    raw_digest = iso.digest_file(raw)
    with tarfile.open(archive, "r|gz") as media:
        member = media.next()
        if member is None or member.name != raw.name or not member.isfile() or member.size != SUPER_SIZE:
            raise ValueError("Unexpected super archive layout")
        with media.extractfile(member) as contents:
            if hashlib.file_digest(contents, "sha256").hexdigest() != raw_digest:
                raise ValueError("Raw super differs from the gzip archive readback")
        if media.next() is not None:
            raise ValueError("Unexpected extra member in super.tar.gz")
    return archive, raw_digest


def v10_links(path):
    listing = iso.xorriso("-indev", path, "-find", "/images-xhyper", "-type", "l", "-exec", "lsdl", "--", "-end")
    return dict(re.findall(r"'(/[^']+)' -> '([^']+)'", listing))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_iso", type=Path)
    parser.add_argument("work", type=Path, help="build directory with original and edited images")
    parser.add_argument("host_bin", type=Path)
    parser.add_argument("kernel_image", type=Path)
    parser.add_argument("kernel_bundle", type=Path, help="bundle.toml for the released guest kernel")
    parser.add_argument("agent_os_commit")
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    source = args.source_iso.resolve(strict=True)
    root = args.work.resolve(strict=True)
    destination = args.destination.absolute()
    checksum = destination.with_name(destination.name + ".sha256")
    if any(path.exists() or path.is_symlink() for path in (destination, checksum)):
        raise FileExistsError(destination)
    if iso.digest_file(source) != BASE_SHA256:
        raise ValueError("Unexpected source ISO")
    old_layout = iso.members(source)
    if iso.REMOVED.intersection(old_layout):
        raise ValueError("Source contains pKVM installation payloads")
    known = {
        name: digest
        for name, digest in (row.split("\t") for row in (
            PREVIOUS / "mac-fix/iso-compact/iso-members.tsv").read_text().splitlines())
    }
    for file in ("BUILD-IDENTITY.txt", "flash-images.tsv"):
        if iso.digest_file(root / "original" / file) != known["/build-info/" + file]:
            raise ValueError(f"Extracted source metadata differs: {file}")
    extract = root / "original/grub.cfg"
    grub = extract.read_text()
    if iso.digest_file(extract) != known["/boot/grub/grub.cfg"]:
        raise ValueError("Extracted GRUB content differs")
    if len(re.findall(r"^menuentry\s", grub, re.MULTILINE)) != 1 or not re.search(
        r"\bkylin100\.install_profile=xhyper\b", grub
    ) or "kylin100.install_profile=pkvm" in grub:
        raise ValueError("Expected one XHyper installation entry")
    old_links = v10_links(source)
    for member in ("kylinos-desktop.tar.gz", "vm_config.json"):
        if old_links.get("/images-xhyper/" + member) != "../images/" + member:
            raise ValueError(f"Missing original V10 link: {member}")

    values = previous.key_values(root / "edited/system-ext-inputs.txt")
    pinned_fields = (
        "system_ext_sha256", "guest_rootfs_sha256", "guest_start_sha256",
        "xkernel_vm_config_sha256", "xkernel_vm_service_sha256", "xkernel_kernel_sha256",
        "xkernel_vm_init_sha256",
    )
    values = {key: values[key] for key in pinned_fields}
    if not all(re.fullmatch(r"[0-9a-f]{64}", value) for value in values.values()):
        raise ValueError("Invalid SHA-256 in system_ext readback")
    bundle = tomllib.loads(args.kernel_bundle.read_text())
    kernel = bundle["build-info"]
    if bundle["unittest"] or kernel["git-dirty"] != "false" or kernel["arch"] != "aarch64":
        raise ValueError("Expected a clean ARM64 release kernel")
    verify_file(args.kernel_image, size=bundle["kernel-image"]["size"], digest=values["xkernel_kernel_sha256"])

    packed = root / "packed"
    packed.mkdir()
    archive, raw_digest = build_super(
        packed, args.host_bin, root / "original/super.img", root / "edited/system_ext_a.img", values
    )
    archive_digest = iso.digest_file(archive)
    identity = previous.key_values(root / "original/BUILD-IDENTITY.txt")
    if identity["install_profiles"] != "xhyper" or identity["xhyper_super_raw_bytes"] != str(SUPER_SIZE):
        raise ValueError("Unexpected source product identity")
    identity.update(values)
    identity.update({
        "xhyper_super_raw_sha256": raw_digest,
        "xhyper_super_archive_sha256": archive_digest,
        "agent_os_revision": "shared-storage-20261209",
        "agent_os_parent_iso_sha256": BASE_SHA256,
        "agent_os_source_commit": args.agent_os_commit,
        "xkernel_source_branch": "agentos",
        "xkernel_source_commit": kernel["git-commit"],
        "xkernel_build_config_sha256": kernel["config-sha256"],
        "share_android_storage": "true",
    })
    identity_path = packed / "BUILD-IDENTITY.txt"
    identity_path.write_text("".join(f"{key}={value}\n" for key, value in identity.items()))

    rows = [line.split("\t") for line in (root / "original/flash-images.tsv").read_text().splitlines()]
    super_row, = [row for row in rows if row[:3] == ["xhyper", "super.tar.gz", "super.img"]]
    if len(rows) != 3 or any(row[0] != "xhyper" for row in rows):
        raise ValueError("Unexpected installation payload manifest")
    super_row[3:] = [str(SUPER_SIZE), raw_digest, archive_digest]
    flash = packed / "flash-images.tsv"
    flash.write_text("".join("\t".join(row) + "\n" for row in rows))

    expected = dict(known)
    for member in old_layout:
        if member not in expected and member != "/boot.catalog":
            expected[member] = iso.digest_member(source, old_layout, member)
    expected.update({SUPER: archive_digest, IDENTITY: iso.digest_file(identity_path), FLASH: iso.digest_file(flash)})
    with tempfile.TemporaryDirectory(prefix=".agentos-storage-publish-", dir=destination.parent) as tmp:
        partial = Path(tmp) / destination.name
        xorriso = iso.xorriso(
            "-abort_on", "FAILURE", "-indev", source, "-outdev", partial,
            "-boot_image", "any", "replay", "-overwrite", "on", "-map", archive, SUPER,
            "-map", identity_path, IDENTITY, "-map", flash, FLASH, "-commit", "-end",
        )
        (packed / "xorriso.log").write_text(xorriso)
        new_layout = iso.members(partial)
        if set(new_layout) != set(old_layout) or v10_links(partial) != old_links:
            raise ValueError("ISO members or V10 links changed")
        boot = iso.xorriso("-indev", partial, "-report_el_torito", "plain", "-end")
        if not re.search(r"^El Torito boot img :\s+1\s+UEFI\s+y\s+none", boot, re.MULTILINE):
            raise ValueError("UEFI El Torito entry is missing")
        if not re.search(r"^El Torito img path :\s+1\s+/boot/grub/efi.img$", boot, re.MULTILINE):
            raise ValueError("Unexpected UEFI boot image")
        (packed / "el-torito.txt").write_text(boot)
        (packed / "v10-links.txt").write_text("".join(f"{name}\t{target}\n" for name, target in sorted(old_links.items())))
        final_hash = previous.verify_image(partial, new_layout, expected)
        (packed / "iso-members.tsv").write_text(
            "".join(f"{name}\t{digest}\n" for name, digest in sorted(expected.items()))
        )
        checksum_tmp = Path(tmp) / checksum.name
        checksum_tmp.write_text(f"{final_hash}  {destination.name}\n")
        os.link(partial, destination)
        try:
            os.link(checksum_tmp, checksum)
        except OSError:
            destination.unlink()
            raise
        (packed / "SHA256SUMS").write_text(checksum_tmp.read_text())
    print(f"{destination} {destination.stat().st_size} bytes\n{final_hash}", flush=True)


if __name__ == "__main__":
    main()
