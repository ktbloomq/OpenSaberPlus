# Drives one hand from any motion controller the ControllerRegistry assigned to it (Joy-Con,
# DualSense, ...). docs/TV_MODE_PLAN.md §2.1-2.2.
# Pose: orientation from AttitudeFilter, pivoting around a fixed virtual wrist in front of the
# camera, so the saber and the menu laser point where the controller points.
# Buttons: from the device profile's roles. While a song plays only "pause" is reported; grip
# presses (SL/SR, R) and everything else are ignored.
# Recenter (outside songs): Home (right) / Capture (left), or hold the stick in for 0.5 s, while
# pointing at the screen.
extends SaberInputProvider
class_name MotionSaberInput

const RECENTER_HOLD_USEC := 500_000
const MAX_DT := 0.1

## Virtual wrist position relative to the camera (x is mirrored for the left hand).
var wrist_offset := Vector3(0.22, -0.3, -0.3)

var hand: String
var registry: ControllerRegistry
var filter := AttitudeFilter.new()
## Gesture detector on the same attitude (docs/TV_MODE_PLAN.md §2.3). Its flicks are taken by
## TvPlay while a song plays; outside songs they're discarded.
var detector := FlickDetector.new()

var _device := -1
var _last_gyro := Vector3.INF
var _last_accel := Vector3.INF
var _last_sample_usec := -1
var _recenter_since := -1
var _recentered_this_hold := false
var _recenter_press_down := false
var samples := 0


func _init(which_hand: String, reg: ControllerRegistry) -> void:
	hand = which_hand
	registry = reg


func device() -> int:
	return registry.device_for_hand(hand) if registry else -1


func profile() -> ControllerProfile:
	return registry.profile_of(device())


func is_active() -> bool:
	if vr.inVR or not Settings.input_mode in ["auto", "motion"]:
		return false
	return device() >= 0


## Pull the latest sensor sample into the filter. Safe to call several times per frame: only
## distinct samples are integrated, with the real time between them.
func sample() -> void:
	var dev := device()
	if dev != _device:
		_device = dev
		filter = AttitudeFilter.new()
		detector = FlickDetector.new()
		_last_sample_usec = -1
		samples = 0
	if dev < 0:
		return
	var src := registry.source
	var g := src.gyro(dev)
	var a := src.accel(dev)
	if g == _last_gyro and a == _last_accel:
		return
	var now := src.now_usec()
	var dt := 0.0 if _last_sample_usec < 0 else clampf((now - _last_sample_usec) / 1e6, 0.0, MAX_DT)
	_last_sample_usec = now
	_last_gyro = g
	_last_accel = a
	if a.length() < 1.0 and not filter.initialized:
		return  # no data yet
	var was_initialized := filter.initialized
	filter.step(dt, g, a)
	samples += 1
	if was_initialized:
		detector.feed(now, g, filter)


func blade_world() -> Vector3:
	return filter.world_axis(profile().blade_axis)


func update_pose(h: SaberInput) -> void:
	sample()
	var cam := Transform3D.IDENTITY
	if is_instance_valid(vr.vrCamera) and vr.vrCamera.is_inside_tree():
		cam = vr.vrCamera.global_transform
	var yaw := Basis(Vector3.UP, cam.basis.get_euler().y)
	var off := wrist_offset
	if hand == "L":
		off.x = -off.x
	var rot := Basis(filter.world_q() * AttitudeFilter.hand_to_device(profile().blade_axis, h.pointing_axis()))
	h.global_transform = Transform3D(yaw * rot, cam * off)


func role_pressed(role: String) -> bool:
	var dev := device()
	if dev < 0:
		return false
	var src := registry.source
	for spec: String in profile().specs(role):
		var n := int(spec.substr(1))
		if spec.begins_with("b") and src.button(dev, n):
			return true
		if spec.begins_with("a") and src.axis(dev, n) > 0.5:
			return true
	return false


func read_buttons(h: SaberInput) -> void:
	var pause := role_pressed("pause")
	if h.in_song:
		h.set_raw_buttons(false, false, false, pause)
		_recenter_since = -1
		return
	h.set_raw_buttons(role_pressed("select"), false, false, pause)
	_update_recenter()


func _update_recenter() -> void:
	var now := registry.source.now_usec()
	var press := role_pressed("recenter")
	if press and not _recenter_press_down:
		_do_recenter()
	_recenter_press_down = press
	if role_pressed("recenter_hold"):
		if _recenter_since < 0:
			_recenter_since = now
			_recentered_this_hold = false
		elif not _recentered_this_hold and now - _recenter_since >= RECENTER_HOLD_USEC:
			_recentered_this_hold = true
			_do_recenter()
	else:
		_recenter_since = -1


## Recenter with feedback: one short buzz if it worked, two weak ones if the saber pointed
## (almost) straight up or down.
func _do_recenter() -> void:
	if recenter():
		rumble(0.4, 0.15)
	else:
		rumble(0.15, 0.06)
		await Engine.get_main_loop().create_timer(0.12).timeout
		rumble(0.15, 0.06)


## Point this hand's blade at the screen. If the controller is held still, tilt is also re-read
## from gravity first (a full reset). False if the blade points (almost) straight up or down.
func recenter() -> bool:
	var dev := device()
	if dev >= 0:
		var g := registry.source.gyro(dev)
		var a := registry.source.accel(dev)
		if AttitudeFilter.is_still(g, a):
			var yaw := filter.yaw_offset
			filter.init_from_accel(a)
			filter.yaw_offset = yaw
	detector.reset_yaw()
	return filter.recenter(profile().blade_axis)


## The judge found this hand's gestures consistently mirrored up/down: yaw is 180 deg off.
func flip_yaw() -> void:
	detector.flip()  # gestures only; the saber/pointer keep the recentered yaw


func get_thumbstick() -> Vector2:
	var p := profile()
	if device() < 0 or p.stick.x < 0:
		return Vector2.ZERO
	var src := registry.source
	return Vector2(src.axis(device(), p.stick.x), src.axis(device(), p.stick.y))


func rumble(intensity: float, duration: float) -> void:
	if device() >= 0 and intensity > 0.0:
		registry.source.vibrate(device(), intensity, intensity, duration)
