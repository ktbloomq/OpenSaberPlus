## JSONL trace format for Joy-Con / joypad motion recordings (format v1).
##
## One JSON object per line:
##   {"type":"header","format":1, ...metadata, "devices":[{id,name,guid,info,motion,rate,vibration}]}
##   {"type":"s","t":<usec>,"d":<device id>,"g":[x,y,z],"a":[x,y,z],"gr":[x,y,z],"b":<button bitmask>,"ax":[6 floats]}
##        g = Input.get_joy_gyroscope (rad/s), a = get_joy_accelerometer (m/s^2, incl. gravity),
##        gr = get_joy_gravity (m/s^2). Written only when a value changed since the last line
##        for that device, so the line rate approximates the rate of distinct sensor samples Godot sees.
##   {"type":"ev","t":<usec>,"kind":"prompt"|"tick"|"phase"|"note", ...}
##        prompt: {"hand":"L"|"R","dir":0..7,"target":<usec>}  (dir uses Beat Saber cutDirection numbering)
##   {"type":"summary", ...}
##
## Phase 3 will move this file to game/scripts/input/ so ReplaySaberInput can reuse it.
class_name TraceIO
extends RefCounted

const FORMAT_VERSION := 1

## Beat Saber cutDirection numbering. 8 = any (dot).
const DIR_NAMES: PackedStringArray = ["up", "down", "left", "right", "up_left", "up_right", "down_left", "down_right", "any"]
const DIR_ARROWS: PackedStringArray = ["↑", "↓", "←", "→", "↖", "↗", "↙", "↘", "•"]

var path: String = ""
var line_count: int = 0
var _file: FileAccess


func open(p_path: String, header: Dictionary) -> Error:
	var dir := p_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		var err := DirAccess.make_dir_recursive_absolute(dir)
		if err != OK:
			return err
	_file = FileAccess.open(p_path, FileAccess.WRITE)
	if _file == null:
		return FileAccess.get_open_error()
	path = p_path
	var h := header.duplicate(true)
	h["type"] = "header"
	h["format"] = FORMAT_VERSION
	_write(h)
	return OK


func is_open() -> bool:
	return _file != null


func sample(t_usec: int, device: int, gyro: Vector3, accel: Vector3, gravity: Vector3, buttons: int, axes: PackedFloat32Array) -> void:
	var ax: Array = []
	for v in axes:
		ax.append(snappedf(v, 0.0001))
	_write({"type": "s", "t": t_usec, "d": device, "g": vec(gyro), "a": vec(accel), "gr": vec(gravity), "b": buttons, "ax": ax})


func event(t_usec: int, kind: String, data: Dictionary = {}) -> void:
	var e := data.duplicate(true)
	e["type"] = "ev"
	e["t"] = t_usec
	e["kind"] = kind
	_write(e)


func close(summary: Dictionary = {}) -> void:
	if _file == null:
		return
	var s := summary.duplicate(true)
	s["type"] = "summary"
	s["lines"] = line_count + 1
	_write(s)
	_file.close()
	_file = null


static func vec(v: Vector3) -> Array:
	return [snappedf(v.x, 0.00001), snappedf(v.y, 0.00001), snappedf(v.z, 0.00001)]


static func to_vec3(a: Variant) -> Vector3:
	var arr := a as Array
	if arr == null or arr.size() < 3:
		return Vector3.ZERO
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))


## Reads a trace into {"header": Dictionary, "samples": Array, "events": Array, "summary": Dictionary, "errors": int}.
static func read(p_path: String) -> Dictionary:
	var out := {"header": {}, "samples": [], "events": [], "summary": {}, "errors": 0}
	var f := FileAccess.open(p_path, FileAccess.READ)
	if f == null:
		out["errors"] = -1
		return out
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.is_empty():
			continue
		var parsed: Variant = JSON.parse_string(line)
		if not parsed is Dictionary:
			out["errors"] = int(out["errors"]) + 1
			continue
		var d := parsed as Dictionary
		match str(d.get("type", "")):
			"header":
				out["header"] = d
			"s":
				(out["samples"] as Array).append(d)
			"ev":
				(out["events"] as Array).append(d)
			"summary":
				out["summary"] = d
			_:
				out["errors"] = int(out["errors"]) + 1
	return out


func _write(d: Dictionary) -> void:
	if _file == null:
		return
	_file.store_line(JSON.stringify(d))
	line_count += 1
