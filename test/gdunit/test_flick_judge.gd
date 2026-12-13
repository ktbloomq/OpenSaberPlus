# T1: FlickJudge rules.
extends GdUnitTestSuite

const DOWN := Vector2(0, -1)
const UP := Vector2(0, 1)
const LEFT := Vector2(-1, 0)


func _note(t: float, color: int, dir: Vector2, x := 1.0, y := 0.0) -> Dictionary:
	return {"time": t, "beat": t * 2.0, "color": color, "dir": dir, "x": x, "y": y, "ref": null}


func _judge(notes: Array) -> FlickJudge:
	var j := FlickJudge.new()
	j.load_notes(notes)
	return j


func test_early_and_late_inside_the_window_count() -> void:
	var j := _judge([_note(1.0, 1, DOWN), _note(2.0, 1, DOWN), _note(3.0, 1, DOWN)])
	assert_str(j.on_flick("R", 0.75, DOWN)["kind"]).is_equal("hit")   # 250 ms early
	assert_str(j.on_flick("R", 2.28, DOWN)["kind"]).is_equal("hit")   # 280 ms late
	assert_str(j.on_flick("R", 3.35, DOWN)["kind"]).is_equal("none")  # 350 ms late: outside
	assert_float(j.timing_accuracy(0.25)).is_less(1.0)
	assert_float(j.timing_accuracy(0.04)).is_equal(1.0)
	assert_float(j.timing_accuracy(0.30)).is_equal_approx(0.2, 1e-6)


func test_wrong_direction_then_right_direction() -> void:
	var j := _judge([_note(1.0, 1, DOWN)])
	assert_str(j.on_flick("R", 0.9, UP)["kind"]).is_equal("none")    # wind-up: no penalty
	assert_str(j.on_flick("R", 1.0, DOWN)["kind"]).is_equal("hit")
	assert_int(j.expire(10.0).size()).is_equal(0)


func test_recoil_after_a_hit_does_nothing() -> void:
	var j := _judge([_note(1.0, 1, DOWN), _note(2.0, 1, DOWN)])
	j.on_flick("R", 1.0, DOWN)
	assert_str(j.on_flick("R", 1.12, UP)["kind"]).is_equal("none")
	assert_int(j.count(FlickJudge.HIT)).is_equal(1)
	assert_int(j.count(FlickJudge.LIVE)).is_equal(1)


func test_unhit_note_expires_as_a_miss() -> void:
	var j := _judge([_note(1.0, 1, DOWN)])
	assert_int(j.expire(1.29).size()).is_equal(0)
	assert_int(j.expire(1.31).size()).is_equal(1)


func test_hands_only_cut_their_colour_unless_any_hand() -> void:
	var j := _judge([_note(1.0, 0, DOWN)])
	assert_str(j.on_flick("R", 1.0, DOWN)["kind"]).is_equal("none")
	assert_str(j.on_flick("L", 1.0, DOWN)["kind"]).is_equal("hit")
	var j2 := FlickJudge.new()
	j2.any_hand = true
	j2.load_notes([_note(1.0, 0, DOWN)])
	assert_str(j2.on_flick("R", 1.0, DOWN)["kind"]).is_equal("hit")


func test_dot_note_matches_any_direction() -> void:
	var j := _judge([_note(1.0, 1, Vector2.ZERO)])
	assert_str(j.on_flick("R", 1.0, LEFT)["kind"]).is_equal("hit")


func test_direction_tolerance_is_about_45_degrees() -> void:
	var j := _judge([_note(1.0, 1, DOWN), _note(2.0, 1, DOWN)])
	assert_str(j.on_flick("R", 1.0, DOWN.rotated(deg_to_rad(40)))["kind"]).is_equal("hit")
	assert_str(j.on_flick("R", 2.0, DOWN.rotated(deg_to_rad(50)))["kind"]).is_equal("none")


func test_stack_is_one_swing_judged_at_the_centremost_note() -> void:
	var j := _judge([_note(1.0, 1, DOWN, 3.0, 0.0), _note(1.0, 1, DOWN, 2.0, 1.0), _note(1.0, 1, DOWN, 3.0, 2.0)])
	assert_int(j.swings.size()).is_equal(1)
	assert_float(float(j.swings[0]["rep"]["x"])).is_equal(2.0)
	assert_int((j.swings[0]["members"] as Array).size()).is_equal(3)
	assert_str(j.on_flick("R", 1.0, DOWN)["kind"]).is_equal("hit")


func test_slider_is_one_swing_judged_at_its_middle_note() -> void:
	var notes := [_note(1.0, 1, DOWN), _note(1.0625, 1, DOWN), _note(1.125, 1, DOWN)]  # 1/8-beat apart
	var j := _judge(notes)
	assert_int(j.swings.size()).is_equal(1)
	assert_float(float(j.swings[0]["time"])).is_equal_approx(1.0625, 1e-6)


func test_opposite_directions_a_quarter_beat_apart_are_two_swings() -> void:
	var j := _judge([_note(1.0, 1, DOWN), _note(1.125, 1, UP)])
	assert_int(j.swings.size()).is_equal(2)


func test_three_mirrored_flicks_flip_the_hand() -> void:
	var notes: Array = []
	for i in 6:
		notes.append(_note(1.0 + i, 1, DOWN))
	var j := _judge(notes)
	var flipped: Array[String] = []
	j.on_flip = func(hand: String) -> void: flipped.append(hand)
	assert_str(j.on_flick("R", 1.0, UP)["kind"]).is_equal("none")
	assert_str(j.on_flick("R", 2.0, UP)["kind"]).is_equal("none")
	assert_str(j.on_flick("R", 3.0, UP)["kind"]).is_equal("flip_hit")
	assert_array(flipped).is_equal(["R"])
	# With a callback the detector is rotated, so the judge itself stays un-flipped.
	assert_str(j.on_flick("R", 4.0, DOWN)["kind"]).is_equal("hit")


func test_left_right_mismatch_never_counts_as_mirrored() -> void:
	var notes: Array = []
	for i in 5:
		notes.append(_note(1.0 + i, 1, LEFT))
	var j := _judge(notes)
	for i in 5:
		j.on_flick("R", 1.0 + i, -LEFT)
	assert_int(j.flips["R"]).is_equal(0)
