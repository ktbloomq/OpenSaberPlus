# T2: the GDScript motion pipeline (registry defaults, AttitudeFilter) on real Joy-Con recordings
# from test/fixtures/joycon (12 Dec 2026). Thresholds come from those recordings; see
# docs/TV_MODE_PLAN.md Phase 3.
extends GdUnitTestSuite

const FIX := "res://test/fixtures/joycon/"
const READY := FIX + "20261212_141151_ready_stance.jsonl"   # hold 32.0-42.0 s, wired, ~70 Hz
const REST := FIX + "20261212_132622_rest.jsonl"            # hold 33.9-93.9 s on the table
const USEC := 1_000_000

## Max angle between the blade and world up while holding the ready stance (deg).
const READY_MAX_DEG := 20.0
## Max blade drift while lying still after bias calibration (deg/min). Right Joy-Con only: the
## left one ran at ~16 Hz in that session (bad link) and isn't representative.
const REST_MAX_DEG_PER_MIN := 3.0


func _mean_gyro(trace: TraceJoypadSource, dev: int, t0: int, t1: int) -> Vector3:
	var acc := Vector3.ZERO
	var n := 0
	for r: Array in trace._rows[dev]:
		if int(r[0]) >= t0 and int(r[0]) <= t1:
			acc += r[1] as Vector3
			n += 1
	return acc / maxi(n, 1)


func test_ready_stance_blades_point_up() -> void:
	for hand in ["L", "R"]:
		var r: ReplaySaberInput = ReplaySaberInput.from_trace(READY, hand)
		assert_int(r.device()).override_failure_message("no %s Joy-Con in trace" % hand).is_greater_equal(0)
		var worst := 0.0
		var t := 34 * USEC
		while t <= 42 * USEC:
			r.run_until(t)
			worst = maxf(worst, rad_to_deg(r.blade_world().angle_to(Vector3.UP)))
			t += USEC
		prints("ready stance", hand, "worst blade-up angle deg", snappedf(worst, 0.1))
		assert_float(worst).override_failure_message("%s blade %.1f deg from vertical" % [hand, worst]).is_less(READY_MAX_DEG)


func test_rest_drift_after_bias_calibration() -> void:
	var r: ReplaySaberInput = ReplaySaberInput.from_trace(REST, "R")
	var dev := r.device()
	assert_int(dev).is_greater_equal(0)
	# 5 s of "calibration" at the start of the hold, as the setup screen does with Godot's API.
	r.run_until(39 * USEC)
	r.filter.gyro_bias = _mean_gyro(r.trace, dev, 34 * USEC, 39 * USEC)
	var start := r.blade_world()
	r.run_until(93 * USEC)
	var deg := rad_to_deg(r.blade_world().angle_to(start))
	var per_min := deg / ((93.0 - 39.0) / 60.0)
	prints("rest drift R deg/min", snappedf(per_min, 0.01))
	assert_float(per_min).is_less(REST_MAX_DEG_PER_MIN)


func test_recenter_then_blade_points_at_screen() -> void:
	var r: ReplaySaberInput = ReplaySaberInput.from_trace(REST, "R")
	r.run_until(40 * USEC)
	# Lying flat, the right Joy-Con's blade axis is horizontal: recenter must work.
	assert_bool(r.recenter()).is_true()
	assert_float(rad_to_deg(r.blade_world().angle_to(Vector3.FORWARD))).is_less(15.0)
