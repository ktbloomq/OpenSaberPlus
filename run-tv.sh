#!/usr/bin/env bash
# Start Open Saber for TV play with Joy-Cons (docs/TV_MODE_PLAN.md §1.2).
# SDL reads these before the engine starts, so they can't be set from inside the game:
#   COMBINE_JOY_CONS=0   keep left and right Joy-Con as two devices (otherwise one merged pad and
#                        only one gyro)
#   VERTICAL_JOY_CONS=1  map each Joy-Con for upright, one-per-hand use
# Usage:
#   ./run-tv.sh                      exported build next to this script, else the project in Godot
#   GODOT=/path/to/godot ./run-tv.sh
#   ./run-tv.sh -- --some-godot-arg
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export SDL_JOYSTICK_HIDAPI_COMBINE_JOY_CONS=0
export SDL_JOYSTICK_HIDAPI_VERTICAL_JOY_CONS=1
[[ "${1:-}" == "--" ]] && shift

for bin in "$DIR/OpenSaber.x86_64" "$DIR/Open Saber.x86_64"; do
	if [[ -x "$bin" ]]; then exec "$bin" "$@"; fi
done

GODOT_BIN="${GODOT:-$(command -v godot4 || command -v godot || true)}"
if [[ -z "$GODOT_BIN" ]]; then
	echo "No exported build next to this script and no Godot found; set GODOT=/path/to/godot-4.7" >&2
	exit 1
fi
# Running the project without the editor does not refresh Godot's class_name cache
# (.godot/global_script_class_cache.cfg). After a pull that adds classes, scripts that use them
# fail to compile, and startup half-runs: menu and results panel together, sabers frozen.
# Re-import whenever a script or scene is newer than the cache.
CACHE="$DIR/.godot/global_script_class_cache.cfg"
if [[ ! -f "$CACHE" ]] || [[ -n "$(find "$DIR/game" "$DIR/OQ_Toolkit" "$DIR/project.godot" \
		\( -name '*.gd' -o -name '*.tscn' -o -name '*.tres' -o -name project.godot \) -newer "$CACHE" -print -quit)" ]]; then
	echo "Scripts changed since the last import; updating Godot's caches (one-time, ~30 s)..." >&2
	"$GODOT_BIN" --headless --path "$DIR" --import >/dev/null 2>&1 || true
	touch "$CACHE"
fi
exec "$GODOT_BIN" --path "$DIR" "$@"
