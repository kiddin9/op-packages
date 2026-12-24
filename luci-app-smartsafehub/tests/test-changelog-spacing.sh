#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu

ROOT_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
python3 - "$ROOT_DIR/CHANGELOG.md" <<'PYTEST'
from pathlib import Path
import sys

lines = Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
releases = [index for index, line in enumerate(lines) if line.startswith("## [")]
if len(releases) < 2:
    raise SystemExit("FAIL: CHANGELOG must contain multiple releases")

# Keep historical releases intact. New blocks end in one empty line.
legacy = next(i for i in releases if lines[i].startswith("## [1.0.0-r2]"))
for index in releases[1:]:
    previous = index - 1
    while previous >= 0 and not lines[previous].strip():
        if lines[previous]:
            raise SystemExit(f"FAIL: whitespace-only line before release at {index + 1}")
        previous -= 1
    blank_lines = index - previous - 1
    expected = 1 if index <= legacy else 2
    if blank_lines != expected:
        raise SystemExit(
            f"FAIL: release at line {index + 1} has {blank_lines} blank lines; expected {expected}"
        )

print(f"PASS: {len(releases)} CHANGELOG releases have consistent spacing")
PYTEST
