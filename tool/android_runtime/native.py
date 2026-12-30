import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile

from .download import BASE, DOWNLOADS, GLIBC, NATIVE, SOURCE


def build_native(jni, licenses):
    sdk = Path(os.environ["ANDROID_HOME"])
    ndk = Path(os.environ.get("ANDROID_NDK_HOME", sdk / "ndk" / NATIVE["androidNdkVersion"]))
    cmake = sdk / "cmake" / NATIVE["cmakeVersion"] / "bin"
    host = {"win32": "windows", "darwin": "darwin", "linux": "linux"}[sys.platform]
    ext = ".exe" if host == "windows" else ""
    tools = ndk / "toolchains/llvm/prebuilt" / (host + "-x86_64") / "bin"
    properties = dict(line.strip().split(" = ", 1) for line in
                      (ndk / "source.properties").read_text().splitlines() if " = " in line)
    if properties.get("Pkg.Revision") != NATIVE["androidNdkVersion"]:
        raise ValueError("Use the Android NDK version pinned by native-build-lock.json")
    compiler = tools / ("clang" + ext)
    target = f"aarch64-linux-android{NATIVE['androidApi']}"
    flags = [compiler, f"--target={target}", "-O2", "-Wall", "-Wextra", "-Werror",
             "-Wl,-z,max-page-size=16384", "-Wl,-z,common-page-size=16384"]
    subprocess.run([*flags, "-fPIE", "-pie", SOURCE / "glibc-launcher.c", "-o",
                    jni / "librelink_node.so"], check=True)
    libs = BASE / "glibc"
    libs.mkdir(parents=True, exist_ok=True)
    subprocess.run([*flags, "-fPIC", "-shared", "-nostdlib", "-Wl,-soname,librelink_glibc_exec.so",
                    SOURCE / "glibc-exec.c", "-o", libs / "librelink_glibc_exec.so"], check=True)
    prepare_glibc(jni, libs, licenses / "glibc")
    lock = NATIVE
    spec = lock["libarchive"]
    archive = DOWNLOADS / Path(spec["url"]).name
    base = BASE
    key = hashlib.sha256(Path(__file__).read_bytes() + json.dumps(lock).encode()).hexdigest()
    cache = base / "libarchive" / key[:12]
    source = cache / ("libarchive-" + spec["version"])
    build = cache / "build"
    if not (build / "build.ninja").is_file():
        with tarfile.open(archive) as tar:
            for item in tar:
                if not (item.isfile() or item.isdir()) or not (cache / item.name).resolve().is_relative_to(source):
                    raise ValueError(f"Unexpected libarchive source entry: {item.name}")
                tar.extract(item, cache)
        disabled = ("OPENSSL MD LIBB2 LZ4 LZMA ZSTD BZip2 LIBXML2 BSDXML EXPAT PCREPOSIX "
                    "PCRE2POSIX LIBGCC TAR CPIO CAT UNZIP XATTR ACL ICONV TEST INSTALL")
        subprocess.run([
            cmake / ("cmake" + ext), "-S", source, "-B", build, "-G", "Ninja",
            f"-DCMAKE_MAKE_PROGRAM={cmake / ('ninja' + ext)}",
            f"-DCMAKE_TOOLCHAIN_FILE={ndk / 'build/cmake/android.toolchain.cmake'}",
            "-DANDROID_ABI=arm64-v8a", f"-DANDROID_PLATFORM=android-{lock['androidApi']}",
            "-DCMAKE_BUILD_TYPE=MinSizeRel", "-DBUILD_SHARED_LIBS=OFF",
            "-DCMAKE_POSITION_INDEPENDENT_CODE=ON", "-DENABLE_ZLIB=ON",
            *[f"-DENABLE_{feature}=OFF" for feature in disabled.split()]
        ], check=True)
    subprocess.run([cmake / ("cmake" + ext), "--build", build, "--target", "archive_static", "-j", "4"], check=True)

    output = jni / "librelink_archive.so"
    output.parent.mkdir(parents=True, exist_ok=True)
    compiler = tools / ("clang++" + ext)
    subprocess.run([
        compiler, f"--target=aarch64-linux-android{lock['androidApi']}", "-std=c++17",
        "-Oz", "-Wall", "-Wextra", "-Werror", "-fPIC", "-fvisibility=hidden", "-static-libstdc++",
        "-shared", "-Wl,-z,max-page-size=16384,-z,defs,--gc-sections,--exclude-libs,ALL,-s",
        "-Wl,-soname,librelink_archive.so", "-I", source / "libarchive",
        SOURCE / "runtime-archive.cpp", build / "libarchive/libarchive.a", "-lz", "-o", output,
    ], check=True)
    notices = licenses / "libarchive"
    notices.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source / "COPYING", notices / "COPYING.txt")
    # The upstream distribution notice also requires the individual source notices.
    blocks = {}
    for path in sorted((source / "libarchive").glob("*.[ch]")):
        text = path.read_text(encoding="utf-8", errors="replace")
        for block in re.findall(r"/\*.*?\*/", text, flags=re.S):
            if "copyright" in block.lower() and "redistribution" in block.lower():
                blocks.setdefault(block, []).append(path.name)
    (notices / "NOTICE.txt").write_text(
        "\n\n".join(", ".join(names) + "\n" + text for text, names in blocks.items()), encoding="utf-8")
    print(f"Built {output.name} with libarchive {spec['version']} ({output.stat().st_size} bytes)")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def prepare_glibc(jni, libs, licenses):
    from .archives import deb_members
    lock = GLIBC
    deb = DOWNLOADS / lock["glibc"]["file"]
    data_tar = deb_members(deb)["data.tar.xz"]
    original = lock["prefix"]["original"].encode("ascii")
    replacement = lock["prefix"]["replacement"].encode("ascii")
    if len(replacement) > len(original):
        raise ValueError("Runtime prefix does not fit the locked ELF layout")
    replacement += b"/" * (len(original) - len(replacement))
    with tarfile.open(fileobj=io.BytesIO(data_tar), mode="r:xz") as archive:
        prefix = "./data/data/com.termux/files/usr/glibc/"
        for spec in lock["elfFiles"]:
            member = archive.getmember(prefix + "lib/" + spec["file"])
            if not member.isfile():
                raise ValueError(f"Expected a regular ELF file: {spec['file']}")
            value = archive.extractfile(member).read()
            if digest(value) != spec["sourceSha256"] or value.count(original) != spec["prefixReplacements"]:
                raise ValueError(f"Unexpected ELF source or prefix layout: {spec['file']}")
            modified = value.replace(original, replacement)
            if len(modified) != len(value) or digest(modified) != spec["sha256"]:
                raise ValueError(f"Portable ELF does not match the locked hash: {spec['file']}")
            if spec["file"] == "ld-linux-aarch64.so.1":
                (jni / "librelink_glibc_portable.so").write_bytes(modified)
            else:
                (libs / spec["file"]).write_bytes(modified)
        licenses.mkdir(parents=True, exist_ok=True)
        for spec in lock["licenses"]:
            source = SOURCE / spec["target"]
            reference = archive.getmember(prefix + "share/doc/glibc/" + spec["target"])
            if not reference.issym() or Path(reference.linkname).name != spec["file"]:
                raise ValueError("Unexpected glibc license reference")
            value = source.read_bytes().replace(b"\r\n", b"\n")
            if digest(value) != spec["sha256"]:
                raise ValueError(f"Unexpected license digest: {source}")
            (licenses / source.name).write_bytes(value)
        (licenses / "provenance.json").write_text(json.dumps(lock, indent=2) + "\n", encoding="utf-8")
