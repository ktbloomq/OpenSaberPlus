#!/usr/bin/env bash
# Launch the Joy-Con probe with the SDL hints TV mode needs.
#   ./run.sh                 interactive dashboard / recorder
#   ./run.sh --report        print a one-line JSON device report and quit
#   ./run.sh --no-hints ...  same, but WITHOUT the SDL hints (to compare behaviour)
# Godot binary: $GODOT, else godot4 / godot on PATH, else Godot_v4.7*_linux.x86_64 next to this script.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

find_godot() {
	if [[ -n "${GODOT:-}" ]]; then echo "$GODOT"; return; fi
	for c in godot4 godot; do
		if command -v "$c" >/dev/null 2>&1; then command -v "$c"; return; fi
	done
	local local_bin
	local_bin="$(ls "$DIR"/Godot_v4.7*_linux.x86_64 2>/dev/null | head -1 || true)"
	if [[ -n "$local_bin" ]]; then echo "$local_bin"; return; fi
	echo "ERROR: Godot 4.7.x not found. Set GODOT=/path/to/Godot_v4.7.2-stable_linux.x86_64" >&2
	exit 2
}

hints=1
args=()
godot_flags=()
for a in "$@"; do
	case "$a" in
		--no-hints) hints=0 ;;
		--report) args+=("$a"); godot_flags+=(--headless) ;; # SDL joypads work headless; also over SSH
		*) args+=("$a") ;;
	esac
done

if [[ $hints == 1 ]]; then
	# Two separate devices (otherwise Godot only sees the RIGHT Joy-Con's gyro), upright button layout.
	export SDL_JOYSTICK_HIDAPI_COMBINE_JOY_CONS=0
	export SDL_JOYSTICK_HIDAPI_VERTICAL_JOY_CONS=1
else
	unset SDL_JOYSTICK_HIDAPI_COMBINE_JOY_CONS SDL_JOYSTICK_HIDAPI_VERTICAL_JOY_CONS
fi

GODOT_BIN="$(find_godot)"
version="$("$GODOT_BIN" --version 2>/dev/null | head -1 || true)"
case "$version" in
	4.7.*|4.8.*) ;;
	*) echo "WARNING: expected Godot 4.7.x, got '$version'" >&2 ;;
esac

if [[ ! -d "$DIR/.godot" ]]; then
	# First run: build the class cache. Some distro builds abort on exit after a successful import; harmless.
	("$GODOT_BIN" --headless --path "$DIR" --import >/dev/null 2>&1) 2>/dev/null || true
fi
exec "$GODOT_BIN" ${godot_flags[@]+"${godot_flags[@]}"} --path "$DIR" -- ${args[@]+"${args[@]}"}
