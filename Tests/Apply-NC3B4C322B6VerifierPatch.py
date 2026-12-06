#!/usr/bin/env python3
"""Apply the deterministic Windows-newline fix to the compressed B.6 verifier source.

The patch is deliberately narrow: mutate-sidecar fixtures must use explicit
UTF-8 bytes with LF endings so the expected B.4 sidecar digest is identical on
Windows and POSIX. The preimage and result are SHA-256 pinned.
"""
from __future__ import annotations
import hashlib
from pathlib import Path
import sys

SOURCE = Path(__file__).with_name("NC3B4C322B6IndependentRawPEVerifier.py")
BEFORE = "ec08458715f18ef0cce581ae58797f2750101f0da54b08c892467a096c4c2d32"
AFTER = "1e1345dec117419b5f7b1bc57bf203c70d1b8a6e8714ca0b42ef0be26a8aac40"
OLD = b'path.write_text(json.dumps(obj,indent=2)+"\\n",encoding="utf-8")'
NEW = b'path.write_bytes((json.dumps(obj,indent=2)+"\\n").encode("utf-8"))'

def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()

def main() -> int:
    try:
        original = SOURCE.read_bytes()
        current = digest(original)
        if current == AFTER:
            print("B.6 deterministic newline patch: already applied")
            return 0
        if current != BEFORE:
            raise ValueError(f"unexpected verifier preimage SHA-256: {current}")
        if original.count(OLD) != 1:
            raise ValueError("expected exactly one mutation-sidecar text writer")
        patched = original.replace(OLD, NEW, 1)
        actual = digest(patched)
        if actual != AFTER:
            raise ValueError(f"patched verifier SHA-256 mismatch: {actual}")
        temp = SOURCE.with_suffix(SOURCE.suffix + ".tmp")
        temp.write_bytes(patched)
        temp.replace(SOURCE)
        print(f"B.6 deterministic newline patch: PASS ({actual})")
        return 0
    except (OSError, ValueError) as exc:
        print(f"B.6 deterministic newline patch: FAIL: {exc}", file=sys.stderr)
        return 1

if __name__ == "__main__":
    raise SystemExit(main())
