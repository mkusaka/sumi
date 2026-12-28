#!/usr/bin/env python3
"""Reject common accidental disclosures without logging matched lines or values."""

import os
from pathlib import Path
import re
import subprocess
import sys

PRIVATE_NAME = re.compile(
    r"(^|/)(?:\.env(?:\..*)?|\.netrc|\.npmrc|id_(?:rsa|ed25519|ecdsa)|"
    r"credentials(?:\.json)?|secrets?\.(?:json|ya?ml)|"
    r".+\.(?:pem|key|p8|p12|pfx|mobileprovision|provisionprofile|keychain-db))$",
    re.IGNORECASE,
)
PATTERNS = {
    "personal path": re.compile(
        rb"(?:/(?:Users|home|root|workspace|private/var/folders)/|[A-Za-z]:[\\/]Users[\\/])"
        rb"[\w.-]+", re.IGNORECASE
    ),
    "private key": re.compile(rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----"),
    "credential": re.compile(
        rb"(?:github_pat_|gh[pousr]_|sk-(?:proj-)?|xox[baprs]-)[A-Za-z0-9_-]{20,}"
        rb"|(?:AKIA|ASIA)[A-Z0-9]{16}|https?://[^/\s:@]+:[^/\s@]+@"
    ),
}


def scan():
    names = subprocess.check_output(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"]
    ).split(b"\0")
    failures = 0
    for raw in set(names) - {b""}:
        name = os.fsdecode(raw)
        path = Path(name)
        if PRIVATE_NAME.search(name):
            print("Potentially sensitive filename detected. Check the file list.", file=sys.stderr)
            failures += 1
            continue
        if path.is_symlink():
            data = os.fsencode(os.readlink(path))
        elif path.is_file():
            data = path.read_bytes()
        else:
            continue
        for label, pattern in PATTERNS.items():
            match = pattern.search(data)
            if match:
                line = data.count(b"\n", 0, match.start()) + 1
                print(f"{name!r}:{line}: possible {label}", file=sys.stderr)
                failures += 1
    return int(failures != 0)


if __name__ == "__main__":
    sys.exit(scan())
