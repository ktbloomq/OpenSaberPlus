# Shared helpers for T2 gesture tests: run the GDScript detector over a recording and judge it
# against probe prompts or a Beat Saber map (port of tools/flick_lab evaluation).
extends RefCounted
class_name FlickEval


## Flicks of one hand over the whole trace: [{t (s), dir, peak}]
static func detect(path: String, hand: String) -> Array[Dictionary]:
	var r: ReplaySaberInput = ReplaySaberInput.from_trace(path, hand)
	var out: Array[Dictionary] = []
	if r.device() < 0:
		return out
	r.run_until(r.trace.t_end + 1)
	for f in r.detector.take():
		out.append({"t": int(f["t_usec"]) / 1e6, "dir": f["dir"], "peak": f["peak"]})
	return out


static func dir_vector(cut_direction: int) -> Vector2:
	if cut_direction >= 8:
		return Vector2.ZERO
	return TvPlay.required_dir(Constants.CUBE_ROTATIONS[cut_direction])


static func prompts(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	var notes: Array = []
	var hand := ""
	while not f.eof_reached():
		var row: Variant = JSON.parse_string(f.get_line())
		if row is Dictionary and str((row as Dictionary).get("kind", "")) == "prompt":
			var p := row as Dictionary
			hand = str(p["hand"])
			var t := int(p["target"]) / 1e6
			notes.append({"time": t, "beat": t * 2.0, "color": 0 if hand == "L" else 1,
				"dir": dir_vector(int(p["dir"])), "x": 1.5, "y": 1.0, "ref": null})
	return {"hand": hand, "notes": notes}


## Judge flicks against notes; returns the judge (hits = count(HIT)).
static func judge(flicks: Array[Dictionary], hand: String, notes: Array) -> FlickJudge:
	var j := FlickJudge.new()
	j.load_notes(notes)
	for f in flicks:
		j.on_flick(hand, float(f["t"]), f["dir"] as Vector2)
	j.expire(1e9)
	return j


## Notes of one colour from a v2 map file, in map seconds.
static func map_notes(map_dir: String, difficulty_file: String, color: int) -> Array:
	var info: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(map_dir.path_join("info.dat")))
	var bpm := float(info["_beatsPerMinute"])
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(map_dir.path_join(difficulty_file)))
	var notes: Array = []
	for n: Dictionary in data["_notes"]:
		if int(n["_type"]) != color:
			continue
		var beat := float(n["_time"])
		notes.append({"time": beat * 60.0 / bpm, "beat": beat, "color": color,
			"dir": dir_vector(int(n["_cutDirection"])), "x": float(n["_lineIndex"]), "y": float(n["_lineLayer"]), "ref": null})
	return notes


## Recording time = map time + offset (brute force, 10 ms steps), like flick_lab.align_offset.
static func align_offset(note_times: PackedFloat64Array, flick_times: PackedFloat64Array, tol := 0.12, search_s := 30.0) -> float:
	var best_c := -1
	var best_off := 0.0
	var base := flick_times[0] - note_times[0]
	var off := base - search_s
	while off < base + search_s:
		var c := 0
		for t in note_times:
			var i := flick_times.bsearch(t + off - tol)
			if i < flick_times.size() and flick_times[i] <= t + off + tol:
				c += 1
		if c > best_c:
			best_c = c
			best_off = off
		off += 0.01
	return best_off
