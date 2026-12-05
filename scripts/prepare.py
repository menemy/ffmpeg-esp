#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Fetch the pinned release and publish a complete source tree in a build cache."""
import argparse
import fcntl
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def prepare(cache, pristine):
    cache = cache.resolve()
    if cache == ROOT or ROOT in cache.parents:
        raise ValueError("provide a cache directory outside the recipe checkout")
    cache.mkdir(parents=True, exist_ok=True)
    url, checksum = (ROOT / "release.txt").read_text().splitlines()
    series = (ROOT / "patches/series").read_text().splitlines()
    patches = [] if pristine else [ROOT / "patches" / item for item in series]
    key = hashlib.sha256(checksum.encode())
    for patch in patches:
        key.update(bytes.fromhex(sha256(patch)))
    dest = cache / ("ffmpeg-" + key.hexdigest()[:24])
    with (cache / ".prepare.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if dest.is_dir():
            return dest
        archive = cache / url.rsplit("/", 1)[1]
        with tempfile.TemporaryDirectory(dir=cache) as scratch:
            staging = Path(scratch)
            if not archive.exists() or sha256(archive) != checksum:
                download = staging / archive.name
                subprocess.run(["curl", "--fail", "--location", "--retry", "3",
                                "--output", download, url], check=True)
                if sha256(download) != checksum:
                    raise ValueError("release SHA-256 mismatch")
                os.replace(download, archive)
            tree = staging / "source"
            tree.mkdir()
            subprocess.run(["tar", "-xf", archive, "--strip-components=1", "-C", tree], check=True)
            for patch in patches:
                print(f"Applying {patch.name}", file=sys.stderr)
                with patch.open("rb") as change:
                    subprocess.run(["patch", "--batch", "--forward", "--fuzz=0", "-p1"],
                                   cwd=tree, stdin=change, stdout=sys.stderr, check=True)
            tree.rename(dest)
    return dest


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("--pristine", action="store_true")
    args = parser.parse_args()
    print(prepare(args.cache, args.pristine))
