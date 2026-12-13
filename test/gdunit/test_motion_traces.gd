# T2: the GDScript motion pipeline (registry defaults, AttitudeFilter) on real Joy-Con recordings
# from test/fixtures/joycon (12 Dec 2026). Thresholds come from those recordings; see
# docs/TV_MODE_PLAN.md Phase 3.
extends GdUnitTestSuite

const FIX := "res://test/fixtures/joycon/"
const READY := FIX + "20261212_141151_ready_stance.jsonl"   # pointing at the screen 32.0-42.0 s, wired
const REST := FIX + "20261212_132622_rest.jsonl"            # hold 33.9-93.9 s on the table
const USEC := 1_000_000

## The "ready stance" is the player pointing both sabers at the screen. Max blade tilt from
## level (deg), and max deviation from the screen direction after recentering at the start (deg).
const READY_MAX_TILT_DEG := 10.0
const READY_MAX_AIM_DEG := 10.0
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


func test_ready_stance_blades_point_at_the_screen() -> void:
	for hand in ["L", "R"]:
		var r: ReplaySaberInput = ReplaySaberInput.from_trace(READY, hand)
		assert_int(r.device()).override_failure_message("no %s Joy-Con in trace" % hand).is_greater_equal(0)
		r.run_until(33 * USEC)
		assert_bool(r.recenter()).override_failure_message("%s blade not level enough to recenter" % hand).is_true()
		var worst_tilt := 0.0
		var worst_aim := 0.0
		var t := 33 * USEC
		while t <= 42 * USEC:
			r.run_until(t)
			var b := r.blade_world()
			worst_tilt = maxf(worst_tilt, absf(rad_to_deg(asin(clampf(b.y, -1, 1)))))
			worst_aim = maxf(worst_aim, rad_to_deg(b.angle_to(Vector3.FORWARD)))
			t += USEC / 2
		prints("ready stance", hand, "worst tilt", snappedf(worst_tilt, 0.1), "worst aim error", snappedf(worst_aim, 0.1))
		assert_float(worst_tilt).is_less(READY_MAX_TILT_DEG)
		assert_float(worst_aim).is_less(READY_MAX_AIM_DEG)


func test_aim_calibration_levels_the_blade() -> void:
	# Tilted 14 deg up by the player's grip -> calibration removes it.
	var up := Vector3(-0.97, 0.24, 0.0).normalized()  # left Joy-Con in the ready stance
	var blade := ControllerSetup.level_blade(Vector3.FORWARD, -up * 9.81)
	assert_float(absf(blade.dot(up))).is_less(1e-4)
	var tilted := (Vector3.FORWARD + up * 0.25).normalized()
	blade = ControllerSetup.level_blade(tilted, -up * 9.81)
	assert_float(absf(blade.dot(up))).is_less(1e-4)
	assert_float(blade.angle_to(Vector3.FORWARD)).is_less(0.01)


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


const FLICKS := [FIX + "20261212_141216_flicks_L.jsonl", FIX + "20261212_141345_flicks_R.jsonl"]
const DIRS := {"up": Vector2(0, 1), "down": Vector2(0, -1), "left": Vector2(-1, 0), "right": Vector2(1, 0),
	"up_left": Vector2(-1, 1), "up_right": Vector2(1, 1), "down_left": Vector2(-1, -1), "down_right": Vector2(1, -1)}


## Physical sign check of the whole chain (Godot accel sign, gyro handedness, blade = -Z toward
## the screen): at each prompted slash, the tip velocity of a saber pointing at the screen,
## w_world x (0,0,-1) = (-w.y, w.x), must point the prompted way. No yaw correction is used, so
## this also checks the initial-yaw convention.
func test_prompted_slashes_move_the_tip_the_prompted_way() -> void:
	for path: String in FLICKS:
		var src := TraceJoypadSource.load_file(path)
		var prompts: Array[Dictionary] = []
		var f := FileAccess.open(path, FileAccess.READ)
		var hand := ""
		while not f.eof_reached():
			var row: Variant = JSON.parse_string(f.get_line())
			if row is Dictionary and str((row as Dictionary).get("kind", "")) == "prompt":
				prompts.append(row as Dictionary)
				hand = str((row as Dictionary)["hand"])
		var r: ReplaySaberInput = ReplaySaberInput.from_trace(path, hand)
		var dev := r.device()
		var rows := r.trace._rows[dev] as Array
		var ok := 0
		var i := 0
		for p in prompts:
			var target := int(p["target"])
			# Integrate up to each sample in the window and keep the strongest rotation.
			var best := Vector3.ZERO
			while i < rows.size() and int((rows[i] as Array)[0]) <= target + 300_000:
				var row := rows[i] as Array
				r.run_until(int(row[0]))
				if int(row[0]) >= target - 300_000:
					var w := r.filter.world_rate(row[1] as Vector3)
					if w.length() > best.length():
						best = w
				i += 1
			var tip := Vector2(-best.y, best.x)
			var want := DIRS[str(p["dir_name"])] as Vector2
			if tip.length() > 3.0 and rad_to_deg(absf(tip.angle_to(want))) < 45.0:
				ok += 1
		prints("tip direction", path.get_file(), ok, "/", prompts.size())
		assert_int(ok).override_failure_message("%s: %d/%d slashes moved the tip the prompted way" % [path.get_file(), ok, prompts.size()]).is_greater_equal(int(prompts.size() * 0.8))
