# T1: FlickDetector state machine on synthetic signals.
extends GdUnitTestSuite


func _flat() -> AttitudeFilter:
	var f := AttitudeFilter.new()
	f.init_from_accel(Vector3(0, -9.81, 0))  # device = world (Godot accel points down)
	return f


## Bell-shaped rotation about a device axis, sampled at 100 Hz.
func _swing(det: FlickDetector, f: AttitudeFilter, t0_usec: int, axis: Vector3, peak: float, ms := 120) -> int:
	var n := ms / 10
	var t := t0_usec
	for i in n + 1:
		var x := float(i) / n
		var g := axis.normalized() * peak * sin(PI * x)
		f.step(0.01, g, Vector3(0, -9.81, 0))
		det.feed(t, g, f)
		t += 10_000
	for i in 5:  # quiet
		f.step(0.01, Vector3.ZERO, Vector3(0, -9.81, 0))
		det.feed(t, Vector3.ZERO, f)
		t += 10_000
	return t


func test_turn_left_is_a_left_flick() -> void:
	var f := _flat()
	var det := FlickDetector.new()
	det.yaw_gain = 0.0
	# Counter-clockwise seen from above (+Y): a saber pointing at the screen swings left.
	_swing(det, f, 0, Vector3.UP, 12.0)
	var flicks := det.take()
	assert_int(flicks.size()).is_equal(1)
	var dir := flicks[0]["dir"] as Vector2
	assert_float(dir.normalized().dot(Vector2.LEFT)).is_greater(0.99)


func test_tip_down_is_a_down_flick() -> void:
	var f := _flat()
	var det := FlickDetector.new()
	det.yaw_gain = 0.0
	# Rotation about -X takes -Z (the tip) toward -Y: down.
	_swing(det, f, 0, Vector3.LEFT, 12.0)
	var dir := det.take()[0]["dir"] as Vector2
	# Screen directions are y-up here (Godot's Vector2.DOWN is y-down, so don't use it).
	assert_float(dir.normalized().dot(Vector2(0, -1))).is_greater(0.99)


func test_peak_time_and_strength() -> void:
	var f := _flat()
	var det := FlickDetector.new()
	_swing(det, f, 1_000_000, Vector3.UP, 15.0)
	var fl := det.take()[0]
	assert_int(int(fl["t_usec"])).is_between(1_040_000, 1_080_000)
	assert_float(float(fl["peak"])).is_equal_approx(15.0, 0.5)


func test_small_motions_are_ignored() -> void:
	var f := _flat()
	var det := FlickDetector.new()
	_swing(det, f, 0, Vector3.UP, 4.0)  # below the 6 rad/s threshold
	assert_int(det.take().size()).is_equal(0)


func test_down_up_stream_without_a_pause_splits_in_two() -> void:
	var f := _flat()
	var det := FlickDetector.new()
	det.yaw_gain = 0.0
	# Down then immediately up, |w| dips to 40 % of the peak between them (never below OFF).
	var t := 0
	for i in 31:
		var x := float(i) / 30.0
		var w := 14.0 * sin(PI * x * 2.0)  # down half, then up half
		var mag := maxf(absf(w), 5.6)
		var g := Vector3(-signf(w) * mag if i < 30 else 0.0, 0, 0)
		if i == 0:
			g = Vector3(-7.0, 0, 0)
		f.step(0.01, g, Vector3(0, -9.81, 0))
		det.feed(t, g, f)
		t += 10_000
	for i in 5:
		det.feed(t, Vector3.ZERO, f)
		t += 10_000
	var flicks := det.take()
	assert_int(flicks.size()).is_equal(2)
	assert_float((flicks[0]["dir"] as Vector2).normalized().y).is_less(-0.9)
	assert_float((flicks[1]["dir"] as Vector2).normalized().y).is_greater(0.9)


func test_yaw_feedback_corrects_gestures_but_never_moves_the_saber() -> void:
	var f := _flat()
	f.yaw_offset = deg_to_rad(20)  # drifted
	var det := FlickDetector.new()
	var t := 0
	for k in 10:  # ten down slashes about device -X
		t = _swing(det, f, t, Vector3.LEFT, 12.0)
	# The gesture frame is pulled back to level...
	assert_float(absf(rad_to_deg(wrapf(f.yaw_offset + det.yaw_corr, -PI, PI)))).is_less(2.0)
	# ...but the shared filter (what the saber/pointer show) is untouched.
	assert_float(rad_to_deg(f.yaw_offset)).is_equal_approx(20.0, 1e-4)


func test_flip_turns_only_the_gesture_frame() -> void:
	var f := _flat()
	var det := FlickDetector.new()
	det.yaw_gain = 0.0
	det.flip()
	_swing(det, f, 0, Vector3.LEFT, 12.0)  # tip down...
	var dir := det.take()[0]["dir"] as Vector2
	assert_float(dir.normalized().y).is_greater(0.99)  # ...reads as up after a flip
	assert_float(f.yaw_offset).is_equal(0.0)
