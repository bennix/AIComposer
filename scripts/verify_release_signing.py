#!/usr/bin/env python3
"""Reject development signatures before uploading a large macOS release to Apple."""
import argparse
import plistlib
import subprocess
from pathlib import Path

MACH_O = {bytes.fromhex(value) for value in (
    "feedface", "cefaedfe", "feedfacf", "cffaedfe",
    "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
)}


def verify(app):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    count = 0
    for path in app.rglob("*"):
        if path.is_symlink() or not path.is_file():
            continue
        with path.open("rb") as source:
            if source.read(4) not in MACH_O:
                continue
        count += 1
        result = subprocess.run(
            ["codesign", "-dvvv", "--entitlements", ":-", str(path)],
            capture_output=True, check=True,
        )
        details = result.stderr.decode()
        entitlements = plistlib.loads(result.stdout) if result.stdout.strip() else {}
        problems = []
        if "Authority=Developer ID Application:" not in details:
            problems.append("missing Developer ID Application signature")
        if "Timestamp=" not in details:
            problems.append("missing secure timestamp")
        if "(runtime)" not in details:
            problems.append("hardened runtime is disabled")
        if entitlements.get("com.apple.security.get-task-allow"):
            problems.append("debug get-task-allow entitlement is enabled")
        if problems:
            raise SystemExit(str(path) + ": " + "; ".join(problems))
    if not count:
        raise SystemExit("No Mach-O executables found")
    print(f"Release signing verified for all {count} Mach-O executables.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    verify(parser.parse_args().app.resolve())
