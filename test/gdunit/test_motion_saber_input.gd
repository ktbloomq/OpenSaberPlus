# T1: MotionSaberInput buttons (profile roles, song lock), recenter hold, rumble, pose.
extends GdUnitTestSuite

var src: FakeJoypadSource
var reg: ControllerRegistry
var hand: SaberInput
var motion: MotionSaberInput
var _saved_mode: String


func before_test() -> void:
	_saved_mode = Settings.input_mode
	Settings.input_mode = "auto"
	src = FakeJoypadSource.new()
	reg = auto_free(ControllerRegistry.new())
	reg.config_path = ""
	reg.use_source(src)
	src.connect_device(0, FakeJoypadSource.joycon("L", "l1"))
	src.connect_device(1, FakeJoypadSource.joycon("R", "r1"))
	hand = auto_free(SaberInput.new())
	add_child(hand)
	hand.set_physics_process(false)
	hand.set_process(false)
	motion = MotionSaberInput.new("R", reg)
	hand.add_provider(motion)
	_tick()


func after_test() -> void:
	Settings.input_mode = _saved_mode


func _tick(dt_usec := 14_000) -> void:
	src.t += dt_usec
	hand.tick(dt_usec / 1e6)


func test_active_only_with_an_assigned_device_and_mode() -> void:
	assert_object(hand.active_provider).is_same(motion)
	Settings.input_mode = "sim"
	_tick()
	assert_object(hand.active_provider).is_null()
	Settings.input_mode = "motion"
	_tick()
	assert_object(hand.active_provider).is_same(motion)
	src.disconnect_device(1)
	_tick()
	assert_object(hand.active_provider).is_null()


func test_zr_selects_plus_pauses_grip_buttons_ignored() -> void:
	src.set_axis(1, JOY_AXIS_TRIGGER_RIGHT, 1.0)
	_tick()
	assert_bool(hand.trigger_just_pressed()).is_true()
	src.set_axis(1, JOY_AXIS_TRIGGER_RIGHT, 0.0)
	for b in [JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_PADDLE1, JOY_BUTTON_PADDLE3, JOY_BUTTON_A, JOY_BUTTON_B]:
		src.set_button(1, b, true)
	_tick()
	assert_bool(hand.trigger_pressed() or hand.ax_pressed() or hand.by_pressed() or hand.menu_pressed()).is_false()
	src.set_button(1, JOY_BUTTON_START, true)
	_tick()
	assert_bool(hand.pause_just_pressed()).is_true()


func test_in_song_only_pause_is_reported() -> void:
	hand.in_song = true
	src.set_axis(1, JOY_AXIS_TRIGGER_RIGHT, 1.0)
	_tick()
	assert_bool(hand.trigger_pressed()).is_false()
	src.set_button(1, JOY_BUTTON_START, true)
	_tick()
	assert_bool(hand.pause_just_pressed()).is_true()


func _point_left() -> void:
	# Joy-Con blade = device -Z. Turn the device 90 deg about vertical: the blade points world -X.
	motion.filter.init_from_accel(Vector3(0, -9.81, 0))
	motion.filter.q = Quaternion(Vector3.UP, PI / 2)
	assert_vector(motion.blade_world()).is_equal_approx(Vector3.LEFT, Vector3.ONE * 1e-3)


func test_recenter_after_half_second_stick_hold() -> void:
	_point_left()
	src.set_button(1, JOY_BUTTON_RIGHT_STICK, true)
	_tick(10_000)   # hold starts
	_tick(200_000)  # 0.2 s: not yet
	assert_vector(motion.blade_world()).is_equal_approx(Vector3.LEFT, Vector3.ONE * 1e-3)
	_tick(350_000)  # 0.55 s
	assert_vector(motion.blade_world()).is_equal_approx(Vector3.FORWARD, Vector3.ONE * 1e-3)
	assert_int(src.vibrations.size()).is_equal(1)
	_tick(600_000)  # still holding: no second recenter / buzz
	assert_int(src.vibrations.size()).is_equal(1)


func test_home_press_recenters_immediately() -> void:
	_point_left()
	src.set_button(1, JOY_BUTTON_GUIDE, true)  # Home on the right Joy-Con
	_tick()
	assert_vector(motion.blade_world()).is_equal_approx(Vector3.FORWARD, Vector3.ONE * 1e-3)
	assert_int(src.vibrations.size()).is_equal(1)


func test_capture_recenters_the_left_hand() -> void:
	var left_hand: SaberInput = auto_free(SaberInput.new())
	add_child(left_hand)
	left_hand.set_physics_process(false)
	left_hand.set_process(false)
	var lm := MotionSaberInput.new("L", reg)
	left_hand.add_provider(lm)
	left_hand.tick(0.01)
	lm.filter.q = Quaternion(Vector3.UP, -PI / 2)  # blade points right
	src.set_button(0, JOY_BUTTON_MISC1, true)  # Capture
	left_hand.tick(0.01)
	assert_vector(lm.blade_world()).is_equal_approx(Vector3.FORWARD, Vector3.ONE * 1e-3)


func test_recenter_refused_when_pointing_up_buzzes_twice() -> void:
	src.accels[1] = Vector3(0, 0, 9.81)  # top (-Z) pointing at the ceiling; Godot accel points down
	_tick()
	motion.filter.init_from_accel(src.accels[1])
	assert_float(motion.blade_world().y).is_greater(0.99)
	src.set_button(1, JOY_BUTTON_GUIDE, true)
	_tick()
	await await_millis(250)
	assert_int(src.vibrations.size()).is_equal(2)
	assert_float(float(src.vibrations[0][1])).is_less(0.3)


func test_roll_about_the_blade_does_not_move_the_laser() -> void:
	# The user's report: rolling the controller moved the saber up and down. Roll = rotation about
	# the blade axis (device -Z); the saber/laser direction must not change.
	var saber := Basis.from_euler(Vector3(deg_to_rad(-48.297), 0, 0)) * Vector3.UP
	var blade := Vector3.FORWARD
	motion.filter.initialized = true
	motion.filter.q = Quaternion(Vector3.UP, 0.4) * Quaternion(Vector3.RIGHT, 0.2)
	var before := Basis(motion.filter.world_q() * AttitudeFilter.hand_to_device(blade, saber)) * saber
	motion.filter.q = motion.filter.q * Quaternion(blade, 1.2)  # roll 69 deg about the blade
	var after := Basis(motion.filter.world_q() * AttitudeFilter.hand_to_device(blade, saber)) * saber
	assert_vector(after).is_equal_approx(before, Vector3.ONE * 1e-4)


func test_pitch_and_yaw_move_the_laser_the_right_way() -> void:
	var saber := Basis.from_euler(Vector3(deg_to_rad(-48.297), 0, 0)) * Vector3.UP
	motion.filter.initialized = true
	motion.filter.q = Quaternion.IDENTITY
	var aim := func() -> Vector3:
		return Basis(motion.filter.world_q() * AttitudeFilter.hand_to_device(Vector3.FORWARD, saber)) * saber
	assert_vector(aim.call() as Vector3).is_equal_approx(Vector3.FORWARD, Vector3.ONE * 1e-4)
	# Tip up: rotate about device +X (the side axis) by +30 deg -> the far end rises.
	motion.filter.q = Quaternion(Vector3.RIGHT, deg_to_rad(30))
	assert_float((aim.call() as Vector3).y).is_greater(0.4)
	# Turn left: rotate about vertical by +30 deg -> the laser moves to -X.
	motion.filter.q = Quaternion(Vector3.UP, deg_to_rad(30))
	assert_float((aim.call() as Vector3).x).is_less(-0.4)


func test_rumble_goes_to_the_assigned_device() -> void:
	hand.simple_rumble(0.75, 0.1)
	assert_array(src.vibrations).is_equal([[1, 0.75, 0.75, 0.1]])
	hand.simple_rumble(0.0, 0.1)  # "stop" pulses aren't sent
	assert_int(src.vibrations.size()).is_equal(1)


func test_pose_follows_attitude_and_sits_right_of_camera() -> void:
	motion.filter.q = Quaternion.IDENTITY
	motion.filter.initialized = true
	_tick()
	# Blade (-Z device) -> world -Z; the hand's pointing axis (no saber child: -Z) must point there.
	var fwd := hand.global_transform.basis * hand.pointing_axis()
	assert_vector(fwd).is_equal_approx(Vector3.FORWARD, Vector3.ONE * 1e-3)
	assert_float(hand.global_transform.origin.x).is_greater(0.0)


func test_thumbstick_uses_profile_axes() -> void:
	src.set_axis(1, JOY_AXIS_RIGHT_Y, -0.8)
	_tick()
	assert_vector(hand.get_thumbstick()).is_equal(Vector2(0, -0.8))
