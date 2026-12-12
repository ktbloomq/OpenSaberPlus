#!/usr/bin/env bash
# Collects everything that decides whether Godot/SDL can see Joy-Con motion sensors on Linux.
# Read-only: changes nothing. Paste the output into the Phase 0 report.
set -uo pipefail
section() { printf '\n== %s ==\n' "$1"; }

section "system"
uname -r
[[ -r /etc/os-release ]] && . /etc/os-release && echo "${PRETTY_NAME:-unknown distro}"
echo "session: ${XDG_SESSION_TYPE:-?}  user: $(id -un) groups: $(id -Gn)"

section "kernel driver"
if lsmod 2>/dev/null | grep -q '^hid_nintendo'; then echo "hid_nintendo: loaded as module"
elif [[ -d /sys/bus/hid/drivers/nintendo ]]; then echo "hid_nintendo: built into the kernel (driver 'nintendo' registered)"
else echo "hid_nintendo: not present"; fi

section "possible interference"
if command -v systemctl >/dev/null 2>&1; then
	echo "joycond service: $(systemctl is-active joycond 2>/dev/null || true)"
fi
pgrep -a joycond >/dev/null 2>&1 && echo "joycond process: RUNNING (it merges Joy-Con pairs and can hide them; stop it for the probe)" || echo "joycond process: not running"
pgrep -x steam >/dev/null 2>&1 && echo "steam: RUNNING (Steam Input may grab the Joy-Cons; quit Steam for the probe)" || echo "steam: not running"

section "bluetooth"
if command -v bluetoothctl >/dev/null 2>&1; then
	bluetoothctl devices Connected 2>/dev/null || bluetoothctl devices 2>/dev/null
else
	echo "bluetoothctl not installed"
fi

section "input devices named Joy-Con / Nintendo"
grep -B1 -A8 -i 'joy-con\|nintendo' /proc/bus/input/devices 2>/dev/null | grep -E '^(N|H|S):' || echo "none"

section "hidraw nodes for Nintendo (vendor 057E)"
found=0
for h in /sys/class/hidraw/hidraw*; do
	[[ -e "$h" ]] || continue
	uevent="$h/device/uevent"
	if grep -qi 'HID_ID=.*0000057E' "$uevent" 2>/dev/null; then
		found=1
		node="/dev/$(basename "$h")"
		name="$(grep HID_NAME "$uevent" | cut -d= -f2-)"
		drv="$(basename "$(readlink -f "$h/device/driver" 2>/dev/null)" 2>/dev/null)"
		perm="$(stat -c '%A %U:%G' "$node" 2>/dev/null)"
		if [[ -r "$node" && -w "$node" ]]; then rw="read/write OK"; else rw="NO ACCESS for $(id -un) (SDL HIDAPI path unavailable; falls back to evdev)"; fi
		echo "$node  $name  driver=$drv  $perm  -> $rw"
	fi
done
[[ $found == 0 ]] && echo "none (are the Joy-Cons paired and connected?)"

section "udev rules mentioning 057e"
grep -ril '057e' /etc/udev/rules.d /usr/lib/udev/rules.d /lib/udev/rules.d 2>/dev/null | sort -u || true
