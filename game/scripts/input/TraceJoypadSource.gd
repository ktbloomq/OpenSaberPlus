# Replays a tools/joycon_probe JSONL recording (format 1) as if the devices were connected.
# Time is driven explicitly with advance()/seek(), or follows the wall clock when realtime = true.
extends JoypadSource
class_name TraceJoypadSource

var header: Dictionary = {}
var _rows: Dictionary = {}     # device -> Array of [t, gyro, accel, buttons, axes]
var _cursor: Dictionary = {}   # device -> index of the current row
var t_start := 0
var t_end := 0
var t := 0
var realtime := false
var _wall_start := 0


func start() -> void:
	pass  # no live Input hookup


static func load_file(path: String) -> TraceJoypadSource:
	var src := TraceJoypadSource.new()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("TraceJoypadSource: cannot open %s" % path)
		return src
	var first := -1
	while not f.eof_reached():
		var line := f.get_line()
		if line.is_empty():
			continue
		var d: Variant = JSON.parse_string(line)
		if not d is Dictionary:
			continue
		var row := d as Dictionary
		match str(row.get("type", "")):
			"header":
				src.header = row
			"s":
				var dev := int(row["d"])
				var ts := int(row["t"])
				if first < 0 or ts < first:
					first = ts
				src.t_end = maxi(src.t_end, ts)
				if not src._rows.has(dev):
					src._rows[dev] = []
				(src._rows[dev] as Array).append([ts, _v3(row["g"]), _v3(row["a"]), int(row.get("b", 0)),
					row.get("ax", [])])
	for dev: int in src._rows:
		(src._rows[dev] as Array).sort_custom(func(x: Array, y: Array) -> bool: return int(x[0]) < int(y[0]))
		src._cursor[dev] = 0
	src.t_start = maxi(first, 0)
	src.t = src.t_start
	return src


static func _v3(a: Variant) -> Vector3:
	var arr := a as Array
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))


func start_realtime() -> void:
	realtime = true
	_wall_start = Time.get_ticks_usec()
	seek(t_start)


func now_usec() -> int:
	if realtime:
		seek(t_start + Time.get_ticks_usec() - _wall_start)
	return t


func finished() -> bool:
	return now_usec() >= t_end


func seek(t_usec: int) -> void:
	t = t_usec
	for dev: int in _rows:
		var rows := _rows[dev] as Array
		var i := int(_cursor[dev])
		if i > 0 and int((rows[i] as Array)[0]) > t:
			i = 0
		while i + 1 < rows.size() and int((rows[i + 1] as Array)[0]) <= t:
			i += 1
		_cursor[dev] = i


func advance(dt_usec: int) -> void:
	seek(t + dt_usec)


func _row(device: int) -> Array:
	if not _rows.has(device):
		return []
	var rows := _rows[device] as Array
	var r := rows[int(_cursor[device])] as Array
	return r if int(r[0]) <= t else []


func devices() -> Array[int]:
	var out: Array[int] = []
	for d: Dictionary in header.get("devices", []):
		out.append(int(d["id"]))
	return out


func info(device: int) -> Dictionary:
	for d: Dictionary in header.get("devices", []):
		if int(d["id"]) == device:
			var ji := d.get("info", {}) as Dictionary
			return {
				"name": str(d.get("name", "")),
				"guid": str(d.get("guid", "")),
				"serial": str(ji.get("serial_number", "")),
				"vendor": int(str(ji.get("vendor_id", "0"))),
				"product": int(str(ji.get("product_id", "0"))),
				"motion": bool(d.get("motion", false)),
				"vibration": bool(d.get("vibration", false)),
			}
	return {}


func enable_motion(_device: int) -> void:
	pass


func gyro(device: int) -> Vector3:
	var r := _row(device)
	return r[1] if not r.is_empty() else Vector3.ZERO


func accel(device: int) -> Vector3:
	var r := _row(device)
	return r[2] if not r.is_empty() else Vector3.ZERO


func button(device: int, index: int) -> bool:
	var r := _row(device)
	return not r.is_empty() and (int(r[3]) >> index) & 1 == 1


func axis(device: int, index: int) -> float:
	var r := _row(device)
	if r.is_empty():
		return 0.0
	var ax := r[4] as Array
	return float(ax[index]) if index < ax.size() else 0.0


func vibrate(_device: int, _weak: float, _strong: float, _duration: float) -> void:
	pass


func start_calibration(_device: int) -> void:
	pass


func stop_calibration(_device: int) -> void:
	pass


func get_calibration(_device: int) -> Dictionary:
	return {}


func set_calibration(_device: int, _calibration: Dictionary) -> void:
	pass
