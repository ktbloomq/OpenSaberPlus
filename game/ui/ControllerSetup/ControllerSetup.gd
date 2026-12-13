# Controller setup screen (docs/TV_MODE_PLAN.md §2.1a). A 2D overlay on the main window, not a 3D
# panel: it has to work before any controller is assigned, so it uses keyboard/mouse and standard
# ui_* focus navigation (joypad D-pad/stick + A), never the saber laser.
extends CanvasLayer
class_name ControllerSetup

signal closed

const METER_MAX := 12.0  # rad/s for a full gyro meter

var registry: ControllerRegistry

var _list: VBoxContainer
var _status: Label
var _warning: Label
var _mode: OptionButton
var _buttons: Array[Button] = []
var _rows: Dictionary = {}       # device -> {meter, slot, rate}
var _rate_counts: Dictionary = {}
var _last_gyro: Dictionary = {}
var _rate_window_start := 0
var _rates: Dictionary = {}
var _capture_hand := ""          # "L"/"R" while waiting for a button press
var done_button: Button

const HELP := "Close: Done, Esc, F2, or − / + on a Joy-Con.   Recenter: point a Joy-Con at the screen and press Home (right) or Capture (left), or hold its stick in for half a second. One buzz = done, two short buzzes = point it more at the screen. ZL/ZR click in menus; − / + pause in songs."
var _busy := false


func _ready() -> void:
	layer = 50
	if registry == null:
		registry = get_node("/root/Controllers") as ControllerRegistry
	_build()
	registry.devices_changed.connect(_rebuild_rows)
	registry.assignment_changed.connect(_update_slots)
	_rebuild_rows()
	_rate_window_start = Time.get_ticks_usec()
	_buttons[0].grab_focus.call_deferred()


func _build() -> void:
	# Full-window layout so nothing can end up off-screen, whatever the window size.
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	var outer := MarginContainer.new()
	outer.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		outer.add_theme_constant_override("margin_" + side, 24)
	root.add_child(outer)
	var panel := PanelContainer.new()
	outer.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	panel.add_child(margin)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	margin.add_child(v)

	var title := Label.new()
	title.text = "Controllers"
	title.add_theme_font_size_override("font_size", 24)
	v.add_child(title)

	_warning = Label.new()
	_warning.modulate = Color(1, 0.75, 0.3)
	_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_warning.text = "The two Joy-Cons are merged into one device, so only one gyro works. Quit and start the game with ./run-tv.sh."
	v.add_child(_warning)

	# Middle part scrolls if the window is small; the buttons below always stay visible.
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var middle := VBoxContainer.new()
	middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(middle)
	_list = VBoxContainer.new()
	middle.add_child(_list)

	var mode_row := HBoxContainer.new()
	var mode_label := Label.new()
	mode_label.text = "Saber input:"
	mode_row.add_child(mode_label)
	_mode = OptionButton.new()
	for m in ["Automatic", "Motion controllers", "Keyboard and mouse"]:
		_mode.add_item(m)
	_mode.selected = maxi(0, Array(Settings.INPUT_MODES).find(Settings.input_mode))
	_mode.item_selected.connect(func(i: int) -> void:
		Settings.input_mode = Settings.INPUT_MODES[i]
		Settings.save())
	mode_row.add_child(_mode)
	middle.add_child(mode_row)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.text = HELP
	middle.add_child(_status)

	var grid := GridContainer.new()
	grid.columns = 4
	v.add_child(grid)
	_add_button(grid, "Recenter (aim)…", _recenter_countdown)
	_add_button(grid, "Assign left…", func() -> void: _start_capture("L"))
	_add_button(grid, "Assign right…", func() -> void: _start_capture("R"))
	_add_button(grid, "Swap hands", func() -> void: registry.swap_hands())
	_add_button(grid, "Calibrate gyro…", _calibrate_gyro)
	_add_button(grid, "Calibrate aim…", _calibrate_aim)
	_add_button(grid, "Reset to defaults", func() -> void: registry.reset_to_defaults())
	_add_button(grid, "Done", close)
	done_button = _buttons[_buttons.size() - 1]


func _add_button(parent: Control, text: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	parent.add_child(b)
	_buttons.append(b)


func _rebuild_rows() -> void:
	for c in _list.get_children():
		c.queue_free()
	_rows.clear()
	_warning.visible = registry.merged_joycons_detected()
	if registry.devices.is_empty():
		var none := Label.new()
		none.text = "No controllers found. Pair the Joy-Cons over Bluetooth, then they appear here."
		_list.add_child(none)
	for dev in registry.sorted_devices():
		var info := registry.devices[dev] as Dictionary
		var row := HBoxContainer.new()
		var slot := Label.new()
		slot.custom_minimum_size.x = 70
		row.add_child(slot)
		var name_label := Label.new()
		name_label.custom_minimum_size.x = 330
		name_label.clip_text = true
		name_label.text = "%s  [%04x:%04x]" % [info.get("name", "?"), int(info.get("vendor", 0)), int(info.get("product", 0))]
		row.add_child(name_label)
		var badge := Label.new()
		badge.custom_minimum_size.x = 110
		row.add_child(badge)
		var meter := ProgressBar.new()
		meter.custom_minimum_size = Vector2(120, 16)
		meter.max_value = METER_MAX
		meter.show_percentage = false
		row.add_child(meter)
		if not registry.has_motion(dev):
			row.modulate = Color(1, 1, 1, 0.45)
			badge.text = "no motion"
			meter.visible = false
		_list.add_child(row)
		_rows[dev] = {"slot": slot, "badge": badge, "meter": meter}
	_update_slots()


func _update_slots() -> void:
	for dev: int in _rows:
		var h := registry.hand_of_device(dev)
		var both := registry.device_for_hand("L") == dev and registry.device_for_hand("R") == dev
		((_rows[dev] as Dictionary)["slot"] as Label).text = "BOTH" if both else ("LEFT" if h == "L" else ("RIGHT" if h == "R" else "—"))


func _process(_dt: float) -> void:
	var now := Time.get_ticks_usec()
	for dev: int in _rows:
		if not registry.has_motion(dev):
			continue
		var g := registry.source.gyro(dev)
		((_rows[dev] as Dictionary)["meter"] as ProgressBar).value = g.length()
		if g != _last_gyro.get(dev, Vector3.INF):
			_last_gyro[dev] = g
			_rate_counts[dev] = int(_rate_counts.get(dev, 0)) + 1
	if now - _rate_window_start > 1_000_000:
		var span := (now - _rate_window_start) / 1e6
		for dev: int in _rows:
			if registry.has_motion(dev):
				((_rows[dev] as Dictionary)["badge"] as Label).text = "motion %d Hz" % roundi(int(_rate_counts.get(dev, 0)) / span)
		_rate_counts.clear()
		_rate_window_start = now


func _start_capture(hand: String) -> void:
	_capture_hand = hand
	_status.text = "Press any button on the controller for your %s hand (Esc cancels)." % ("LEFT" if hand == "L" else "RIGHT")


func _input(event: InputEvent) -> void:
	if not _capture_hand.is_empty():
		if event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
			_capture_hand = ""
			_status.text = "Cancelled."
			get_viewport().set_input_as_handled()
		elif event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed:
			var dev := event.device
			var ok := registry.assign(_capture_hand, dev)
			_status.text = ("%s hand: %s" % ["Left" if _capture_hand == "L" else "Right", registry.devices[dev]["name"]]) if ok \
				else "That device has no motion sensors, so it can't be a saber."
			if ok:
				registry.source.vibrate(dev, 0.5, 0.5, 0.15)
			_capture_hand = ""
			get_viewport().set_input_as_handled()
		return
	if event.is_echo():
		return
	var key := event as InputEventKey
	if (key and key.pressed and key.keycode in [KEY_ESCAPE, KEY_F2]) or event.is_action_pressed(&"pause"):
		get_viewport().set_input_as_handled()
		close()


func _motion_devices() -> Array[int]:
	var out: Array[int] = []
	for dev: int in registry.devices:
		if registry.has_motion(dev):
			out.append(dev)
	return out


func _calibrate_gyro() -> void:
	if _busy:
		return
	_busy = true
	_status.text = "Put the controllers down on a table and don't touch them…"
	await get_tree().create_timer(2.0).timeout
	var devs := _motion_devices()
	for dev in devs:
		registry.source.start_calibration(dev)
	_status.text = "Calibrating… keep them still."
	await get_tree().create_timer(3.0).timeout
	for dev in devs:
		registry.source.stop_calibration(dev)
		registry.profile_of(dev).gyro_calibration = registry.source.get_calibration(dev)
		registry.save_profile(dev)
	_status.text = "Gyro calibrated for %d controller(s)." % devs.size()
	_busy = false


## "Point both at the screen and keep still": gravity tells which device axis is up, so the blade
## axis is made exactly level (perpendicular to it), then both hands are recentered.
func _calibrate_aim() -> void:
	if _busy:
		return
	_busy = true
	var devs: Array[int] = []
	for h in ControllerRegistry.HANDS:
		var dev := registry.device_for_hand(h)
		if dev >= 0 and not dev in devs:
			devs.append(dev)
	for n in [3, 2, 1]:
		_status.text = "Point both controllers at the middle of the screen, the way you hold them to play, and keep still… %d" % n
		await get_tree().create_timer(1.0).timeout
	var sums: Dictionary = {}
	var t_end := Time.get_ticks_msec() + 700
	while Time.get_ticks_msec() < t_end:
		for dev in devs:
			sums[dev] = (sums.get(dev, Vector3.ZERO) as Vector3) + registry.source.accel(dev)
		await get_tree().process_frame
	for dev in devs:
		var p := registry.profile_of(dev)
		p.blade_axis = level_blade(p.blade_axis, sums.get(dev, Vector3.ZERO) as Vector3)
		registry.save_profile(dev)
	_status.text = "Aim saved."
	_busy = false
	_recenter_now()


## Remove the vertical part of the blade axis. accel_sum is along gravity in the device frame
## (Godot's accelerometer points down at rest); the sign doesn't matter here.
static func level_blade(blade: Vector3, accel_sum: Vector3) -> Vector3:
	if accel_sum.length() < 1e-3:
		return blade
	var up := -accel_sum.normalized()
	var flat := blade - up * blade.dot(up)
	return flat.normalized() if flat.length() > 0.3 else blade


func _recenter_countdown() -> void:
	if _busy:
		return
	_busy = true
	for n in [3, 2, 1]:
		_status.text = "Point both controllers at the middle of the screen… %d" % n
		await get_tree().create_timer(1.0).timeout
	_busy = false
	_recenter_now()


func _recenter_now() -> void:
	var game := GlobalReferences.main_game_scene as BeepSaber_Game
	var done: PackedStringArray = []
	if game:
		for m: MotionSaberInput in [game.left_motion, game.right_motion]:
			if m and m.device() >= 0 and m.recenter():
				done.append("left" if m.hand == "L" else "right")
				m.rumble(0.4, 0.15)
	_status.text = ("Recentered: %s." % ", ".join(done)) if not done.is_empty() \
		else "Couldn't recenter: point the controllers at the screen (not straight up) and try again."


func close() -> void:
	closed.emit()
	queue_free()
