"""Check the ARM64 APK against the local runtime produced by pack_android_dsh.py."""

import argparse
import hashlib
from pathlib import Path
import tarfile
from zipfile import ZipFile

from android_runtime.download import BASE, sha256


def verify(apk):
    package = BASE / "package"
    assets = package / "assets/dsh"
    with ZipFile(apk) as packed:
        cloud = packed.read('assets/cloud/revision').decode('ascii')
        with packed.open('assets/cloud/host.tgz') as stream:
            if hashlib.file_digest(stream, 'sha256').hexdigest() != cloud or cloud != sha256(package / 'assets/cloud/host.tgz'):
                raise ValueError('Cloud bundle revision mismatch')
        for name in ("archive", "node", "glibc_portable", "rg"):
            file = f"librelink_{name}.so"
            data = packed.read("lib/arm64-v8a/" + file)
            if data != (package / "jni/arm64-v8a" / file).read_bytes():
                raise ValueError(f"APK changed native binary: {file}")
            if data[:6] != b"\x7fELF\x02\x01" or data[18:20] != b"\xb7\x00":
                raise ValueError(f"Expected ARM64 ELF: {name}")
        metadata = packed.read("assets/dsh/archives.properties").decode("ascii")
        properties = dict(line.split("=", 1) for line in metadata.splitlines())
        signatures = []
        for name in ("git", "host", "node", "rootfs"):
            with packed.open(f"assets/dsh/{name}.archive") as stream:
                digest = hashlib.file_digest(stream, "sha256").hexdigest()
            if digest != properties[name + ".sha256"] or digest != sha256(assets / (name + ".archive")):
                raise ValueError(f"Archive checksum mismatch: {name}")
            signatures.append(digest)
        revision = hashlib.sha256("".join(signatures).encode()).hexdigest()[:20]
        if packed.read("assets/dsh/revision").decode("ascii") != revision:
            raise ValueError("Unexpected runtime revision")
        for file in (assets / "licenses").rglob("*"):
            if file.is_file() and packed.read("assets/dsh/" + file.relative_to(assets).as_posix()) != file.read_bytes():
                raise ValueError(f"Notice mismatch: {file.name}")

    for name, files in {
        "node": ("usr/bin/node", "usr/LICENSE"),
        "git": ("usr/bin/git", "etc/ssl/certs/ca-certificates.crt"),
        "rootfs": ("usr/glibc/lib/librelink_glibc_exec.so", "usr/glibc/lib/libc.so.6"),
        "host": ("android-node-bootstrap.cjs", "android-local-host.mjs", "android-credentials.mjs", "local-host.mjs", "local-history.mjs"),
    }.items():
        with tarfile.open(assets / (name + ".archive")) as archive:
            for file in files:
                if not archive.getmember(file).isfile():
                    raise ValueError(f"Expected a regular file: {file}")
    print(f"Verified ARM64 APK runtime {revision}: native binaries, archives, entry points and notices.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    verify(parser.parse_args().apk)
