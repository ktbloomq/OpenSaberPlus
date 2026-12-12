#!/usr/bin/env bash
# Runs every automated check that works headless (tiers T0-T3 in docs/TV_MODE_PLAN.md).
#   GODOT=/path/to/Godot_v4.7.2-stable_linux.x86_64 test/run_tests.sh
# Exit 0 only if all pass. Used by CI (.github/workflows/test.yml) and locally.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
GODOT_BIN="${GODOT:-$(command -v godot4 || command -v godot || true)}"
[[ -x "$GODOT_BIN" ]] || { echo "set GODOT=/path/to/godot-4.7.x" >&2; exit 2; }
fail=0
step() { printf '\n=== %s ===\n' "$1"; }

step "T0 import (no new script errors)"
timeout 900 "$GODOT_BIN" --headless --path . --import > /tmp/osp_import.log 2>&1
if grep -E "SCRIPT ERROR|Parse Error" /tmp/osp_import.log; then echo "FAIL: script errors during import"; fail=1; else echo "ok"; fi

step "T1/T3 GdUnit4 suites (res://test/gdunit)"
rm -rf reports
timeout 900 "$GODOT_BIN" --headless --path . -s -d --remote-debug tcp://127.0.0.1:0 \
	res://addons/gdUnit4/bin/GdUnitCmdTool.gd -a res://test/gdunit --ignoreHeadlessMode -c > /tmp/osp_gdunit.log 2>&1
code=$?
grep -E "Run Test Suite|PASSED|FAILED|ERROR|Statistics|Total|tests cases" /tmp/osp_gdunit.log | grep -v "^$" | tail -40
# GdUnit4 exit codes: 0 = ok, 100 = failures, 101 = warnings only (e.g. orphan nodes).
if [[ $code -ne 0 && $code -ne 101 ]]; then echo "FAIL: GdUnit4 exit $code (full log /tmp/osp_gdunit.log)"; fail=1; else echo "GdUnit4 exit $code"; fi
"$GODOT_BIN" --headless --path . --quiet -s res://addons/gdUnit4/bin/GdUnitCopyLog.gd -a res://test/gdunit > /dev/null 2>&1 || true

step "T2 flick_lab (Python reference detector on the Joy-Con fixtures)"
python3 tools/flick_lab/flick_lab.py | tail -1 | tee /tmp/osp_flick.txt
grep -q "flick_lab: PASS" /tmp/osp_flick.txt || fail=1

step "Joy-Con probe self-test"
GODOT="$GODOT_BIN" tools/joycon_probe/selftest.sh | tail -1 | tee /tmp/osp_probe.txt
grep -q "selftest.sh: PASS" /tmp/osp_probe.txt || fail=1

echo
[[ $fail -eq 0 ]] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit $fail
