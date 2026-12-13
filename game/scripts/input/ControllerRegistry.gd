# Which physical controller drives which hand (autoload "Controllers"; docs/TV_MODE_PLAN.md §2.1a).
# - Lists every connected joypad, including ones without motion sensors (shown, not assignable).
# - Defaults: Nintendo Joy-Con (L)/(R) go to the left/right hand unless the player chose otherwise.
# - Manual choices and per-device profiles persist in user://controllers.cfg and come back on
#   reconnect.
extends Node
class_name ControllerRegistry

signal devices_changed
signal assignment_changed

const HANDS: PackedStringArray = ["L", "R"]
## 3: blade axis = -Z for Joy-Cons (pointing at the screen); versions 1-2 stored wrong axes, and
##    the recenter roles changed.
const CONFIG_VERSION := 3

var config_path := "user://controllers.cfg"
var source: JoypadSource
## device id -> info dictionary (see JoypadSource.info)
var devices: Dictionary = {}
## key -> ControllerProfile
var profiles: Dictionary = {}
## hand -> key chosen by the player ("" = use defaults)
var manual: Dictionary = {"L": "", "R": ""}
## hand -> device id currently driving it (-1 = none)
var assigned: Dictionary = {"L": -1, "R": -1}


func _ready() -> void:
	if source == null:
		use_source(JoypadSource.new())


## Swap the device backend (tests, trace replay). Reloads the config and rescans.
func use_source(s: JoypadSource) -> void:
	if source and source.connection_changed.is_connected(_on_connection_changed):
		source.connection_changed.disconnect(_on_connection_changed)
	source = s
	source.start()
	source.connection_changed.connect(_on_connection_changed)
	load_config()
	refresh()


func _on_connection_changed(_device: int, _connected: bool) -> void:
	refresh()


func key_of(device: int) -> String:
	var i := devices.get(device, {}) as Dictionary
	return ControllerProfile.make_key(str(i.get("guid", "")), str(i.get("serial", "")))


func profile_of(device: int) -> ControllerProfile:
	var k := key_of(device)
	if not profiles.has(k):
		profiles[k] = ControllerProfile.default_for(devices.get(device, {}) as Dictionary)
	var p := profiles[k] as ControllerProfile
	if p.blade_axis == Vector3.ZERO or p.roles.is_empty():  # dropped by a config migration
		var dflt := ControllerProfile.default_for(devices.get(device, {}) as Dictionary)
		if p.blade_axis == Vector3.ZERO:
			p.blade_axis = dflt.blade_axis
		if p.roles.is_empty():
			p.roles = dflt.roles
	return p


func has_motion(device: int) -> bool:
	return bool((devices.get(device, {}) as Dictionary).get("motion", false))


func device_for_hand(hand: String) -> int:
	return int(assigned.get(hand, -1))


func hand_of_device(device: int) -> String:
	for h in HANDS:
		if device_for_hand(h) == device:
			return h
	return ""


## Motion devices that look like a merged Joy-Con pair (game started without run-tv.sh).
func merged_joycons_detected() -> bool:
	for dev: int in devices:
		if str((devices[dev] as Dictionary).get("name", "")).contains("(L/R)"):
			return true
	return false


func refresh() -> void:
	devices.clear()
	for dev in source.devices():
		devices[dev] = source.info(dev)
		if has_motion(dev):
			source.enable_motion(dev)
			var p := profile_of(dev)
			source.set_calibration(dev, p.gyro_calibration)
	_resolve()
	devices_changed.emit()


func _device_with_key(k: String) -> int:
	for dev: int in devices:
		if key_of(dev) == k and has_motion(dev):
			return dev
	return -1


func _resolve() -> void:
	var before := assigned.duplicate()
	for h in HANDS:
		assigned[h] = _device_with_key(str(manual[h])) if not str(manual[h]).is_empty() else -1
	# Defaults for hands the player hasn't set: Nintendo Joy-Cons by their (L)/(R) name.
	for h in HANDS:
		if not str(manual[h]).is_empty():
			continue
		for dev: int in _sorted_devices():
			var i := devices[dev] as Dictionary
			if has_motion(dev) and ControllerProfile.is_nintendo(i) and ControllerProfile.hand_hint_of(i) == h \
					and not dev in assigned.values():
				assigned[h] = dev
				break
	if before != assigned:
		assignment_changed.emit()


## Device ids sorted for display: Nintendo first, then motion-capable, then the rest.
func _sorted_devices() -> Array[int]:
	var ids: Array[int] = []
	for dev: int in devices:
		ids.append(dev)
	ids.sort_custom(func(a: int, b: int) -> bool:
		return _rank(a) < _rank(b) or (_rank(a) == _rank(b) and a < b))
	return ids


func _rank(dev: int) -> int:
	if ControllerProfile.is_nintendo(devices[dev] as Dictionary) and has_motion(dev):
		return 0
	return 1 if has_motion(dev) else 2


func sorted_devices() -> Array[int]:
	return _sorted_devices()


## Assign a device to a hand. Devices without motion sensors can't drive a saber.
## One device may drive both hands (one-saber maps).
func assign(hand: String, device: int) -> bool:
	if not hand in HANDS or not devices.has(device) or not has_motion(device):
		return false
	manual[hand] = key_of(device)
	_resolve()
	save_config()
	return true


func swap_hands() -> void:
	var l := device_for_hand("L")
	var r := device_for_hand("R")
	manual["L"] = key_of(r) if r >= 0 else ""
	manual["R"] = key_of(l) if l >= 0 else ""
	_resolve()
	save_config()


func reset_to_defaults() -> void:
	manual = {"L": "", "R": ""}
	_resolve()
	save_config()


func save_profile(device: int) -> void:
	profiles[key_of(device)] = profile_of(device)
	save_config()


func load_config() -> void:
	var cfg := ConfigFile.new()
	manual = {"L": "", "R": ""}
	profiles.clear()
	if config_path.is_empty() or cfg.load(config_path) != OK:
		return
	var version := int(cfg.get_value("meta", "version", 1))
	for h in HANDS:
		manual[h] = str(cfg.get_value("assignment", h, ""))
	for section in cfg.get_sections():
		if section.begins_with("device:"):
			var k := section.trim_prefix("device:")
			var d := {}
			for field in cfg.get_section_keys(section):
				d[field] = cfg.get_value(section, field)
			var p := ControllerProfile.from_dict(k, d)
			if version < 3:
				p.blade_axis = Vector3.ZERO  # wrong before v3; profile_of() restores the default
				p.roles = {}
			profiles[k] = p


func save_config() -> void:
	if config_path.is_empty():
		return
	var cfg := ConfigFile.new()
	cfg.set_value("meta", "version", CONFIG_VERSION)
	for h in HANDS:
		cfg.set_value("assignment", h, manual[h])
	for k: String in profiles:
		var d := (profiles[k] as ControllerProfile).to_dict()
		for field: String in d:
			cfg.set_value("device:" + k, field, d[field])
	var err := cfg.save(config_path)
	if err != OK:
		push_warning("ControllerRegistry: could not save %s (%s)" % [config_path, error_string(err)])
