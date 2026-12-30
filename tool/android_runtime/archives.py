import copy
import gzip
import io
import json
import posixpath
import subprocess
import tarfile
from contextlib import contextmanager
from pathlib import PurePosixPath

from .download import BASE, DOWNLOADS, GIT, GLIBC, RUNTIME, SOURCE, sha256


def safe_name(name):
    name = name.removeprefix("./").rstrip("/")
    if name in ("", "."):
        return ""
    if name.startswith("/") or "\\" in name or ".." in PurePosixPath(name).parts:
        raise ValueError(f"Unsafe archive member: {name}")
    return name


@contextmanager
def archive(path, *, compresslevel=6):
    with path.open("wb") as raw, gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0, compresslevel=compresslevel) as zipped:
        with tarfile.open(fileobj=zipped, mode="w", format=tarfile.PAX_FORMAT) as output:
            yield output


def normalized(member, name):
    member = copy.copy(member)
    member.name = name
    member.uid = member.gid = member.mtime = 0
    member.uname = member.gname = ""
    member.pax_headers = {}
    return member


def transfer_root(source, output):
    for member in source:
        name = safe_name(member.name)
        if not name:
            continue
        item = normalized(member, name)
        item.uid, item.gid, item.mtime = member.uid, member.gid, member.mtime
        if member.islnk():
            # Android app-private storage does not support these rootfs hard links.
            target = source.getmember(member.linkname)
            while target.islnk():
                target = source.getmember(target.linkname)
            item.type, item.size, item.linkname = tarfile.REGTYPE, target.size, ""
            with source.extractfile(target) as data:
                output.addfile(item, data)
        elif member.isfile():
            with source.extractfile(member) as data:
                output.addfile(item, data)
        elif member.issym() or member.isdir():
            output.addfile(item)
        else:
            raise ValueError(f"Unsupported runtime entry: {member.name}")


def add_bytes(output, name, value, mode=0o644):
    item = tarfile.TarInfo(safe_name(name))
    item.size, item.mode = len(value), mode
    output.addfile(item, io.BytesIO(value))


def deb_members(path):
    value = path.read_bytes()
    if value[:8] != b"!<arch>\n":
        raise ValueError(f"Invalid Debian archive: {path.name}")
    cursor, members = 8, {}
    while cursor < len(value):
        header = value[cursor:cursor + 60]
        if len(header) != 60 or header[58:60] != b"`\n":
            raise ValueError(f"Invalid Debian member: {path.name}")
        length = int(header[48:58].decode("ascii").strip())
        name = header[:16].decode("ascii").strip().rstrip("/")
        if name in members or cursor + 60 + length > len(value):
            raise ValueError(f"Invalid Debian member bounds: {path.name}")
        members[name] = value[cursor + 60:cursor + 60 + length]
        cursor += 60 + length + length % 2
    return members


def deb_tar(members, prefix):
    names = [name for name in members if name.startswith(prefix + ".tar.")]
    if len(names) != 1:
        raise ValueError(f"Debian archive requires exactly one {prefix} tar")
    name, = names
    value = members[name]
    if name.endswith(".zst"):
        # Asset preparation already requires the locked Node 24 toolchain.
        value = subprocess.run(["node", "-e", "process.stdout.write(require('node:zlib').zstdDecompressSync(require('node:fs').readFileSync(0)))"],
                               input=value, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True).stdout
    return tarfile.open(fileobj=io.BytesIO(value), mode="r:*")


def package_git(destination, licenses):
    lock = GIT
    if (lock["schemaVersion"], lock["architecture"], lock["distribution"]) != (1, "arm64", "ubuntu-noble"):
        raise ValueError("Android Git distribution identity mismatch")
    records, roots, certificates = {}, [], {}
    for spec in lock["packages"]:
        source = DOWNLOADS / spec["file"]
        members = deb_members(source)
        with deb_tar(members, "control") as control:
            text = control.extractfile("./control").read().decode()
            fields = dict(line.split(": ", 1) for line in text.splitlines() if ": " in line and not line.startswith(" "))
        if [fields[key] for key in ("Package", "Version", "Architecture")] != [spec[key] for key in ("name", "version", "architecture")]:
            raise ValueError(f"Debian Git dependency identity mismatch: {spec['name']}")
        packed = deb_tar(members, "data")
        roots.append(packed)
        for item in packed:
            name = safe_name(item.name)
            if not name:
                continue
            if name in records:
                previous = records[name][1]
                if not item.isdir() or not previous.isdir():
                    raise ValueError(f"Git dependencies contain duplicate files: {name}")
                continue
            records[name] = (packed, item)
            if name.startswith("usr/share/ca-certificates/") and name.endswith(".crt"):
                certificates[name] = packed.extractfile(item).read()
    required = ("usr/bin/git", "usr/bin/ssh", "usr/bin/ssh-keygen", "usr/lib/git-core/git-remote-https")
    missing = [name for name in required if name not in records]
    if not certificates or missing:
        raise ValueError(f"Android Git archive lacks transports or certificate authorities: {missing}")
    with archive(destination) as output:
        for name in sorted(records):
            source, member = records[name]
            # Copy individual entries while expanding only official hard links.
            item = normalized(member, name)
            if member.islnk():
                target = source.getmember(member.linkname)
                while target.islnk():
                    target = source.getmember(target.linkname)
                item.type, item.size, item.linkname = tarfile.REGTYPE, target.size, ""
                output.addfile(item, source.extractfile(target))
            elif member.isfile():
                output.addfile(item, source.extractfile(member))
            elif member.isdir() or member.issym():
                output.addfile(item)
            else:
                raise ValueError(f"Unsupported Git dependency member: {name}")
        # Debian's post-install trigger normally concatenates this package's PEM roots.
        add_bytes(output, "etc/ssl/certs/ca-certificates.crt", b"".join(certificates[name] for name in sorted(certificates)))
        add_bytes(output, "usr/share/relink/git-tools-lock.json", (json.dumps(lock, indent=2) + "\n").encode())
    for source in roots:
        source.close()
    licenses.mkdir(parents=True, exist_ok=True)
    (licenses / "provenance.json").write_text(json.dumps(lock, indent=2) + "\n", encoding="utf-8")
    with tarfile.open(destination) as packed, tarfile.open(DOWNLOADS / RUNTIME["rootfs"]["file"]) as base:
        combined = {item.name: (base, item) for item in base}
        combined.update({item.name: (packed, item) for item in packed})
        def license_bytes(name):
            for _ in range(12):
                parts = PurePosixPath(name).parts
                link = next((("/".join(parts[:i]), combined["/".join(parts[:i])][1]) for i in range(1, len(parts) + 1)
                             if "/".join(parts[:i]) in combined and combined["/".join(parts[:i])][1].issym()), None)
                if link:
                    prefix, member = link
                    name = safe_name(posixpath.normpath(posixpath.join(posixpath.dirname(prefix), member.linkname, *parts[len(PurePosixPath(prefix).parts):])))
                    continue
                source, item = combined[name]
                return source.extractfile(item).read()
            raise ValueError("Git copyright symlink cycle")
        for spec in lock["packages"]:
            (licenses / (spec["name"] + ".copyright")).write_bytes(license_bytes(f"usr/share/doc/{spec['name']}/copyright"))


def package_root(destination):
    with tarfile.open(DOWNLOADS / RUNTIME["rootfs"]["file"]) as source, archive(destination) as packed:
        transfer_root(source, packed)
        names = [e["file"] for e in GLIBC["elfFiles"] if e["file"] != "ld-linux-aarch64.so.1"]
        for name in sorted([*names, "librelink_glibc_exec.so"]):
            add_bytes(packed, "usr/glibc/lib/" + name, (BASE / "glibc" / name).read_bytes(), 0o755)


def package_node(destination):
    node = RUNTIME["node"]
    prefix = f"node-v{node['version']}-linux-arm64/"
    with tarfile.open(DOWNLOADS / node["file"]) as source, archive(destination) as packed:
        for name in ("bin/node", "LICENSE"):
            item = source.getmember(prefix + name)
            if not item.isfile():
                raise ValueError(f"Missing Node file: {name}")
            packed.addfile(normalized(item, "usr/" + name), source.extractfile(item))


def prepare_archives(assets):
    git_licenses = assets / "licenses/git-tools"
    recipe = sha256(SOURCE / "archives.py")
    for name, producer, inputs in [
        ("rootfs", package_root, [RUNTIME["rootfs"], GLIBC, sha256(BASE / "glibc/librelink_glibc_exec.so")]),
        ("node", package_node, [RUNTIME["node"]]),
        ("git", lambda path: package_git(path, git_licenses), [RUNTIME["rootfs"], GIT]),
    ]:
        path = assets / (name + ".archive")
        receipt = BASE / (name + ".json")
        outputs = [path]
        if name == "git":
            outputs.append(git_licenses / "provenance.json")
            outputs.extend(git_licenses / (spec["name"] + ".copyright") for spec in GIT["packages"])
        if receipt.is_file() and all(f.is_file() for f in outputs):
            expected = [recipe, inputs, [sha256(f) for f in outputs]]
            if receipt.read_text() == json.dumps(expected):
                print(f"Reused {path.name}")
                continue
        tmp = path.with_suffix(".tmp")
        try:
            producer(tmp)
            tmp.replace(path)
            receipt.write_text(json.dumps([recipe, inputs, [sha256(f) for f in outputs]]))
        finally:
            tmp.unlink(missing_ok=True)
