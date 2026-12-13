# TV-mode gameplay (docs/TV_MODE_PLAN.md §2.4, Phase 4): no saber collisions. Each hand's wrist
# flicks are judged against the next notes of its colour by FlickJudge; this node applies the
# results to the live notes (cut pieces, score, rumble, misses).
#
# Active when a song starts while a motion controller drives a hand (or input mode is "motion").
# The physical saber cut path stays in place for VR/keyboard.
extends Node
class_name TvPlay

## True while a TV-mode song is running (read by highscore keys).
static var active := false

## Flicks being processed this late after their peak are still fine: the detector reports a flick
## only once |w| has dropped again, so misses are declared this long after the window closes.
const DETECTION_GRACE_S := 0.25
const DOT_DIR := Vector2.ZERO

var game: BeepSaber_Game
var judge: FlickJudge
var _by_note: Dictionary = {}      # ColorNoteInfo -> swing
var _links: Dictionary = {}        # "color|beat|x|y" of a chain head -> Array[ChainLink]
## Flicks injected by tests/bots: {hand, t (song s), dir, peak}
var injected: Array[Dictionary] = []
var hits := 0
var misses := 0


func _init(g: BeepSaber_Game) -> void:
	game = g
	name = "TvPlay"


static func required_dir(cut_angle: float) -> Vector2:
	# The cube's -Y axis (rotated by cut_angle about Z) is the swing direction; see BeepCube.cut().
	if cut_angle >= Constants.DIRECTION8_COMPARE:
		return DOT_DIR
	return Vector2(sin(cut_angle), -cos(cut_angle))


## Called by start_map() after the beatmap is loaded and before any note is spawned.
func start() -> void:
	active = true
	judge = FlickJudge.new()
	judge.any_hand = Map.one_saber or Settings.handedness != 0
	judge.on_flip = _on_flip
	var notes: Array = []
	var spb := 60.0 / Map.current_info.beats_per_minute
	for info: ColorNoteInfo in Map.note_stack:
		var arrows_off := not Settings.arrows_enabled
		notes.append({"time": info.beat * spb, "beat": info.beat, "color": info.color,
			"dir": DOT_DIR if arrows_off else required_dir(info.cut_angle),
			"x": info.line_index, "y": info.line_layer, "ref": info})
	judge.load_notes(notes)
	_by_note.clear()
	for s in judge.swings:
		for n: Dictionary in s["members"]:
			_by_note[n["ref"]] = s
	_links.clear()
	injected.clear()
	hits = 0
	misses = 0
	for m: MotionSaberInput in [game.left_motion, game.right_motion]:
		if m:
			m.detector.reset()
			m.detector.reset_yaw()
	var n_notes := 0
	for sw in judge.swings:
		n_notes += (sw["members"] as Array).size()
	print("TV mode: gesture judging ON for '%s' - %d swings (%d notes), window -%d/+%d ms, audio delay %d ms (driver %d + offset %d)" % [
		Map.current_info.song_name, judge.swings.size(), n_notes, judge.early_s * 1000, judge.late_s * 1000,
		Settings.audio_latency_s() * 1000, AudioServer.get_output_latency() * 1000, Settings.audio_offset_ms])
	# Bombs and walls need a body; TV v1 leaves them out (plan §2.4).
	Map.bomb_stack.clear()
	Map.obstacle_stack.clear()


func stop() -> void:
	if judge != null:
		print("TV mode: song ended - %d hits, %d misses, %d unjudged; flicks L %d R %d; up/down flips L %d R %d" % [
			hits, misses, judge.count(FlickJudge.LIVE),
			game.left_motion.detector.total if game.left_motion else 0,
			game.right_motion.detector.total if game.right_motion else 0,
			judge.flips["L"], judge.flips["R"]])
	active = false
	judge = null


func on_note_spawned(info: ColorNoteInfo, cube: BeepCube) -> void:
	if judge == null:
		return
	cube.external_judge = true
	var s: Variant = _by_note.get(info)
	if s == null:
		return
	var nodes: Array = (s as Dictionary).get("nodes", [])
	nodes.append(cube)
	(s as Dictionary)["nodes"] = nodes
	if int((s as Dictionary)["state"]) == FlickJudge.HIT:
		_cut_node(cube, s as Dictionary)  # judged before it appeared (very early flick)


static func link_key(color: int, beat: float, x: float, y: float) -> String:
	return "%d|%.4f|%.3f|%.3f" % [color, beat, x, y]


func on_link_spawned(chain_info: ChainInfo, link: ChainLink) -> void:
	if judge == null:
		return
	var k := link_key(chain_info.color, chain_info.head_beat, chain_info.head_line_index, chain_info.head_line_layer)
	var arr: Array = _links.get(k, [])
	arr.append(link)
	_links[k] = arr


func _on_flip(hand: String) -> void:
	var m := game.left_motion if hand == "L" else game.right_motion
	if m:
		m.flip_yaw()


func _hand_input(hand: String) -> SaberInput:
	return game.left_controller if hand == "L" else game.right_controller


func _physics_process(_dt: float) -> void:
	var flicks: Array[Dictionary] = []
	for m: MotionSaberInput in [game.left_motion, game.right_motion]:
		if m == null:
			continue
		var taken := m.detector.take()
		if judge == null or not active or Scoreboard.paused or not m.is_active():
			continue
		var now_usec := m.registry.source.now_usec()
		var song_now := game.song_time()
		for f in taken:
			var t := song_now - (now_usec - int(f["t_usec"])) / 1e6 * game.song_player.pitch_scale
			flicks.append({"hand": m.hand, "t": t, "dir": f["dir"], "peak": f["peak"]})
	if judge == null or not active:
		injected.clear()
		return
	if Scoreboard.paused:
		return
	flicks.append_array(injected)
	injected.clear()
	flicks.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["t"]) < float(b["t"]))
	for f in flicks:
		var r := judge.on_flick(str(f["hand"]), float(f["t"]), f["dir"] as Vector2)
		if r["swing"] != null:
			_apply_hit(r["swing"] as Dictionary, str(f["hand"]), float(f.get("peak", 10.0)), f["dir"] as Vector2)
	for s in judge.expire(game.song_time() - DETECTION_GRACE_S):
		_apply_miss(s)
	_update_targets(game.song_time())


var _targeted: Array[BeepCube] = []


## Highlight, per hand, the next live swing its gesture would cut ("the gesture targets the next
## set of notes").
func _update_targets(now: float) -> void:
	var want: Array[BeepCube] = []
	var found := {}
	for i in range(judge._next_expire, judge.swings.size()):
		var s := judge.swings[i]
		if float(s["time"]) < now - judge.late_s or int(s["state"]) != FlickJudge.LIVE:
			continue
		var key := "any" if judge.any_hand else str(s["color"])
		if found.has(key):
			if found.size() >= (1 if judge.any_hand else 2):
				break
			continue
		found[key] = true
		for node: BeepCube in s.get("nodes", []):
			if is_instance_valid(node) and not node.is_released():
				want.append(node)
	for node in _targeted:
		if is_instance_valid(node) and not node in want:
			node.set_targeted(false)
	for node in want:
		if not node in _targeted:
			node.set_targeted(true)
	_targeted = want


func _apply_hit(s: Dictionary, hand: String, peak: float, dir: Vector2) -> void:
	hits += 1
	s["cut_dir"] = dir
	var timing := judge.timing_accuracy(float(s["dt"]))
	var angle := judge.angle_accuracy(float(s["dot"]))
	# The travel bonus of the VR formula becomes a strength bonus: 6 rad/s = none, 16+ = full.
	var strength := clampf((peak - 6.0) / 10.0, 0.0, 1.0)
	var pts := timing * Constants.OPENSABER_BEAT_ACCURACY_SCORE \
		+ angle * Constants.OPENSABER_ANGLE_ACCURACY_SCORE \
		+ Constants.OPENSABER_DISTANCE_ACCURACY_SCORE
	pts += pts * strength
	for n: Dictionary in s["members"]:
		Scoreboard.add_points(_note_position(n), 0.0, int(roundf(pts)))
	for node: BeepCube in s.get("nodes", []):
		_cut_node(node, s)
	var h := _hand_input(hand)
	if h:
		h.simple_rumble(0.6, 0.08)


func _note_position(n: Dictionary) -> Vector3:
	return Vector3(Settings.LANE_DISTANCE_X * float(n["x"]) + Settings.LANE_ZERO_X,
		Constants.LANE_DISTANCE_Y * float(n["y"]) + Constants.LAYER_ZERO_Y, 0.0)


func _cut_node(node: BeepCube, s: Dictionary) -> void:
	if not is_instance_valid(node) or node.is_released():
		return
	var dir := s.get("cut_dir", s["dir"]) as Vector2
	node.tv_cut(dir)
	var rep := s["rep"] as Dictionary
	var k := link_key(int(s["color"]), float(rep["beat"]), float(rep["x"]), float(rep["y"]))
	for n: Dictionary in s["members"]:
		k = link_key(int(s["color"]), float(n["beat"]), float(n["x"]), float(n["y"]))
		for link: ChainLink in _links.get(k, []):
			if is_instance_valid(link) and not link.is_released():
				link.tv_cut(dir)
		_links.erase(k)


func _apply_miss(s: Dictionary) -> void:
	misses += 1
	var nodes: Array = s.get("nodes", [])
	if nodes.is_empty():
		Scoreboard.bad_cut(_note_position(s["rep"] as Dictionary), 0.0, "miss")
	for node: BeepCube in nodes:
		if is_instance_valid(node) and not node.is_released():
			node.on_miss()
