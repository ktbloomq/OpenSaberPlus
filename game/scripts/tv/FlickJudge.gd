# Gesture judge for TV mode (docs/TV_MODE_PLAN.md §2.4). Pure logic: no nodes, no engine time.
# GDScript port of judge(), swing_groups() and centremost() in tools/flick_lab/flick_lab.py.
#
# - Notes of one colour on the same beat, or up to 1/4 beat apart with compatible directions, form
#   one swing (stacks, sliders, curved swings). Only the CENTREMOST note is judged; the rest are cut
#   with it and scored the same.
# - A flick (hand, song time, screen direction) cuts the nearest unjudged swing of its hand within
#   [-early, +late] whose direction matches (dot >= min_dot; dots match anything). Early or late
#   still counts - timing only lowers the score.
# - Wrong direction or nothing in the window: no penalty. The swing stays live until its window
#   closes, then expire() reports it as a miss.
# - Vertical-sign recovery: flip_after consecutive flicks that only match when mirrored up/down mean
#   the hand's yaw is 180 deg off. on_flip(hand) is called (the game rotates that controller's yaw);
#   without a callback the judge flips its own sign.
extends RefCounted
class_name FlickJudge

const LIVE := 0
const HIT := 1
const MISS := 2

var early_s := 0.30
var late_s := 0.30
var min_dot := 0.7
var flip_after := 3
## True for one-saber maps and the "ignore side"/"left only"/"right only" handedness settings.
var any_hand := false
var on_flip: Callable

## Each swing: {id, time, beat, color, dir: Vector2 (ZERO = any), members: Array[Dictionary],
## rep: Dictionary, state, dt, dot}. Sorted by time.
var swings: Array[Dictionary] = []
var _next_expire := 0
var _sign := {"L": 1.0, "R": 1.0}
var _mirrored := {"L": 0, "R": 0}
var flips := {"L": 0, "R": 0}


## notes: [{time (s), beat, color (0 left / 1 right), dir: Vector2 (ZERO = dot/any), x, y (grid
## lane index/layer), ref (anything)}]
func load_notes(notes: Array) -> void:
	swings.clear()
	_next_expire = 0
	for color in [0, 1]:
		var mine: Array = notes.filter(func(n: Dictionary) -> bool: return int(n["color"]) == color)
		for g in group_swings(mine):
			var rep := centremost(g)
			swings.append({"time": float(rep["time"]), "beat": float(rep["beat"]), "color": color,
				"dir": rep["dir"], "members": g, "rep": rep, "state": LIVE, "dt": 0.0, "dot": 0.0})
	swings.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["time"]) < float(b["time"]))
	for i in swings.size():
		swings[i]["id"] = i


static func _compatible(a: Vector2, b: Vector2) -> bool:
	return a == Vector2.ZERO or b == Vector2.ZERO or a.normalized().dot(b.normalized()) > 0.69


static func group_swings(notes: Array) -> Array:
	var ns := notes.duplicate()
	ns.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["beat"]) < float(b["beat"]))
	var groups: Array = []
	if ns.is_empty():
		return groups
	var cur: Array = [ns[0]]
	for i in range(1, ns.size()):
		var a := ns[i - 1] as Dictionary
		var b := ns[i] as Dictionary
		var gap := float(b["beat"]) - float(a["beat"])
		if gap < 1e-6 or (gap <= 0.25 + 1e-6 and _compatible(a["dir"] as Vector2, b["dir"] as Vector2)):
			cur.append(b)
		else:
			groups.append(cur)
			cur = [b]
	groups.append(cur)
	return groups


static func centremost(group: Array) -> Dictionary:
	if group.size() == 1:
		return group[0]
	if float(group[-1]["beat"]) - float(group[0]["beat"]) < 1e-6:  # stack: nearest the grid centre
		var best := group[0] as Dictionary
		for n: Dictionary in group:
			if _centre_dist(n) < _centre_dist(best):
				best = n
		return best
	var mid := (float(group[0]["time"]) + float(group[-1]["time"])) / 2.0
	var best2 := group[0] as Dictionary
	for n: Dictionary in group:
		if absf(float(n["time"]) - mid) < absf(float(best2["time"]) - mid):
			best2 = n
	return best2


static func _centre_dist(n: Dictionary) -> float:
	return pow(float(n["x"]) - 1.5, 2) + pow(float(n["y"]) - 1.0, 2)


func _hand_ok(hand: String, swing: Dictionary) -> bool:
	return any_hand or (hand == "L") == (int(swing["color"]) == 0)


func _matches(d: Vector2, swing: Dictionary) -> bool:
	var want := swing["dir"] as Vector2
	return want == Vector2.ZERO or d.normalized().dot(want.normalized()) >= min_dot


## Judge one flick. Returns {"kind": "hit"|"none"|"flip_hit", "swing": Dictionary or null}.
func on_flick(hand: String, t: float, dir: Vector2) -> Dictionary:
	var cands: Array[Dictionary] = []
	for i in range(_next_expire, swings.size()):
		var s := swings[i]
		if float(s["time"]) > t + early_s:
			break
		if int(s["state"]) == LIVE and float(s["time"]) >= t - late_s and _hand_ok(hand, s):
			cands.append(s)
	if cands.is_empty() or dir.length() < 1e-6:
		return {"kind": "none", "swing": null}
	var d := Vector2(dir.x, dir.y * float(_sign[hand]))
	var best := _nearest(cands.filter(func(s: Dictionary) -> bool: return _matches(d, s)), t)
	if not best.is_empty():
		var want := best["dir"] as Vector2
		if want != Vector2.ZERO and absf(want.normalized().y) > 0.1:
			_mirrored[hand] = 0
		_hit(best, t, d)
		return {"kind": "hit", "swing": best}
	var dm := Vector2(d.x, -d.y)
	var mirrored := _nearest(cands.filter(func(s: Dictionary) -> bool:
		var w := s["dir"] as Vector2
		return w != Vector2.ZERO and absf(w.normalized().y) > 0.1 and _matches(dm, s)), t)
	if mirrored.is_empty():
		return {"kind": "none", "swing": null}
	_mirrored[hand] = int(_mirrored[hand]) + 1
	if int(_mirrored[hand]) < flip_after:
		return {"kind": "none", "swing": null}
	_mirrored[hand] = 0
	flips[hand] = int(flips[hand]) + 1
	if on_flip.is_valid():
		on_flip.call(hand)
	else:
		_sign[hand] = -float(_sign[hand])
	_hit(mirrored, t, dm)
	return {"kind": "flip_hit", "swing": mirrored}


func _nearest(list: Array, t: float) -> Dictionary:
	var best: Dictionary = {}
	for s: Dictionary in list:
		if best.is_empty() or absf(float(s["time"]) - t) < absf(float(best["time"]) - t):
			best = s
	return best


func _hit(s: Dictionary, t: float, d: Vector2) -> void:
	s["state"] = HIT
	s["dt"] = t - float(s["time"])
	var want := s["dir"] as Vector2
	s["dot"] = 1.0 if want == Vector2.ZERO else d.normalized().dot(want.normalized())


## Swings whose late window closed before song time t without a hit. Marks them MISS.
func expire(t: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	while _next_expire < swings.size() and float(swings[_next_expire]["time"]) + late_s < t:
		var s := swings[_next_expire]
		if int(s["state"]) == LIVE:
			s["state"] = MISS
			out.append(s)
		_next_expire += 1
	return out


## 1.0 within +-50 ms, falling linearly to 0.2 at the edge of the window.
func timing_accuracy(dt: float) -> float:
	var a := absf(dt)
	if a <= 0.05:
		return 1.0
	var edge := late_s if dt > 0.0 else early_s
	return clampf(1.0 - 0.8 * (a - 0.05) / maxf(edge - 0.05, 1e-6), 0.2, 1.0)


## Same mapping as BeepCube.cut(): 0 at min_dot, 1 when perfectly aligned.
func angle_accuracy(dot: float) -> float:
	return clampf((dot - min_dot) / (1.0 - min_dot), 0.0, 1.0)


func count(state: int) -> int:
	var n := 0
	for s in swings:
		if int(s["state"]) == state:
			n += 1
	return n
