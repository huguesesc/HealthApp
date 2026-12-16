#!/usr/bin/env python3
"""High-confidence credential checks for tracked text and reachable Git blobs.

No matched text, filenames containing secrets, or credential values are printed.
This deliberately excludes binary and oversized blobs. It is not a comprehensive
DLP, archive, unreachable-object, remote-secret or breach investigation.
"""
import argparse
import pathlib
import re
import subprocess
import sys
from dataclasses import dataclass

MAX_BYTES = 5_000_000
PATTERNS = {
    "anthropic": re.compile(rb"sk-ant-api[0-9]+-[A-Za-z0-9_-]{30,}"),
    "openai-project": re.compile(rb"sk-proj-[A-Za-z0-9_-]{30,}"),
    "openai-legacy": re.compile(rb"(?<![A-Za-z0-9_-])sk-[A-Za-z0-9]{48}(?![A-Za-z0-9_-])"),
    "google": re.compile(rb"AIza[A-Za-z0-9_-]{35}"),
    "github-token": re.compile(rb"gh[pousr]_[A-Za-z0-9]{36,}"),
    "github-fine-grained": re.compile(rb"github_pat_[A-Za-z0-9_]{40,}"),
    "private-key": re.compile(rb"-----BEGIN (?:RSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----"),
}

@dataclass
class ScanCounts:
    scanned: int = 0
    binary: int = 0
    oversized: int = 0
    unavailable: int = 0
    findings: int = 0

def match_kinds(data):
    return [kind for kind, pattern in PATTERNS.items() if pattern.search(data)]

def scan_blob(data, reference, counts):
    if b"\0" in data:
        counts.binary += 1
        return
    counts.scanned += 1
    kinds = match_kinds(data)
    if kinds:
        counts.findings += 1
        print("Potential credential:", reference, "categories:", ",".join(kinds))

def scan_tracked():
    counts = ScanCounts()
    paths = subprocess.check_output(["git", "ls-files", "-z"]).split(b"\0")
    for number, name in enumerate(paths):
        if not name:
            continue
        path = pathlib.Path(name.decode("utf-8", errors="surrogateescape"))
        # Never output the name of a potentially credential-bearing file.
        kinds = match_kinds(name)
        if kinds:
            counts.findings += 1
            print("Potential credential in tracked path index:", number, "categories:", ",".join(kinds))
        if path.is_symlink() or not path.is_file():
            counts.unavailable += 1
            continue
        if path.stat().st_size > MAX_BYTES:
            counts.oversized += 1
            continue
        data = path.read_bytes()
        if len(data) > MAX_BYTES:
            counts.oversized += 1
            continue
        safe_name = f"tracked-path-index:{number}" if kinds else repr(str(path))
        scan_blob(data, safe_name, counts)
    return counts

def scan_history():
    counts = ScanCounts()
    if subprocess.check_output(["git", "rev-parse", "--is-shallow-repository"]).strip() == b"true":
        raise RuntimeError("History scan requires a non-shallow clone.")
    # All refs available in this checkout, deduplicated objects. Filenames are
    # not requested and are never emitted for historical findings.
    objects = subprocess.check_output(["git", "rev-list", "--objects", "--all", "--no-object-names"])
    ids = sorted(set(objects.splitlines()))
    if not ids:
        return counts
    metadata = subprocess.check_output(
        ["git", "cat-file", "--batch-check=%(objectname) %(objecttype) %(objectsize)"],
        input=b"\n".join(ids) + b"\n",
    )
    candidates = []
    for line in metadata.splitlines():
        parts = line.split()
        if len(parts) != 3:
            counts.unavailable += 1
            continue
        oid, kind, size = parts
        if kind != b"blob":
            continue
        size = int(size)
        if size > MAX_BYTES:
            counts.oversized += 1
        else:
            candidates.append((oid, size))
    # Read each response fully before issuing the next request: bounded memory
    # and no pipe deadlock for larger repositories.
    with subprocess.Popen(["git", "cat-file", "--batch"],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        assert process.stdin is not None and process.stdout is not None
        try:
            for oid, size in candidates:
                process.stdin.write(oid + b"\n")
                process.stdin.flush()
                header = process.stdout.readline().split()
                if len(header) != 3 or header[0] != oid or header[1] != b"blob" or int(header[2]) != size:
                    raise RuntimeError("Unexpected Git blob response.")
                data = process.stdout.read(size)
                if len(data) != size or process.stdout.read(1) != b"\n":
                    raise RuntimeError("Incomplete Git blob response.")
                scan_blob(data, "blob:" + oid.decode("ascii"), counts)
        finally:
            process.stdin.close()
        if process.wait() != 0:
            raise RuntimeError("Git history scan did not complete.")
    return counts

def report(label, counts):
    print(f"{label}: scanned={counts.scanned}; binary_skipped={counts.binary}; "
          f"oversized_skipped={counts.oversized}; unavailable={counts.unavailable}; "
          f"findings={counts.findings}. No secret values printed.")
    return counts.findings > 0 or counts.unavailable > 0

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--history", action="store_true")
    options = parser.parse_args()
    try:
        failed = report("Tracked source", scan_tracked())
        if options.history:
            failed = report("Reachable Git blobs", scan_history()) or failed
        return int(failed)
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError):
        # Exception messages might contain file paths or subprocess content.
        print("Credential scan could not complete safely.", file=sys.stderr)
        return 2

if __name__ == "__main__":
    sys.exit(main())
