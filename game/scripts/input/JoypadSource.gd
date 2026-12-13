# Where motion-controller data comes from. The base class reads the live Godot Input singleton;
# TraceJoypadSource replays a tools/joycon_probe recording, and tests use fakes. Keeping all device
# access behind this lets the registry and MotionSaberInput run headless.
extends RefCounted
class_name JoypadSource

signal connection_changed(device: int, connected: bool)

const NINTENDO_VENDOR := 0x057E


## Start forwarding hot-plug events (live source only).
func start() -> void:
	if not Input.joy_connection_changed.is_connected(_on_joy_connection_changed):
		Input.joy_connection_changed.connect(_on_joy_connection_changed)


func _on_joy_connection_changed(device: int, connected: bool) -> void:
	connection_changed.emit(device, connected)


func now_usec() -> int:
	return Time.get_ticks_usec()


func devices() -> Array[int]:
	var out: Array[int] = []
	for d: int in Input.get_connected_joypads():
		out.append(d)
	return out


## {name, guid, serial, vendor, product, motion, vibration}
func info(device: int) -> Dictionary:
	var ji := Input.get_joy_info(device)
	return {
		"name": Input.get_joy_name(device),
		"guid": Input.get_joy_guid(device),
		"serial": str(ji.get("serial_number", "")),
		"vendor": int(str(ji.get("vendor_id", "0"))),
		"product": int(str(ji.get("product_id", "0"))),
		"motion": Input.has_joy_motion_sensors(device),
		"vibration": Input.has_joy_vibration(device),
	}


func enable_motion(device: int) -> void:
	if Input.has_joy_motion_sensors(device) and not Input.is_joy_motion_sensors_enabled(device):
		Input.set_joy_motion_sensors_enabled(device, true)


func gyro(device: int) -> Vector3:
	return Input.get_joy_gyroscope(device)


func accel(device: int) -> Vector3:
	return Input.get_joy_accelerometer(device)


func button(device: int, index: int) -> bool:
	return Input.is_joy_button_pressed(device, index as JoyButton)


func axis(device: int, index: int) -> float:
	return Input.get_joy_axis(device, index as JoyAxis)


func vibrate(device: int, weak: float, strong: float, duration: float) -> void:
	Input.start_joy_vibration(device, weak, strong, duration)


func start_calibration(device: int) -> void:
	Input.start_joy_motion_sensors_calibration(device)


func stop_calibration(device: int) -> void:
	if Input.is_joy_motion_sensors_calibrating(device):
		Input.stop_joy_motion_sensors_calibration(device)


func get_calibration(device: int) -> Dictionary:
	return Input.get_joy_motion_sensors_calibration(device)


func set_calibration(device: int, calibration: Dictionary) -> void:
	if not calibration.is_empty():
		Input.set_joy_motion_sensors_calibration(device, calibration)
