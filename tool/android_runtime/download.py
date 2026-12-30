import hashlib
import http.client
import json
import os
import shutil
import tempfile
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

SOURCE = Path(__file__).resolve().parent
BASE = SOURCE.parents[1] / "build/android-runtime"
DOWNLOADS = BASE / "downloads"
NATIVE = json.loads((SOURCE / "native-build-lock.json").read_bytes())
GLIBC = json.loads((SOURCE / "glibc-lock.json").read_bytes())
RUNTIME = json.loads((SOURCE / "runtime-base-lock.json").read_bytes())
GIT = json.loads((SOURCE / "git-tools-lock.json").read_bytes())


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def fetch(spec):
    name = spec.get("file") or spec["url"].rsplit("/", 1)[1]
    if Path(name).name != name or not spec["url"].startswith("https://"):
        raise ValueError(f"Invalid download entry: {name}")
    path = DOWNLOADS / name
    if path.is_file() and sha256(path) == spec["sha256"]:
        return
    for attempt in range(3):
        partial = None
        try:
            with tempfile.NamedTemporaryFile(dir=DOWNLOADS, delete=False) as tmp:
                partial = Path(tmp.name)
                with urllib.request.urlopen(spec["url"], timeout=30) as response:
                    shutil.copyfileobj(response, tmp)
            if sha256(partial) != spec["sha256"]:
                raise ValueError(f"Checksum mismatch: {name}")
            os.replace(partial, path)
            return
        except (OSError, ValueError, http.client.HTTPException) as exc:
            if attempt == 2:
                raise RuntimeError(f"Download failed: {spec['url']}") from exc
        finally:
            if partial is not None:
                partial.unlink(missing_ok=True)


def download():
    DOWNLOADS.mkdir(parents=True, exist_ok=True)
    specs = [RUNTIME["rootfs"], RUNTIME["node"], GLIBC["glibc"], NATIVE["libarchive"], *GIT["packages"]]
    with ThreadPoolExecutor(max_workers=6) as pool:
        list(pool.map(fetch, specs))
    print(f"Verified {len(specs)} Android downloads.")
