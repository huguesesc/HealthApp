#!/usr/bin/env python3
"""Narrow, high-confidence scan of tracked source. Never print secret values.
Not a replacement for full-history scanning, provider key revocation or review.
"""
import pathlib
import re
import subprocess
import sys

patterns = [
    re.compile(rb"sk-ant-api[0-9]+-[A-Za-z0-9_-]{30,}"),
    re.compile(rb"sk-proj-[A-Za-z0-9_-]{30,}"),
    re.compile(rb"AIza[A-Za-z0-9_-]{35}"),
]
paths = subprocess.check_output(["git", "ls-files", "-z"]).split(b"\0")
findings = []
scanned = 0
for name in paths:
    if not name:
        continue
    path = pathlib.Path(name.decode("utf-8", errors="surrogateescape"))
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 5_000_000:
        continue
    data = path.read_bytes()
    if b"\0" in data or path.suffix.lower() in {".png", ".jpg", ".jpeg", ".zip", ".pdf", ".sqlite", ".db"}:
        continue
    scanned += 1
    if any(pattern.search(data) for pattern in patterns):
        findings.append(str(path))
for path in findings:
    print("Potential provider credential in tracked file:", path)
print(f"Scanned {scanned} tracked text files; {len(findings)} files flagged. No secret values printed.")
sys.exit(1 if findings else 0)
