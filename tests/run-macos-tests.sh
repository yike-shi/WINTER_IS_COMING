#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/test.swift" "$tmp/physics-test"; rmdir "$tmp"' EXIT
python3 - "$tmp/test.swift" <<'PY'
from pathlib import Path
import sys
s = Path("WinterIsComing.swift").read_text()
s = s[:s.index("let app = NSApplication.shared\nlet delegate = AppDelegate()")]
Path(sys.argv[1]).write_text(s + Path("tests/physics_tests.swift").read_text())
PY
swiftc -O "$tmp/test.swift" -o "$tmp/physics-test"
"$tmp/physics-test"
