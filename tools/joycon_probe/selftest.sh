#!/usr/bin/env bash
# Headless check of the probe: runs the self-test, then analyze.py on the synthetic trace.
# Exit 0 only if both pass. Used by the agent and by CI (Phase 1).
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GODOT_BIN="${GODOT:-$(command -v godot4 || command -v godot || true)}"
[[ -x "$GODOT_BIN" ]] || { echo "set GODOT=/path/to/godot-4.7.x" >&2; exit 2; }
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
log="$OUT/godot.log"
# First run imports the project (class_name cache), second runs the test.
timeout 120 "$GODOT_BIN" --headless --path "$DIR" --import >"$OUT/import.log" 2>&1 || true
set +e
timeout 120 "$GODOT_BIN" --headless --path "$DIR" -- --self-test --out="$OUT" >"$log" 2>&1
code=$?
set -e
cat "$log" | grep -E 'SELFTEST |  \[|SCRIPT ERROR|ERROR:|Parse Error' || true
if grep -qE 'SCRIPT ERROR|Parse Error' "$log"; then echo "FAIL: script errors"; exit 1; fi
grep -q '^SELFTEST PASS' "$log" || { echo "FAIL: self-test (exit $code)"; exit 1; }
python3 "$DIR/analyze.py" --expect-synthetic "$OUT/selftest.jsonl"
echo "selftest.sh: PASS"
