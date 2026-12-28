"""Require all discovered test methods to pass, including UI tests."""

import json
from pathlib import Path
import re
import subprocess
import sys

bundle = sys.argv[1]
sources = Path(sys.argv[2]) if len(sys.argv) > 2 else Path("Tests")
summary = json.loads(subprocess.check_output([
    "xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle
]))
expected = sum(
    len(re.findall(r"^\s*func test\w+\(", source.read_text(), re.M))
    for source in sources.rglob("*.swift")
)
if not expected or summary["passedTests"] < expected or summary["skippedTests"] or summary["failedTests"]:
    sys.exit(f"Expected at least {expected} passing tests, no skips or failures.")
print(f"Passed {summary['passedTests']} tests.")
