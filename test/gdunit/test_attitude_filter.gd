# T1: AttitudeFilter maths and recenter.
extends GdUnitTestSuite

const DEG := PI / 180.0


func _flat_filter() -> AttitudeFilter:
	var f := AttitudeFilter.new()
	f.init_from_accel(Vector3(0, -9.81, 0))  # device +Y up
	return f


func test_init_aligns_device_up_with_world_up() -> void:
	var f := AttitudeFilter.new()
	f.init_from_accel(Vector3(9.81, 0, 0))  # device -X up (left Joy-Con ready stance)
	assert_vector(f.world_axis(Vector3.LEFT)).is_equal_approx(Vector3.UP, Vector3.ONE * 1e-4)


func test_gyro_integration_rotates_about_device_axis() -> void:
	var f := _flat_filter()
	f.tilt_gain = 0.0
	# 90 deg/s about device +Y (vertical) for 1 s in 100 steps: yaw 90 deg.
	for i in 100:
		f.step(0.01, Vector3(0, PI / 2, 0), Vector3(0, -9.81, 0))
	var fwd := f.world_axis(Vector3.FORWARD)
	# Positive rotation about +Y turns -Z toward -X.
	assert_vector(fwd).is_equal_approx(Vector3.LEFT, Vector3.ONE * 1e-3)


func test_tilt_converges_to_gravity_when_still() -> void:
	var f := _flat_filter()
	f.q = Quaternion(Vector3.RIGHT, 20 * DEG) * f.q  # start 20 deg off
	for i in 60:
		f.step(0.01, Vector3.ZERO, Vector3(0, -9.81, 0))
	assert_float(f.world_axis(Vector3.UP).angle_to(Vector3.UP)).is_less(0.5 * DEG)


func test_no_tilt_correction_while_moving() -> void:
	var f := _flat_filter()
	f.q = Quaternion(Vector3.RIGHT, 20 * DEG) * f.q
	var before := f.world_axis(Vector3.UP)
	f.step(0.0, Vector3(0, 0, 5.0), Vector3(0, -9.81, 0))  # |w| = 5 rad/s > still threshold
	assert_vector(f.world_axis(Vector3.UP)).is_equal_approx(before, Vector3.ONE * 1e-4)


func test_recenter_points_axis_at_screen() -> void:
	var f := _flat_filter()
	f.q = Quaternion(Vector3.UP, 70 * DEG) * f.q
	assert_bool(f.recenter(Vector3.FORWARD)).is_true()
	assert_vector(f.world_axis(Vector3.FORWARD)).is_equal_approx(Vector3.FORWARD, Vector3.ONE * 1e-4)


func test_recenter_keeps_pitch() -> void:
	var f := _flat_filter()
	f.q = Quaternion(Vector3.UP, -120 * DEG) * Quaternion(Vector3.RIGHT, 30 * DEG) * f.q
	f.recenter(Vector3.FORWARD)
	var b := f.world_axis(Vector3.FORWARD)
	assert_float(b.x).is_equal_approx(0.0, 1e-4)
	assert_float(b.z).is_less(0.0)
	assert_float(asin(b.y) / DEG).is_equal_approx(30.0, 0.01)


func test_recenter_refuses_vertical_axis() -> void:
	var f := _flat_filter()
	var before := f.yaw_offset
	assert_bool(f.recenter(Vector3.UP)).is_false()
	assert_float(f.yaw_offset).is_equal(before)


func test_bias_is_subtracted() -> void:
	var f := _flat_filter()
	f.tilt_gain = 0.0
	f.gyro_bias = Vector3(0, 0.1, 0)
	for i in 100:
		f.step(0.01, Vector3(0, 0.1, 0), Vector3(0, -9.81, 0))
	assert_vector(f.world_axis(Vector3.FORWARD)).is_equal_approx(Vector3.FORWARD, Vector3.ONE * 1e-4)


func test_hand_to_device_maps_minus_z() -> void:
	for axis in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.BACK, Vector3.FORWARD, Vector3(1, 1, 0).normalized()]:
		var q := AttitudeFilter.hand_to_device(axis)
		assert_vector(q * Vector3.FORWARD).is_equal_approx(axis, Vector3.ONE * 1e-4)
