"""Manage the local dashboard credential without passing it on the command line."""

import argparse
import os
import secrets
from pathlib import Path
from tempfile import NamedTemporaryFile


def read_token(path):
    try:
        value = path.read_bytes().strip()
    except OSError:
        return None
    if not 24 <= len(value) <= 256 or not all(33 <= byte <= 126 for byte in value):
        return None
    return value


def write_token(path, *, rotate=False):
    if not rotate and path.exists():
        return
    tmp = None
    try:
        with NamedTemporaryFile(dir=path.parent, delete=False) as temp:
            tmp = Path(temp.name)
            temp.write(secrets.token_urlsafe(32).encode("ascii") + b"\n")
        if rotate:
            tmp.replace(path)
        else:
            # Two launchers may initialize concurrently; never replace the winner.
            try:
                os.link(tmp, path)
            except FileExistsError:
                pass
    finally:
        if tmp is not None:
            tmp.unlink(missing_ok=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("path", type=Path)
    parser.add_argument("--rotate", action="store_true")
    args = parser.parse_args()
    write_token(args.path, rotate=args.rotate)
    if not read_token(args.path):
        raise SystemExit("Token operator kosong atau tidak valid. Jalankan dengan -GantiToken.")
