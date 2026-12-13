# In-memory JoypadSource for tests: devices, sensor values, buttons and axes are set directly.
extends JoypadSource
class_name FakeJoypadSource

var infos: Dictionary = {}      # device -> info dict
var gyros: Dictionary = {}
var accels: Dictionary = {}
var buttons: Dictionary = {}    # device -> {index: bool}
var axes: Dictionary = {}       # device -> {index: float}
var t := 0
var vibrations: Array = []
var calibrations: Dictionary = {}


func start() -> void:
	pass


static func joycon(hand: String, serial: String) -> Dictionary:
	return {"name": "Nintendo Switch Joy-Con (%s)" % hand,
		"guid": "050067007e0500000620000000006801" if hand == "L" else "05006ea07e0500000720000000006802",
		"serial": serial, "vendor": 0x057E, "product": 0x2006 if hand == "L" else 0x2007,
		"motion": true, "vibration": true}


static func keyboard() -> Dictionary:
	return {"name": "Keychron Q13 Max System Control", "guid": "0300984e34340000d008000011010000",
		"serial": "", "vendor": 13364, "product": 2256, "motion": false, "vibration": false}


static func dualsense(serial := "") -> Dictionary:
	return {"name": "PS5 Controller", "guid": "050000004c050000e60c000000810000", "serial": serial,
		"vendor": 0x054C, "product": 0x0CE6, "motion": true, "vibration": true}


func connect_device(dev: int, info_dict: Dictionary) -> void:
	infos[dev] = info_dict
	accels[dev] = Vector3(0, -9.81, 0)  # flat on a table; Godot accel points down (gravity)
	gyros[dev] = Vector3.ZERO
	connection_changed.emit(dev, true)


func disconnect_device(dev: int) -> void:
	infos.erase(dev)
	connection_changed.emit(dev, false)


func now_usec() -> int:
	return t


func devices() -> Array[int]:
	var out: Array[int] = []
	for d: int in infos:
		out.append(d)
	return out


func info(device: int) -> Dictionary:
	return infos.get(device, {}) as Dictionary


func enable_motion(_device: int) -> void:
	pass


func gyro(device: int) -> Vector3:
	return gyros.get(device, Vector3.ZERO) as Vector3


func accel(device: int) -> Vector3:
	return accels.get(device, Vector3.ZERO) as Vector3


func button(device: int, index: int) -> bool:
	return bool((buttons.get(device, {}) as Dictionary).get(index, false))


func axis(device: int, index: int) -> float:
	return float((axes.get(device, {}) as Dictionary).get(index, 0.0))


func set_button(device: int, index: int, down: bool) -> void:
	if not buttons.has(device):
		buttons[device] = {}
	(buttons[device] as Dictionary)[index] = down


func set_axis(device: int, index: int, value: float) -> void:
	if not axes.has(device):
		axes[device] = {}
	(axes[device] as Dictionary)[index] = value


func vibrate(device: int, weak: float, strong: float, duration: float) -> void:
	vibrations.append([device, weak, strong, duration])


func start_calibration(_device: int) -> void:
	pass


func stop_calibration(_device: int) -> void:
	pass


func get_calibration(device: int) -> Dictionary:
	return calibrations.get(device, {}) as Dictionary


func set_calibration(device: int, calibration: Dictionary) -> void:
	calibrations[device] = calibration
