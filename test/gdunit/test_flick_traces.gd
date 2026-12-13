# T2: the GDScript gesture pipeline (ReplaySaberInput -> FlickDetector -> FlickJudge) on the
# Joy-Con recordings. Gates match tools/flick_lab (docs/TV_MODE_PLAN.md Phase 4).
extends GdUnitTestSuite

const FIX := "res://test/fixtures/joycon/"
const LOCAL := "res://test/fixtures/local/"
const SINGLES_MIN := 0.95
const STREAMS_MIN := 0.80
const SONG_MIN := 0.78
const REST_MAX_FLICKS_PER_MIN := 1.0


func _prompted(file: String, gate: float) -> void:
	var path := FIX + file
	var p := FlickEval.prompts(path)
	var flicks := FlickEval.detect(path, str(p["hand"]))
	var j := FlickEval.judge(flicks, str(p["hand"]), p["notes"] as Array)
	var hit := j.count(FlickJudge.HIT)
	var n := (p["notes"] as Array).size()
	prints("T2", file, p["hand"], "%d/%d" % [hit, n], "flicks", flicks.size())
	assert_float(float(hit) / n).override_failure_message("%s: %d/%d" % [file, hit, n]).is_greater_equal(gate)


func test_singles_left() -> void:
	_prompted("20261212_141216_flicks_L.jsonl", SINGLES_MIN)


func test_singles_right() -> void:
	_prompted("20261212_141345_flicks_R.jsonl", SINGLES_MIN)


func test_singles_right_earlier_session() -> void:
	_prompted("20261212_133337_flicks_R.jsonl", SINGLES_MIN - 0.01)


func test_streams_left() -> void:
	_prompted("20261212_141506_stream_L.jsonl", STREAMS_MIN)


func test_streams_right() -> void:
	_prompted("20261212_141535_stream_R.jsonl", STREAMS_MIN)


## H4 regression: gesture yaw corrections leaked into the shared filter and swung the visible
## saber by up to 180 deg over a song. Only recentering may change the filter's yaw.
func test_gestures_never_rotate_the_saber() -> void:
	for f in ["20261212_141216_flicks_L.jsonl", "20261212_141345_flicks_R.jsonl", "20261212_141506_stream_L.jsonl"]:
		var hand := "L" if f.contains("_L.") else "R"
		var r: ReplaySaberInput = ReplaySaberInput.from_trace(FIX + f, hand)
		r.run_until(r.trace.t_start + 2_000_000)
		var y0 := r.filter.yaw_offset
		r.run_until(r.trace.t_end + 1)
		assert_int(r.detector.total).is_greater(20)
		assert_float(r.filter.yaw_offset).override_failure_message("%s: saber yaw moved" % f).is_equal(y0)


func test_no_false_flicks_at_rest() -> void:
	var path := FIX + "20261212_132622_rest.jsonl"
	var flicks := FlickEval.detect(path, "R")
	# Hold phase 33.9-93.9 s: the controller lies on the table.
	var during := flicks.filter(func(f: Dictionary) -> bool: return float(f["t"]) > 34.0 and float(f["t"]) < 93.9)
	assert_float(during.size() / 1.0).is_less_equal(REST_MAX_FLICKS_PER_MIN)


func test_local_song_session_if_present() -> void:
	var map_dir := ""
	if DirAccess.dir_exists_absolute(LOCAL):
		for d in DirAccess.get_directories_at(LOCAL):
			if FileAccess.file_exists(LOCAL.path_join(d).path_join("info.dat")):
				map_dir = LOCAL.path_join(d)
	var traces: Array[String] = []
	if not map_dir.is_empty():
		for f in DirAccess.get_files_at(LOCAL):
			if f.ends_with("_free.jsonl") and not f.contains("btaudio"):
				traces.append(LOCAL + f)
	if traces.is_empty() or not FileAccess.file_exists(map_dir.path_join("Expert.dat")):
		prints("T2 local song session: skipped (no recording/map in", LOCAL, ")")
		return
	for path in traces:
		for hand in ["R", "L"]:
			var color := 1 if hand == "R" else 0
			var flicks := FlickEval.detect(path, hand)
			var notes := FlickEval.map_notes(map_dir, "Expert.dat", color)
			var probe := FlickJudge.new()
			probe.load_notes(notes)  # group to get the judged (centremost) times for alignment
			var nt := PackedFloat64Array()
			for s in probe.swings:
				nt.append(float(s["time"]))
			var ft := PackedFloat64Array()
			for f in flicks:
				ft.append(float(f["t"]))
			var off := FlickEval.align_offset(nt, ft)
			for n: Dictionary in notes:
				n["time"] = float(n["time"]) + off
			var j := FlickEval.judge(flicks, hand, notes)
			var hit := j.count(FlickJudge.HIT)
			prints("T2 song", path.get_file(), hand, "%d/%d" % [hit, j.swings.size()], "flips", j.flips[hand], "offset", snappedf(off, 0.01))
			assert_float(float(hit) / j.swings.size()).override_failure_message("%s %s: %d/%d" % [path.get_file(), hand, hit, j.swings.size()]).is_greater_equal(SONG_MIN)
