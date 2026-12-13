# Per-device settings, persisted in user://controllers.cfg keyed by GUID (+ serial when SDL has
# one, so two identical Joy-Cons stay distinct). docs/TV_MODE_PLAN.md §2.1a.
#
# Button roles map to input specs: "b<n>" = joypad button n, "a<n>" = axis n above 0.5.
#   select   - click in menus (the laser trigger)
#   pause    - the ONLY role active while a song plays (user rule: one button per controller, +/-)
#   recenter      - press while pointing at the screen (Joy-Con: Home on R, Capture on L)
#   recenter_hold - hold 0.5 s while pointing at the screen (stick click)
extends RefCounted
class_name ControllerProfile

const ROLES: PackedStringArray = ["select", "pause", "recenter", "recenter_hold"]

var key := ""
var name := ""
## "L", "R" or "" - which hand the device is built for, if any.
var hand_hint := ""
## Device-frame axis that the saber/laser extends along (out of the top of the fist).
var blade_axis := Vector3.FORWARD
var roles: Dictionary = {}
## Thumbstick axes (x, y) used for menu scrolling; (-1, -1) = none.
var stick := Vector2i(-1, -1)
## Godot motion-sensor calibration (Input.get_joy_motion_sensors_calibration()).
var gyro_calibration: Dictionary = {}


static func make_key(guid: String, serial: String) -> String:
	return guid if serial.is_empty() else guid + "/" + serial


## Built-in defaults. Joy-Con values come from test/fixtures/joycon/README.md (SDL vertical mode):
## ZL/ZR are axes 4/5, -/+ are buttons 4/6, stick clicks 7/8, Capture 15, Home 5.
## Blade axis: in the "ready stance" recordings the player pointed the sabers at the screen; the
## device Z axis was level (|z| < 0.02 g) with the rail side up (L -X, R +X up). SDL uses the
## PlayStation frame, where -Z is the far end of the controller, i.e. the Joy-Con's top
## (shoulder-button end). So the blade is -Z for both Joy-Cons; the recorded slashes confirm it
## (flick_lab docstring, item 2).
static func default_for(device_info: Dictionary) -> ControllerProfile:
	var p := ControllerProfile.new()
	p.key = make_key(str(device_info.get("guid", "")), str(device_info.get("serial", "")))
	p.name = str(device_info.get("name", ""))
	var hint := hand_hint_of(device_info)
	p.hand_hint = hint
	p.blade_axis = Vector3.FORWARD
	if is_nintendo(device_info) and hint == "L":
		p.roles = {"select": ["a4"], "pause": ["b4"], "recenter": ["b15"], "recenter_hold": ["b7"]}
		p.stick = Vector2i(0, 1)
	elif is_nintendo(device_info) and hint == "R":
		p.roles = {"select": ["a5"], "pause": ["b6"], "recenter": ["b5"], "recenter_hold": ["b8"]}
		p.stick = Vector2i(2, 3)
	else:
		# Any SDL-standard gamepad with motion, held like a remote (SDL -Z = away from the player).
		p.roles = {"select": ["b0", "a5"], "pause": ["b6"], "recenter": ["b5"], "recenter_hold": ["b8"]}
		p.stick = Vector2i(0, 1)
	return p


static func is_nintendo(device_info: Dictionary) -> bool:
	return int(device_info.get("vendor", 0)) == JoypadSource.NINTENDO_VENDOR


static func hand_hint_of(device_info: Dictionary) -> String:
	var n := str(device_info.get("name", ""))
	if n.contains("(L/R)"):
		return ""  # merged pair: launched without run-tv.sh
	if n.contains("(L)"):
		return "L"
	if n.contains("(R)"):
		return "R"
	return ""


func specs(role: String) -> Array:
	return roles.get(role, []) as Array


func to_dict() -> Dictionary:
	return {
		"name": name, "hand_hint": hand_hint, "blade_axis": blade_axis, "roles": roles,
		"stick": stick, "gyro_calibration": gyro_calibration,
	}


static func from_dict(profile_key: String, d: Dictionary) -> ControllerProfile:
	var p := ControllerProfile.new()
	p.key = profile_key
	p.name = str(d.get("name", ""))
	p.hand_hint = str(d.get("hand_hint", ""))
	p.blade_axis = d.get("blade_axis", Vector3.FORWARD) as Vector3
	p.roles = d.get("roles", {}) as Dictionary
	p.stick = d.get("stick", Vector2i(-1, -1)) as Vector2i
	p.gyro_calibration = d.get("gyro_calibration", {}) as Dictionary
	return p
