#!/usr/bin/env python3
"""Check every vendored dependency against the recorded hashes, without network access."""

import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
lock = json.loads((ROOT / "dependencies.lock.json").read_text())
count = 0
for dependency in lock["dependencies"]:
    for relative, expected in dependency["files"].items():
        path = ROOT / relative
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
        if actual != expected:
            raise SystemExit(f"Dependency integrity check failed: {relative}")
        count += 1
print(f"Verified {count} unmodified dependency files; no network access required.")
