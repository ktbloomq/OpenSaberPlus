## Joy-Con probe (Phase 0 of docs/TV_MODE_PLAN.md).
##
## Run with ./run.sh (it sets the SDL environment variables). User args come after "--":
##   (none)              interactive dashboard and recorder (needs a window)
##   --report            wait for joypads, measure for a few seconds, print a JSON report line, quit
##   --seconds=N         measurement length for --report (default 3)
##   --self-test         headless: write a synthetic trace, read it back, validate, exit 0/1
##   --out=DIR           where recordings go (default <probe>/recordings)
##   --auto=KEY          press KEY at startup (test hook, e.g. --auto=4 starts the right-hand flick session)
extends Control

const PROBE_VERSION := "0.1.0"
const FLICK_REPS := 5
const FLICK_INTERVAL_USEC := 1_500_000
const COUNT_IN := 4
const STILL_SECONDS := 60
const GRIP_SECONDS := 10
const MAX_AXES := 6 # JOY_AXIS_SDL_MAX
const MAX_BUTTONS := 26 # JOY_BUTTON_SDL_MAX
## Godot JoyButton names (= SDL3 gamepad layout, positional face buttons).
const BUTTON_NAMES: PackedStringArray = ["A/south", "B/east", "X/west", "Y/north", "BACK", "GUIDE", "START",
	"LEFT_STICK", "RIGHT_STICK", "LEFT_SHOULDER", "RIGHT_SHOULDER", "DPAD_UP", "DPAD_DOWN", "DPAD_LEFT",
	"DPAD_RIGHT", "MISC1", "PADDLE1", "PADDLE2", "PADDLE3", "PADDLE4", "TOUCHPAD", "MISC2", "MISC3", "MISC4", "MISC5", "MISC6"]
const AXIS_NAMES: PackedStringArray = ["LX", "LY", "RX", "RY", "TRIG_L", "TRIG_R"]

enum Mode { IDLE, CALIBRATING, TIMED, PROMPTED, FREE }

var out_dir: String = ""
var trace := TraceIO.new()
var mode: Mode = Mode.IDLE
var session_name: String = ""
var session_end_usec: int = 0
var prompts: Array[Dictionary] = [] # {target:int, hand:String, dir:int, shown:bool, fired:bool}
var ticks: Array[int] = []
var last_values: Dictionary = {} # dev -> [gyro, accel, buttons]
var rate_counts: Dictionary = {} # dev -> int (distinct samples in current window)
var rates: Dictionary = {} # dev -> float (last full-second rate)
var rate_window_start: int = 0
var calibration_results: Dictionary = {}
var flash_until_usec: int = 0
var status_msg: String = ""

var _info: RichTextLabel
var _prompt: Label
var _status: Label
var _flash: ColorRect
var _player_tick: AudioStreamPlayer
var _player_go: AudioStreamPlayer


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	out_dir = ProjectSettings.globalize_path("res://recordings")
	for a in args:
		if a.begins_with("--out="):
			out_dir = a.substr(6)
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	for dev in Input.get_connected_joypads():
		_enable_motion(dev)
	if "--self-test" in args:
		var ok := _self_test()
		get_tree().quit(0 if ok else 1)
		return
	if "--report" in args:
		var seconds := 3.0
		for a in args:
			if a.begins_with("--seconds="):
				seconds = float(a.substr(10))
		_run_report(seconds)
		return
	_build_ui()
	rate_window_start = Time.get_ticks_usec()
	for a in args:
		if a.begins_with("--auto="): # test hook: simulate a key press at startup, e.g. --auto=4
			var ev := InputEventKey.new()
			ev.keycode = OS.find_keycode_from_string(a.substr(7))
			ev.pressed = true
			_unhandled_key_input(ev)


# --------------------------------------------------------------------------- devices

func _on_joy_connection_changed(dev: int, connected: bool) -> void:
	if connected:
		_enable_motion(dev)
	else:
		last_values.erase(dev)
	status_msg = "%s device %d (%s)" % ["Connected" if connected else "Disconnected", dev, Input.get_joy_name(dev)]
	if trace.is_open():
		trace.event(Time.get_ticks_usec(), "note", {"text": status_msg, "device": dev, "connected": connected})


func _enable_motion(dev: int) -> void:
	if Input.has_joy_motion_sensors(dev) and not Input.is_joy_motion_sensors_enabled(dev):
		Input.set_joy_motion_sensors_enabled(dev, true)


static func hand_of(dev: int) -> String:
	if not Input.has_joy_motion_sensors(dev):
		return "-" # e.g. keyboards whose media keys SDL exposes as a joystick
	var n := Input.get_joy_name(dev) + " " + str(Input.get_joy_info(dev).get("raw_name", ""))
	if n.contains("(L)") or n.to_lower().contains("left"):
		return "L"
	if n.contains("(R)") or n.to_lower().contains("right"):
		return "R"
	return "?"


func device_report(dev: int) -> Dictionary:
	var info := Input.get_joy_info(dev)
	var clean_info := {}
	for k: Variant in info.keys():
		clean_info[str(k)] = str(info[k])
	return {
		"id": dev,
		"name": Input.get_joy_name(dev),
		"guid": Input.get_joy_guid(dev),
		"hand": hand_of(dev),
		"info": clean_info,
		"known": Input.is_joy_known(dev),
		"motion": Input.has_joy_motion_sensors(dev),
		"motion_enabled": Input.is_joy_motion_sensors_enabled(dev),
		"motion_rate_hz": Input.get_joy_motion_sensors_rate(dev),
		"calibrated": Input.is_joy_motion_sensors_calibrated(dev),
		"calibration": _jsonable(Input.get_joy_motion_sensors_calibration(dev)),
		"vibration": Input.has_joy_vibration(dev),
		"observed_rate_hz": rates.get(dev, 0.0),
	}


func environment_report() -> Dictionary:
	var hints := {}
	for k in ["SDL_JOYSTICK_HIDAPI_COMBINE_JOY_CONS", "SDL_JOYSTICK_HIDAPI_VERTICAL_JOY_CONS", "SDL_JOYSTICK_HIDAPI", "SDL_JOYSTICK_HIDAPI_JOY_CONS"]:
		hints[k] = OS.get_environment(k) if OS.has_environment(k) else null
	var devices: Array = []
	for dev in Input.get_connected_joypads():
		devices.append(device_report(dev))
	return {
		"probe_version": PROBE_VERSION,
		"godot": Engine.get_version_info()["string"],
		"os": OS.get_name(),
		"distro": OS.get_distribution_name(),
		"os_version": OS.get_version(),
		"date": Time.get_datetime_string_from_system(true),
		"sdl_hints": hints,
		"audio_output_latency_s": AudioServer.get_output_latency(),
		"devices": devices,
	}


static func _jsonable(v: Variant) -> Variant:
	match typeof(v):
		TYPE_VECTOR3:
			return TraceIO.vec(v as Vector3)
		TYPE_VECTOR2:
			var v2 := v as Vector2
			return [v2.x, v2.y]
		TYPE_DICTIONARY:
			var d := {}
			for k: Variant in (v as Dictionary).keys():
				d[str(k)] = _jsonable((v as Dictionary)[k])
			return d
		TYPE_ARRAY:
			var a: Array = []
			for e: Variant in (v as Array):
				a.append(_jsonable(e))
			return a
	return v


# --------------------------------------------------------------------------- sampling

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	_poll_devices(now)
	if now - rate_window_start >= 1_000_000:
		var span := float(now - rate_window_start) / 1_000_000.0
		for dev: int in rate_counts.keys():
			rates[dev] = float(rate_counts[dev]) / span
		rate_counts.clear()
		rate_window_start = now
	_update_session(now)
	if _info != null:
		_update_ui(now)


func _poll_devices(now: int) -> void:
	for dev in Input.get_connected_joypads():
		var gyro := Input.get_joy_gyroscope(dev)
		var accel := Input.get_joy_accelerometer(dev)
		var grav := Input.get_joy_gravity(dev)
		var buttons := 0
		for b in MAX_BUTTONS:
			if Input.is_joy_button_pressed(dev, b as JoyButton):
				buttons |= 1 << b
		var axes := PackedFloat32Array()
		axes.resize(MAX_AXES)
		for a in MAX_AXES:
			axes[a] = Input.get_joy_axis(dev, a as JoyAxis)
		var prev: Array = last_values.get(dev, [])
		var sensor_changed: bool = prev.is_empty() or prev[0] != gyro or prev[1] != accel
		var other_changed: bool = prev.is_empty() or prev[2] != buttons or prev[3] != axes
		if sensor_changed:
			rate_counts[dev] = int(rate_counts.get(dev, 0)) + 1
		if sensor_changed or other_changed:
			last_values[dev] = [gyro, accel, buttons, axes]
			if trace.is_open():
				trace.sample(now, dev, gyro, accel, grav, buttons, axes)


# --------------------------------------------------------------------------- sessions

func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_ESCAPE:
			if mode == Mode.IDLE:
				get_tree().quit()
			else:
				_finish_session("aborted")
		KEY_C:
			_start_calibration()
		KEY_1:
			_start_timed("still", STILL_SECONDS, "Put BOTH Joy-Cons flat on a table. Don't touch them.")
		KEY_2:
			_start_timed("grip", GRIP_SECONDS, "Hold both Joy-Cons upright, like sword hilts, pointed at the screen. Stay still.")
		KEY_3:
			_start_flicks("L")
		KEY_4:
			_start_flicks("R")
		KEY_5:
			_start_stream("L")
		KEY_6:
			_start_stream("R")
		KEY_7:
			if mode == Mode.FREE:
				_finish_session("done")
			elif mode == Mode.IDLE:
				_start_session("free")
				mode = Mode.FREE
				_prompt.text = "Free recording. Press 7 to stop."
		KEY_V:
			_vibrate_all()


func _start_session(p_name: String) -> bool:
	if mode != Mode.IDLE:
		return false
	session_name = p_name
	var stamp := Time.get_datetime_string_from_system(false).replace(":", "").replace("-", "").replace("T", "_")
	var p := out_dir.path_join("%s_%s.jsonl" % [stamp, p_name])
	var header := environment_report()
	header["session"] = p_name
	header["calibration_results"] = calibration_results
	var err := trace.open(p, header)
	if err != OK:
		status_msg = "Could not open %s (error %d)" % [p, err]
		return false
	status_msg = "Recording to " + p
	print(status_msg)
	return true


func _finish_session(result: String) -> void:
	if trace.is_open():
		trace.event(Time.get_ticks_usec(), "phase", {"phase": "end", "result": result})
		var obs := {}
		for dev: int in rates.keys():
			obs[str(dev)] = rates[dev]
		trace.close({"result": result, "observed_rate_hz": obs, "session": session_name})
		status_msg = "Saved %s (%s)" % [trace.path, result]
		print(status_msg)
		_refresh_files()
	mode = Mode.IDLE
	prompts.clear()
	ticks.clear()
	if _prompt != null:
		_prompt.text = "Ready"


func _start_timed(p_name: String, seconds: int, instruction: String) -> void:
	if not _start_session(p_name):
		return
	mode = Mode.TIMED
	session_end_usec = Time.get_ticks_usec() + seconds * 1_000_000
	_prompt.text = instruction
	trace.event(Time.get_ticks_usec(), "phase", {"phase": "start", "instruction": instruction, "seconds": seconds})


func _start_flicks(hand: String) -> void:
	var dirs: Array[int] = []
	for rep in FLICK_REPS:
		for d in 8:
			dirs.append(d)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234 + (0 if hand == "L" else 1)
	for i in range(dirs.size() - 1, 0, -1): # deterministic Fisher-Yates
		var j := rng.randi_range(0, i)
		var tmp := dirs[i]
		dirs[i] = dirs[j]
		dirs[j] = tmp
	_schedule("flicks_" + hand, hand, dirs, FLICK_INTERVAL_USEC)


func _start_stream(hand: String) -> void:
	# 16 alternating down/up at 2 per second, a short gap, then 16 at 4 per second.
	if not _start_session("stream_" + hand):
		return
	var now := Time.get_ticks_usec()
	var t := now + 2_000_000
	_add_count_in(t, 500_000)
	for i in 16:
		prompts.append({"target": t + i * 500_000, "hand": hand, "dir": 1 if i % 2 == 0 else 0, "shown": false, "fired": false})
	t += 16 * 500_000 + 2_000_000
	_add_count_in(t, 250_000)
	for i in 16:
		prompts.append({"target": t + i * 250_000, "hand": hand, "dir": 1 if i % 2 == 0 else 0, "shown": false, "fired": false})
	_begin_prompted("Alternate ↓ ↑ with your %s hand on each high click." % ("LEFT" if hand == "L" else "RIGHT"))


func _schedule(p_name: String, hand: String, dirs: Array[int], interval: int) -> void:
	if not _start_session(p_name):
		return
	var t := Time.get_ticks_usec() + 2_000_000 + COUNT_IN * interval
	_add_count_in(t, interval)
	for i in dirs.size():
		prompts.append({"target": t + i * interval, "hand": hand, "dir": dirs[i], "shown": false, "fired": false})
	_begin_prompted("Flick your %s Joy-Con in the shown direction ON the high click." % ("LEFT" if hand == "L" else "RIGHT"))


func _add_count_in(first_target: int, interval: int) -> void:
	for c in range(COUNT_IN, 0, -1):
		ticks.append(first_target - c * interval)


func _begin_prompted(instruction: String) -> void:
	mode = Mode.PROMPTED
	_prompt.text = instruction
	trace.event(Time.get_ticks_usec(), "phase", {"phase": "start", "instruction": instruction, "prompts": prompts.size()})


func _update_session(now: int) -> void:
	match mode:
		Mode.TIMED:
			var left := (session_end_usec - now) / 1_000_000
			if _status != null:
				_status.text = "%s: %d s left" % [session_name, left]
			if now >= session_end_usec:
				_finish_session("done")
		Mode.PROMPTED:
			while not ticks.is_empty() and now >= ticks[0]:
				_player_tick.play()
				trace.event(ticks[0], "tick", {"late_usec": now - ticks[0]})
				ticks.pop_front()
			var lead := 700_000
			for p in prompts:
				var target: int = p["target"]
				if not p["shown"] and now >= target - lead:
					p["shown"] = true
					_prompt.text = "%s  %s" % [p["hand"], TraceIO.DIR_ARROWS[int(p["dir"])]]
					_prompt.modulate = Color(0.7, 0.7, 0.7)
				if not p["fired"] and now >= target:
					p["fired"] = true
					_player_go.play()
					_prompt.modulate = Color(1, 1, 1)
					flash_until_usec = now + 120_000
					trace.event(target, "prompt", {"hand": p["hand"], "dir": p["dir"], "dir_name": TraceIO.DIR_NAMES[int(p["dir"])], "target": target, "late_usec": now - target})
			if not prompts.is_empty() and prompts.back()["fired"] and now > int(prompts.back()["target"]) + 1_500_000:
				_finish_session("done")
		Mode.CALIBRATING:
			if now >= session_end_usec:
				for dev in Input.get_connected_joypads():
					if Input.is_joy_motion_sensors_calibrating(dev):
						Input.stop_joy_motion_sensors_calibration(dev)
					calibration_results[str(dev)] = _jsonable(Input.get_joy_motion_sensors_calibration(dev))
				mode = Mode.IDLE
				_prompt.text = "Calibrated. Ready"
				status_msg = "Calibration: " + JSON.stringify(calibration_results)


func _start_calibration() -> void:
	if mode != Mode.IDLE:
		return
	var any := false
	for dev in Input.get_connected_joypads():
		if Input.has_joy_motion_sensors(dev):
			Input.start_joy_motion_sensors_calibration(dev)
			any = true
	if not any:
		status_msg = "No joypads with motion sensors to calibrate."
		return
	mode = Mode.CALIBRATING
	session_end_usec = Time.get_ticks_usec() + 3_000_000
	_prompt.text = "Calibrating: keep both Joy-Cons flat and still (3 s)"


func _vibrate_all() -> void:
	var delay := 0.0
	for dev in Input.get_connected_joypads():
		get_tree().create_timer(delay).timeout.connect(func() -> void:
			Input.start_joy_vibration(dev, 0.6, 0.6, 0.4)
			status_msg = "Vibrating device %d (%s, hand %s)" % [dev, Input.get_joy_name(dev), hand_of(dev)])
		delay += 1.0


# --------------------------------------------------------------------------- report / self-test

func _run_report(seconds: float) -> void:
	# Let SDL enumerate devices and deliver a few sensor packets before measuring.
	await get_tree().create_timer(1.5).timeout
	for dev in Input.get_connected_joypads():
		_enable_motion(dev)
	rate_counts.clear()
	rate_window_start = Time.get_ticks_usec()
	var start := rate_window_start
	var totals := {}
	while Time.get_ticks_usec() - start < int(seconds * 1_000_000):
		await get_tree().process_frame
		for dev: int in rate_counts.keys():
			totals[dev] = int(totals.get(dev, 0)) + int(rate_counts[dev])
		rate_counts.clear()
	var span := float(Time.get_ticks_usec() - start) / 1_000_000.0
	for dev: int in totals.keys():
		rates[dev] = float(totals[dev]) / span
	var rep := environment_report()
	rep["measure_seconds"] = span
	rep["frames_per_second"] = Engine.get_frames_per_second()
	print("PROBE_REPORT " + JSON.stringify(rep))
	get_tree().quit(0)


## Writes a synthetic trace with known flicks, reads it back and checks it. Used by selftest.sh / CI.
func _self_test() -> bool:
	var p := out_dir.path_join("selftest.jsonl")
	var header := environment_report()
	header["session"] = "selftest"
	header["devices"] = [{"id": 0, "name": "Synthetic Joy-Con (R)", "hand": "R", "motion": true}]
	var w := TraceIO.new()
	if w.open(p, header) != OK:
		push_error("self-test: cannot open " + p)
		return false
	# 200 Hz synthetic stream, 6 s. A 120 ms half-sine flick (10 rad/s peak) on a direction-dependent
	# gyro axis at each prompt. Same axis convention analyze.py's synthetic check expects.
	var dir_axes := {0: Vector3(-1, 0, 0), 1: Vector3(1, 0, 0), 2: Vector3(0, 0, 1), 3: Vector3(0, 0, -1)}
	var targets := {1_000_000: 1, 2_000_000: 0, 3_000_000: 2, 4_000_000: 3, 5_000_000: 1}
	for t_us: int in targets.keys():
		w.event(t_us, "prompt", {"hand": "R", "dir": targets[t_us], "dir_name": TraceIO.DIR_NAMES[int(targets[t_us])], "target": t_us})
	var axes := PackedFloat32Array([0, 0, 0, 0, 0, 0])
	var n := 0
	for i in 1200:
		var t := i * 5000
		var g := Vector3.ZERO
		for t_us: int in targets.keys():
			var dt := t - t_us
			if dt > -60_000 and dt < 60_000:
				g += (dir_axes[targets[t_us]] as Vector3) * 10.0 * cos(PI * float(dt) / 120_000.0)
		# Small deterministic sensor noise so consecutive samples differ, as real ones do.
		var noise := Vector3(sin(i * 1.7), sin(i * 2.3), sin(i * 3.1)) * 0.002
		w.sample(t, 0, g + noise, Vector3(0, -9.81, 0) + noise, Vector3(0, -9.81, 0), 0, axes)
		n += 1
	w.close({"result": "done", "synthetic": true})
	var r := TraceIO.read(p)
	var ok := true
	ok = _check(r["errors"] == 0, "no parse errors") and ok
	ok = _check((r["header"] as Dictionary).get("format") == TraceIO.FORMAT_VERSION, "header format") and ok
	ok = _check((r["samples"] as Array).size() == n, "sample count %d" % (r["samples"] as Array).size()) and ok
	ok = _check((r["events"] as Array).size() == targets.size(), "event count") and ok
	ok = _check(not (r["summary"] as Dictionary).is_empty(), "summary present") and ok
	var peak := 0.0
	for s: Dictionary in r["samples"]:
		peak = maxf(peak, TraceIO.to_vec3(s["g"]).length())
	ok = _check(absf(peak - 10.0) < 0.1, "peak gyro %.3f" % peak) and ok
	var env := environment_report()
	print("SELFTEST_ENV " + JSON.stringify(env))
	print("SELFTEST %s %s" % ["PASS" if ok else "FAIL", p])
	return ok


func _check(cond: bool, what: String) -> bool:
	print("  [%s] %s" % ["ok" if cond else "FAIL", what])
	return cond


# --------------------------------------------------------------------------- UI

const SESSIONS := [
	[KEY_C, "C", "Calibrate gyros", "Both Joy-Cons flat on a table, 3 s. Do this first."],
	[KEY_1, "1", "Still (60 s)", "Both Joy-Cons flat on the table, hands off."],
	[KEY_2, "2", "Grip (10 s)", "Hold both upright like sword hilts, pointed at the screen. Stay still."],
	[KEY_3, "3", "Flicks, LEFT hand (~70 s)", "Flick in the arrow's direction ON the high click. 40 prompts."],
	[KEY_4, "4", "Flicks, RIGHT hand (~70 s)", "Same, right hand."],
	[KEY_5, "5", "Down/up stream, LEFT (~16 s)", "Alternate down/up on each high click; 2/s, then 4/s."],
	[KEY_6, "6", "Down/up stream, RIGHT (~16 s)", "Same, right hand."],
	[KEY_7, "7", "Free recording (start/stop)", "Anything else you want to capture."],
	[KEY_V, "V", "Vibrate each controller", "Buzzes each device in turn, to check the hand labels."],
]

var _files: Label
var _buttons: Array[Button] = []


func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_flash = ColorRect.new()
	_flash.color = Color(0.1, 0.1, 0.12)
	_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_flash)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	add_child(margin)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 24)
	margin.add_child(cols)

	# Left column: the recording sessions, as buttons (the number keys do the same).
	var menu := VBoxContainer.new()
	menu.custom_minimum_size = Vector2(430, 0)
	cols.add_child(menu)
	var title := Label.new()
	title.text = "Joy-Con probe %s\nRecording sessions (click or press the key):" % PROBE_VERSION
	menu.add_child(title)
	for s: Array in SESSIONS:
		var b := Button.new()
		b.text = "[%s]  %s" % [s[1], s[2]]
		b.tooltip_text = s[3]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE # keep keys going to the session shortcuts
		var key: int = s[0]
		b.pressed.connect(func() -> void: _press_key(key))
		menu.add_child(b)
		_buttons.append(b)
	var esc := Label.new()
	esc.text = "Esc: abort the current session / quit"
	menu.add_child(esc)
	var where := Label.new()
	where.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	where.text = "Recordings are saved as .jsonl files in:\n" + out_dir
	menu.add_child(where)
	var open_btn := Button.new()
	open_btn.text = "Open recordings folder"
	open_btn.focus_mode = Control.FOCUS_NONE
	open_btn.pressed.connect(func() -> void:
		DirAccess.make_dir_recursive_absolute(out_dir)
		OS.shell_open(out_dir))
	menu.add_child(open_btn)
	_files = Label.new()
	_files.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	menu.add_child(_files)
	_refresh_files()

	# Right column: live devices, prompt, status.
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 12)
	cols.add_child(box)
	_info = RichTextLabel.new()
	_info.custom_minimum_size = Vector2(0, 360)
	_info.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_info.bbcode_enabled = true
	_info.add_theme_font_size_override("normal_font_size", 18)
	box.add_child(_info)
	_prompt = Label.new()
	_prompt.text = "Ready"
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_prompt.add_theme_font_size_override("font_size", 64)
	_prompt.custom_minimum_size = Vector2(0, 200)
	box.add_child(_prompt)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)
	_player_tick = _make_click(900.0)
	_player_go = _make_click(1800.0)


func _press_key(key: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = key as Key
	ev.pressed = true
	_unhandled_key_input(ev)


func _refresh_files() -> void:
	if _files == null:
		return
	var names: PackedStringArray = []
	if DirAccess.dir_exists_absolute(out_dir):
		for f in DirAccess.get_files_at(out_dir):
			if f.ends_with(".jsonl"):
				names.append(f)
	names.sort()
	_files.text = "Saved so far (%d):\n%s" % [names.size(), "\n".join(names) if not names.is_empty() else "(none yet)"]


func _make_click(freq: float) -> AudioStreamPlayer:
	var rate := 44100
	var n := int(rate * 0.04)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var env := 1.0 - float(i) / float(n)
		var s := int(clampf(sin(TAU * freq * float(i) / float(rate)) * env * 0.8, -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 2, s)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	var p := AudioStreamPlayer.new()
	p.stream = wav
	add_child(p)
	return p


func _update_ui(now: int) -> void:
	_flash.color = Color(0.35, 0.3, 0.1) if now < flash_until_usec else Color(0.1, 0.1, 0.12)
	var lines: PackedStringArray = []
	var hint := OS.get_environment("SDL_JOYSTICK_HIDAPI_COMBINE_JOY_CONS")
	lines.append("Godot %s | SDL combine hint=%s | recordings: %s" % [Engine.get_version_info()["string"], hint if hint != "" else "(unset)", out_dir])
	var devs := Input.get_connected_joypads()
	if devs.is_empty():
		lines.append("[color=orange]No joypads connected.[/color] Pair the Joy-Cons over Bluetooth, then check ./diagnose.sh")
	for dev in devs:
		var g := Input.get_joy_gyroscope(dev)
		var a := Input.get_joy_accelerometer(dev)
		var gr := Input.get_joy_gravity(dev)
		var pressed: PackedStringArray = []
		for b in MAX_BUTTONS:
			if Input.is_joy_button_pressed(dev, b as JoyButton):
				pressed.append("%d %s" % [b, BUTTON_NAMES[b]])
		var ax: PackedStringArray = []
		for i in MAX_AXES:
			ax.append("%s %+.2f" % [AXIS_NAMES[i], Input.get_joy_axis(dev, i as JoyAxis)])
		var motion := Input.has_joy_motion_sensors(dev)
		lines.append("[b]#%d %s[/b]  hand=%s  motion=%s  rate=%.0f Hz (SDL says %.0f)  vib=%s  calibrated=%s" % [
			dev, Input.get_joy_name(dev), hand_of(dev),
			"[color=lime]yes[/color]" if motion else "[color=red]NO[/color]",
			rates.get(dev, 0.0), Input.get_joy_motion_sensors_rate(dev), Input.has_joy_vibration(dev), Input.is_joy_motion_sensors_calibrated(dev)])
		lines.append("    gyro deg/s  %+7.1f %+7.1f %+7.1f   |w|=%6.1f" % [rad_to_deg(g.x), rad_to_deg(g.y), rad_to_deg(g.z), rad_to_deg(g.length())])
		lines.append("    accel m/s²  %+6.2f %+6.2f %+6.2f   gravity %+6.2f %+6.2f %+6.2f" % [a.x, a.y, a.z, gr.x, gr.y, gr.z])
		lines.append("    buttons [%s]   axes %s" % [", ".join(pressed), " ".join(ax)])
	_info.text = "\n".join(lines)
	for b in _buttons:
		b.disabled = mode != Mode.IDLE and not (mode == Mode.FREE and b.text.begins_with("[7]"))
	if mode == Mode.IDLE or mode == Mode.FREE:
		_status.text = status_msg
